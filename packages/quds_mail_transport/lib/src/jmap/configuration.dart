import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';
import '../ews/configuration.dart';

/// Authentication mode for JMAP (RFC 8620). Bearer tokens (API tokens or
/// OAuth2 access tokens) are preferred; Basic auth is supported for servers
/// configured with app passwords over verified HTTPS.
enum MailJmapAuthentication { bearer, basic }

/// Account-scoped HTTPS configuration for JMAP (RFC 8620 / RFC 8621).
final class MailJmapConfiguration {
  MailJmapConfiguration({
    required this.account,
    required this.sessionEndpoint,
    required this.username,
    required this.credential,
    this.authentication = MailJmapAuthentication.bearer,
    this.mailboxAddress,
  }) {
    if (sessionEndpoint.scheme != 'https' ||
        !sessionEndpoint.hasAuthority ||
        sessionEndpoint.userInfo.isNotEmpty ||
        sessionEndpoint.hasFragment ||
        sessionEndpoint.toString().length > 2048 ||
        username.isEmpty ||
        username.length > 1024 ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        (authentication == MailJmapAuthentication.basic &&
            username.contains(':')) ||
        credential.account != account ||
        credential.key.isEmpty ||
        credential.key.length > 1024 ||
        credential.key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid account-scoped HTTPS JMAP configuration.');
    }
    MailServerEndpoint(
      host: sessionEndpoint.host,
      port: sessionEndpoint.hasPort ? sessionEndpoint.port : 443,
    );
  }

  final MailAccountId account;

  /// Explicit HTTPS JMAP session URL (e.g. `https://api.fastmail.com/jmap/session`
  /// or `https://mail.example.com/.well-known/jmap`).
  final Uri sessionEndpoint;
  final String username;
  final MailCredentialReference credential;
  final MailJmapAuthentication authentication;
  final String? mailboxAddress;
}

/// Bounded operational limits for JMAP requests.
final class MailJmapLimits {
  const MailJmapLimits({
    this.maxPageSize = 100,
    this.maxMailboxes = 1000,
    this.maxResponseBytes = 48 * 1024 * 1024,
    this.maxRequestBytes = 48 * 1024 * 1024,
    this.maxCredentialBytes = 16 * 1024,
    this.operationTimeout = const Duration(seconds: 30),
    this.cancellationPollInterval = const Duration(milliseconds: 25),
    this.retryAfter = const Duration(seconds: 5),
  });

  final int maxPageSize;
  final int maxMailboxes;
  final int maxResponseBytes;
  final int maxRequestBytes;
  final int maxCredentialBytes;
  final Duration operationTimeout;
  final Duration cancellationPollInterval;
  final Duration retryAfter;

  void validate() {
    if (maxPageSize < 1 ||
        maxPageSize > 500 ||
        maxMailboxes < 1 ||
        maxMailboxes > 10000 ||
        maxResponseBytes < 1024 ||
        maxResponseBytes > 128 * 1024 * 1024 ||
        maxRequestBytes < 1024 ||
        maxRequestBytes > 128 * 1024 * 1024 ||
        maxCredentialBytes < 1 ||
        maxCredentialBytes > 64 * 1024 ||
        operationTimeout <= Duration.zero ||
        operationTimeout > const Duration(minutes: 5) ||
        cancellationPollInterval <= Duration.zero ||
        cancellationPollInterval > const Duration(seconds: 1) ||
        retryAfter < Duration.zero) {
      throw ArgumentError('Invalid JMAP transport limits.');
    }
  }
}

/// Full JMAP Mail provider port (RFC 8620/8621).
abstract interface class MailJmapProvider
    implements
        MailProvider,
        MailSubmissionProvider,
        MailFolderManagementProvider,
        MailFolderPushProvider,
        MailProviderSearch {}
