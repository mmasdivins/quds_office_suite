import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

typedef StudioContactProviderFactory =
    EwsContactProvider Function(
      MailEwsConfiguration configuration,
      MailCredentialStore credentials,
    );

EwsContactProvider createStudioContactProvider(
  MailEwsConfiguration configuration,
  MailCredentialStore credentials,
) => createEwsContactProvider(
  configuration: configuration,
  credentialStore: credentials,
);

/// Grows when a contact was changed here, so that open mailboxes read their
/// suggestions again.
int studioContactsRevision = 0;

/// The contacts and the directory of one signed-in mailbox as recipient
/// suggestions. Nothing is stored.
final class StudioContactSuggestions {
  StudioContactSuggestions(this._provider, this._session);

  final EwsContactProvider _provider;
  final MailAccountSession _session;
  Future<List<MailRecentCorrespondent>>? _contacts;
  int _revision = 0;
  Future<void> _queue = Future.value();
  final _found = <String, List<MailAddress>>{};

  /// The connection runs one request at a time.
  Future<MailResult<List<EwsContact>>> _run(
    Future<MailResult<List<EwsContact>>> Function(MailOperationLease) action,
  ) {
    final result = _queue.then((_) => action(_session.begin()));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  static Iterable<MailAddress> _addresses(EwsContact contact) => [
    for (final email in contact.emails)
      MailAddress(email, displayName: contact.label),
  ];

  /// Undated, so that people from recent mail are offered first.
  Future<List<MailRecentCorrespondent>> contacts() {
    if (_revision != studioContactsRevision) _contacts = null;
    _revision = studioContactsRevision;
    return _contacts ??= _readContacts();
  }

  Future<List<MailRecentCorrespondent>> _readContacts() async {
    try {
      if (await _run(_provider.contacts) case MailSuccess(:final value)) {
        return [
          for (final contact in value)
            for (final address in _addresses(contact))
              MailRecentCorrespondent(address, null),
        ];
      }
    } on Object {
      // Suggestions are optional.
    }
    _contacts = null;
    return const [];
  }

  Future<List<MailAddress>> searchDirectory(String query) async {
    final key = query.trim().toLowerCase();
    if (_found[key] case final known?) return known;
    if (_session.isDisposed) return const [];
    final result = await _run((lease) => _provider.searchDirectory(key, lease));
    if (result case MailSuccess(:final value)) {
      if (_found.length >= 100) _found.clear();
      return _found[key] = [for (final person in value) ..._addresses(person)];
    }
    return const [];
  }
}
