import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/device_file.dart';
import 'adb_service.dart';

class FileRepository {
  FileRepository(this.adb, this._devices);

  final AdbService adb;
  final DeviceSnapshot Function() _devices;
  final _directories = <String, FileDirectorySnapshot>{};
  final _requests = <String, AdbCancellation>{};
  final _queries = <Future<void>>{};
  final _updates = StreamController<String>.broadcast();
  bool _closing = false;

  Stream<String> get updates => _updates.stream;
  FileDirectorySnapshot snapshot(String serial) =>
      _directories[serial] ?? const FileDirectorySnapshot();
  AndroidDevice? device(String serial) => _devices().find(serial);
  bool canQuery(String serial) =>
      !_closing &&
      _devices().available &&
      device(serial)?.status == ConnectionStatus.connected;

  static String remotePath(String path) {
    if (!path.startsWith('/') || path.contains('\u0000')) {
      throw const AdbException('请输入有效的 Android 绝对路径。');
    }
    return p.posix.normalize(path);
  }

  static String childPath(String parent, String name) {
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\u0000')) {
      throw const AdbException('请输入有效的单个文件或目录名称。');
    }
    return p.posix.join(remotePath(parent), name);
  }

  // ADB joins shell arguments into a remote command. Quote for that shell,
  // independently of the desktop operating system's process argument handling.
  static String quote(String value) => "'${value.replaceAll("'", "'\\''")}'";

  Future<String> shell(
    String serial,
    String script, {
    AdbCancellation? cancellation,
  }) => adb.runDeviceRaw(serial, [
    'shell',
    '-T',
    script,
  ], cancellation: cancellation);

  static const _statFormat = '%f %s %Y %Z %d %i';

  static FileMetadata _parseMetadata(String value) {
    final fields = value.trim().split(RegExp(r'\s+'));
    if (fields.length != 6) throw const AdbException('无法识别设备文件元数据。');
    final mode = int.parse(fields[0], radix: 16);
    final size = int.parse(fields[1]);
    final modified = int.parse(fields[2]);
    final type = switch (mode & 0xf000) {
      0x8000 => DeviceFileType.file,
      0x4000 => DeviceFileType.directory,
      0xa000 => DeviceFileType.link,
      _ => DeviceFileType.special,
    };
    return (
      type: type,
      size: size,
      modified: DateTime.fromMillisecondsSinceEpoch(modified * 1000),
      identity: fields.join(' '),
    );
  }

  Future<FileMetadata?> remoteStat(
    String serial,
    String path, {
    AdbCancellation? cancellation,
  }) async {
    final target = quote(remotePath(path));
    try {
      return _parseMetadata(
        await shell(
          serial,
          "LC_ALL=C stat -c '$_statFormat' $target",
          cancellation: cancellation,
        ),
      );
    } on AdbException catch (error) {
      cancellation?.check();
      // Missing and inaccessible paths must remain distinct.
      if (error.message.trimRight().endsWith('No such file or directory')) {
        return null;
      }
      rethrow;
    }
  }

  static Future<FileMetadata?> localStat(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    final stat = await FileStat.stat(path);
    if (stat.type == FileSystemEntityType.notFound &&
        type != FileSystemEntityType.link) {
      throw const AdbException('无法读取本机文件信息，请检查权限。');
    }
    return (
      type: switch (type) {
        FileSystemEntityType.file => DeviceFileType.file,
        FileSystemEntityType.directory => DeviceFileType.directory,
        FileSystemEntityType.link => DeviceFileType.link,
        _ => DeviceFileType.special,
      },
      size: stat.size,
      modified: stat.modified,
      identity:
          '${stat.mode} ${stat.size} ${stat.modified.microsecondsSinceEpoch} ${stat.changed.microsecondsSinceEpoch}',
    );
  }

  Future<void> refresh(String serial) =>
      navigate(serial, snapshot(serial).path);

  Future<void> navigate(String serial, String input) {
    final path = remotePath(input);
    if (!canQuery(serial)) return Future.value();
    final previous = snapshot(serial);
    _requests[serial]?.cancel('目录查询已更新。');
    final cancellation = AdbCancellation();
    _requests[serial] = cancellation;
    _directories[serial] = FileDirectorySnapshot(
      path: path,
      entries: previous.path == path ? previous.entries : const [],
      loaded: previous.path == path && previous.loaded,
      loading: true,
    );
    _updates.add(serial);
    final query = _readDirectory(serial, path, cancellation);
    _queries.add(query);
    unawaited(query.whenComplete(() => _queries.remove(query)));
    return query;
  }

  Future<void> _readDirectory(
    String serial,
    String path,
    AdbCancellation cancellation,
  ) async {
    try {
      // Use find's batched exec, so names are passed as arguments even when
      // they contain whitespace or shell syntax. An empty name is an error marker.
      const entryScript =
          '''
for entry do
  info=\$(stat -c '$_statFormat' "\$entry") || { printf '\\0stat\\0\\0'; exit 1; }
  directory_link=0
  if [ -L "\$entry" ] && [ -d "\$entry" ]; then directory_link=1; fi
  printf '%s\\0%s\\0%s\\0' "\${entry#./}" "\$info" "\$directory_link"
done
''';
      final script =
          "cd -P ${quote(path)} || exit 1; "
          "printf '%s\\0' \"\$PWD\"; "
          "find . -mindepth 1 -maxdepth 1 -exec sh -c ${quote(entryScript)} sh {} +";
      final output = await shell(serial, script, cancellation: cancellation);
      final fields = output.split('\u0000');
      if (fields.length < 2 ||
          fields.last.isNotEmpty ||
          (fields.length - 2) % 3 != 0 ||
          !fields.first.startsWith('/')) {
        throw const AdbException('设备返回了不完整的目录信息。');
      }
      final canonical = fields.first;
      final entries = <DeviceFile>[];
      for (var i = 1; i < fields.length - 1; i += 3) {
        final name = fields[i];
        if (name.isEmpty) throw const AdbException('读取文件信息失败，请刷新目录。');
        entries.add((
          name: name,
          path: childPath(canonical, name),
          metadata: _parseMetadata(fields[i + 1]),
          directoryLink: fields[i + 2] == '1',
        ));
      }
      if (_requests[serial] != cancellation) return;
      _directories[serial] = FileDirectorySnapshot(
        path: canonical,
        entries: List.unmodifiable(entries),
        loaded: true,
      );
    } catch (error) {
      if (_requests[serial] != cancellation) return;
      final previous = snapshot(serial);
      _directories[serial] = FileDirectorySnapshot(
        path: path,
        entries: previous.entries,
        loaded: previous.loaded,
        error: '$error',
      );
    } finally {
      if (_requests[serial] == cancellation) {
        _requests.remove(serial);
        if (!_closing) _updates.add(serial);
      }
    }
  }

  Future<void> refreshAffected(String serial, Iterable<String> paths) async {
    final current = snapshot(serial).path;
    if (paths.contains(current) && canQuery(serial)) await refresh(serial);
  }

  void handleDevices(DeviceSnapshot devices) {
    if (!devices.available || _closing) return;
    for (final entry in _requests.entries) {
      if (devices.find(entry.key)?.status != ConnectionStatus.connected) {
        entry.value.cancel('设备已断开。');
      }
    }
  }

  Future<void> close() async {
    _closing = true;
    for (final cancellation in _requests.values) {
      cancellation.cancel('应用已退出。');
    }
    await Future.wait(_queries.toList());
    await _updates.close();
  }
}
