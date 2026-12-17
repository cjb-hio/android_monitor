import 'dart:async';

import '../models/device.dart';
import 'adb_service.dart';
import 'bundled_tools.dart';
import 'device_repository.dart';
import 'projection_manager.dart';

class AppServices {
  factory AppServices() {
    final tools = BundledTools();
    return AppServices._(
      DeviceRepository(AdbService(tools)),
      ProjectionManager(tools),
    );
  }

  AppServices._(this.devices, this.projections) {
    _deviceSubscription = devices.updates.listen(projections.handleDevices);
  }

  final DeviceRepository devices;
  final ProjectionManager projections;
  late final StreamSubscription<DeviceSnapshot> _deviceSubscription;
  Future<void>? _closing;

  void start() => devices.start();

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final projectionsClosed = projections.close();
    await _deviceSubscription.cancel();
    await Future.wait([devices.close(), projectionsClosed]);
  }
}
