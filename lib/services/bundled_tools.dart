import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

class BundledTools {
  BundledTools() : directory = _resolveDirectory();

  final String directory;

  String get adb => p.join(directory, Platform.isWindows ? 'adb.exe' : 'adb');
  String get scrcpy =>
      p.join(directory, Platform.isWindows ? 'scrcpy.exe' : 'scrcpy');
  String get _resources => Platform.isMacOS
      ? p.join(
          p.dirname(p.dirname(p.dirname(directory))),
          'Resources',
          'android-tools',
          p.basename(directory),
        )
      : directory;
  String get server => p.join(_resources, 'scrcpy-server');

  Map<String, String> get environment => {
    // Both clients use the application's local default adb server.
    'ADB_SERVER_SOCKET': 'tcp:localhost:5037',
    'ANDROID_ADB_SERVER_ADDRESS': 'localhost',
    'ANDROID_ADB_SERVER_PORT': '5037',
    'ADB': adb,
    'SCRCPY_SERVER_PATH': server,
    'SCRCPY_ICON_DIR': _resources,
  };

  Future<void> verify() async {
    for (final path in [adb, scrcpy, server]) {
      if (!await File(path).exists()) {
        throw StateError('应用内置工具缺失：${p.basename(path)}，请重新安装应用。');
      }
    }
  }

  static String _resolveDirectory() {
    final runner = p.dirname(Platform.resolvedExecutable);
    final platform = switch (Abi.current()) {
      Abi.macosArm64 => 'macos-arm64',
      Abi.macosX64 => 'macos-x64',
      Abi.windowsX64 => 'windows-x64',
      Abi.linuxX64 => 'linux-x64',
      _ => throw UnsupportedError('当前系统架构暂不支持。'),
    };
    final root = Platform.isMacOS
        ? p.join(p.dirname(runner), 'Helpers', 'android-tools')
        : p.join(runner, 'android-tools');
    return p.join(root, platform);
  }
}
