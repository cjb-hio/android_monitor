import 'dart:async';

import '../models/device.dart';
import '../models/installed_app.dart';
import 'adb_service.dart';

class AppRepository {
  AppRepository(this.adb, this.deviceSnapshot);

  final AdbService adb;
  final DeviceSnapshot Function() deviceSnapshot;
  final _catalogs = <String, _CatalogEntry>{};
  final _updates = StreamController<String>.broadcast();
  bool _closed = false;

  Stream<String> get updates => _updates.stream;
  AppCatalogSnapshot snapshot(String serial) =>
      _catalogs[serial]?.snapshot ?? const AppCatalogSnapshot();

  bool canQuery(String serial) {
    final devices = deviceSnapshot();
    return !_closed &&
        devices.available &&
        devices.find(serial)?.status == ConnectionStatus.connected;
  }

  Future<void> refresh(String serial) async {
    if (!canQuery(serial)) return;
    final entry = _catalogs.putIfAbsent(serial, _CatalogEntry.new);
    await (entry.pending ??= _read(
      serial,
      entry,
    ).whenComplete(() => entry.pending = null));
  }

  Future<void> refreshAfterMutation(String serial) async {
    await _catalogs[serial]?.pending;
    await refresh(serial);
  }

  Future<void> _read(String serial, _CatalogEntry entry) async {
    final previous = entry.snapshot.data;
    entry.snapshot = AppCatalogSnapshot(data: previous, loading: true);
    _updates.add(serial);
    try {
      final userOutput = await adb.runDevice(serial, [
        'shell',
        'am',
        'get-current-user',
      ], cancellation: entry.cancellation);
      final user = int.tryParse(userOutput);
      if (user == null || user < 0) {
        throw const AdbException('无法获取设备当前 Android 用户。');
      }
      final userId = '$user';
      final outputs = await Future.wait([
        adb.runDevice(serial, [
          'shell',
          'pm',
          'list',
          'packages',
          '--user',
          userId,
          '--show-versioncode',
        ], cancellation: entry.cancellation),
        adb.runDevice(serial, [
          'shell',
          'pm',
          'list',
          'packages',
          '-s',
          '--user',
          userId,
        ], cancellation: entry.cancellation),
      ]);
      final packages = _parsePackages(outputs[0]);
      final system = _parsePackages(outputs[1]);
      final uids = await _readUids(serial, userId, entry.cancellation);
      final apps = [
        for (final item in packages.entries)
          (
            packageName: item.key,
            versionCode: item.value,
            isSystem: system.containsKey(item.key),
            uid: uids[item.key],
          ),
      ]..sort((a, b) => a.packageName.compareTo(b.packageName));
      entry.snapshot = AppCatalogSnapshot(
        data: (userId: user, apps: List.unmodifiable(apps)),
      );
    } catch (error) {
      entry.snapshot = AppCatalogSnapshot(data: previous, error: '$error');
    }
    if (!_closed && identical(_catalogs[serial], entry)) _updates.add(serial);
  }

  static Map<String, String?> _parsePackages(String output) {
    final packages = <String, String?>{};
    final pattern = RegExp(
      r'^package:([A-Za-z0-9_.]+)(?:\s+versionCode:(\d+))?\s*$',
    );
    for (final line in output.split('\n')) {
      if (line.trim().isEmpty) continue;
      final match = pattern.firstMatch(line.trim());
      if (match == null) throw AdbException('无法读取应用列表：$line');
      packages[match[1]!] = match[2];
    }
    return packages;
  }

  Future<Map<String, int>> _readUids(
    String serial,
    String userId,
    AdbCancellation cancellation,
  ) async {
    try {
      final output = await adb.runDevice(serial, [
        'shell',
        'pm',
        'list',
        'packages',
        '-U',
        '--user',
        userId,
      ], cancellation: cancellation);
      final pattern = RegExp(
        r'^package:([A-Za-z0-9_.]+)\s+uid:(\d+)',
        multiLine: true,
      );
      return {
        for (final match in pattern.allMatches(output))
          match[1]!: int.parse(match[2]!),
      };
    } on AdbException {
      // Older devices may not provide UIDs. The application list is still usable.
      cancellation.check();
      return {};
    }
  }

  Future<String?> versionName(String serial, String packageName) async {
    if (!canQuery(serial)) throw const AdbException('设备当前不可用。');
    if (!RegExp(r'^[A-Za-z0-9_.]+$').hasMatch(packageName)) {
      throw const AdbException('无效的应用包名。');
    }
    final output = await adb.runDevice(serial, [
      'shell',
      'dumpsys',
      'package',
      packageName,
    ]);
    return RegExp(
      r'^\s*versionName=(.+)$',
      multiLine: true,
    ).firstMatch(output)?[1]?.trim();
  }

  void handleDevices(DeviceSnapshot devices) {
    if (!devices.available || _closed) return;
    for (final serial in _catalogs.keys.toList()) {
      if (devices.find(serial)?.status == ConnectionStatus.connected) continue;
      _catalogs.remove(serial)?.cancellation.cancel('设备已断开。');
      _updates.add(serial);
    }
  }

  Future<void> close() async {
    _closed = true;
    final entries = _catalogs.values.toList();
    for (final entry in entries) {
      entry.cancellation.cancel('应用已退出。');
    }
    await Future.wait(
      entries.map((entry) => entry.pending ?? Future<void>.value()),
    );
    await _updates.close();
  }
}

class _CatalogEntry {
  AppCatalogSnapshot snapshot = const AppCatalogSnapshot();
  final cancellation = AdbCancellation();
  Future<void>? pending;
}
