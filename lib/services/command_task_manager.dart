import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import '../models/custom_command.dart';
import '../models/device.dart';
import 'adb_service.dart';
import 'command_parser.dart';

class CommandTaskManager {
  CommandTaskManager(this.adb, this._devices);

  final AdbService adb;
  final DeviceSnapshot Function() _devices;
  final _queues = <String?, _CommandQueue>{};
  final _updates = StreamController<String?>.broadcast();
  var _nextId = 0;
  bool _closing = false;

  Stream<String?> get updates => _updates.stream;
  Iterable<AndroidDevice> get retainedDevices =>
      _queues.values.map((queue) => queue.device).nonNulls;

  CommandTaskSnapshot snapshot(String? serial) {
    final queue = _queues[serial];
    if (queue == null) return const CommandTaskSnapshot();
    return CommandTaskSnapshot(
      active: queue.active?.result,
      queued: List.unmodifiable(queue.pending.map((work) => work.result)),
      results: List.unmodifiable(queue.results),
    );
  }

  CommandTask enqueue({
    required String? serial,
    required String name,
    required String command,
    required int timeoutSeconds,
  }) {
    if (_closing) throw const AdbException('应用正在退出。');
    if (timeoutSeconds < 1 || timeoutSeconds > 86400) {
      throw const FormatException('超时时长须为 1–86400 秒。');
    }
    final parsed = CommandParser.parse(command);
    final arguments = parsed.arguments;
    final home =
        Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
    final workingDirectory = home != null && Directory(home).existsSync()
        ? home
        : Directory.current.path;
    final task = CommandTask(
      id: ++_nextId,
      serial: serial,
      defaultSerial: parsed.defaultSerialFor(serial),
      target: parsed.targetFor(serial),
      name: name.trim().isEmpty ? '临时命令' : name.trim(),
      arguments: arguments,
      command: CommandParser.preview(arguments),
      workingDirectory: workingDirectory,
      timeout: Duration(seconds: timeoutSeconds),
    );
    final queue = _queues.putIfAbsent(
      serial,
      () => _CommandQueue(_devices().find(serial)),
    );
    queue.pending.add(_CommandWork(task));
    _publish(serial);
    _start(serial, queue);
    return task;
  }

  void _publish(String? serial) => _updates.add(serial);

  void _start(String? serial, _CommandQueue queue) {
    if (_closing || queue.processing != null || queue.pending.isEmpty) return;
    queue.processing = _drain(serial, queue).whenComplete(() {
      queue.processing = null;
      _start(serial, queue);
    });
  }

  Future<void> _drain(String? serial, _CommandQueue queue) async {
    while (!_closing && queue.pending.isNotEmpty) {
      final work = queue.pending.removeFirst();
      queue.active = work;
      work.status = CommandTaskStatus.running;
      work.clock.start();
      _publish(serial);
      try {
        await _run(work);
        if (work.stopStatus != null) {
          work.status = work.stopStatus!;
        } else if (work.exitCode == 0) {
          work.status = CommandTaskStatus.succeeded;
        } else {
          work.status = CommandTaskStatus.failed;
          work.message = 'ADB 命令执行失败，退出码：${work.exitCode}。';
        }
      } catch (error) {
        work.status = work.stopStatus ?? CommandTaskStatus.failed;
        work.message ??= '$error';
      } finally {
        work.clock.stop();
        _record(queue, work);
        queue.active = null;
        _publish(serial);
      }
    }
  }

  Future<void> _run(_CommandWork work) async {
    final task = work.task;
    final timeout = Timer(
      task.timeout,
      () => _stop(work, CommandTaskStatus.timedOut, '命令执行超时，操作可能已部分执行。'),
    );
    var dirty = false;
    var lastSecond = -1;
    final updates = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final second = work.clock.elapsed.inSeconds;
      if (dirty || second != lastSecond) {
        dirty = false;
        lastSecond = second;
        _publish(task.serial);
      }
    });
    try {
      work.cancellation.check();
      final process = await adb.startCommand(
        task.arguments,
        defaultSerial: task.defaultSerial,
        workingDirectory: task.workingDirectory,
      );
      work.cancellation.attach(process);
      work.input = process.stdin;
      unawaited(
        process.stdin.done.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      );
      _publish(task.serial);
      Future<void> read(Stream<List<int>> stream, CommandOutputSource source) =>
          stream.transform(const Utf8Decoder(allowMalformed: true)).forEach((
            text,
          ) {
            work.output.add(source, text);
            dirty = true;
          });
      try {
        await Future.wait<void>([
          process.exitCode.then<void>((code) => work.exitCode = code),
          read(process.stdout, CommandOutputSource.stdout),
          read(process.stderr, CommandOutputSource.stderr),
        ]);
      } finally {
        final input = work.input;
        work.input = null;
        if (input != null) {
          unawaited(
            input.close().then<void>(
              (_) {},
              onError: (Object _, StackTrace _) {},
            ),
          );
        }
        work.cancellation.detach(process);
      }
    } finally {
      timeout.cancel();
      updates.cancel();
    }
  }

  void _stop(_CommandWork work, CommandTaskStatus status, String message) {
    if (work.stopStatus != null || work.exitCode != null) return;
    work.stopStatus = status;
    work.status = CommandTaskStatus.stopping;
    work.message = message;
    work.cancellation.cancel(message);
    _publish(work.task.serial);
  }

  Future<void> sendInput(String? serial, int id, String? text) async {
    final active = _queues[serial]?.active;
    final input = active?.input;
    if (active == null ||
        active.task.id != id ||
        active.status != CommandTaskStatus.running ||
        input == null) {
      throw const AdbException('命令当前无法接收输入。');
    }
    if (text == null) {
      active.input = null;
      _publish(serial);
      await input.close();
    } else {
      input.writeln(text);
      await input.flush();
    }
  }

  void cancel(String? serial, int id) {
    final queue = _queues[serial];
    if (queue == null) return;
    final active = queue.active;
    if (active?.task.id == id) {
      _stop(active!, CommandTaskStatus.cancelled, '用户已取消命令，操作可能已部分执行。');
      return;
    }
    final waiting = queue.pending
        .where((work) => work.task.id == id)
        .firstOrNull;
    if (waiting == null) return;
    queue.pending.remove(waiting);
    waiting.status = CommandTaskStatus.cancelled;
    waiting.message = '用户已取消排队任务。';
    _record(queue, waiting);
    _publish(serial);
  }

  void _record(_CommandQueue queue, _CommandWork work) {
    queue.results.insert(0, work.result);
    if (queue.results.length > 10) queue.results.removeLast();
  }

  void _stopQueue(
    String? serial,
    _CommandQueue queue,
    CommandTaskStatus status,
    String message,
  ) {
    if (queue.active == null && queue.pending.isEmpty) return;
    final active = queue.active;
    if (active != null) _stop(active, status, message);
    while (queue.pending.isNotEmpty) {
      final work = queue.pending.removeFirst();
      work.status = status;
      work.message = message;
      _record(queue, work);
    }
    _publish(serial);
  }

  Future<void> close() async {
    _closing = true;
    for (final entry in _queues.entries) {
      _stopQueue(
        entry.key,
        entry.value,
        CommandTaskStatus.cancelled,
        '应用已退出，命令任务已中止。',
      );
    }
    await Future.wait(
      _queues.values.map((queue) => queue.processing ?? Future<void>.value()),
    );
    await _updates.close();
  }
}

class _CommandQueue {
  _CommandQueue(this.device);
  final AndroidDevice? device;
  final pending = Queue<_CommandWork>();
  final results = <CommandTaskResult>[];
  _CommandWork? active;
  Future<void>? processing;
}

class _CommandWork {
  _CommandWork(this.task);
  final CommandTask task;
  final cancellation = AdbCancellation();
  final clock = Stopwatch();
  final output = _OutputBuffer();
  IOSink? input;
  CommandTaskStatus status = CommandTaskStatus.queued;
  CommandTaskStatus? stopStatus;
  int? exitCode;
  String? message;

  CommandTaskResult get result => CommandTaskResult(
    task: task,
    status: status,
    elapsed: clock.elapsed,
    output: output.snapshot,
    truncated: output.truncated,
    acceptsInput: status == CommandTaskStatus.running && input != null,
    exitCode: exitCode,
    message: message,
  );
}

typedef _BufferedOutput = ({
  CommandOutputSource source,
  String text,
  int bytes,
});

class _OutputBuffer {
  static const _maxBytes = 1024 * 1024;
  static const _chunkSize = 4096;
  // Bound metadata overhead as well when stdout and stderr alternate in tiny chunks.
  static const _maxChunks = 8192;
  final _chunks = Queue<_BufferedOutput>();
  int _bytes = 0;
  bool truncated = false;

  List<CommandOutputChunk> get snapshot => List.unmodifiable(
    _chunks.map((chunk) => (source: chunk.source, text: chunk.text)),
  );

  void add(CommandOutputSource source, String text) {
    for (var start = 0; start < text.length;) {
      var end = (start + _chunkSize).clamp(0, text.length).toInt();
      if (end < text.length && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        end--;
      }
      var part = text.substring(start, end);
      final previous = _chunks.lastOrNull;
      if (previous != null &&
          previous.source == source &&
          previous.text.length + part.length <= _chunkSize) {
        _chunks.removeLast();
        _bytes -= previous.bytes;
        part = previous.text + part;
      }
      final byteCount = utf8.encode(part).length;
      _chunks.add((source: source, text: part, bytes: byteCount));
      _bytes += byteCount;
      while (_bytes > _maxBytes || _chunks.length > _maxChunks) {
        _bytes -= _chunks.removeFirst().bytes;
        truncated = true;
      }
      start = end;
    }
  }
}
