/// A failure whose message is safe to print. It never contains a secret.
final class CliException implements Exception {
  const CliException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class SecretStore {
  Future<String?> read(String key);

  /// Applies all changes in one replacement. A null value deletes the key.
  Future<void> update(Map<String, String?> changes);
}

/// Holds one account for a single command. Nothing is written to disk.
final class MemorySecretStore implements SecretStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> update(Map<String, String?> changes) async {
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null ? _values.remove(key) : _values[key] = value;
    }
  }
}
