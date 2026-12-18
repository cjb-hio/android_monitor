import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../services/app_services.dart';

final appServicesProvider = Provider<AppServices>(
  (ref) => throw StateError('AppServices 未初始化。'),
);

typedef DeviceViewState = ({
  DeviceSnapshot snapshot,
  String? selectedSerial,
  Map<String, ProjectionStatus> projections,
  String? disconnectingSerial,
});

final deviceViewModelProvider =
    NotifierProvider<DeviceViewModel, DeviceViewState>(DeviceViewModel.new);

class DeviceViewModel extends Notifier<DeviceViewState> {
  AppServices get _services => ref.read(appServicesProvider);

  @override
  DeviceViewState build() {
    final services = ref.watch(appServicesProvider);
    final devices = services.devices.updates.listen(_onDevices);
    final projections = services.projections.updates.listen((value) {
      state = (
        snapshot: state.snapshot,
        selectedSerial: state.selectedSerial,
        projections: value,
        disconnectingSerial: state.disconnectingSerial,
      );
    });
    ref.onDispose(() {
      unawaited(devices.cancel());
      unawaited(projections.cancel());
    });
    final snapshot = _withRetainedDevices(services.devices.snapshot);
    return (
      snapshot: snapshot,
      selectedSerial: snapshot.devices.firstOrNull?.serial,
      projections: services.projections.statuses,
      disconnectingSerial: null,
    );
  }

  void _onDevices(DeviceSnapshot snapshot) {
    snapshot = _withRetainedDevices(snapshot);
    final selected =
        snapshot.find(state.selectedSerial)?.serial ??
        snapshot.devices.firstOrNull?.serial;
    state = (
      snapshot: snapshot,
      selectedSerial: selected,
      projections: state.projections,
      disconnectingSerial: state.disconnectingSerial,
    );
  }

  DeviceSnapshot _withRetainedDevices(DeviceSnapshot snapshot) {
    final retained = {
      for (final device in [
        ..._services.logs.retainedDevices,
        ..._services.fileTasks.retainedDevices,
        ..._services.commandTasks.retainedDevices,
      ])
        if (snapshot.find(device.serial) == null) device.serial: device,
    }.values;
    return DeviceSnapshot(
      devices: List.unmodifiable([
        ...snapshot.devices,
        for (final device in retained)
          (
            serial: device.serial,
            name: device.name,
            status: ConnectionStatus.offline,
            kind: device.kind,
            rawStatus: 'offline',
          ),
      ]),
      error: snapshot.error,
      loading: snapshot.loading,
    );
  }

  bool canDisconnect(String serial) =>
      _services.devices.snapshot.find(serial) != null;

  void select(String serial) {
    if (state.snapshot.find(serial) == null) return;
    state = (
      snapshot: state.snapshot,
      selectedSerial: serial,
      projections: state.projections,
      disconnectingSerial: state.disconnectingSerial,
    );
  }

  Future<void> refresh() async => _services.devices.refresh();

  Future<List<String>> recentAddresses() => _services.devices.recentAddresses();

  Future<void> connect(String address) => _services.devices.connect(address);

  Future<void> disconnect(String serial) async {
    if (state.disconnectingSerial != null) return;
    state = (
      snapshot: state.snapshot,
      selectedSerial: state.selectedSerial,
      projections: state.projections,
      disconnectingSerial: serial,
    );
    try {
      await _services.devices.disconnect(serial);
    } finally {
      if (ref.mounted) {
        state = (
          snapshot: state.snapshot,
          selectedSerial: state.selectedSerial,
          projections: state.projections,
          disconnectingSerial: null,
        );
      }
    }
  }

  void projectSelected() {
    final device = state.snapshot.find(state.selectedSerial);
    if (state.snapshot.available &&
        device?.status == ConnectionStatus.connected) {
      _services.projections.start(device!);
    }
  }
}

final deviceDetailsProvider = FutureProvider.autoDispose
    .family<DeviceDetails?, String>(
      (ref, serial) =>
          ref.watch(appServicesProvider).devices.adb.details(serial),
    );
