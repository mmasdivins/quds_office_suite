part of 'provider.dart';

final class NativeEwsContactProvider implements EwsContactProvider {
  NativeEwsContactProvider(this.connection);

  final NativeMailEwsProvider connection;
  static const maxContacts = 5000;

  EwsSoap get _soap => connection._soap;

  MailResult<T> _invalidInput<T>() => const MailFailure(
    MailProblem(MailProblemCode.invalidInput, mutationMayHaveOccurred: false),
  );

  @override
  MailAccountId get account => connection.account;

  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) =>
      connection._run(lease, (client, operation) async {
        final result = <String, EwsContact>{};
        var offset = 0;
        while (true) {
          final page = _soap.contactPage(
            await operation.post(
              client,
              'FindItem',
              _soap.findContacts(offset: offset),
            ),
          );
          for (final contact in page.contacts) {
            result[contact.id!] = contact;
          }
          if (result.length > maxContacts) {
            throw const EwsException(MailProblemCode.quotaExceeded);
          }
          final next = page.next;
          if (next == null) break;
          if (next <= offset) {
            throw const EwsException(MailProblemCode.providerFailure);
          }
          offset = next;
        }
        return List.unmodifiable(
          result.values.toList()..sort(
            (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
          ),
        );
      });

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async {
    final text = query.trim();
    if (text.isEmpty || text.length > 255 || !_valid(text)) {
      return _invalidInput();
    }
    return connection._run(
      lease,
      (client, operation) async => _soap.resolvedNames(
        await operation.post(client, 'ResolveNames', _soap.resolveNames(text)),
      ),
    );
  }

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async {
    final entered = EwsContact(fields: fields);
    final contact = EwsContact(
      fields: {EwsContactField.fileAs: entered.label, ...entered.fields},
    );
    if (entered.label.isEmpty || !contact.fields.values.every(_valid)) {
      return _invalidInput();
    }
    return connection._run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'CreateItem',
        _soap.createContact(contact.fields),
        mutation: true,
      );
      final saved = _soap.contactMutation(xml, 'CreateItem');
      return EwsContact(
        id: saved.id,
        revision: saved.changeKey,
        fields: contact.fields,
      );
    });
  }

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async {
    final entered = EwsContact(fields: fields);
    final sorted = observed[EwsContactField.fileAs];
    // A sort name that someone chose in Outlook stays as it is.
    final wanted = EwsContact(
      fields: {
        EwsContactField.fileAs: ?(sorted == observed.label
            ? entered.label
            : sorted),
        ...entered.fields,
      },
    );
    if (!_identified(observed) ||
        entered.label.isEmpty ||
        !wanted.fields.values.every(_valid)) {
      return _invalidInput();
    }
    final changes = {
      for (final field in EwsContactField.values)
        if (observed[field] != wanted[field]) field: wanted[field],
    };
    if (changes.isEmpty) return MailSuccess(observed);
    return connection._run(lease, (client, operation) async {
      await _requireUnchanged(client, operation, observed);
      final xml = await operation.post(
        client,
        'UpdateItem',
        _soap.updateContact(observed.id!, observed.revision!, changes),
        mutation: true,
      );
      final saved = _soap.contactMutation(xml, 'UpdateItem');
      if (saved.id != observed.id) {
        throw const EwsException(MailProblemCode.conflict);
      }
      return EwsContact(
        id: saved.id,
        revision: saved.changeKey,
        fields: wanted.fields,
      );
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async {
    if (!_identified(observed)) return _invalidInput();
    return connection._run(lease, (client, operation) async {
      await _requireUnchanged(client, operation, observed);
      final xml = await operation.post(
        client,
        'DeleteItem',
        _soap.deleteItem(observed.id!, observed.revision!),
        mutation: true,
      );
      _soap.mutation(xml, 'DeleteItem');
      return MailUnit.value;
    });
  }

  /// Exchange does not check the change key of a deletion. Checking updates
  /// here too separates a conflict from an uncertain result.
  Future<void> _requireUnchanged(
    EwsHttpClient client,
    _Operation operation,
    EwsContact observed,
  ) async {
    final current = _soap.openedContact(
      await operation.post(client, 'GetItem', _soap.getContact(observed.id!)),
    );
    if (current?.id != observed.id || current?.revision != observed.revision) {
      throw const EwsException(MailProblemCode.conflict);
    }
  }

  bool _identified(EwsContact contact) =>
      contact.id != null &&
      contact.revision != null &&
      connection._validId(contact.id!) &&
      connection._validId(contact.revision!);

  static bool _valid(String value) =>
      value.length <= 1024 && !value.contains(RegExp(r'[\x00-\x1f\x7f￾￿]'));
}
