import 'package:quds_mail_core/quds_mail_core.dart';

import '../../configuration.dart';
import '../configuration.dart';
import 'provider.dart';

/// Creates a native SMTP submission provider over verified implicit TLS or
/// STARTTLS supporting `AUTH PLAIN`, `AUTH XOAUTH2`, and `AUTH OAUTHBEARER`.
MailSubmissionProvider createMailSmtpSubmissionProvider({
  required MailSmtpConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailTransportLimits limits = const MailTransportLimits(),
}) => NativeMailSmtpSubmissionProvider(
  configuration: configuration,
  credentialStore: credentialStore,
  limits: limits,
);
