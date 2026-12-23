part of 'cli.dart';

Future<T> _withContacts<T>(
  _Context context,
  String? accountQuery,
  Future<T> Function(EwsContactProvider provider, MailAccountSession session)
  action,
) async {
  final catalog = await context.catalog;
  final account = await catalog.findForService(accountQuery, 'contacts');
  final refresh = await catalog.refreshToken(account);
  final conn = context.connectContacts(
    account,
    refreshToken: refresh,
    saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
  );
  try {
    return await action(conn.provider, conn.session);
  } finally {
    conn.close();
  }
}

Map<String, Object?> _contactJson(EwsContact contact) => {
  'id': ?contact.id,
  'revision': ?contact.revision,
  'label': contact.label,
  'emails': contact.emails,
  'fields': {
    for (final entry in contact.fields.entries) entry.key.name: entry.value,
  },
};

final class _ContactsList extends _Command {
  _ContactsList(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('limit', defaultsTo: '100', help: 'Maximum contacts shown.');
  }
  @override
  final name = 'list';
  @override
  final description =
      'List contacts from an Exchange, CardDAV, Graph, or Google account.';

  @override
  Future<void> run() =>
      _withContacts(context, option('account'), (provider, session) async {
        final limit = int.tryParse(option('limit') ?? '100') ?? 100;
        final contacts = _mailValue(await provider.contacts(session.begin()));
        final shown = contacts.take(limit.clamp(1, 2000)).toList();
        if (asJson) {
          return context.json([for (final c in shown) _contactJson(c)]);
        }
        if (shown.isEmpty) {
          context.out.writeln('No contacts found.');
          return;
        }
        for (final c in shown) {
          final email = c.emails.firstOrNull ?? '';
          final id = c.id == null ? '' : '  [${c.id}]';
          context.out.writeln('${c.label}  <$email>$id');
        }
      });
}

final class _ContactsSearch extends _Command {
  _ContactsSearch(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'search';
  @override
  final description = 'Search directory or addressbook contacts.';

  @override
  Future<void> run() =>
      _withContacts(context, option('account'), (provider, session) async {
        final query = onlyArgument;
        final matches = _mailValue(
          await provider.searchDirectory(query, session.begin()),
        );
        if (asJson) {
          return context.json([for (final c in matches) _contactJson(c)]);
        }
        if (matches.isEmpty) {
          context.out.writeln('No contacts match "$query".');
          return;
        }
        for (final c in matches) {
          context.out.writeln('${c.label}  <${c.emails.firstOrNull ?? ''}>');
        }
      });
}

final class _ContactsAdd extends _Command {
  _ContactsAdd(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('name', help: 'Display name.')
      ..addOption('email', help: 'Primary email address.')
      ..addOption('phone', help: 'Mobile phone number.')
      ..addOption('company', help: 'Company / organization.');
  }
  @override
  final name = 'add';
  @override
  final description = 'Create a new contact.';

  @override
  Future<void> run() =>
      _withContacts(context, option('account'), (provider, session) async {
        final fields = <EwsContactField, String>{
          if (option('name') case final v? when v.trim().isNotEmpty)
            EwsContactField.displayName: v.trim(),
          if (option('email') case final v? when v.trim().isNotEmpty)
            EwsContactField.email1: v.trim(),
          if (option('phone') case final v? when v.trim().isNotEmpty)
            EwsContactField.mobilePhone: v.trim(),
          if (option('company') case final v? when v.trim().isNotEmpty)
            EwsContactField.company: v.trim(),
        };
        if (fields.isEmpty) {
          usageException(
            'Provide at least one of --name, --email, --phone, or --company.',
          );
        }
        final created = _mailValue(
          await provider.createContact(fields, session.begin()),
          write: true,
        );
        if (asJson) return context.json(_contactJson(created));
        context.out.writeln(
          'Created contact ${created.label} [${created.id ?? ''}].',
        );
      });
}

final class _ContactsDelete extends _Command {
  _ContactsDelete(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'delete';
  @override
  final description = 'Delete a contact by ID.';

  @override
  Future<void> run() =>
      _withContacts(context, option('account'), (provider, session) async {
        final wanted = onlyArgument;
        final list = _mailValue(await provider.contacts(session.begin()));
        final match = list.where((c) => c.id == wanted).firstOrNull;
        if (match == null) {
          throw CliException('No contact with ID "$wanted" found.');
        }
        _mailValue(
          await provider.deleteContact(match, session.begin()),
          write: true,
        );
        if (asJson) return context.json({'deleted': wanted});
        context.out.writeln('Deleted contact ${match.label}.');
      });
}
