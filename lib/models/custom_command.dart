class CommandParameter {
  const CommandParameter({
    required this.name,
    required this.label,
    this.defaultValue = '',
    this.isRequired = true,
  });

  final String name;
  final String label;
  final String defaultValue;
  final bool isRequired;

  factory CommandParameter.fromJson(Map<String, dynamic> json) =>
      CommandParameter(
        name: json['name'] as String,
        label: json['label'] as String,
        defaultValue: json['defaultValue'] as String,
        isRequired: json['required'] as bool,
      );

  Map<String, Object> toJson() => {
    'name': name,
    'label': label,
    'defaultValue': defaultValue,
    'required': isRequired,
  };
}

class CommandTemplate {
  CommandTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.command,
    required Iterable<CommandParameter> parameters,
    required this.timeoutSeconds,
  }) : parameters = List.unmodifiable(parameters);

  final String id;
  final String name;
  final String description;
  final String command;
  final List<CommandParameter> parameters;
  final int timeoutSeconds;

  factory CommandTemplate.fromJson(Map<String, dynamic> json) =>
      CommandTemplate(
        id: json['id'] as String,
        name: json['name'] as String,
        description: json['description'] as String,
        command: json['command'] as String,
        parameters: (json['parameters'] as List).map(
          (value) => CommandParameter.fromJson(
            Map<String, dynamic>.from(value as Map),
          ),
        ),
        timeoutSeconds: json['timeoutSeconds'] as int,
      );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'command': command,
    'parameters': parameters.map((parameter) => parameter.toJson()).toList(),
    'timeoutSeconds': timeoutSeconds,
  };
}

class CommandTemplateSnapshot {
  const CommandTemplateSnapshot({
    this.templates = const [],
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  final List<CommandTemplate> templates;
  final bool loading;
  final bool loaded;
  final String? error;
}

class CommandTask {
  CommandTask({
    required this.id,
    required this.serial,
    required this.name,
    required Iterable<String> arguments,
    required this.command,
    required this.workingDirectory,
    required this.timeout,
  }) : arguments = List.unmodifiable(arguments),
       submittedAt = DateTime.now();

  final int id;
  final String serial;
  final String name;
  final List<String> arguments;
  final String command;
  final String workingDirectory;
  final Duration timeout;
  final DateTime submittedAt;
}

enum CommandTaskStatus {
  queued('等待中'),
  running('执行中'),
  stopping('正在停止'),
  succeeded('成功'),
  failed('失败'),
  timedOut('超时'),
  cancelled('已取消'),
  disconnected('设备已断开');

  const CommandTaskStatus(this.label);
  final String label;

  bool get canCancel => this == queued || this == running;
}

enum CommandOutputSource { stdout, stderr }

typedef CommandOutputChunk = ({CommandOutputSource source, String text});

class CommandTaskResult {
  const CommandTaskResult({
    required this.task,
    required this.status,
    required this.elapsed,
    required this.output,
    required this.truncated,
    this.exitCode,
    this.message,
  });

  final CommandTask task;
  final CommandTaskStatus status;
  final Duration elapsed;
  final List<CommandOutputChunk> output;
  final bool truncated;
  final int? exitCode;
  final String? message;

  String get outputText {
    final result = StringBuffer();
    if (truncated) result.writeln('［较早的输出已截断］');
    CommandOutputSource? previous;
    var endsWithNewline = true;
    for (final chunk in output) {
      if (chunk.source != previous) {
        if (!endsWithNewline) result.writeln();
        result.write('[${chunk.source.name}] ');
        previous = chunk.source;
      }
      result.write(chunk.text);
      endsWithNewline = chunk.text.endsWith('\n');
    }
    return result.toString();
  }

  String get exportText => [
    '命令：${task.name}',
    '设备：${task.serial}',
    '执行命令：${task.command}',
    '本机工作目录：${task.workingDirectory}',
    '状态：${status.label}',
    '提交时间：${task.submittedAt.toIso8601String()}',
    '耗时：${elapsed.inMilliseconds} ms',
    if (exitCode != null) '退出码：$exitCode',
    if (message != null) '结果：$message',
    '',
    outputText,
  ].join('\n');
}

class CommandTaskSnapshot {
  const CommandTaskSnapshot({
    this.active,
    this.queued = const [],
    this.results = const [],
  });

  final CommandTaskResult? active;
  final List<CommandTaskResult> queued;
  final List<CommandTaskResult> results;

  Iterable<CommandTaskResult> get all sync* {
    if (active != null) yield active!;
    yield* queued;
    yield* results;
  }
}
