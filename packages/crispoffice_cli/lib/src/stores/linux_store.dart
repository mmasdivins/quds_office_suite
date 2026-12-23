import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../secret_store.dart';

/// The Secret Service item of the desktop app on Linux: one JSON map of all
/// credentials, as flutter_secure_storage_linux keeps it.
final class LinuxSecretStore implements SecretStore {
  LinuxSecretStore({this.applicationId = 'com.crispstrobe.crispoffice'});

  final String applicationId;
  late final _Secret _secret = _Secret.open();
  late final _label = '$applicationId/FlutterSecureStorage';

  /// The plugin points the schema name at a string buffer that it reuses, so
  /// items carry the byte that ends up there: the length of the label. A fixed
  /// plugin would use the label. The name decides which item the app finds.
  late final _schemas = [String.fromCharCode(_label.length), _label];

  Future<({String schema, Map<String, Object?> values})> _load() async {
    for (final schema in _schemas) {
      final raw = _secret.lookup(schema, '$applicationId.secureStorage');
      if (raw == null || raw.isEmpty) continue;
      try {
        return (
          schema: schema,
          values: jsonDecode(raw) as Map<String, Object?>,
        );
      } on Object {
        throw const CliException('The credential store is damaged.');
      }
    }
    return (schema: _schemas.first, values: <String, Object?>{});
  }

  @override
  Future<String?> read(String key) async =>
      (await _load()).values[key] as String?;

  @override
  Future<void> update(Map<String, String?> changes) async {
    final (:schema, :values) = await _load();
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null ? values.remove(key) : values[key] = value;
    }
    _secret.store(
      schema,
      '$applicationId.secureStorage',
      _label,
      jsonEncode(values),
    );
  }
}

final class _SchemaAttribute extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int type;
}

final class _Schema extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int flags;
  @Array(32)
  external Array<_SchemaAttribute> attributes;
  @Int32()
  external int reserved;
  @Array(7)
  external Array<Pointer<Void>> more;
}

final class _Error extends Struct {
  @Uint32()
  external int domain;
  @Int32()
  external int code;
  external Pointer<Utf8> message;
}

/// The few libsecret and GLib functions that the plugin uses as well.
final class _Secret {
  _Secret(this._glib, this._library);

  factory _Secret.open() {
    try {
      return _Secret(
        DynamicLibrary.open('libglib-2.0.so.0'),
        DynamicLibrary.open('libsecret-1.so.0'),
      );
    } on ArgumentError {
      throw const CliException(
        'libsecret is not installed. Install it, or choose another credential '
        'store with --store.',
      );
    }
  }

  final DynamicLibrary _glib;
  final DynamicLibrary _library;

  T _with<T>(
    String schemaName,
    String account,
    T Function(
      Arena,
      Pointer<_Schema>,
      Pointer<Void> attributes,
      Pointer<Pointer<_Error>>,
    )
    action,
  ) => using((arena) {
    final name = 'account'.toNativeUtf8(allocator: arena);
    final schema = arena<_Schema>();
    (schema.cast<Uint8>())
        .asTypedList(sizeOf<_Schema>())
        .fillRange(0, sizeOf<_Schema>(), 0);
    schema.ref.name = schemaName.toNativeUtf8(allocator: arena);
    schema.ref.attributes[0].name = name;
    final table = _glib
        .lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Pointer<Void>),
          Pointer<Void> Function(Pointer<Void>, Pointer<Void>)
        >(
          'g_hash_table_new',
        )(_glib.lookup<Void>('g_str_hash'), _glib.lookup<Void>('g_str_equal'));
    final error = arena<Pointer<_Error>>()..value = nullptr;
    try {
      _glib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      >('g_hash_table_insert')(
        table,
        name,
        account.toNativeUtf8(allocator: arena),
      );
      final result = action(arena, schema, table, error);
      if (error.value != nullptr) {
        final message = error.value.ref.message.toDartString();
        _glib.lookupFunction<
          Void Function(Pointer<_Error>),
          void Function(Pointer<_Error>)
        >('g_error_free')(error.value);
        throw CliException(
          'The Linux keyring could not be used: $message. Unlock it, or choose '
          'another credential store with --store.',
        );
      }
      return result;
    } finally {
      _glib.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('g_hash_table_unref')(table);
    }
  });

  String? lookup(String schemaName, String account) => _with(
    schemaName,
    account,
    (arena, schema, attributes, error) {
      final found = _library
          .lookupFunction<
            Pointer<Utf8> Function(
              Pointer<_Schema>,
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Pointer<_Error>>,
            ),
            Pointer<Utf8> Function(
              Pointer<_Schema>,
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Pointer<_Error>>,
            )
          >('secret_password_lookupv_sync')(schema, attributes, nullptr, error);
      if (found == nullptr) return null;
      try {
        return found.toDartString();
      } finally {
        _library.lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('secret_password_free')(found);
      }
    },
  );

  void store(String schemaName, String account, String label, String value) =>
      _with(schemaName, account, (arena, schema, attributes, error) {
        _library.lookupFunction<
          Int32 Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<Pointer<_Error>>,
          ),
          int Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<Pointer<_Error>>,
          )
        >('secret_password_storev_sync')(
          schema,
          attributes,
          nullptr,
          label.toNativeUtf8(allocator: arena),
          value.toNativeUtf8(allocator: arena),
          nullptr,
          error,
        );
      });
}
