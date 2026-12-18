import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/custom_command.dart';
import 'command_parser.dart';

class CommandTemplateRepository {
  static const _key = 'custom_command_templates';
  static const _version = 1;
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
    if (json['schemaVersion'] != _version) {
      throw const FormatException('不支持此命令模板版本。');
    }
    final templates = (json['templates'] as List)
        .map(
          (value) =>
              CommandTemplate.fromJson(Map<String, dynamic>.from(value as Map)),
        )
        .toList();
    if (templates.map((template) => template.id).toSet().length !=
        templates.length) {
      throw const FormatException('命令模板 ID 重复。');
    }
    for (final template in templates) {
      validate(
        template.name,
        template.command,
        template.parameters,
        template.timeoutSeconds,
      );
    }
    return templates;
  }

  void _publish(CommandTemplateSnapshot snapshot) {
    _snapshot = snapshot;
    if (!_closing) _updates.add(snapshot);
  }

  static void validate(
    String name,
    String command,
    List<CommandParameter> parameters,
    int timeoutSeconds,
  ) {
    if (name.trim().isEmpty) throw const FormatException('请输入模板名称。');
    if (timeoutSeconds < 1 || timeoutSeconds > maxTimeoutSeconds) {
      throw const FormatException('超时时长须为 1–86400 秒。');
    }
    final parsed = CommandParser.parse(command);
    final names = parameters.map((parameter) => parameter.name).toSet();
    if (parameters.length != names.length ||
        names.length != parsed.parameterNames.length ||
        !names.containsAll(parsed.parameterNames)) {
      throw const FormatException('参数配置与命令占位符不匹配。');
    }
    if (parameters.any(
      (parameter) =>
          parameter.label.trim().isEmpty ||
          parameter.defaultValue.contains('\u0000'),
    )) {
      throw const FormatException('参数显示名称不能为空，默认值不能包含 NUL 字符。');
    }
  }

  Future<T> _write<T>(T Function(List<CommandTemplate> templates) change) {
    if (_closing) return Future.error(StateError('应用正在退出。'));
    final future = _writes.then((_) async {
      await load();
      if (!_snapshot.loaded) throw StateError(_snapshot.error ?? '命令模板尚未加载。');
      final templates = List<CommandTemplate>.of(_snapshot.templates);
      final result = change(templates);
      await _preferences.setString(
        _key,
        jsonEncode({
          'schemaVersion': _version,
          'templates': templates.map((template) => template.toJson()).toList(),
        }),
      );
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
    required List<CommandParameter> parameters,
    required int timeoutSeconds,
  }) {
    validate(name, command, parameters, timeoutSeconds);
    return _write((templates) {
      final template = CommandTemplate(
        id: id ?? _newId(),
        name: name.trim(),
        description: description.trim(),
        command: command,
        parameters: parameters,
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

  String _newId() {
    final random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 32).toRadixString(16)}';
  }

  static List<CommandTemplate> _examples() {
    CommandTemplate sample(
      String id,
      String name,
      String command, [
      List<CommandParameter> parameters = const [],
    ]) => CommandTemplate(
      id: 'example-$id',
      name: name,
      description: '内置示例模板',
      command: 'adb shell $command',
      parameters: parameters,
      timeoutSeconds: defaultTimeoutSeconds,
    );
    return [
      sample('model', '查看设备型号', 'getprop ro.product.model'),
      sample('screen', '查看屏幕尺寸', 'wm size'),
      sample('battery', '查看电池信息', 'dumpsys battery'),
      sample('package', '查看应用详情', 'dumpsys package {{package}}', const [
        CommandParameter(name: 'package', label: '应用包名'),
      ]),
      sample('activity', '自定义启动应用', 'am start -n {{component}}', const [
        CommandParameter(name: 'component', label: 'Activity 完整组件名'),
      ]),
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
