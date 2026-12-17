import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/installed_app.dart';
import '../models/logcat.dart';
import 'device_view_model.dart';

class LogcatState {
  const LogcatState({
    required this.session,
    required this.apps,
    this.selectedPackage = '',
    this.keyword = '',
    this.autoScroll = true,
    this.appsLoading = false,
    this.appsError,
  });

  final LogSessionSnapshot session;
  final List<InstalledApp> apps;
  final String selectedPackage;
  final String keyword;
  final bool autoScroll;
  final bool appsLoading;
  final String? appsError;

  InstalledApp? get selectedApp =>
      apps.where((app) => app.packageName == selectedPackage).firstOrNull;

  RegExp? get searchPattern => keyword.trim().isEmpty
      ? null
      : RegExp(RegExp.escape(keyword.trim()), caseSensitive: false);

  List<LogEntry> get visibleEntries {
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

  LogcatState copyWith({
    LogSessionSnapshot? session,
    List<InstalledApp>? apps,
    String? selectedPackage,
    String? keyword,
    bool? autoScroll,
    bool? appsLoading,
    String? appsError,
    bool clearAppsError = false,
  }) => LogcatState(
    session: session ?? this.session,
    apps: apps ?? this.apps,
    selectedPackage: selectedPackage ?? this.selectedPackage,
    keyword: keyword ?? this.keyword,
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
    return LogcatState(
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
