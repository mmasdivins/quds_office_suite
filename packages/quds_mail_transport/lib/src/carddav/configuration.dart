import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';

/// Explicit HTTPS CardDAV account configuration. Secrets stay in the host vault.
final class CardDavConfiguration {
  CardDavConfiguration({
    required this.account,
    required this.endpoint,
    required this.username,
    required this.credential,
  }) {
    if (endpoint.scheme != 'https' ||
        !endpoint.hasAuthority ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.toString().length > 2048 ||
        username.isEmpty ||
        username.length > 1024 ||
        username.contains(':') ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        credential.account != account ||
        credential.key.isEmpty ||
        credential.key.length > 1024) {
      throw ArgumentError(
        'Invalid account-scoped HTTPS CardDAV configuration.',
      );
    }
    MailServerEndpoint(host: endpoint.host, port: endpoint.port);
  }

  final MailAccountId account;
  final Uri endpoint;
  final String username;
  final MailCredentialReference credential;
}

/// Bounded per-operation limits for CardDAV requests.
final class CardDavLimits {
  const CardDavLimits({
    this.maxContacts = 5000,
    this.maxResponseBytes = 32 * 1024 * 1024,
    this.maxCredentialBytes = 16 * 1024,
    this.operationTimeout = const Duration(seconds: 30),
    this.cancellationPollInterval = const Duration(milliseconds: 25),
  });

  final int maxContacts;
  final int maxResponseBytes;
  final int maxCredentialBytes;
  final Duration operationTimeout;
  final Duration cancellationPollInterval;

  void validate() {
    if (maxContacts < 1 ||
        maxContacts > 50000 ||
        maxResponseBytes < 1024 ||
        maxResponseBytes > 128 * 1024 * 1024 ||
        maxCredentialBytes < 1 ||
        maxCredentialBytes > 64 * 1024 ||
        operationTimeout <= Duration.zero ||
        operationTimeout > const Duration(minutes: 5) ||
        cancellationPollInterval <= Duration.zero) {
      throw ArgumentError('Invalid CardDAV limits.');
    }
  }
}
