import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../secret_store.dart';

/// The credential file of the CrispOffice desktop app on Windows: a JSON map
/// encrypted with DPAPI for the current Windows user.
final class WindowsSecretStore implements SecretStore {
  WindowsSecretStore(this.file);

  final File file;

  Future<Map<String, String>> _load() async {
    if (!await file.exists()) return {};
    final clear = _dpapi(await file.readAsBytes(), protect: false);
    try {
      final values = jsonDecode(utf8.decode(clear)) as Map<String, Object?>;
      return {
        for (final MapEntry(:key, :value) in values.entries)
          if (value is String) key: value,
      };
    } on Object {
      throw const CliException('The credential store is damaged.');
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
  }

  @override
  Future<String?> read(String key) async => (await _load())[key];

  @override
  Future<void> update(Map<String, String?> changes) async {
    final values = await _load();
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null ? values.remove(key) : values[key] = value;
    }
    final clear = utf8.encode(jsonEncode(values));
    final Uint8List sealed;
    try {
      sealed = _dpapi(clear, protect: true);
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    await file.parent.create(recursive: true);
    // Replace in one step, so an interrupted write keeps the previous store.
    final staged = File('${file.path}.$pid.tmp');
    try {
      await staged.writeAsBytes(sealed, flush: true);
      await staged.rename(file.path);
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }
}

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _CryptDart =
    int Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

Uint8List _dpapi(Uint8List input, {required bool protect}) {
  final crypt = DynamicLibrary.open('crypt32.dll')
      .lookupFunction<_CryptNative, _CryptDart>(
        protect ? 'CryptProtectData' : 'CryptUnprotectData',
      );
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');
  return using((arena) {
    final bytes = arena<Uint8>(input.isEmpty ? 1 : input.length);
    bytes.asTypedList(input.length).setAll(0, input);
    final source = arena<_Blob>()
      ..ref.length = input.length
      ..ref.data = bytes;
    final target = arena<_Blob>();
    const noPrompt = 0x1;
    final ok = crypt(
      source,
      nullptr,
      nullptr,
      nullptr,
      nullptr,
      noPrompt,
      target,
    );
    bytes.asTypedList(input.length).fillRange(0, input.length, 0);
    if (ok == 0) {
      throw CliException(
        protect
            ? 'Windows could not encrypt the credential store.'
            : 'Windows could not decrypt the credential store. '
                  'It belongs to another Windows user or is damaged.',
      );
    }
    try {
      final result = target.ref.data.asTypedList(target.ref.length);
      final copy = Uint8List.fromList(result);
      result.fillRange(0, result.length, 0);
      return copy;
    } finally {
      free(target.ref.data.cast());
    }
  });
}
