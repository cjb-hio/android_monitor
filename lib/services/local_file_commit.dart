import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Publishes a completed temporary file without accidentally replacing a
/// destination that appeared after the user's confirmation dialog.
Future<void> commitLocalFile(
  String temporary,
  String destination, {
  required bool overwrite,
}) async {
  final success = using((arena) {
    if (Platform.isWindows) {
      final move = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
            Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
            int Function(Pointer<Utf16>, Pointer<Utf16>, int)
          >('MoveFileExW');
      return move(
            temporary.toNativeUtf16(allocator: arena),
            destination.toNativeUtf16(allocator: arena),
            overwrite ? 1 : 0,
          ) !=
          0;
    }
    final source = temporary.toNativeUtf8(allocator: arena);
    final target = destination.toNativeUtf8(allocator: arena);
    final libc = DynamicLibrary.process();
    if (Platform.isMacOS) {
      // RENAME_EXCL refuses to replace an existing target atomically.
      final rename = libc
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
            int Function(Pointer<Utf8>, Pointer<Utf8>, int)
          >('renamex_np');
      return rename(source, target, overwrite ? 0 : 0x4) == 0;
    }
    if (Platform.isLinux) {
      // renameat2(AT_FDCWD, ..., AT_FDCWD, ..., RENAME_NOREPLACE).
      final rename = libc
          .lookupFunction<
            Int32 Function(Int32, Pointer<Utf8>, Int32, Pointer<Utf8>, Uint32),
            int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int)
          >('renameat2');
      return rename(-100, source, -100, target, overwrite ? 0 : 1) == 0;
    }
    return false;
  });
  if (!success) {
    throw FileSystemException(
      overwrite
          ? '无法安全替换文件，请检查目标权限和文件系统。'
          : '无法安全保存文件，目标可能已存在或文件系统不支持禁止覆盖的重命名。',
      destination,
    );
  }
}
