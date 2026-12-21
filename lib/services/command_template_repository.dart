import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/custom_command.dart';
import 'command_parser.dart';
import 'local_file_commit.dart';

typedef CommandTemplateImportResult = ({int added, int skipped, int conflicts});

class CommandTemplateRepository {
  static const _key = 'custom_command_templates';
  static const _version = 2;
  static const defaultTimeoutSeconds = 30;
  static const maxTimeoutSeconds = 86400;

  final _preferences = SharedPreferencesAsync();
  final _updates = StreamController<CommandTemplateSnapshot>.broadcast();
  CommandTemplateSnapshot _snapshot = const CommandTemplateSnapshot(
    loading: true,
  );
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _closing = false;

  CommandTemplateSnapshot get snapshot => _snapshot;
  Stream<CommandTemplateSnapshot> get updates => _updates.stream;

  Future<void> load() {
    if (_snapshot.loaded) return Future.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    _publish(const CommandTemplateSnapshot(loading: true));
    try {
      final raw = await _preferences.getString(_key);
      final templates = raw == null ? _examples() : _decode(raw);
      _publish(
        CommandTemplateSnapshot(
          templates: List.unmodifiable(templates),
          loaded: true,
        ),
      );
    } catch (error) {
      _publish(CommandTemplateSnapshot(error: '读取命令模板失败：$error'));
    }
  }

  List<CommandTemplate> _decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final version = json['schemaVersion'];
    if (version != 1 && version != _version) {
      throw const FormatException('不支持此命令模板版本。');
    }
    final templates = (json['templates'] as List).map((value) {
      final data = Map<String, dynamic>.from(value as Map);
      if (version == 1) {
        final defaults = <String, String>{};
        for (final parameter in data['parameters'] as List) {
          final item = parameter as Map;
          final defaultValue = item['defaultValue'] as String;
          if (item['required'] == false || defaultValue.trim().isNotEmpty) {
            defaults[item['name'] as String] = defaultValue;
          }
        }
        data['command'] = CommandParser.migrateLegacyTemplate(
          data['command'] as String,
          defaults,
        );
      }
      return CommandTemplate.fromJson(data);
    }).toList();
    if (templates.map((template) => template.id).toSet().length !=
        templates.length) {
      throw const FormatException('命令模板 ID 重复。');
    }
    for (final template in templates) {
      // Old templates may still require editing before they can execute.
      _validateMetadata(template.name, template.timeoutSeconds);
    }
    return templates;
  }

  void _publish(CommandTemplateSnapshot snapshot) {
    _snapshot = snapshot;
    if (!_closing) _updates.add(snapshot);
  }

  static Map<String, Object> _document(Iterable<CommandTemplate> templates) => {
    'schemaVersion': _version,
    'templates': templates.map((template) => template.toJson()).toList(),
  };

  static void _validateMetadata(String name, int timeoutSeconds) {
    if (name.trim().isEmpty) throw const FormatException('请输入模板名称。');
    if (timeoutSeconds < 1 || timeoutSeconds > maxTimeoutSeconds) {
      throw const FormatException('超时时长须为 1–86400 秒。');
    }
  }

  Future<T> _write<T>(T Function(List<CommandTemplate> templates) change) {
    if (_closing) return Future.error(StateError('应用正在退出。'));
    final future = _writes.then((_) async {
      await load();
      if (!_snapshot.loaded) throw StateError(_snapshot.error ?? '命令模板尚未加载。');
      final templates = List<CommandTemplate>.of(_snapshot.templates);
      final result = change(templates);
      await _preferences.setString(_key, jsonEncode(_document(templates)));
      _publish(
        CommandTemplateSnapshot(
          templates: List.unmodifiable(templates),
          loaded: true,
        ),
      );
      return result;
    });
    _writes = future.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return future;
  }

  Future<CommandTemplate> save({
    String? id,
    required String name,
    required String description,
    required String command,
    required int timeoutSeconds,
  }) {
    _validateMetadata(name, timeoutSeconds);
    CommandParser.parse(command);
    return _write((templates) {
      final template = CommandTemplate(
        id: id ?? _newId(),
        name: name.trim(),
        description: description.trim(),
        command: command,
        timeoutSeconds: timeoutSeconds,
      );
      if (id == null) {
        templates.insert(0, template);
      } else {
        final index = templates.indexWhere((item) => item.id == id);
        if (index < 0) throw StateError('命令模板已被删除。');
        templates[index] = template;
      }
      return template;
    });
  }

  Future<void> delete(String id) => _write(
    (templates) => templates.removeWhere((template) => template.id == id),
  );

  Future<void> exportFile(String path, {CommandTemplate? template}) async {
    await load();
    await _writes;
    if (!_snapshot.loaded) throw StateError(_snapshot.error ?? '命令模板尚未加载。');
    final templates = template == null ? _snapshot.templates : [template];
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert(_document(templates));
    final destination = File(path);
    final overwrite = await destination.exists();
    final temporaryDirectory = await destination.parent.createTemp(
      '.adb-templates-',
    );
    try {
      final temporary = File(p.join(temporaryDirectory.path, 'templates.json'));
      await temporary.writeAsString(json, flush: true);
      await commitLocalFile(
        temporary.path,
        destination.path,
        overwrite: overwrite,
      );
    } finally {
      await temporaryDirectory.delete(recursive: true);
    }
  }

  Future<CommandTemplateImportResult> importFile(String path) async {
    final raw = await File(path).readAsString();
    final List<CommandTemplate> incoming;
    try {
      incoming = _decode(raw);
      for (final template in incoming) {
        if (template.id.trim().isEmpty ||
            template.command.trim().isEmpty ||
            template.command.contains('\u0000')) {
          throw const FormatException('模板 ID 或命令内容无效。');
        }
      }
    } on FormatException catch (error) {
      throw FormatException('模板文件无效：${error.message}');
    } on TypeError {
      throw const FormatException('模板文件字段格式不正确。');
    }

    return _write((templates) {
      final ids = templates.map((template) => template.id).toSet();
      final content = templates.map(_contentOf).toSet();
      final added = <CommandTemplate>[];
      var skipped = 0;
      var conflicts = 0;
      for (final template in incoming) {
        if (!content.add(_contentOf(template))) {
          skipped++;
          continue;
        }
        if (ids.add(template.id)) {
          added.add(template);
          continue;
        }
        conflicts++;
        String id;
        do {
          id = _newId();
        } while (!ids.add(id));
        added.add(
          CommandTemplate(
            id: id,
            name: template.name,
            description: template.description,
            command: template.command,
            timeoutSeconds: template.timeoutSeconds,
          ),
        );
      }
      templates.insertAll(0, added);
      return (added: added.length, skipped: skipped, conflicts: conflicts);
    });
  }

  static (String, String, String, int) _contentOf(CommandTemplate template) => (
    template.name,
    template.description,
    template.command,
    template.timeoutSeconds,
  );

  String _newId() {
    final random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 32).toRadixString(16)}';
  }

  static List<CommandTemplate> _examples() {
    CommandTemplate sample(String id, String name, String command) =>
        CommandTemplate(
          id: 'example-$id',
          name: name,
          description: '内置示例模板',
          command: 'adb shell $command',
          timeoutSeconds: defaultTimeoutSeconds,
        );
    return [
      sample('model', '查看设备型号', 'getprop ro.product.model'),
      sample('screen', '查看屏幕尺寸', 'wm size'),
      sample('battery', '查看电池信息', 'dumpsys battery'),
      sample('package', '查看设置应用详情', 'dumpsys package com.android.settings'),
      sample('activity', '打开系统设置', 'am start -a android.settings.SETTINGS'),
    ];
  }

  Future<void> close() async {
    // Existing writes are allowed to finish before closing the update stream.
    _closing = true;
    await _loading;
    await _writes;
    await _updates.close();
  }
}
