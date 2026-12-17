import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/installed_app.dart';
import '../services/adb_service.dart';
import 'device_view_model.dart';

class AppManagementState {
  const AppManagementState({
    required this.catalog,
    required this.tasks,
    this.query = '',
    this.filter = AppFilter.user,
  });

  final AppCatalogSnapshot catalog;
  final AppTaskSnapshot tasks;
  final String query;
  final AppFilter filter;

  List<InstalledApp> get visibleApps {
    final search = query.trim().toLowerCase();
    return (catalog.data?.apps ?? const <InstalledApp>[]).where((app) {
      final matchesType = switch (filter) {
        AppFilter.user => !app.isSystem,
        AppFilter.system => app.isSystem,
        AppFilter.all => true,
      };
      return matchesType && app.packageName.toLowerCase().contains(search);
    }).toList();
  }

  AppManagementState copyWith({
    AppCatalogSnapshot? catalog,
    AppTaskSnapshot? tasks,
    String? query,
    AppFilter? filter,
  }) => AppManagementState(
    catalog: catalog ?? this.catalog,
    tasks: tasks ?? this.tasks,
    query: query ?? this.query,
    filter: filter ?? this.filter,
  );
}

final appManagementProvider = NotifierProvider.autoDispose
    .family<AppManagementViewModel, AppManagementState, String>(
      AppManagementViewModel.new,
    );

class AppManagementViewModel extends Notifier<AppManagementState> {
  AppManagementViewModel(this.serial);
  final String serial;

  @override
  AppManagementState build() {
    final services = ref.watch(appServicesProvider);
    final repository = services.applications;
    final tasks = services.appTasks;
    final catalogSubscription = repository.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(catalog: repository.snapshot(serial));
      }
    });
    final taskSubscription = tasks.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(tasks: tasks.snapshot(serial));
      }
    });
    ref.onDispose(() {
      unawaited(catalogSubscription.cancel());
      unawaited(taskSubscription.cancel());
    });
    ref.listen(
      deviceViewModelProvider.select(
        (value) =>
            value.snapshot.available &&
            value.snapshot.find(serial)?.status == ConnectionStatus.connected,
      ),
      (_, available) {
        if (available) unawaited(repository.refresh(serial));
      },
    );
    // Entering the tab rechecks the current Android user and installed packages.
    unawaited(
      Future<void>.microtask(() {
        if (ref.mounted) return repository.refresh(serial);
      }),
    );
    return AppManagementState(
      catalog: repository.snapshot(serial),
      tasks: tasks.snapshot(serial),
    );
  }

  void search(String query) => state = state.copyWith(query: query);

  void filter(AppFilter filter) => state = state.copyWith(filter: filter);

  Future<void> refresh() =>
      ref.read(appServicesProvider).applications.refresh(serial);

  Future<String?> versionName(String packageName) => ref
      .read(appServicesProvider)
      .applications
      .versionName(serial, packageName);

  void submit(AppAction action, String target, int userId) {
    final catalog = state.catalog;
    if (catalog.loading ||
        catalog.error != null ||
        catalog.data?.userId != userId) {
      throw const AdbException('应用列表已变化，请刷新后重新操作。');
    }
    ref.read(appServicesProvider).appTasks.enqueue((
      serial: serial,
      userId: userId,
      action: action,
      target: target,
    ));
  }
}
