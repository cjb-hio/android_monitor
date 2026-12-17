import 'dart:async';

import '../models/device.dart';
import 'adb_service.dart';
import 'app_repository.dart';
import 'app_task_manager.dart';
import 'bundled_tools.dart';
import 'device_repository.dart';
import 'projection_manager.dart';

class AppServices {
  factory AppServices() {
    final tools = BundledTools();
    final adb = AdbService(tools);
    final devices = DeviceRepository(adb);
    final applications = AppRepository(adb, () => devices.snapshot);
    return AppServices._(
      devices,
      ProjectionManager(tools),
      applications,
      AppTaskManager(applications),
    );
  }

  AppServices._(
    this.devices,
    this.projections,
    this.applications,
    this.appTasks,
  ) {
    _deviceSubscription = devices.updates.listen((snapshot) {
      projections.handleDevices(snapshot);
      applications.handleDevices(snapshot);
      appTasks.handleDevices(snapshot);
    });
  }

  final DeviceRepository devices;
  final ProjectionManager projections;
  final AppRepository applications;
  final AppTaskManager appTasks;
  late final StreamSubscription<DeviceSnapshot> _deviceSubscription;
  Future<void>? _closing;

  void start() => devices.start();

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final projectionsClosed = projections.close();
    final tasksClosed = appTasks.close();
    final applicationsClosed = applications.close();
    await _deviceSubscription.cancel();
    await Future.wait([
      devices.close(),
      projectionsClosed,
      tasksClosed,
      applicationsClosed,
    ]);
  }
}
