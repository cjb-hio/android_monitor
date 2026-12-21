import 'installed_app.dart';

enum LogCaptureStatus {
  idle,
  starting,
  running,
  stopping,
  stopped,
  disconnected,
  failed,
}

class LogEntry {
  const LogEntry({
    required this.id,
    required this.raw,
    required this.message,
    this.time = '',
    this.pid,
    this.tid,
    this.uid,
    this.uidEstimated = false,
    this.processName,
    this.level = '',
    this.tag = '',
  });

  final int id;
  final String time;
  final int? pid;
  final int? tid;
  final int? uid;
  final bool uidEstimated;
  final String? processName;
  final String level;
  final String tag;
  final String message;
  final String raw;

  bool get formatted => pid != null;

  LogEntry append(String line) =>
      _withContent(id: id, message: '$message\n$line', raw: '$raw\n$line');

  LogEntry continuation(int id, String line) =>
      _withContent(id: id, message: line, raw: line);

  LogEntry _withContent({
    required int id,
    required String message,
    required String raw,
  }) => LogEntry(
    id: id,
    time: time,
    pid: pid,
    tid: tid,
    uid: uid,
    uidEstimated: uidEstimated,
    processName: processName,
    level: level,
    tag: tag,
    message: message,
    raw: raw,
  );

  bool matchesApp(InstalledApp app) {
    if (app.uid != null && uid != null) return uid == app.uid;
    return processName == app.packageName ||
        (processName?.startsWith('${app.packageName}:') ?? false);
  }
}

class LogSessionSnapshot {
  const LogSessionSnapshot({
    this.status = LogCaptureStatus.idle,
    this.entries = const [],
    this.apps = const [],
    this.dropped = 0,
    this.error,
    this.hasUnattributedUid = false,
  });

  final LogCaptureStatus status;
  final List<LogEntry> entries;
  final List<InstalledApp> apps;
  final int dropped;
  final String? error;
  final bool hasUnattributedUid;

  bool get active =>
      status == LogCaptureStatus.starting ||
      status == LogCaptureStatus.running ||
      status == LogCaptureStatus.stopping;
}
