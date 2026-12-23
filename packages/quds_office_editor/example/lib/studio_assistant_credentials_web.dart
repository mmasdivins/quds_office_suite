import 'package:crispoffice_credentials/crispoffice_credentials.dart';

// The web assistant deliberately starts in session-only mode. It must not put
// an API key in localStorage, Cache Storage, SharedPreferences, or a document.
// A host with an unlocked encrypted vault may inject it into the settings store.
final _sessionCredentials = InMemorySecureStorage();

Future<T> withAssistantCredentialStorage<T>(
  Future<T> Function(SecureStorage storage) operation,
) => operation(_sessionCredentials);
