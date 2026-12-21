import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';
import 'bundled_tools.dart';

class AdbException implements Exception {
  const AdbException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AdbCancellation {
  final _processes = <Process>{};
  String? _reason;

  String? get reason => _reason;

  void check() {
    if (_reason != null) throw AdbException(_reason!);
  }

  void attach(Process process) {
    _processes.add(process);
    if (_reason != null) process.kill(ProcessSignal.sigkill);
  }

  void detach(Process process) => _processes.remove(process);

  void cancel(String reason) {
    _reason ??= reason;
    for (final process in _processes) {
      process.kill(ProcessSignal.sigkill);
    }
  }
}

class AdbService {
  const AdbService(this.tools);
  final BundledTools tools;

  Future<String> runDevice(
    String serial,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 10),
    AdbCancellation? cancellation,
  }) => _run(
    ['-s', serial, ...arguments],
    timeout: timeout,
    cancellation: cancellation,
  );

  Future<String> runDeviceRaw(
    String serial,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 10),
    AdbCancellation? cancellation,
  }) => _run(
    ['-s', serial, ...arguments],
    timeout: timeout,
    cancellation: cancellation,
    raw: true,
  );

  Future<Process> startDevice(
    String serial,
    List<String> arguments, {
    String? workingDirectory,
  }) => startCommand([
    '-s',
    serial,
    ...arguments,
  ], workingDirectory: workingDirectory);

  Future<Process> startCommand(
    List<String> arguments, {
    String? workingDirectory,
    String? defaultSerial,
  }) {
    final environment = {...Platform.environment, ...tools.environment};
    environment.remove('ANDROID_SERIAL');
    if (defaultSerial != null) environment['ANDROID_SERIAL'] = defaultSerial;
    return Process.start(
      tools.adb,
      arguments,
      environment: environment,
      includeParentEnvironment: false,
      workingDirectory: workingDirectory ?? tools.directory,
    );
  }

  Future<String> _run(
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 10),
    AdbCancellation? cancellation,
    bool raw = false,
  }) async {
    cancellation?.check();
    final process = await startCommand(arguments);
    cancellation?.attach(process);
    final stdout = process.stdout
        .transform(Utf8Decoder(allowMalformed: !raw))
        .join();
    final stderr = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    try {
      final results = await Future.wait<Object>([
        process.exitCode,
        stdout,
        stderr,
      ]).timeout(timeout);
      cancellation?.check();
      final output = results[1] as String;
      final error = results[2] as String;
      if (results[0] != 0) {
        throw AdbException(
          error.trim().isNotEmpty ? error.trim() : output.trim(),
        );
      }
      return raw ? output : output.trim();
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      cancellation?.check();
      throw const AdbException('ADB 操作超时，请检查设备连接并刷新确认结果。');
    } finally {
      cancellation?.detach(process);
    }
  }

  Future<List<AndroidDevice>> devices() async {
    await tools.verify();
    final output = await _run(['devices', '-l']);
    final lines = const LineSplitter().convert(output);
    final start = lines.indexWhere(
      (line) => line.trim() == 'List of devices attached',
    );
    if (start < 0) throw const AdbException('ADB 返回了无法识别的设备列表。');
    final devices = <AndroidDevice>[];
    for (final line in lines.skip(start + 1)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 2) continue;
      final serial = fields.first;
      final raw = fields[1];
      final model = fields
          .where((field) => field.startsWith('model:'))
          .firstOrNull;
      final kind = serial.startsWith('emulator-')
          ? ConnectionKind.emulator
          : (serial.contains(':') || serial.contains('._adb-tls-connect._tcp'))
          ? ConnectionKind.remote
          : ConnectionKind.usb;
      devices.add((
        serial: serial,
        name: model?.substring('model:'.length).replaceAll('_', ' ') ?? serial,
        rawStatus: raw,
        status: switch (raw) {
          'device' => ConnectionStatus.connected,
          'unauthorized' => ConnectionStatus.unauthorized,
          'offline' => ConnectionStatus.offline,
          _ => ConnectionStatus.unknown,
        },
        kind: kind,
      ));
    }
    return List.unmodifiable(devices);
  }

  Future<DeviceDetails> details(String serial) async {
    final properties = await _run(['-s', serial, 'shell', 'getprop']);
    final values = <String, String>{};
    for (final match in RegExp(
      r'^\[([^\]]+)\]: \[(.*)\]$',
      multiLine: true,
    ).allMatches(properties)) {
      values[match[1]!] = match[2]!;
    }
    return (
      model: values['ro.product.model'] ?? '',
      androidVersion: values['ro.build.version.release'] ?? '',
    );
  }

  Future<void> connect(String address) async {
    final output = await _run(['connect', address]);
    if (!output.startsWith('connected to ') &&
        !output.startsWith('already connected to ')) {
      throw AdbException(output.isEmpty ? '连接失败。' : output);
    }
  }

  Future<void> disconnect(String address) async {
    final output = await _run(['disconnect', address]);
    if (!output.startsWith('disconnected ') &&
        !output.startsWith('no such device')) {
      throw AdbException(output.isEmpty ? '断开连接失败。' : output);
    }
  }

  static String normalizeAddress(String input) {
    final address = input.trim();
    final match = RegExp(
      r'^(\[[^\]]+\]|[^:]+)(?::(\d{1,5}))?$',
    ).firstMatch(address);
    final host = match?[1] ?? address;
    final ip = InternetAddress.tryParse(
      host.startsWith('[') && host.endsWith(']')
          ? host.substring(1, host.length - 1)
          : host,
    );
    final port = int.parse(match?[2] ?? '5555');
    if (ip == null || port < 1 || port > 65535) {
      throw const AdbException('请输入有效的 IP 地址，端口可省略（默认 5555）。');
    }
    return ip.type == InternetAddressType.IPv6
        ? '[${ip.address}]:$port'
        : '${ip.address}:$port';
  }
}
