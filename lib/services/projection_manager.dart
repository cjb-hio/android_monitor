import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';
import 'bundled_tools.dart';

class ProjectionManager {
  ProjectionManager(this.tools);

  final BundledTools tools;
  final _sessions = <String, _ProjectionSession>{};
  final _updates = StreamController<Map<String, ProjectionStatus>>.broadcast();
  final _notices = StreamController<String>.broadcast();
  bool _closing = false;

  Map<String, ProjectionStatus> get statuses => Map.unmodifiable({
    for (final entry in _sessions.entries) entry.key: entry.value.status,
  });
  Stream<Map<String, ProjectionStatus>> get updates => _updates.stream;
  Stream<String> get notices => _notices.stream;

  void _publish() => _updates.add(statuses);

  void start(AndroidDevice device) {
    if (_closing) return;
    if (_sessions.containsKey(device.serial)) {
      _notices.add('${device.name} 正在投屏。');
      return;
    }
    final session = _ProjectionSession(device);
    _sessions[device.serial] = session;
    _publish();
    unawaited(_run(session));
  }

  Future<void> _run(_ProjectionSession session) async {
    final device = session.device;
    try {
      await tools.verify();
      if (session.status == ProjectionStatus.stopping) return;
      final process = await Process.start(
        tools.scrcpy,
        [
          '--serial',
          device.serial,
          '--window-title',
          '${device.name} · ${device.serial}',
        ],
        environment: tools.environment,
        workingDirectory: tools.directory,
      );
      session.process = process;
      final output = Queue<String>();
      Future<void> consume(Stream<List<int>> stream) async {
        await for (final line
            in stream
                .transform(const Utf8Decoder(allowMalformed: true))
                .transform(const LineSplitter())) {
          if (output.length >= 20) output.removeFirst();
          output.addLast(line);
          if (session.status == ProjectionStatus.starting &&
              line.contains('INFO: Renderer:')) {
            session.status = ProjectionStatus.running;
            _publish();
          }
        }
      }

      final stdout = consume(process.stdout);
      final stderr = consume(process.stderr);
      if (session.status == ProjectionStatus.stopping) {
        unawaited(_terminate(session));
      }
      final results = await Future.wait<Object?>([
        process.exitCode,
        stdout,
        stderr,
      ]);
      final exitCode = results.first as int;
      final disconnected = output.any(
        (line) => line.toLowerCase().contains('device disconnected'),
      );
      if (session.status != ProjectionStatus.stopping && disconnected) {
        _notices.add('${device.name} 已断开，投屏已结束。');
      } else if (session.status != ProjectionStatus.stopping &&
          (exitCode != 0 || session.status == ProjectionStatus.starting)) {
        final message = output
            .where((line) => line.contains('ERROR') || line.contains('WARN'))
            .lastOrNull;
        _notices.add(
          '${device.name} 投屏已结束（退出码 $exitCode）${message == null ? '。' : '：$message'}',
        );
      }
    } catch (error) {
      if (session.status != ProjectionStatus.stopping) {
        _notices.add('${device.name} 投屏失败：$error');
      }
    } finally {
      _sessions.remove(device.serial);
      session.finished.complete();
      _publish();
    }
  }

  void handleDevices(DeviceSnapshot snapshot) {
    if (!snapshot.available || _closing) return;
    for (final session in _sessions.values.toList()) {
      if (snapshot.find(session.device.serial)?.status !=
              ConnectionStatus.connected &&
          session.status != ProjectionStatus.stopping) {
        _notices.add('${session.device.name} 已断开，投屏已结束。');
        _stop(session);
      }
    }
  }

  void _stop(_ProjectionSession session) {
    session.status = ProjectionStatus.stopping;
    _publish();
    if (session.process != null) unawaited(_terminate(session));
  }

  Future<void> _terminate(_ProjectionSession session) async {
    final process = session.process!;
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
  }

  Future<void> close() async {
    _closing = true;
    final sessions = _sessions.values.toList();
    for (final session in sessions) {
      if (session.status != ProjectionStatus.stopping) _stop(session);
    }
    await Future.wait(sessions.map((session) => session.finished.future));
    await _updates.close();
    await _notices.close();
  }
}

class _ProjectionSession {
  _ProjectionSession(this.device);
  final AndroidDevice device;
  final finished = Completer<void>();
  ProjectionStatus status = ProjectionStatus.starting;
  Process? process;
}
