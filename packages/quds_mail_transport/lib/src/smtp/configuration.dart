import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';

/// Account-scoped SMTP submission configuration (RFC 5321 / 6409).
/// Supports implicit TLS (port 465) and verified STARTTLS (port 587) with
/// password (`AUTH PLAIN`), `XOAUTH2`, or `OAUTHBEARER` credentials.
final class MailSmtpConfiguration {
  MailSmtpConfiguration({
    required this.account,
    required this.endpoint,
    required this.username,
    required this.credential,
    this.authentication = MailImapAuthentication.password,
    this.ehloDomain = 'crispoffice.local',
  }) {
    if (username.isEmpty ||
        username.length > 1024 ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        credential.account != account ||
        credential.key.isEmpty ||
        credential.key.length > 1024 ||
        credential.key.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        ehloDomain.isEmpty ||
        ehloDomain.contains(RegExp(r'[\s\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid account-scoped SMTP configuration.');
    }
  }

  final MailAccountId account;
  final MailServerEndpoint endpoint;
  final String username;
  final MailCredentialReference credential;
  final MailImapAuthentication authentication;
  final String ehloDomain;
}
