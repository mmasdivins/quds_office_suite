import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';
import 'configuration.dart';

/// Web fallback: browser builds cannot open raw SMTP sockets.
MailSubmissionProvider createMailSmtpSubmissionProvider({
  required MailSmtpConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailTransportLimits limits = const MailTransportLimits(),
}) {
  limits.validate();
  return _UnsupportedSmtpSubmissionProvider(configuration.account);
}

final class _UnsupportedSmtpSubmissionProvider
    implements MailSubmissionProvider {
  const _UnsupportedSmtpSubmissionProvider(this.account);

  @override
  final MailAccountId account;

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async => MailSubmissionResult(
    attemptId: attemptId,
    outcome: MailSubmissionOutcome.rejected,
    problem: const MailProblem(MailProblemCode.unsupported),
  );
}
