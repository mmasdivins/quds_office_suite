import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'contract.dart';

final _moveFile = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
      int Function(Pointer<Utf16>, Pointer<Utf16>, int)
    >('MoveFileExW');
final _link = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
      int Function(Pointer<Utf8>, Pointer<Utf8>)
    >('link');

/// Publishes a complete file. A create-only publish never changes a destination
/// that another writer has created, even if it appeared after validation.
void publishFile(File staged, File target, {required bool force}) {
  if (Platform.isWindows) {
    final moved = using(
      (arena) => _moveFile(
        staged.path.toNativeUtf16(allocator: arena),
        target.path.toNativeUtf16(allocator: arena),
        force ? 1 : 0, // MOVEFILE_REPLACE_EXISTING
      ),
    );
    if (moved != 0) return;
  } else if (force) {
    staged.renameSync(target.path);
    return;
  } else {
    final linked = using(
      (arena) => _link(
        staged.path.toNativeUtf8(allocator: arena),
        target.path.toNativeUtf8(allocator: arena),
      ),
    );
    if (linked == 0) return;
  }
  if (!force &&
      FileSystemEntity.typeSync(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
    throw DocException(
      DocErrorCode.outputExists,
      '${target.path} already exists.',
    );
  }
  throw DocException(
    DocErrorCode.outputFailed,
    'Cannot publish ${target.path} on this filesystem.',
  );
}
