import '../models/custom_command.dart';

class CommandParser {
  static final _marker = RegExp(
    r'\{\{([\p{L}_][\p{L}\p{N}_]*)\}\}',
    unicode: true,
  );
  static final _leadingWord = RegExp(r'^\s*(\S+)');
  static final _space = RegExp(r'\s');

  // These ADB commands operate on an explicitly selected transport. Server,
  // discovery, connection and interactive console commands stay outside this page.
  static const supportedCommands = {
    'shell',
    'get-state',
    'get-serialno',
    'get-devpath',
    'logcat',
    'install',
    'install-multiple',
    'install-multi-package',
    'uninstall',
    'push',
    'pull',
    'sync',
    'bugreport',
    'jdwp',
    'forward',
    'reverse',
    'reboot',
    'root',
    'unroot',
    'remount',
    'usb',
    'tcpip',
    'disable-verity',
    'enable-verity',
    'wait-for-device',
    'wait-for-disconnect',
    'wait-for-recovery',
    'wait-for-sideload',
    'wait-for-bootloader',
    'sideload',
  };

  static List<String> parameterNames(String command) => [
    ..._marker.allMatches(command).map((match) => match.group(1)!).toSet(),
  ];

  static ParsedCommand parse(String command) {
    if (command.contains('\u0000')) {
      throw const FormatException('命令不能包含 NUL 字符。');
    }
    var text = command.trimLeft();
    var first = _leadingWord.firstMatch(text);
    if (first == null) throw const FormatException('请输入 ADB 命令。');
    if (first.group(1) == 'adb' || first.group(1) == 'adb.exe') {
      text = text.substring(first.end).trimLeft();
      first = _leadingWord.firstMatch(text);
      if (first == null) throw const FormatException('请输入 ADB 子命令。');
    }
    final subcommand = first.group(1)!;
    if (!supportedCommands.contains(subcommand)) {
      if (subcommand.startsWith('-')) {
        throw const FormatException('请去掉 ADB 全局参数及设备选择参数，目标设备由应用指定。');
      }
      throw FormatException('不支持此设备级命令：$subcommand。');
    }
    final remainder = text.substring(first.end).trimLeft();
    if (subcommand == 'shell') {
      var script = remainder;
      while (script.startsWith('-')) {
        final option = _leadingWord.firstMatch(script)!;
        if (!const {'-n', '-T', '-nT', '-Tn'}.contains(option.group(1))) {
          throw const FormatException('shell 命令使用非交互模式，请移除其他 shell 选项。');
        }
        script = script.substring(option.end).trimLeft();
      }
      if (script.trim().isEmpty) {
        throw const FormatException('请输入 Android shell 命令内容。');
      }
      final names = _shellParameters(script);
      return ParsedCommand._(subcommand, const [], script, names);
    }
    final arguments = _tokenize(remainder);
    if (subcommand.startsWith('wait-for-') && arguments.isNotEmpty) {
      throw const FormatException('等待设备的命令不支持串联其他 ADB 命令。');
    }
    final parameters = <String>{};
    for (final argument in arguments) {
      if (!argument.contains('{{')) continue;
      final match = _marker.firstMatch(argument);
      if (match == null || match.start != 0 || match.end != argument.length) {
        throw const FormatException('参数占位符必须是独立的完整参数，例如 {{file}}。');
      }
      parameters.add(match.group(1)!);
    }
    // The ADB server implements these forward variants across transports.
    if (subcommand == 'forward' &&
        arguments.any((arg) => arg == '--list' || arg == '--remove-all')) {
      throw const FormatException('该 forward 选项作用于共享 ADB 服务，无法限定到当前设备。');
    }
    return ParsedCommand._(
      subcommand,
      List.unmodifiable(arguments),
      null,
      List.unmodifiable(parameters),
    );
  }

  static List<String> _tokenize(String input) {
    final tokens = <String>[];
    var token = StringBuffer();
    String? quote;
    var started = false;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (char == '\\' && quote != "'" && i + 1 < input.length) {
        final next = input[i + 1];
        // Preserve ordinary backslashes (including Windows path separators).
        if (next == '\\' ||
            next == '"' ||
            (quote == null && (next == "'" || _space.hasMatch(next)))) {
          token.write(next);
          i++;
          started = true;
          continue;
        }
      }
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else {
          token.write(char);
        }
      } else if (char == "'" || char == '"') {
        quote = char;
        started = true;
      } else if (_space.hasMatch(char)) {
        if (started) tokens.add(token.toString());
        token = StringBuffer();
        started = false;
      } else {
        token.write(char);
        started = true;
      }
    }
    if (quote != null) throw const FormatException('ADB 参数的引号未闭合。');
    if (started) tokens.add(token.toString());
    return tokens;
  }

  static bool _shellBoundary(String char) =>
      _space.hasMatch(char) || '|&;()<>'.contains(char);

  static List<String> _shellParameters(String script) {
    if (!script.contains('{{')) return const [];
    final names = <String>{};
    String? quote;
    var boundary = true;
    var comment = false;
    for (var i = 0; i < script.length; i++) {
      final char = script[i];
      if (script.startsWith('{{', i)) {
        final match = _marker.matchAsPrefix(script, i);
        if (match == null ||
            quote != null ||
            comment ||
            !boundary ||
            (match.end < script.length && !_shellBoundary(script[match.end]))) {
          throw const FormatException(
            'shell 占位符必须位于引号外的独立参数位置，例如 dumpsys package {{package}}。',
          );
        }
        names.add(match.group(1)!);
        i = match.end - 1;
        boundary = false;
        continue;
      }
      if (comment) {
        if (char == '\n') {
          comment = false;
          boundary = true;
        }
        continue;
      }
      if (char == '\\' && quote != "'" && i + 1 < script.length) {
        if (script.startsWith('{{', i + 1)) {
          throw const FormatException('占位符不能被转义。');
        }
        if (script[i + 1] != '\n') boundary = false;
        i++;
        continue;
      }
      if (quote != "'" &&
          (char == '`' ||
              script.startsWith(r'$(', i) ||
              (quote == null && script.startsWith('<<', i)))) {
        throw const FormatException(
          '带参数的 shell 模板暂不支持命令替换、算术展开或 here-document。',
        );
      }
      if (quote != null) {
        if (char == quote) quote = null;
        continue;
      }
      if (char == "'" || char == '"') {
        quote = char;
        boundary = false;
      } else if (char == '#' && boundary) {
        comment = true;
      } else {
        boundary = _shellBoundary(char);
      }
    }
    if (quote != null) throw const FormatException('shell 模板中的引号未闭合。');
    return List.unmodifiable(names);
  }

  static String shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  static String preview(String serial, List<String> arguments) {
    final unquoted = RegExp(r'^[A-Za-z0-9_./:@%+=,-]+$');
    String display(String value) =>
        unquoted.hasMatch(value) ? value : shellQuote(value);
    return ['adb', '-s', display(serial), ...arguments.map(display)].join(' ');
  }
}

class ParsedCommand {
  const ParsedCommand._(
    this.subcommand,
    this.arguments,
    this.shellScript,
    this.parameterNames,
  );

  final String subcommand;
  final List<String> arguments;
  final String? shellScript;
  final List<String> parameterNames;

  List<String> resolve(
    List<CommandParameter> parameters,
    Map<String, String> values,
  ) {
    final definitions = {
      for (final parameter in parameters) parameter.name: parameter,
    };
    final actual = <String, String>{};
    for (final name in parameterNames) {
      final definition = definitions[name];
      final value = values[name] ?? definition?.defaultValue ?? '';
      if ((definition?.isRequired ?? true) && value.trim().isEmpty) {
        throw FormatException('请填写参数：${definition?.label ?? name}。');
      }
      if (value.contains('\u0000')) {
        throw FormatException('参数 $name 不能包含 NUL 字符。');
      }
      actual[name] = value;
    }
    final script = shellScript;
    if (script != null) {
      final rendered = script.replaceAllMapped(
        CommandParser._marker,
        (match) => CommandParser.shellQuote(actual[match.group(1)!]!),
      );
      return List.unmodifiable(['shell', '-n', '-T', rendered]);
    }
    final resolved = arguments.map((argument) {
      final marker = CommandParser._marker.firstMatch(argument);
      return marker == null ? argument : actual[marker.group(1)!]!;
    }).toList();
    if (subcommand == 'forward' &&
        resolved.any((arg) => arg == '--list' || arg == '--remove-all')) {
      throw const FormatException('该 forward 选项无法限定到当前设备。');
    }
    return List.unmodifiable([subcommand, ...resolved]);
  }
}
