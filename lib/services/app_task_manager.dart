import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/installed_app.dart';
import 'adb_service.dart';
import 'app_repository.dart';

class AppTaskManager {
  AppTaskManager(this.repository);

  final AppRepository repository;
  final _devices = <String, _DeviceTasks>{};
  final _updates = StreamController<String>.broadcast();
  bool _closing = false;

  Stream<String> get updates => _updates.stream;

  AppTaskSnapshot snapshot(String serial) {
    final device = _devices[serial];
    if (device == null) return const AppTaskSnapshot();
    return AppTaskSnapshot(
      active: device.active,
      queued: device.pending.length,
      results: List.unmodifiable(device.results),
    );
  }

  void enqueue(AppTask task) {
    if (_closing || !repository.canQuery(task.serial)) {
      throw const AdbException('设备当前不可用，请检查连接。');
    }
    final catalog = repository.snapshot(task.serial);
    if (catalog.loading ||
        catalog.error != null ||
        catalog.data?.userId != task.userId) {
      throw const AdbException('应用列表状态已变化，请刷新后重试。');
    }
    if (task.action != AppAction.install &&
        !RegExp(r'^[A-Za-z0-9_.]+$').hasMatch(task.target)) {
      throw const AdbException('无效的应用包名。');
    }
    final device = _devices.putIfAbsent(task.serial, _DeviceTasks.new);
    if (device.active == task || device.pending.contains(task)) {
      throw const AdbException('该操作已在执行或等待执行。');
    }
    device.pending.add(task);
    _publish(task.serial);
    _start(task.serial, device);
  }

  void _publish(String serial) => _updates.add(serial);

  void _start(String serial, _DeviceTasks device) {
    if (device.processing != null || device.pending.isEmpty || _closing) return;
    device.processing = _drain(serial, device).whenComplete(() {
      device.processing = null;
      _start(serial, device);
    });
  }

  Future<void> _drain(String serial, _DeviceTasks device) async {
    while (device.pending.isNotEmpty && !_closing) {
      final task = device.pending.removeFirst();
      final cancellation = AdbCancellation();
      device.active = task;
      device.cancellation = cancellation;
      _publish(serial);
      String? error;
      try {
        if (!repository.canQuery(serial)) throw const AdbException('设备当前不可用。');
        await _execute(task, cancellation);
        if (task.action == AppAction.install ||
            task.action == AppAction.uninstall) {
          await repository.refreshAfterMutation(serial);
        }
      } catch (exception) {
        error = '$exception';
        if (task.action == AppAction.install ||
            task.action == AppAction.uninstall) {
          // A timed-out or interrupted package command can still change the device.
          await repository.refreshAfterMutation(serial);
        }
      } finally {
        _record(device, (task: task, error: error));
        device.active = null;
        device.cancellation = null;
        _publish(serial);
      }
    }
  }

  Future<void> _execute(AppTask task, AdbCancellation cancellation) async {
    final adb = repository.adb;
    final user = '${task.userId}';
    final target = task.target;
    Future<String> run(
      List<String> args, {
      Duration timeout = const Duration(seconds: 20),
    }) => adb.runDevice(
      task.serial,
      args,
      timeout: timeout,
      cancellation: cancellation,
    );

    if (task.action == AppAction.launch) {
      final resolved = await run([
        'shell',
        'cmd',
        'package',
        'resolve-activity',
        '--brief',
        '--user',
        user,
        '-a',
        'android.intent.action.MAIN',
        '-c',
        'android.intent.category.LAUNCHER',
        '-p',
        target,
      ]);
      final component = resolved
          .split('\n')
          .map((line) => line.trim())
          .where(
            (line) =>
                RegExp(r'^[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+$').hasMatch(line) &&
                line.startsWith('$target/'),
          )
          .lastOrNull;
      if (component == null) {
        throw const AdbException('该应用没有可启动的 Launcher Activity。');
      }
      final output = await run([
        'shell',
        'am',
        'start',
        '-W',
        '--user',
        user,
        '-n',
        "'$component'",
      ]);
      if (!output.contains('Status: ok')) {
        throw AdbException(output.isEmpty ? '启动应用失败。' : output);
      }
      return;
    }

    if (task.action == AppAction.install &&
        (p.extension(target).toLowerCase() != '.apk' ||
            !await File(target).exists())) {
      throw const AdbException('请选择一个有效的 APK 文件。');
    }
    final output = switch (task.action) {
      AppAction.install => await run([
        'install',
        '-r',
        '--user',
        user,
        target,
      ], timeout: const Duration(minutes: 10)),
      AppAction.stop => await run([
        'shell',
        'am',
        'force-stop',
        '--user',
        user,
        target,
      ]),
      AppAction.uninstall => await run([
        'shell',
        'pm',
        'uninstall',
        '--user',
        user,
        target,
      ]),
      AppAction.clearData => await run([
        'shell',
        'pm',
        'clear',
        '--user',
        user,
        target,
      ]),
      AppAction.launch => throw StateError('应用启动已单独处理。'),
    };
    // am force-stop succeeds without printing any output.
    if (task.action == AppAction.stop && output.isEmpty) return;
    if (!output.split('\n').any((line) => line.trim() == 'Success')) {
      throw AdbException(output.isEmpty ? '${task.action.label}失败。' : output);
    }
  }

  void handleDevices(DeviceSnapshot devices) {
    if (!devices.available || _closing) return;
    for (final entry in _devices.entries) {
      if (devices.find(entry.key)?.status == ConnectionStatus.connected) {
        continue;
      }
      if (entry.value.active != null || entry.value.pending.isNotEmpty) {
        _cancel(entry.key, entry.value, '设备已断开，任务已中止。请重新连接后刷新确认结果。');
      }
    }
  }

  void _cancel(String serial, _DeviceTasks device, String reason) {
    device.cancellation?.cancel(reason);
    while (device.pending.isNotEmpty) {
      _record(device, (task: device.pending.removeFirst(), error: reason));
    }
    _publish(serial);
  }

  void _record(_DeviceTasks device, AppTaskResult result) {
    device.results.insert(0, result);
    if (device.results.length > 10) device.results.removeLast();
  }

  Future<void> close() async {
    _closing = true;
    for (final entry in _devices.entries) {
      _cancel(entry.key, entry.value, '应用已退出，任务已中止。');
    }
    await Future.wait(
      _devices.values.map(
        (device) => device.processing ?? Future<void>.value(),
      ),
    );
    await _updates.close();
  }
}

class _DeviceTasks {
  final pending = Queue<AppTask>();
  final results = <AppTaskResult>[];
  AppTask? active;
  AdbCancellation? cancellation;
  Future<void>? processing;
}
