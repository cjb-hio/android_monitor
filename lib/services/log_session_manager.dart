import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';
import '../models/installed_app.dart';
import '../models/logcat.dart';
import 'adb_service.dart';
import 'app_repository.dart';
import 'logcat_service.dart';

class LogSessionManager {
  LogSessionManager(this.service, this.applications) {
    _appsSubscription = applications.updates.listen(_updateApps);
  }

  static const maxEntries = 20000;
  static const _maxCachedCharacters = 32 * 1024 * 1024;
  static const _maxMessageCharacters = 32 * 1024;
  static const _parseBatchSize = 256;
  static const _publishInterval = Duration(milliseconds: 200);
  final LogcatService service;
  final AppRepository applications;
  final _sessions = <String, _LogSession>{};
  final _updates = StreamController<String>.broadcast();
  late final StreamSubscription<String> _appsSubscription;
  bool _closing = false;

  Stream<String> get updates => _updates.stream;
  LogSessionSnapshot snapshot(String serial) =>
      _sessions[serial]?.snapshot ?? const LogSessionSnapshot();

  void start(AndroidDevice device) {
    if (_closing || !applications.canQuery(device.serial)) {
      throw const AdbException('设备当前不可用，请检查连接。');
    }
    final session = _sessions.putIfAbsent(
      device.serial,
      () => _LogSession(device),
    );
    if (session.capture != null) return;
    session.device = device;
    session.apps =
        applications.snapshot(device.serial).data?.apps ?? session.apps;
    session.status = LogCaptureStatus.starting;
    session.error = null;
    session.stopStatus = null;
    _publish(session);
    session.capture = _capture(
      session,
    ).whenComplete(() => session.capture = null);
  }

  void stop(String serial) {
    final session = _sessions[serial];
    if (session != null && session.capture != null) {
      _stop(session, LogCaptureStatus.stopped);
    }
  }

  void clear(String serial) {
    final session = _sessions[serial];
    if (session == null) return;
    session.entries.clear();
    session.cachedCharacters = 0;
    session.entriesDirty = true;
    session.dropped = 0;
    _publish(session);
  }

  void _updateApps(String serial) {
    final session = _sessions[serial];
    final apps = applications.snapshot(serial).data?.apps;
    if (session != null && apps != null && !identical(session.apps, apps)) {
      session.apps = apps;
      _publish(session);
    }
  }

  Future<void> _capture(_LogSession session) async {
    final serial = session.device.serial;
    final previousLast = session.entries.lastOrNull?.raw;
    final cancellation = AdbCancellation();
    session.processCancellation = cancellation;
    session.processes = {};
    _refreshProcesses(session, cancellation);
    session.processTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refreshProcesses(session, cancellation),
    );
    var extendedFormat = true;
    try {
      while (session.stopStatus == null) {
        final process = await service.start(
          serial,
          tail: previousLast == null ? 200 : 1,
          extendedFormat: extendedFormat,
        );
        session.process = process;
        if (session.stopStatus != null) {
          unawaited(_terminate(process));
        } else {
          session.status = LogCaptureStatus.running;
          _publish(session);
        }

        final errors = Queue<String>();
        final unparsed = Queue<String>();
        var firstLog = true;
        var parsedLogs = false;
        var continuation = false;
        Future<void> readLogs() async {
          var batchSize = 0;
          await for (final line
              in process.stdout
                  .transform(const Utf8Decoder(allowMalformed: true))
                  .transform(const LineSplitter())) {
            if (session.stopStatus != null) continue;
            if (++batchSize >= _parseBatchSize) {
              batchSize = 0;
              await Future<void>.delayed(Duration.zero);
              if (session.stopStatus != null) continue;
            }
            final parsed = service.parse(
              line,
              session.nextId++,
              session.processes,
            );
            if (parsed != null) {
              parsedLogs = true;
              final duplicated = firstLog && previousLast == parsed.raw;
              firstLog = false;
              continuation = !duplicated;
              if (duplicated) continue;
              _append(session, parsed);
            } else if (line.startsWith('--------- beginning of ') ||
                line.startsWith('--------- switch to ')) {
              continuation = false;
              _append(
                session,
                LogEntry(id: session.nextId++, raw: line, message: line),
              );
            } else if (continuation &&
                session.entries.isNotEmpty &&
                session.entries.last.formatted) {
              final previous = session.entries.last;
              if (previous.message.length + line.length + 1 >
                  _maxMessageCharacters) {
                _append(session, previous.continuation(session.nextId++, line));
              } else {
                session.entries.removeLast();
                session.entries.addLast(previous.append(line));
                session.cachedCharacters += 2 * (line.length + 1);
                _trim(session);
                _schedulePublish(session);
              }
            } else if (line.isNotEmpty) {
              if (unparsed.length == 12) unparsed.removeFirst();
              unparsed.add(line);
              _append(
                session,
                LogEntry(id: session.nextId++, raw: line, message: line),
              );
            }
          }
        }

        Future<void> readErrors() async {
          await for (final line
              in process.stderr
                  .transform(const Utf8Decoder(allowMalformed: true))
                  .transform(const LineSplitter())) {
            if (errors.length >= 12) errors.removeFirst();
            errors.add(line);
          }
        }

        final results = await Future.wait<Object?>([
          process.exitCode,
          readLogs(),
          readErrors(),
        ], eagerError: true);
        session.process = null;
        if (session.stopStatus != null) break;
        final exitCode = results.first as int;
        final message = (errors.isEmpty && !parsedLogs ? unparsed : errors)
            .join('\n')
            .trim();
        final lower = message.toLowerCase();
        if (extendedFormat &&
            !parsedLogs &&
            exitCode != 0 &&
            (lower.contains('format') ||
                lower.contains('unknown') ||
                lower.contains('invalid')) &&
            (lower.contains('uid') || lower.contains('year'))) {
          // Some older logcat implementations do not recognize the modifiers.
          extendedFormat = false;
          continue;
        }
        throw AdbException(
          message.isEmpty ? '日志采集进程已退出（退出码 $exitCode）。' : message,
        );
      }
    } catch (error) {
      if (session.stopStatus == null) {
        session.status = LogCaptureStatus.failed;
        session.error = '$error';
      }
    } finally {
      final process = session.process;
      if (process != null) await _terminate(process);
      session.processTimer?.cancel();
      cancellation.cancel('日志采集已结束。');
      await session.processRefresh;
      session.process = null;
      session.processCancellation = null;
      if (session.stopStatus != null) session.status = session.stopStatus!;
      _publish(session);
    }
  }

  void _refreshProcesses(_LogSession session, AdbCancellation cancellation) {
    if (session.processRefresh != null || session.stopStatus != null) return;
    session.processRefresh = _readProcesses(
      session,
      cancellation,
    ).whenComplete(() => session.processRefresh = null);
  }

  Future<void> _readProcesses(
    _LogSession session,
    AdbCancellation cancellation,
  ) async {
    try {
      final processes = await service.processes(
        session.device.serial,
        cancellation,
      );
      if (session.stopStatus == null) session.processes = processes;
    } catch (_) {
      session.processes = {};
    }
  }

  void _append(_LogSession session, LogEntry entry) {
    session.entries.addLast(entry);
    session.cachedCharacters += entry.raw.length + entry.message.length;
    _trim(session);
    _schedulePublish(session);
  }

  void _trim(_LogSession session) {
    while (session.entries.length > maxEntries ||
        (session.entries.length > 1 &&
            session.cachedCharacters > _maxCachedCharacters)) {
      final removed = session.entries.removeFirst();
      session.cachedCharacters -= removed.raw.length + removed.message.length;
      session.dropped++;
    }
  }

  void _schedulePublish(_LogSession session) {
    session.entriesDirty = true;
    session.publishTimer ??= Timer(_publishInterval, () => _publish(session));
  }

  void _publish(_LogSession session) {
    session.publishTimer?.cancel();
    session.publishTimer = null;
    final previous = session.snapshot;
    final entries = session.entriesDirty
        ? List<LogEntry>.unmodifiable(session.entries)
        : previous.entries;
    session.snapshot = LogSessionSnapshot(
      status: session.status,
      entries: entries,
      apps: session.apps,
      dropped: session.dropped,
      error: session.error,
      hasUnattributedUid: session.entriesDirty
          ? entries.any(
              (entry) =>
                  entry.formatted && (entry.uid == null || entry.uidEstimated),
            )
          : previous.hasUnattributedUid,
    );
    session.entriesDirty = false;
    _updates.add(session.device.serial);
  }

  void _stop(_LogSession session, LogCaptureStatus status) {
    if (session.stopStatus != null) return;
    session.stopStatus = status;
    session.status = LogCaptureStatus.stopping;
    session.processTimer?.cancel();
    session.processCancellation?.cancel('日志采集已结束。');
    if (session.process != null) unawaited(_terminate(session.process!));
    _publish(session);
  }

  Future<void> _terminate(Process process) async {
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
  }

  void handleDevices(DeviceSnapshot devices) {
    if (!devices.available || _closing) return;
    for (final session in _sessions.values) {
      if (session.capture != null &&
          devices.find(session.device.serial)?.status !=
              ConnectionStatus.connected) {
        _stop(session, LogCaptureStatus.disconnected);
      }
    }
  }

  Future<void> close() async {
    _closing = true;
    for (final session in _sessions.values) {
      if (session.capture != null) _stop(session, LogCaptureStatus.stopped);
    }
    await Future.wait(
      _sessions.values.map(
        (session) => session.capture ?? Future<void>.value(),
      ),
    );
    await _appsSubscription.cancel();
    await _updates.close();
  }
}

class _LogSession {
  _LogSession(this.device);

  AndroidDevice device;
  final entries = ListQueue<LogEntry>();
  List<InstalledApp> apps = const [];
  LogSessionSnapshot snapshot = const LogSessionSnapshot();
  LogCaptureStatus status = LogCaptureStatus.idle;
  LogCaptureStatus? stopStatus;
  String? error;
  int dropped = 0;
  int cachedCharacters = 0;
  bool entriesDirty = false;
  int nextId = 0;
  Process? process;
  Future<void>? capture;
  Timer? publishTimer;
  Map<int, LogProcessInfo> processes = {};
  Timer? processTimer;
  Future<void>? processRefresh;
  AdbCancellation? processCancellation;
}
