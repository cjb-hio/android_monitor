import 'dart:async';

import '../models/device.dart';
import 'adb_service.dart';
import 'app_repository.dart';
import 'app_task_manager.dart';
import 'bundled_tools.dart';
import 'command_task_manager.dart';
import 'command_template_repository.dart';
import 'device_repository.dart';
import 'file_repository.dart';
import 'file_task_manager.dart';
import 'log_session_manager.dart';
import 'logcat_service.dart';
import 'projection_manager.dart';

class AppServices {
  factory AppServices() {
    final tools = BundledTools();
    final adb = AdbService(tools);
    final devices = DeviceRepository(adb);
    final applications = AppRepository(adb, () => devices.snapshot);
    final files = FileRepository(adb, () => devices.snapshot);
    return AppServices._(
      devices,
      ProjectionManager(tools),
      applications,
      AppTaskManager(applications),
      LogSessionManager(LogcatService(adb), applications),
      files,
      FileTaskManager(files),
      CommandTemplateRepository(),
      CommandTaskManager(adb, () => devices.snapshot),
    );
  }

  AppServices._(
    this.devices,
    this.projections,
    this.applications,
    this.appTasks,
    this.logs,
    this.files,
    this.fileTasks,
    this.commandTemplates,
    this.commandTasks,
  ) {
    _deviceSubscription = devices.updates.listen((snapshot) {
      projections.handleDevices(snapshot);
      applications.handleDevices(snapshot);
      appTasks.handleDevices(snapshot);
      logs.handleDevices(snapshot);
      files.handleDevices(snapshot);
      fileTasks.handleDevices(snapshot);
      commandTasks.handleDevices(snapshot);
    });
  }

  final DeviceRepository devices;
  final ProjectionManager projections;
  final AppRepository applications;
  final AppTaskManager appTasks;
  final LogSessionManager logs;
  final FileRepository files;
  final FileTaskManager fileTasks;
  final CommandTemplateRepository commandTemplates;
  final CommandTaskManager commandTasks;
  late final StreamSubscription<DeviceSnapshot> _deviceSubscription;
  Future<void>? _closing;

  void start() {
    devices.start();
    unawaited(commandTemplates.load());
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final projectionsClosed = projections.close();
    final tasksClosed = appTasks.close();
    final logsClosed = logs.close();
    final applicationsClosed = applications.close();
    final fileTasksClosed = fileTasks.close();
    final filesClosed = files.close();
    final commandTasksClosed = commandTasks.close();
    final commandTemplatesClosed = commandTemplates.close();
    await _deviceSubscription.cancel();
    await Future.wait([
      devices.close(),
      projectionsClosed,
      tasksClosed,
      logsClosed,
      applicationsClosed,
      fileTasksClosed,
      filesClosed,
      commandTasksClosed,
      commandTemplatesClosed,
    ]);
  }
}
