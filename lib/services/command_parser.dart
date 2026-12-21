class CommandParser {
  static final _legacyMarker = RegExp(
    r'\{\{([\p{L}_][\p{L}\p{N}_]*)\}\}',
    unicode: true,
  );
  static final _space = RegExp(r'\s');

  static const _optionsWithValue = {
    '-s',
    '-t',
    '-H',
    '-P',
    '-L',
    '--one-device',
  };

  static ParsedAdbCommand parse(String command) {
    if (_legacyMarker.hasMatch(command)) {
      throw const FormatException('请将命令中的 {{参数名}} 替换为实际内容。');
    }
    return _parse(command);
  }

  static ParsedAdbCommand _parse(String command) {
    if (command.contains('\u0000')) {
      throw const FormatException('命令不能包含 NUL 字符。');
    }
    final tokens = _tokens(command).iterator;
    if (!tokens.moveNext()) throw const FormatException('请输入 ADB 命令。');
    var hasToken = true;
    if (tokens.current.value == 'adb' || tokens.current.value == 'adb.exe') {
      hasToken = tokens.moveNext();
    }

    final arguments = <String>[];
    String? explicitTarget;
    var explicitServer = false;
    while (hasToken && tokens.current.value.startsWith('-')) {
      final option = tokens.current.value;
      arguments.add(option);
      final optionName = option.startsWith('--')
          ? option.split('=').first
          : option.length > 2
          ? option.substring(0, 2)
          : option;
      String? value;
      if (_optionsWithValue.contains(optionName)) {
        if (option.length > optionName.length) {
          value = option.substring(optionName.length);
          if (optionName.startsWith('--') && value.startsWith('=')) {
            value = value.substring(1);
          }
        } else {
          if (!tokens.moveNext()) {
            return ParsedAdbCommand(arguments, explicitTarget);
          }
          value = tokens.current.value;
          arguments.add(value);
        }
      }
      switch (optionName) {
        case '-s':
          explicitTarget = '指定设备 ${value ?? ''}';
        case '-t':
          explicitTarget = '传输 ID ${value ?? ''}';
        case '-d':
          explicitTarget = 'USB 设备';
        case '-e':
          explicitTarget = 'TCP/IP 设备';
        case '-H':
        case '-P':
        case '-L':
          explicitServer = true;
      }
      hasToken = tokens.moveNext();
      if (option == '--') break;
    }

    // wait-for-* can be followed by another ADB command in the same process.
    while (hasToken && tokens.current.value.startsWith('wait-for-')) {
      final wait = tokens.current.value;
      arguments.add(wait);
      if (explicitTarget == null) {
        if (wait.startsWith('wait-for-usb-')) {
          explicitTarget = '等待 USB 设备';
        } else if (wait.startsWith('wait-for-local-')) {
          explicitTarget = '等待本地模拟器';
        } else if (wait.startsWith('wait-for-any-')) {
          explicitTarget = '等待任意设备';
        }
      }
      hasToken = tokens.moveNext();
    }
    if (!hasToken) {
      return ParsedAdbCommand(
        arguments,
        explicitTarget ?? (explicitServer ? '指定 ADB 服务' : null),
      );
    }
    final subcommand = tokens.current.value;
    final remainder = command.substring(tokens.current.end).trimLeft();
    arguments.add(subcommand);
    if (subcommand == 'shell') {
      arguments.addAll(_shellArguments(remainder));
    } else if (subcommand == 'exec-in' || subcommand == 'exec-out') {
      if (remainder.isNotEmpty) arguments.add(_remoteScript(remainder));
    } else {
      arguments.addAll(_tokens(remainder).map((token) => token.value));
    }
    return ParsedAdbCommand(
      arguments,
      explicitTarget ?? (explicitServer ? '指定 ADB 服务' : null),
    );
  }

  static List<String> _shellArguments(String input) {
    final options = <String>[];
    var script = input;
    var ttySpecified = false;
    while (script.startsWith('-')) {
      final token = _tokens(script).first;
      final option = token.value;
      options.add(option);
      script = script.substring(token.end).trimLeft();
      if (option == '--') break;
      if (option == '-e' && script.isNotEmpty) {
        final escape = _tokens(script).first;
        options.add(escape.value);
        script = script.substring(escape.end).trimLeft();
      } else if (!option.startsWith('--') &&
          RegExp(r'^-[nTtx]+$').hasMatch(option)) {
        ttySpecified |= option.contains('t') || option.contains('T');
      }
    }
    // A pipe-backed input can support shell commands without allocating a PTY.
    if (!ttySpecified) options.insert(0, '-T');
    if (script.isNotEmpty) options.add(_remoteScript(script));
    return options;
  }

  static String _remoteScript(String script) {
    if (script.startsWith('"') || script.startsWith("'")) {
      final token = _tokens(script).first;
      if (token.end == script.length) return token.value;
    }
    return script;
  }

  static Iterable<({String value, int end})> _tokens(String input) sync* {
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
        if (started) yield (value: token.toString(), end: i);
        token = StringBuffer();
        started = false;
      } else {
        token.write(char);
        started = true;
      }
    }
    if (quote != null) throw const FormatException('ADB 参数的引号未闭合。');
    if (started) yield (value: token.toString(), end: input.length);
  }

  // Convert defaults from version 1 templates into fixed command text.
  // Placeholders without a usable default stay visible for manual editing.
  static String migrateLegacyTemplate(
    String command,
    Map<String, String> defaults,
  ) {
    if (!_legacyMarker.hasMatch(command) || defaults.isEmpty) return command;
    final arguments = _parse(command).arguments;
    if (arguments.first == 'shell') {
      final script = arguments.last.replaceAllMapped(_legacyMarker, (match) {
        final value = defaults[match.group(1)];
        return value == null ? match.group(0)! : shellQuote(value);
      });
      return 'adb shell $script';
    }
    final migrated = arguments.map((argument) {
      final match = _legacyMarker.firstMatch(argument);
      if (match == null) return _displayArgument(argument);
      final value = defaults[match.group(1)];
      return value == null ? argument : _displayArgument(value);
    });
    return 'adb ${migrated.join(' ')}';
  }

  static String shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  static final _unquoted = RegExp(r'^[A-Za-z0-9_./:@%+=,-]+$');

  static String _displayArgument(String value) =>
      _unquoted.hasMatch(value) ? value : shellQuote(value);

  static String preview(List<String> arguments) =>
      ['adb', ...arguments.map(_displayArgument)].join(' ');
}

class ParsedAdbCommand {
  ParsedAdbCommand(List<String> arguments, this.target)
    : arguments = List.unmodifiable(arguments);

  final List<String> arguments;
  // A null target means the workbench's current device is the default.
  final String? target;

  String? defaultSerialFor(String? serial) => target == null ? serial : null;

  String targetFor(String? serial) =>
      target ?? (serial == null ? 'ADB 自动选择设备' : '默认设备 $serial');
}
