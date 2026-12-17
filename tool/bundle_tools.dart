import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const version = '5.1';
const releases = {
  'macos-arm64': (
    'scrcpy-macos-aarch64-v5.1.tar.gz',
    '7b7a3323ab4936bcfee60b4312c58406a8367339f528f5d3a0b871798a8eaa26',
  ),
  'macos-x64': (
    'scrcpy-macos-x86_64-v5.1.tar.gz',
    '54a6b3184c72d6fb1a0dda7cb1f38cc6c83ea76f1d8d5ff221fe1a6870a2af93',
  ),
  'windows-x64': (
    'scrcpy-win64-v5.1.zip',
    'c605b06a5875f54dcceecc499dcee0eca0e3102ecfacf738660c12dbcbdc78d4',
  ),
  'linux-x64': (
    'scrcpy-linux-x86_64-v5.1.tar.gz',
    '2baf9aa7ce484f23fea9acde48dc9d339a271c04ba36df301a6741ffa96e769e',
  ),
};

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    throw ArgumentError(
      'Usage: bundle_tools.dart <platform> <output directory>',
    );
  }
  final targets = args[0] == 'macos' ? ['macos-arm64', 'macos-x64'] : [args[0]];
  final project = p.dirname(p.dirname(Platform.script.toFilePath()));
  final cache = Directory(p.join(project, '.dart_tool', 'android-tools'));
  await cache.create(recursive: true);
  final output = Directory(p.absolute(args[1]));
  await output.create(recursive: true);

  for (final target in targets) {
    final release = releases[target];
    if (release == null) throw UnsupportedError('Unsupported target: $target');
    final (name, expectedHash) = release;
    final archive = File(p.join(cache.path, name));
    if (!await archive.exists() || await checksum(archive) != expectedHash) {
      await download(archive, expectedHash);
    }
    final temp = await output.createTemp('.extract-');
    try {
      final result = await Process.run('tar', [
        '-xf',
        archive.path,
        '-C',
        temp.path,
      ]);
      if (result.exitCode != 0) {
        throw StateError('Archive extraction failed: ${result.stderr}');
      }
      final root = Directory(
        p.join(temp.path, name.replaceFirst(RegExp(r'\.(tar\.gz|zip)$'), '')),
      );
      final extension = target.startsWith('windows') ? '.exe' : '';
      for (final required in [
        'adb$extension',
        'scrcpy$extension',
        'scrcpy-server',
      ]) {
        if (!await File(p.join(root.path, required)).exists()) {
          throw StateError('Missing $required in $name');
        }
      }
      final os = target.split('-').first;
      await File(
        p.join(project, 'tool', 'licenses', 'adb-37.0.4-$os-NOTICE.txt'),
      ).copy(p.join(root.path, 'ADB-NOTICE.txt'));
      final licenses = Directory(p.join(root.path, 'licenses'));
      await licenses.create();
      for (final name in [
        'ffmpeg-9.1-LICENSE.txt',
        'sdl-3.4.22-LICENSE.txt',
        'libusb-1.0.30-LICENSE.txt',
        'dav1d-1.5.5-LICENSE.txt',
        'README.md',
      ]) {
        await File(
          p.join(project, 'tool', 'licenses', name),
        ).copy(p.join(licenses.path, name));
      }
      final destination = Directory(p.join(output.path, target));
      if (await destination.exists()) await destination.delete(recursive: true);
      await root.rename(destination.path);
      stdout.writeln('Bundled $name (SHA-256 verified)');
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

Future<String> checksum(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> download(File archive, String expectedHash) async {
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  final temp = File('${archive.path}.download');
  try {
    final url = Uri.parse(
      'https://github.com/Genymobile/scrcpy/releases/download/v$version/${p.basename(archive.path)}',
    );
    final request = await client.getUrl(url);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Download returned ${response.statusCode}', uri: url);
    }
    await response.pipe(temp.openWrite());
    if (await checksum(temp) != expectedHash) {
      throw StateError('SHA-256 mismatch for $url');
    }
    if (await archive.exists()) await archive.delete();
    await temp.rename(archive.path);
  } finally {
    client.close(force: true);
    if (await temp.exists()) await temp.delete();
  }
}
