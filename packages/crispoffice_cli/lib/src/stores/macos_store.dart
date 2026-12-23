import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../secret_store.dart';

typedef _Ref = Pointer<Void>;

/// Items in a macOS keychain file, or in the login keychain if [path] is null.
/// The items have the format of the app's custom keychain mode.
final class MacKeychainStore implements SecretStore {
  MacKeychainStore({this.path});

  static const service = 'com.crispoffice.credentials.v1';
  final String? path;

  static final _security = DynamicLibrary.open(
    '/System/Library/Frameworks/Security.framework/Security',
  );
  static final _foundation = DynamicLibrary.open(
    '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
  );
  static const _notFound = -25300;

  static void _check(int status, String action) {
    if (status == 0) return;
    throw CliException(switch (status) {
      -128 || -25293 => 'Access to the keychain was denied.',
      -25308 =>
        'The keychain is locked. Unlock it with "security unlock-keychain".',
      -25294 => 'The keychain file does not exist.',
      _ => 'The keychain could not $action (error $status).',
    });
  }

  T _open<T>(T Function(Arena, _Ref) action) => using((arena) {
    final reference = arena<_Ref>()..value = nullptr;
    final path = this.path;
    _check(
      path == null
          ? _security.lookupFunction<
              Int32 Function(Pointer<_Ref>),
              int Function(Pointer<_Ref>)
            >('SecKeychainCopyDefault')(reference)
          : _security.lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<_Ref>),
              int Function(Pointer<Utf8>, Pointer<_Ref>)
            >('SecKeychainOpen')(
              path.toNativeUtf8(allocator: arena),
              reference,
            ),
      'be opened',
    );
    final keychain = reference.value;
    try {
      final state = arena<Uint32>();
      // Opening succeeds for a missing file, so ask for its state.
      _check(
        _security.lookupFunction<
          Int32 Function(_Ref, Pointer<Uint32>),
          int Function(_Ref, Pointer<Uint32>)
        >('SecKeychainGetStatus')(keychain, state),
        'be opened',
      );
      const unlocked = 1;
      if (state.value & unlocked == 0) {
        // Shows the system dialog.
        _check(
          _security.lookupFunction<
            Int32 Function(_Ref, Uint32, Pointer<Void>, Bool),
            int Function(_Ref, int, Pointer<Void>, bool)
          >('SecKeychainUnlock')(keychain, 0, nullptr, false),
          'be unlocked',
        );
      }
      return action(arena, keychain);
    } finally {
      _release(keychain);
    }
  });

  static void _release(_Ref reference) =>
      _foundation.lookupFunction<Void Function(_Ref), void Function(_Ref)>(
        'CFRelease',
      )(reference);

  static ({int length, Pointer<Uint8> data}) _bytes(Arena arena, String text) {
    final bytes = utf8.encode(text);
    final data = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    return (length: bytes.length, data: data);
  }

  /// Passes the value and item to [found], or returns null if there is none.
  T? _find<T>(
    Arena arena,
    _Ref keychain,
    String key,
    T Function(Uint8List value, _Ref item) found,
  ) {
    final name = _bytes(arena, service);
    final account = _bytes(arena, key);
    final length = arena<Uint32>();
    final data = arena<Pointer<Uint8>>();
    final item = arena<_Ref>();
    final status =
        _security.lookupFunction<
          Int32 Function(
            _Ref,
            Uint32,
            Pointer<Uint8>,
            Uint32,
            Pointer<Uint8>,
            Pointer<Uint32>,
            Pointer<Pointer<Uint8>>,
            Pointer<_Ref>,
          ),
          int Function(
            _Ref,
            int,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            Pointer<Uint32>,
            Pointer<Pointer<Uint8>>,
            Pointer<_Ref>,
          )
        >('SecKeychainFindGenericPassword')(
          keychain,
          name.length,
          name.data,
          account.length,
          account.data,
          length,
          data,
          item,
        );
    if (status == _notFound) return null;
    _check(status, 'be read');
    try {
      return found(
        Uint8List.fromList(data.value.asTypedList(length.value)),
        item.value,
      );
    } finally {
      _security.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>),
        int Function(Pointer<Void>, Pointer<Uint8>)
      >('SecKeychainItemFreeContent')(nullptr, data.value);
      _release(item.value);
    }
  }

  @override
  Future<String?> read(String key) async => _open(
    (arena, keychain) =>
        _find(arena, keychain, key, (value, _) => utf8.decode(value)),
  );

  @override
  Future<void> update(Map<String, String?> changes) async => _open((
    arena,
    keychain,
  ) {
    for (final MapEntry(:key, :value) in changes.entries) {
      final exists = _find(arena, keychain, key, (_, item) {
        if (value == null) {
          _check(
            _security.lookupFunction<Int32 Function(_Ref), int Function(_Ref)>(
              'SecKeychainItemDelete',
            )(item),
            'be changed',
          );
        } else {
          final bytes = _bytes(arena, value);
          _check(
            _security.lookupFunction<
              Int32 Function(_Ref, Pointer<Void>, Uint32, Pointer<Uint8>),
              int Function(_Ref, Pointer<Void>, int, Pointer<Uint8>)
            >('SecKeychainItemModifyAttributesAndData')(
              item,
              nullptr,
              bytes.length,
              bytes.data,
            ),
            'be changed',
          );
        }
        return true;
      });
      if (exists != null || value == null) continue;
      final name = _bytes(arena, service);
      final account = _bytes(arena, key);
      final bytes = _bytes(arena, value);
      _check(
        _security.lookupFunction<
          Int32 Function(
            _Ref,
            Uint32,
            Pointer<Uint8>,
            Uint32,
            Pointer<Uint8>,
            Uint32,
            Pointer<Uint8>,
            Pointer<_Ref>,
          ),
          int Function(
            _Ref,
            int,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            Pointer<_Ref>,
          )
        >('SecKeychainAddGenericPassword')(
          keychain,
          name.length,
          name.data,
          account.length,
          account.data,
          bytes.length,
          bytes.data,
          nullptr,
        ),
        'be changed',
      );
    }
  });
}
