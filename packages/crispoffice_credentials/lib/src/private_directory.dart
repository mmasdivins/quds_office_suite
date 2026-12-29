import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Creates a new folder in [parent] that only this user can open.
///
/// [Directory.createTemp] leaves the mode to the umask, which on most Linux
/// systems lets every user read the folder. On Windows the folder has the
/// access rights of [parent]; the temporary folder there is the user's own.
Future<Directory> createPrivateDirectory(
  Directory parent,
  String prefix,
) async {
  final directory = await parent.createTemp(prefix);
  if (Platform.isWindows) return directory;
  // Nothing is in the folder yet, so nobody can have seen anything.
  if (!setPosixMode(directory.path, 0x1c0 /* 0700 */) ||
      (await directory.stat()).mode & 0x3f != 0) {
    await directory.delete();
    throw const FileSystemException('The temporary folder is not private');
  }
  return directory;
}

/// Sets the permissions of a file or folder. Not for Windows.
bool setPosixMode(String path, int mode) {
  final nativePath = path.toNativeUtf8();
  try {
    final chmod = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Uint32),
          int Function(Pointer<Utf8>, int)
        >('chmod');
    return chmod(nativePath, mode) == 0;
  } finally {
    malloc.free(nativePath);
  }
}
