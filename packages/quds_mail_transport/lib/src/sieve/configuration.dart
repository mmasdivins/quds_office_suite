import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';
import '../ews/configuration.dart';

/// Account-scoped ManageSieve configuration (RFC 5804, default port 4190).
final class MailSieveConfiguration {
  MailSieveConfiguration({
    required this.account,
    required this.endpoint,
    required this.username,
    required this.credential,
    this.authentication = MailImapAuthentication.password,
  }) {
    if (username.isEmpty ||
        username.length > 1024 ||
        username.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        credential.account != account ||
        credential.key.isEmpty ||
        credential.key.length > 1024 ||
        credential.key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid account-scoped ManageSieve configuration.');
    }
  }

  final MailAccountId account;
  final MailServerEndpoint endpoint;
  final String username;
  final MailCredentialReference credential;
  final MailImapAuthentication authentication;
}

/// One Sieve script stored on a ManageSieve server (RFC 5804).
final class MailSieveScript {
  const MailSieveScript({
    required this.name,
    this.active = false,
    this.content,
  });

  final String name;
  final bool active;
  final String? content;
}

/// ManageSieve (RFC 5804) client supporting script management AND
/// [MailServerRulesProvider] translation to/from RFC 5228 Sieve scripts.
abstract interface class MailSieveClient implements MailServerRulesProvider {
  MailAccountId get account;

  Future<MailResult<List<MailSieveScript>>> listScripts({
    required MailOperationLease lease,
  });

  Future<MailResult<String>> getScript(
    String name, {
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> putScript(
    String name,
    String content, {
    bool activate = false,
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> setActiveScript(
    String? name, {
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> deleteScript(
    String name, {
    required MailOperationLease lease,
  });
}
