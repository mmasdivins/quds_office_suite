import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';
import '../ews/configuration.dart';
import 'configuration.dart';

/// Web fallback: browser builds cannot open raw ManageSieve TCP sockets.
MailSieveClient createMailSieveClient({
  required MailSieveConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailTransportLimits limits = const MailTransportLimits(),
}) {
  limits.validate();
  return _UnsupportedSieveClient(configuration.account);
}

final class _UnsupportedSieveClient implements MailSieveClient {
  const _UnsupportedSieveClient(this.account);

  @override
  final MailAccountId account;

  static const _unsupported = MailFailure<Never>(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<List<MailSieveScript>>> listScripts({
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<String>> getScript(
    String name, {
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> putScript(
    String name,
    String content, {
    bool activate = false,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> setActiveScript(
    String? name, {
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> deleteScript(
    String name, {
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) async => _unsupported;
}
