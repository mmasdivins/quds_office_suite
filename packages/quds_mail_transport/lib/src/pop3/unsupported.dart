import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import '../configuration.dart';
import 'configuration.dart';

/// Web fallback: browser builds cannot open raw POP3 TCP sockets.
MailProvider createMailPop3Provider({
  required MailPop3Configuration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailTransportLimits limits = const MailTransportLimits(),
}) {
  limits.validate();
  return _UnsupportedPop3Provider(configuration.account);
}

final class _UnsupportedPop3Provider implements MailProvider {
  const _UnsupportedPop3Provider(this.account);

  @override
  final MailAccountId account;

  static const _unsupported = MailFailure<Never>(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => _unsupported;
}
