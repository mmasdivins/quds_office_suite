import 'package:quds_mail_core/quds_mail_core.dart';

import '../ews/contacts.dart';
import 'configuration.dart';

/// Web fallback: browsers cannot open direct CardDAV sockets without CORS.
EwsContactProvider createCardDavContactProvider({
  required CardDavConfiguration configuration,
  required MailCredentialStore credentialStore,
  CardDavLimits limits = const CardDavLimits(),
}) {
  limits.validate();
  return _UnsupportedCardDavContactProvider(configuration.account);
}

final class _UnsupportedCardDavContactProvider implements EwsContactProvider {
  const _UnsupportedCardDavContactProvider(this.account);

  @override
  final MailAccountId account;

  MailResult<T> _unsupported<T>() => const MailFailure(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async => _unsupported();
}
