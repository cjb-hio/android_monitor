import 'dart:io';

import '../models/logcat.dart';
import 'adb_service.dart';

typedef LogProcessInfo = ({int? uid, String name});

class LogcatService {
  const LogcatService(this.adb);
  final AdbService adb;

  Future<Process> start(
    String serial, {
    required int tail,
    required bool extendedFormat,
  }) => adb.startDevice(serial, [
    'logcat',
    '-b',
    'main',
    '-b',
    'system',
    '-b',
    'crash',
    '-v',
    'threadtime',
    if (extendedFormat) ...['-v', 'year', '-v', 'uid'],
    '-T',
    '$tail',
  ]);

  static final _prefix = RegExp(
    r'^((?:\d{4}-)?\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d+)\s+(?:(\S+)\s+)?(\d+)\s+(\d+)\s+([VDIWEFAS])\s+(.*?): (.*)$',
  );
  static final _appUserPattern = RegExp(r'^u(\d+)_a(\d+)$');

  LogEntry? parse(String line, int id, Map<int, LogProcessInfo> processes) {
    final match = _prefix.firstMatch(line);
    if (match == null) return null;
    final pid = int.parse(match[3]!);
    final directUid = _parseUid(match[2]);
    final observed = processes[pid];
    // A PID can be reused. Discard a process attribution that conflicts with
    // the UID actually carried by the log record.
    final process =
        directUid != null && observed?.uid != null && directUid != observed!.uid
        ? null
        : observed;
    return LogEntry(
      id: id,
      raw: line,
      time: match[1]!,
      pid: pid,
      tid: int.parse(match[4]!),
      uid: directUid ?? process?.uid,
      uidEstimated: directUid == null,
      processName: process?.name,
      level: match[5]!,
      tag: match[6]!.trim(),
      message: match[7]!,
    );
  }

  // The UID modifier can print either a numeric UID or a short Android user name.
  static int? _parseUid(String? value) {
    if (value == null) return null;
    final number = int.tryParse(value);
    if (number != null && number >= 0) return number;
    final appUser = _appUserPattern.firstMatch(value);
    if (appUser != null) {
      return int.parse(appUser[1]!) * 100000 + 10000 + int.parse(appUser[2]!);
    }
    return const {
      'root': 0,
      'system': 1000,
      'radio': 1001,
      'audio': 1005,
      'wifi': 1010,
      'media': 1013,
      'nfc': 1027,
      'shell': 2000,
    }[value];
  }

  Future<Map<int, LogProcessInfo>> processes(
    String serial,
    AdbCancellation cancellation,
  ) async {
    String output;
    try {
      output = await adb.runDevice(
        serial,
        ['shell', 'ps', '-A', '-o', 'PID,UID,NAME'],
        timeout: const Duration(seconds: 5),
        cancellation: cancellation,
      );
    } on AdbException {
      cancellation.check();
      output = await adb.runDevice(
        serial,
        ['shell', 'ps'],
        timeout: const Duration(seconds: 5),
        cancellation: cancellation,
      );
    }
    final lines = output.split('\n');
    if (lines.isEmpty) return {};
    final columns = lines.first.trim().split(RegExp(r'\s+'));
    final pidIndex = columns.indexOf('PID');
    final uidIndex = columns.contains('UID')
        ? columns.indexOf('UID')
        : columns.indexOf('USER');
    final nameIndex = columns.contains('NAME')
        ? columns.indexOf('NAME')
        : columns.indexOf('CMD');
    if (pidIndex < 0 || nameIndex < 0) return {};
    final result = <int, LogProcessInfo>{};
    for (final line in lines.skip(1)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length <= pidIndex || parts.length <= nameIndex) continue;
      final pid = int.tryParse(parts[pidIndex]);
      if (pid == null) continue;
      result[pid] = (
        uid: uidIndex >= 0 && parts.length > uidIndex
            ? _parseUid(parts[uidIndex])
            : null,
        name: parts[nameIndex],
      );
    }
    return result;
  }
}
