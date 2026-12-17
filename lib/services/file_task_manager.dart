import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/device_file.dart';
import 'adb_service.dart';
import 'file_repository.dart';
import 'local_file_commit.dart';

class FileTaskManager {
  FileTaskManager(this.repository);

  final FileRepository repository;
  final _devices = <String, _FileQueue>{};
  final _preparations =
      <AdbCancellation, ({String serial, Future<FileTask> future})>{};
  final _updates = StreamController<String>.broadcast();
  bool _closing = false;

  Stream<String> get updates => _updates.stream;
  Iterable<AndroidDevice> get retainedDevices =>
      _devices.values.map((queue) => queue.device);

  FileTaskSnapshot snapshot(String serial) {
    final queue = _devices[serial];
    if (queue == null) return const FileTaskSnapshot();
    return FileTaskSnapshot(
      active: queue.active?.result,
      queued: List.unmodifiable(queue.pending.map((item) => item.result)),
      results: List.unmodifiable(queue.results),
    );
  }

  void _checkConnected(String serial) {
    if (_closing || !repository.canQuery(serial)) {
      throw const AdbException('设备当前不可用，请检查连接。');
    }
  }

  Future<String> _localPath(String path) async {
    final absolute = p.normalize(p.absolute(path));
    final parent = await Directory(p.dirname(absolute)).resolveSymbolicLinks();
    return p.join(parent, p.basename(absolute));
  }

  Future<FileTask> prepareTransfer(
    String serial,
    FileAction action,
    String source,
    String target, {
    FileMetadata? expectedSource,
  }) {
    _checkConnected(serial);
    if (!action.isTransfer) throw ArgumentError.value(action);
    final cancellation = AdbCancellation();
    final future = _prepareTransfer(
      serial,
      action,
      source,
      target,
      expectedSource,
      cancellation,
    );
    _preparations[cancellation] = (serial: serial, future: future);
    return future.whenComplete(() => _preparations.remove(cancellation));
  }

  Future<FileTask> _prepareTransfer(
    String serial,
    FileAction action,
    String source,
    String target,
    FileMetadata? expectedSource,
    AdbCancellation cancellation,
  ) async {
    final upload = action == FileAction.upload;
    source = upload
        ? await _localPath(source)
        : FileRepository.remotePath(source);
    target = upload
        ? FileRepository.remotePath(target)
        : await _localPath(target);
    final sourceMetadata = upload
        ? await FileRepository.localStat(source)
        : await repository.remoteStat(
            serial,
            source,
            cancellation: cancellation,
          );
    if (sourceMetadata?.type != DeviceFileType.file ||
        (expectedSource != null && expectedSource != sourceMetadata)) {
      throw const AdbException('源文件不可用或已变化，请刷新后重试。');
    }
    final targetMetadata = upload
        ? await repository.remoteStat(
            serial,
            target,
            cancellation: cancellation,
          )
        : await FileRepository.localStat(target);
    if (targetMetadata != null && targetMetadata.type != DeviceFileType.file) {
      throw const AdbException('目标存在且不是普通文件，请选择其他路径。');
    }
    cancellation.check();
    _checkConnected(serial);
    return FileTask(
      serial: serial,
      action: action,
      source: source,
      target: target,
      sourceMetadata: sourceMetadata,
      targetMetadata: targetMetadata,
    );
  }

  void enqueue(FileTask task, {bool overwrite = false}) {
    _checkConnected(task.serial);
    if (task.action.isTransfer && task.targetMetadata != null && !overwrite) {
      throw const AdbException('请先确认覆盖目标文件。');
    }
    if (task.action == FileAction.download) {
      final target = _localDestinationKey(task.target);
      for (final queue in _devices.values) {
        final tasks = [
          if (queue.active != null) queue.active!,
          ...queue.pending,
        ];
        if (tasks.any(
          (item) =>
              item.task.action == FileAction.download &&
              _localDestinationKey(item.task.target) == target,
        )) {
          throw const AdbException('已有任务正在向同一本机路径下载文件。');
        }
      }
    }
    final queue = _devices.putIfAbsent(
      task.serial,
      () => _FileQueue(repository.device(task.serial)!),
    );
    queue.pending.add(_FileWork(task));
    _publish(task.serial);
    _start(task.serial, queue);
  }

  String _localDestinationKey(String path) =>
      Platform.isWindows || Platform.isMacOS ? path.toLowerCase() : path;

  void _publish(String serial) => _updates.add(serial);

  void _start(String serial, _FileQueue queue) {
    if (_closing || queue.processing != null || queue.pending.isEmpty) return;
    queue.processing = _drain(serial, queue).whenComplete(() {
      queue.processing = null;
      _start(serial, queue);
    });
  }

  Future<void> _drain(String serial, _FileQueue queue) async {
    while (!_closing && queue.pending.isNotEmpty) {
      final work = queue.pending.removeFirst();
      queue.active = work;
      work.status = FileTaskStatus.running;
      _publish(serial);
      try {
        if (repository.device(serial)?.status != ConnectionStatus.connected) {
          throw const AdbException('设备当前不可用。');
        }
        await _execute(work);
        work.status = FileTaskStatus.succeeded;
        work.transferred = work.task.sourceMetadata?.size;
      } catch (error) {
        work.status =
            work.cancellation.reason != null &&
                work.status != FileTaskStatus.committing
            ? FileTaskStatus.cancelled
            : FileTaskStatus.failed;
        work.message = '$error';
      } finally {
        await _refresh(work.task);
        _record(queue, work);
        queue.active = null;
        _publish(serial);
      }
    }
  }

  Future<void> _refresh(FileTask task) async {
    if (task.action == FileAction.download) return;
    final paths = <String>{
      p.posix.dirname(task.target),
      if (task.action == FileAction.rename || task.action == FileAction.delete)
        p.posix.dirname(task.source),
    };
    if ((task.action == FileAction.rename ||
            task.action == FileAction.delete) &&
        task.sourceMetadata?.type == DeviceFileType.directory) {
      final current = repository.snapshot(task.serial).path;
      if (current == task.source || p.posix.isWithin(task.source, current)) {
        paths.add(current);
      }
    }
    await repository.refreshAffected(task.serial, paths);
  }

  void _record(_FileQueue queue, _FileWork work) {
    queue.results.insert(0, work.result);
    if (queue.results.length > 10) queue.results.removeLast();
  }

  Future<void> _checkRemoteParent(
    FileTask task,
    String path,
    AdbCancellation cancellation,
  ) async {
    if (path == '/') throw const AdbException('根目录不支持此操作。');
    final parent = p.posix.dirname(path);
    final actual = await repository.shell(
      task.serial,
      "cd -P ${FileRepository.quote(parent)} && printf '%s\\0' \"\$PWD\"",
      cancellation: cancellation,
    );
    if (actual != '$parent\u0000') throw const AdbException('设备目标目录已变化，请重新导航。');
  }

  Future<void> _execute(_FileWork work) async {
    final task = work.task;
    final cancel = work.cancellation;
    if (task.action.isTransfer) {
      await _transfer(work);
      return;
    }
    final source = FileRepository.remotePath(task.source);
    final target = FileRepository.remotePath(task.target);
    final quotedSource = FileRepository.quote(source);
    final quotedTarget = FileRepository.quote(target);
    await _checkRemoteParent(task, source, cancel);
    if (task.action != FileAction.mkdir) {
      final actual = await repository.remoteStat(
        task.serial,
        source,
        cancellation: cancel,
      );
      if (actual == null ||
          actual != task.sourceMetadata ||
          (actual.type != DeviceFileType.file &&
              actual.type != DeviceFileType.directory)) {
        throw const AdbException('目标文件或目录已变化，请刷新后重试。');
      }
    }
    switch (task.action) {
      case FileAction.mkdir:
        if (await repository.remoteStat(
              task.serial,
              target,
              cancellation: cancel,
            ) !=
            null) {
          throw const AdbException('目标名称已存在。');
        }
        await repository.shell(
          task.serial,
          'mkdir $quotedTarget',
          cancellation: cancel,
        );
      case FileAction.rename:
        if (p.posix.dirname(source) != p.posix.dirname(target)) {
          throw const AdbException('重命名只能在当前目录内进行。');
        }
        if (await repository.remoteStat(
              task.serial,
              target,
              cancellation: cancel,
            ) !=
            null) {
          throw const AdbException('目标名称已存在。');
        }
        await repository.shell(
          task.serial,
          'mv -nT $quotedSource $quotedTarget',
          cancellation: cancel,
        );
        final moved = await repository.remoteStat(
          task.serial,
          target,
          cancellation: cancel,
        );
        if (await repository.remoteStat(
                  task.serial,
                  source,
                  cancellation: cancel,
                ) !=
                null ||
            moved == null ||
            !_sameRemoteEntry(task.sourceMetadata!, moved)) {
          throw const AdbException('重命名未完成，请刷新目录确认。');
        }
      case FileAction.delete:
        final command = task.sourceMetadata!.type == DeviceFileType.directory
            ? 'rmdir'
            : 'rm';
        await repository.shell(
          task.serial,
          '$command $quotedSource',
          cancellation: cancel,
        );
      case FileAction.upload:
      case FileAction.download:
        throw StateError('文件传输已单独处理。');
    }
  }

  bool _sameRemoteEntry(FileMetadata before, FileMetadata after) =>
      before.type == after.type &&
      before.size == after.size &&
      before.modified == after.modified &&
      before.identity.split(' ').skip(4).join(' ') ==
          after.identity.split(' ').skip(4).join(' ');

  Future<void> _checkTransfer(FileTask task, AdbCancellation cancel) async {
    final upload = task.action == FileAction.upload;
    final remote = upload ? task.target : task.source;
    await _checkRemoteParent(task, remote, cancel);
    final source = upload
        ? await FileRepository.localStat(task.source)
        : await repository.remoteStat(
            task.serial,
            task.source,
            cancellation: cancel,
          );
    final target = upload
        ? await repository.remoteStat(
            task.serial,
            task.target,
            cancellation: cancel,
          )
        : await FileRepository.localStat(task.target);
    cancel.check();
    if (source != task.sourceMetadata || source?.type != DeviceFileType.file) {
      throw const AdbException('源文件已变化，请重新发起传输。');
    }
    if (target != task.targetMetadata) {
      throw const AdbException('目标文件已变化，请重新确认后传输。');
    }
    final local = upload ? task.source : task.target;
    if (await _localPath(local) != local) {
      throw const AdbException('本机文件所在目录已变化。');
    }
  }

  String _temporaryPath(FileTask task) {
    final random = Random.secure();
    final name =
        '.android-monitor-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}.part';
    return task.action == FileAction.upload
        ? p.posix.join(p.posix.dirname(task.target), name)
        : p.join(p.dirname(task.target), name);
  }

  Future<void> _transfer(_FileWork work) async {
    final task = work.task;
    final cancel = work.cancellation;
    final upload = task.action == FileAction.upload;
    await _checkTransfer(task, cancel);
    final temporary = _temporaryPath(task);
    var created = false;
    var reservationStarted = false;
    try {
      if (upload) {
        // noclobber reserves a unique file without touching another file.
        reservationStarted = true;
        await repository.shell(
          task.serial,
          'set -C; : > ${FileRepository.quote(temporary)}',
          cancellation: cancel,
        );
      } else {
        await File(temporary).create(exclusive: true);
      }
      created = true;
      cancel.check();
      work.status = FileTaskStatus.transferring;
      _publish(task.serial);
      await _runTransfer(work, temporary);
      cancel.check();
      work.status = FileTaskStatus.committing;
      _publish(task.serial);
      await _checkTransfer(task, cancel);
      final received = upload
          ? await repository.remoteStat(
              task.serial,
              temporary,
              cancellation: cancel,
            )
          : await FileRepository.localStat(temporary);
      if (received?.type != DeviceFileType.file ||
          received?.size != task.sourceMetadata!.size) {
        throw const AdbException('传输后文件大小校验失败。');
      }
      cancel.check();
      final overwrite = task.targetMetadata != null;
      if (upload) {
        final option = overwrite ? '-fT' : '-nT';
        await repository.shell(
          task.serial,
          'mv $option ${FileRepository.quote(temporary)} ${FileRepository.quote(task.target)}',
          cancellation: cancel,
        );
        final committed = await repository.remoteStat(
          task.serial,
          task.target,
          cancellation: cancel,
        );
        if (await repository.remoteStat(
                  task.serial,
                  temporary,
                  cancellation: cancel,
                ) !=
                null ||
            committed == null ||
            !_sameRemoteEntry(received!, committed)) {
          throw const AdbException('设备文件保存失败，请刷新目录确认。');
        }
      } else {
        await commitLocalFile(temporary, task.target, overwrite: overwrite);
      }
      created = false;
    } catch (error) {
      if (created) {
        try {
          if (upload) {
            if (repository.device(task.serial)?.status !=
                ConnectionStatus.connected) {
              throw const AdbException('设备已断开。');
            }
            // Do not follow a changed parent directory or remove an unrelated file.
            await _checkRemoteParent(task, temporary, AdbCancellation());
            final metadata = await repository.remoteStat(
              task.serial,
              temporary,
            );
            if (metadata?.type == DeviceFileType.file) {
              await repository.shell(
                task.serial,
                'rm -f ${FileRepository.quote(temporary)}',
              );
            } else if (metadata != null) {
              throw const AdbException('临时文件类型已变化。');
            }
          } else {
            if (await _localPath(temporary) != temporary) {
              throw const AdbException('本机临时文件所在目录已变化。');
            }
            final temporaryMetadata = await FileRepository.localStat(temporary);
            if (temporaryMetadata?.type == DeviceFileType.file) {
              await File(temporary).delete();
            } else if (temporaryMetadata != null) {
              throw const AdbException('临时文件类型已变化。');
            }
          }
        } catch (_) {
          throw AdbException('$error\n临时文件可能残留：$temporary');
        }
      } else if (reservationStarted &&
          (cancel.reason != null ||
              repository.device(task.serial)?.status !=
                  ConnectionStatus.connected ||
              '$error'.contains('超时'))) {
        // The reservation command may have completed on the device immediately
        // before cancellation. Its ownership could not be confirmed.
        throw AdbException('$error\n临时文件可能残留：$temporary');
      }
      rethrow;
    }
  }

  Future<void> _runTransfer(_FileWork work, String temporary) async {
    final task = work.task;
    final cancel = work.cancellation;
    final upload = task.action == FileAction.upload;
    final process = await repository.adb.startDevice(
      task.serial,
      upload
          ? ['push', task.source, temporary]
          : ['pull', task.source, temporary],
    );
    cancel.attach(process);
    Future<String> tail(Stream<List<int>> output) => output
        .transform(const Utf8Decoder(allowMalformed: true))
        .fold('', (previous, chunk) {
          final combined = previous + chunk;
          return combined.length > 4096
              ? combined.substring(combined.length - 4096)
              : combined;
        });
    Future<void>? pendingProgress;
    Future<void> poll() async {
      try {
        final metadata = upload
            ? await repository.remoteStat(
                task.serial,
                temporary,
                cancellation: cancel,
              )
            : await FileRepository.localStat(temporary);
        if (metadata?.type == DeviceFileType.file) {
          final size = metadata!.size;
          if (size != work.transferred) {
            work.transferred = size;
            _publish(task.serial);
          }
        }
      } catch (_) {
        // Progress is best effort; only the transfer and final checks determine success.
      }
    }

    final timer = Timer.periodic(const Duration(seconds: 1), (_) {
      pendingProgress ??= poll().whenComplete(() => pendingProgress = null);
    });
    try {
      final results = await Future.wait<Object>([
        process.exitCode,
        tail(process.stdout),
        tail(process.stderr),
      ]);
      cancel.check();
      if (results[0] != 0) {
        final stderr = (results[2] as String).trim();
        final stdout = (results[1] as String).trim();
        throw AdbException(
          stderr.isNotEmpty
              ? stderr
              : stdout.isNotEmpty
              ? stdout
              : 'ADB 文件传输失败（${results[0]}）。',
        );
      }
    } finally {
      timer.cancel();
      await pendingProgress;
      cancel.detach(process);
    }
  }

  void cancel(FileTask task) {
    final queue = _devices[task.serial];
    if (queue == null) return;
    final active = queue.active;
    if (active?.task == task &&
        task.action.isTransfer &&
        active!.status.canCancel) {
      active.cancellation.cancel('用户已取消传输。');
    } else {
      final waiting = queue.pending
          .where((item) => item.task == task)
          .firstOrNull;
      if (waiting == null) return;
      queue.pending.remove(waiting);
      waiting.status = FileTaskStatus.cancelled;
      waiting.message = '用户已取消任务。';
      _record(queue, waiting);
    }
    _publish(task.serial);
  }

  void handleDevices(DeviceSnapshot snapshot) {
    if (!snapshot.available || _closing) return;
    for (final entry in _preparations.entries) {
      if (snapshot.find(entry.value.serial)?.status !=
          ConnectionStatus.connected) {
        entry.key.cancel('设备已断开。');
      }
    }
    for (final entry in _devices.entries) {
      final device = snapshot.find(entry.key);
      if (device?.status == ConnectionStatus.connected) continue;
      _cancelQueue(entry.key, entry.value, '设备已断开，任务已中止。');
    }
  }

  void _cancelQueue(String serial, _FileQueue queue, String reason) {
    if (queue.active == null && queue.pending.isEmpty) return;
    queue.active?.cancellation.cancel(reason);
    while (queue.pending.isNotEmpty) {
      final work = queue.pending.removeFirst();
      work.status = FileTaskStatus.cancelled;
      work.message = reason;
      _record(queue, work);
    }
    _publish(serial);
  }

  Future<void> close() async {
    _closing = true;
    final preparations = _preparations.entries.toList();
    for (final entry in preparations) {
      entry.key.cancel('应用已退出。');
    }
    for (final entry in _devices.entries) {
      _cancelQueue(entry.key, entry.value, '应用已退出，任务已中止。');
    }
    await Future.wait([
      ...preparations.map(
        (entry) => entry.value.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      ),
      ..._devices.values.map(
        (queue) => queue.processing ?? Future<void>.value(),
      ),
    ]);
    await _updates.close();
  }
}

class _FileWork {
  _FileWork(this.task);
  final FileTask task;
  final cancellation = AdbCancellation();
  FileTaskStatus status = FileTaskStatus.queued;
  int? transferred;
  String? message;
  FileTaskResult get result =>
      (task: task, status: status, transferred: transferred, message: message);
}

class _FileQueue {
  _FileQueue(this.device);
  final AndroidDevice device;
  final pending = Queue<_FileWork>();
  final results = <FileTaskResult>[];
  _FileWork? active;
  Future<void>? processing;
}
