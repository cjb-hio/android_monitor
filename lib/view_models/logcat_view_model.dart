import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/installed_app.dart';
import '../models/logcat.dart';
import 'device_view_model.dart';

typedef LogFindRow = ({
  int entryId,
  int rowIndex,
  int firstMatch,
  int tagCount,
  int messageCount,
});

class _LogFindMatcher {
  _LogFindMatcher(String keyword)
    : pattern = RegExp(RegExp.escape(keyword), caseSensitive: false);

  final RegExp pattern;
  final _counts = Expando<({int tag, int message})>();

  ({int tag, int message}) count(LogEntry entry) => _counts[entry] ??= (
    tag: pattern.allMatches(entry.tag).length,
    message: pattern.allMatches(entry.message).length,
  );
}

class LogcatState {
  LogcatState._({
    required this.session,
    required this.apps,
    this.selectedPackage = '',
    this.keyword = '',
    this.findKeyword = '',
    this.autoScroll = true,
    this.appsLoading = false,
    this.appsError,
    _LogFindMatcher? findMatcher,
  }) : _findMatcher = findKeyword.isEmpty
           ? null
           : findMatcher ?? _LogFindMatcher(findKeyword);

  final LogSessionSnapshot session;
  final List<InstalledApp> apps;
  final String selectedPackage;
  final String keyword;
  final String findKeyword;
  final bool autoScroll;
  final bool appsLoading;
  final String? appsError;
  final _LogFindMatcher? _findMatcher;

  late final InstalledApp? selectedApp = apps
      .where((app) => app.packageName == selectedPackage)
      .firstOrNull;

  late final RegExp? searchPattern = keyword.trim().isEmpty
      ? null
      : RegExp(RegExp.escape(keyword.trim()), caseSensitive: false);

  late final List<LogEntry> visibleEntries = _filterEntries();

  List<LogEntry> _filterEntries() {
    final app = selectedApp;
    final pattern = searchPattern;
    if (app == null && pattern == null) return session.entries;
    return session.entries
        .where(
          (entry) =>
              (app == null || entry.matchesApp(app)) &&
              (pattern == null ||
                  pattern.hasMatch(entry.tag) ||
                  pattern.hasMatch(entry.message)),
        )
        .toList(growable: false);
  }

  RegExp? get findPattern => _findMatcher?.pattern;

  late final List<LogFindRow> findRows = _findRows();

  int get findCount {
    final last = findRows.lastOrNull;
    return last == null
        ? 0
        : last.firstMatch + last.tagCount + last.messageCount;
  }

  List<LogFindRow> _findRows() {
    final matcher = _findMatcher;
    if (matcher == null) return const [];
    final rows = <LogFindRow>[];
    var firstMatch = 0;
    for (var i = 0; i < visibleEntries.length; i++) {
      final entry = visibleEntries[i];
      final counts = matcher.count(entry);
      final tagCount = counts.tag;
      final messageCount = counts.message;
      if (tagCount + messageCount == 0) continue;
      rows.add((
        entryId: entry.id,
        rowIndex: i,
        firstMatch: firstMatch,
        tagCount: tagCount,
        messageCount: messageCount,
      ));
      firstMatch += tagCount + messageCount;
    }
    return List.unmodifiable(rows);
  }

  LogcatState copyWith({
    LogSessionSnapshot? session,
    List<InstalledApp>? apps,
    String? selectedPackage,
    String? keyword,
    String? findKeyword,
    bool? autoScroll,
    bool? appsLoading,
    String? appsError,
    bool clearAppsError = false,
  }) => LogcatState._(
    session: session ?? this.session,
    apps: apps ?? this.apps,
    selectedPackage: selectedPackage ?? this.selectedPackage,
    keyword: keyword ?? this.keyword,
    findKeyword: findKeyword ?? this.findKeyword,
    findMatcher: findKeyword == null || findKeyword == this.findKeyword
        ? _findMatcher
        : null,
    autoScroll: autoScroll ?? this.autoScroll,
    appsLoading: appsLoading ?? this.appsLoading,
    appsError: clearAppsError ? null : appsError ?? this.appsError,
  );
}

final logcatProvider =
    NotifierProvider.family<LogcatViewModel, LogcatState, String>(
      LogcatViewModel.new,
    );

class LogcatViewModel extends Notifier<LogcatState> {
  LogcatViewModel(this.serial);
  final String serial;

  @override
  LogcatState build() {
    final services = ref.watch(appServicesProvider);
    final logSubscription = services.logs.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(session: services.logs.snapshot(serial));
      }
    });
    final appsSubscription = services.applications.updates.listen((changed) {
      if (changed != serial) return;
      final catalog = services.applications.snapshot(serial);
      final apps = catalog.data?.apps ?? services.logs.snapshot(serial).apps;
      final selected = state.selectedApp;
      state = state.copyWith(
        apps:
            selected != null &&
                !apps.any((app) => app.packageName == selected.packageName)
            ? [...apps, selected]
            : apps,
        appsLoading: catalog.loading,
        appsError: catalog.error,
        clearAppsError: catalog.error == null,
      );
    });
    ref.onDispose(() {
      unawaited(logSubscription.cancel());
      unawaited(appsSubscription.cancel());
    });
    ref.listen(
      deviceViewModelProvider.select(
        (value) =>
            value.snapshot.available &&
            value.snapshot.find(serial)?.status == ConnectionStatus.connected,
      ),
      (_, connected) {
        if (connected) unawaited(services.applications.refresh(serial));
      },
    );
    unawaited(
      Future<void>.microtask(() {
        if (ref.mounted) return services.applications.refresh(serial);
      }),
    );
    final session = services.logs.snapshot(serial);
    final catalog = services.applications.snapshot(serial);
    return LogcatState._(
      session: session,
      apps: catalog.data?.apps ?? session.apps,
      appsLoading: catalog.loading,
      appsError: catalog.error,
    );
  }

  void start(AndroidDevice device) =>
      ref.read(appServicesProvider).logs.start(device);
  void stop() => ref.read(appServicesProvider).logs.stop(serial);
  void clear() => ref.read(appServicesProvider).logs.clear(serial);
  Future<void> refreshApps() =>
      ref.read(appServicesProvider).applications.refresh(serial);
  void selectApp(String packageName) =>
      state = state.copyWith(selectedPackage: packageName);
  void search(String keyword) => state = state.copyWith(keyword: keyword);
  void find(String keyword) => state = state.copyWith(findKeyword: keyword);
  void setAutoScroll(bool enabled) =>
      state = state.copyWith(autoScroll: enabled);

  static Future<void> export(String path, List<LogEntry> entries) async {
    final file = await File(path).open(mode: FileMode.write);
    try {
      final buffer = StringBuffer();
      for (final entry in entries) {
        buffer.writeln(entry.raw);
        if (buffer.length >= 65536) {
          await file.writeString(buffer.toString());
          buffer.clear();
        }
      }
      if (buffer.isNotEmpty) await file.writeString(buffer.toString());
    } finally {
      await file.close();
    }
  }
}
