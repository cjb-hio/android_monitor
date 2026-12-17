import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/device.dart';
import 'adb_service.dart';

class DeviceRepository {
  DeviceRepository(this.adb);

  final AdbService adb;
  final _preferences = SharedPreferencesAsync();
  final _updates = StreamController<DeviceSnapshot>.broadcast();
  DeviceSnapshot _snapshot = const DeviceSnapshot(loading: true);
  Future<DeviceSnapshot>? _refreshing;
  Timer? _polling;
  bool _closed = false;

  DeviceSnapshot get snapshot => _snapshot;
  Stream<DeviceSnapshot> get updates => _updates.stream;

  void start() {
    if (_closed || _polling != null) return;
    unawaited(refresh());
    _polling = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(refresh()),
    );
  }

  Future<DeviceSnapshot> refresh() =>
      _refreshing ??= _read().whenComplete(() => _refreshing = null);

  Future<DeviceSnapshot> _read() async {
    if (_closed) return _snapshot;
    try {
      final devices = await adb.devices();
      _snapshot = DeviceSnapshot(devices: devices);
    } catch (error) {
      _snapshot = DeviceSnapshot(devices: _snapshot.devices, error: '$error');
    }
    if (!_closed) _updates.add(_snapshot);
    return _snapshot;
  }

  Future<DeviceSnapshot> _refreshAfterCommand() async {
    await _refreshing;
    return refresh();
  }

  Future<List<String>> recentAddresses() async =>
      await _preferences.getStringList('recent_adb_addresses') ?? [];

  Future<void> connect(String input) async {
    final address = AdbService.normalizeAddress(input);
    try {
      await adb.connect(address);
    } catch (_) {
      await _refreshAfterCommand();
      rethrow;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = await _refreshAfterCommand();
      if (result.available &&
          result.find(address)?.status == ConnectionStatus.connected) {
        final history = await recentAddresses();
        await _preferences.setStringList(
          'recent_adb_addresses',
          [
            address,
            ...history.where((item) => item != address),
          ].take(10).toList(),
        );
        return;
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
    final device = snapshot.find(address);
    throw AdbException(
      device?.status == ConnectionStatus.unauthorized
          ? '设备尚未授权，请在手机上确认后重试。'
          : snapshot.error ?? '设备暂未进入已连接状态，请检查地址和设备。',
    );
  }

  Future<void> disconnect(String serial) async {
    try {
      await adb.disconnect(serial);
    } finally {
      await _refreshAfterCommand();
    }
  }

  Future<void> close() async {
    _closed = true;
    _polling?.cancel();
    await _refreshing;
    await _updates.close();
  }
}
