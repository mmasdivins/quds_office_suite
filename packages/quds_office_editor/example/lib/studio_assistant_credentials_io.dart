import 'package:crispoffice_credentials/crispoffice_credentials.dart';

import 'studio_credential_storage.dart';

/// Honor the application's selected OS store, custom keychain, unlocked
/// password vault, or session store. A locked/unavailable selection fails;
/// it never falls back to another backend or changes the user's selection.
Future<T> withAssistantCredentialStorage<T>(
  Future<T> Function(SecureStorage storage) operation,
) async {
  final manager = StudioCredentialStorage.instance;
  await manager.loadSelection();
  final revision = manager.revision;
  final storage = await manager.storage;
  return manager.withSelectionRevision(revision, () => operation(storage));
}
