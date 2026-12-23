import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';

/// Account-scoped POP3 configuration (RFC 1939 + RFC 2595 STLS / implicit TLS).
final class MailPop3Configuration {
  MailPop3Configuration({
    required this.account,
    required this.endpoint,
    required this.username,
    required this.credential,
  }) {
    if (username.isEmpty ||
        username.length > 1024 ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        credential.account != account ||
        credential.key.isEmpty ||
        credential.key.length > 1024 ||
        credential.key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid account-scoped POP3 configuration.');
    }
  }

  final MailAccountId account;
  final MailServerEndpoint endpoint;
  final String username;
  final MailCredentialReference credential;
}
