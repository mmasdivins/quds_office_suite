import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';
import 'calendar.dart';

/// NTLM means NTLMv2 over verified HTTPS. There is no NTLMv1 fallback.
/// Bearer tokens are acquired/refreshed by the host, including on-prem AD FS.
/// Negotiate supplies SPNEGO/Kerberos tokens via a host GSSAPI/SSPI callback
/// or stored Negotiate token over verified HTTPS.
enum MailEwsAuthentication { ntlm, basic, bearer, negotiate }

/// Host-provided SPNEGO/Kerberos token generator for HTTP `Negotiate` SSO.
typedef EwsNegotiateTokenProvider =
    Future<String?> Function(Uri endpoint, String? serverChallenge);

/// EWS schema versions, not claims about a server's product support lifecycle.
enum MailEwsServerVersion {
  exchange2013Sp1('Exchange2013_SP1'),
  exchange2016('Exchange2016');

  const MailEwsServerVersion(this.wireValue);
  final String wireValue;
}

/// Explicit on-premises connection settings. Passwords/tokens stay in the vault.
///
/// Use an administrator-supplied URL such as
/// `https://mail.example.com/EWS/Exchange.asmx`. No discovery or redirect can
/// silently change the host to which credentials are sent. Private DNS names
/// and IP addresses are supported with normal certificate/hostname validation.
final class MailEwsConfiguration {
  MailEwsConfiguration({
    required this.account,
    required this.endpoint,
    required this.username,
    required this.credential,
    this.domain = '',
    this.workstation = '',
    this.mailboxAddress,
    List<String> sharedMailboxes = const [],
    this.negotiateTokenProvider,
    this.verifyActiveSyncInactivityLock,
    this.activeSyncStateStore,
    MailEwsAuthentication? authentication,
    this.serverVersion = MailEwsServerVersion.exchange2013Sp1,
  }) : sharedMailboxes = List.unmodifiable(sharedMailboxes),
       authentication =
           authentication ??
           (isActiveSyncEndpoint(endpoint)
               ? MailEwsAuthentication.basic
               : MailEwsAuthentication.ntlm) {
    if (endpoint.scheme != 'https' ||
        !endpoint.hasAuthority ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.path.isEmpty ||
        endpoint.path == '/' ||
        endpoint.toString().length > 2048 ||
        !_validText(username, 1024) ||
        !_validText(domain, 255, empty: true) ||
        !_validText(workstation, 255, empty: true) ||
        credential.account != account ||
        !_validText(credential.key, 1024) ||
        (mailboxAddress != null && !validEwsAddress(mailboxAddress!)) ||
        sharedMailboxes.any((m) => !validEwsAddress(m)) ||
        (this.authentication == MailEwsAuthentication.basic &&
            username.contains(':'))) {
      throw ArgumentError('Invalid account-scoped HTTPS EWS configuration.');
    }
    // Reuse the existing strict DNS/IP and port validation, including IPv6.
    MailServerEndpoint(host: endpoint.host, port: endpoint.port);
    final decodedPath = endpoint.pathSegments.join('/');
    if (decodedPath.contains(RegExp(r'[\x00-\x1f\x7f\\]'))) {
      throw ArgumentError('Invalid EWS endpoint path.');
    }
  }

  final MailAccountId account;
  final Uri endpoint;
  final String username;
  final MailCredentialReference credential;
  final String domain;
  final String workstation;

  /// Optional mailbox SMTP address for explicitly delegated distinguished
  /// folders. Access still depends on Exchange permissions; no impersonation.
  final String? mailboxAddress;

  /// Additional delegated/shared mailbox SMTP addresses configured on this
  /// Exchange account for multi-mailbox and shared-calendar mounting.
  final List<String> sharedMailboxes;

  /// Optional host callback producing base64 SPNEGO/Kerberos tokens when
  /// [authentication] is [MailEwsAuthentication.negotiate].
  final EwsNegotiateTokenProvider? negotiateTokenProvider;
  final MailEwsAuthentication authentication;
  final MailEwsServerVersion serverVersion;

  /// Returns a configuration targeting an explicitly delegated [sharedAddress]
  /// while preserving endpoint, credentials, and authentication settings.
  MailEwsConfiguration forSharedMailbox(String sharedAddress) =>
      MailEwsConfiguration(
        account: account,
        endpoint: endpoint,
        username: username,
        credential: credential,
        domain: domain,
        workstation: workstation,
        mailboxAddress: sharedAddress.trim(),
        sharedMailboxes: sharedMailboxes,
        negotiateTokenProvider: negotiateTokenProvider,
        verifyActiveSyncInactivityLock: verifyActiveSyncInactivityLock,
        activeSyncStateStore: activeSyncStateStore,
        authentication: authentication,
        serverVersion: serverVersion,
      );

  /// Asks the host to verify the effective operating-system lock policy.
  final Future<bool> Function(Duration)? verifyActiveSyncInactivityLock;

  /// Optional host-owned persistent cache for non-secret ActiveSync state
  /// (provisioned PolicyKey and organizer SyncKey/item snapshots).
  final ActiveSyncStateStore? activeSyncStateStore;

  bool get usesActiveSync => isActiveSyncEndpoint(endpoint);

  static bool isActiveSyncEndpoint(Uri endpoint) =>
      endpoint.pathSegments
          .where((part) => part.isNotEmpty)
          .lastOrNull
          ?.toLowerCase() ==
      'microsoft-server-activesync';
}

bool _validText(String value, int maxLength, {bool empty = false}) =>
    (empty || value.isNotEmpty) &&
    value.length <= maxLength &&
    !value.contains(RegExp(r'[\x00-\x1f\x7f]'));

/// Deliberately conservative SMTP-address boundary for endpoint configuration
/// and submission. Display names, routing prefixes and header syntax belong in
/// separate fields; XML escaping alone is not mailbox validation.
bool validEwsAddress(String value) =>
    value.length <= 320 &&
    RegExp(
      r'^[^\s<>(),;:\\"\[\]\x00-\x1f\x7f@]+@[^\s<>(),;:\\"\[\]\x00-\x1f\x7f@]+$',
    ).hasMatch(value);

/// Per-operation budgets. A host decides when to retry or continue syncing.
final class MailEwsLimits {
  const MailEwsLimits({
    this.maxPageSize = 100,
    this.maxMailboxes = 1000,
    this.maxResponseBytes = 64 * 1024 * 1024,
    this.maxRequestBytes = 64 * 1024 * 1024,
    this.maxCredentialBytes = 16 * 1024,
    this.maxSyncStateBytes = 8192,
    this.maxHeaderBytes = 256 * 1024,
    this.maxXmlDepth = 64,
    this.maxXmlNodes = 100000,
    this.operationTimeout = const Duration(seconds: 30),
    this.cancellationPollInterval = const Duration(milliseconds: 25),
    this.retryAfter = const Duration(seconds: 5),
  });

  final int maxPageSize;
  final int maxMailboxes;
  final int maxResponseBytes;
  final int maxRequestBytes;
  final int maxCredentialBytes;
  final int maxSyncStateBytes;
  final int maxHeaderBytes;
  final int maxXmlDepth;
  final int maxXmlNodes;
  final Duration operationTimeout;
  final Duration cancellationPollInterval;
  final Duration retryAfter;

  void validate() {
    if (maxPageSize < 1 ||
        maxPageSize > 512 ||
        maxMailboxes < 1 ||
        maxMailboxes > 10000 ||
        maxResponseBytes < 1024 ||
        maxResponseBytes > 128 * 1024 * 1024 ||
        maxRequestBytes < 1024 ||
        maxRequestBytes > 128 * 1024 * 1024 ||
        maxCredentialBytes < 1 ||
        maxCredentialBytes > 64 * 1024 ||
        maxSyncStateBytes < 1 ||
        maxSyncStateBytes > 12000 ||
        maxHeaderBytes < 1 ||
        maxHeaderBytes > 1024 * 1024 ||
        maxXmlDepth < 8 ||
        maxXmlDepth > 128 ||
        maxXmlNodes < 16 ||
        maxXmlNodes > 1000000 ||
        operationTimeout <= Duration.zero ||
        operationTimeout > const Duration(minutes: 5) ||
        cancellationPollInterval <= Duration.zero ||
        cancellationPollInterval > const Duration(seconds: 1) ||
        retryAfter < Duration.zero) {
      throw ArgumentError('Invalid EWS transport limits.');
    }
  }
}

/// EWS mail and submission share account/vault ownership and lifecycle rules.
abstract interface class MailEwsProvider
    implements MailProvider, MailSubmissionProvider {}

/// Result of one long-lived push notification wait (e.g. ActiveSync Ping).
typedef MailPushNotification = ({
  bool hasChanges,
  List<String> changedFolderIds,
  int? recommendedHeartbeatSeconds,
});

/// Optional push notification port for providers that support instant change
/// notifications without polling (such as Exchange ActiveSync Ping).
abstract interface class MailFolderPushProvider {
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  });
}

/// Out-of-Office (Automatic Replies) activation state.
enum MailOofState { disabled, enabled, scheduled }

/// One Out-of-Office reply template.
typedef MailOofReply = ({bool enabled, String body, bool html});

/// Mailbox Out-of-Office settings (Web-safe model for Settings / OOF).
typedef MailOofSettings = ({
  MailOofState state,
  DateTime? startTime,
  DateTime? endTime,
  MailOofReply? internal,
  MailOofReply? externalKnown,
  MailOofReply? externalUnknown,
});

/// Optional Out-of-Office (Automatic Replies) provider port.
abstract interface class MailOofProvider {
  Future<MailResult<MailOofSettings>> getOutOfOffice({
    bool html = false,
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  });
}

/// Optional host-owned key/value cache for non-secret ActiveSync sync state
/// (provisioned PolicyKey + inactivity lock requirement, and incremental
/// organizer SyncKey/item snapshots). Passwords and secrets never pass through
/// this interface.
abstract interface class ActiveSyncStateStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Optional folder hierarchy management port (Create / Rename / Delete).
abstract interface class MailFolderManagementProvider {
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  });
}

/// Optional port for responding directly to meeting invitation emails
/// (ActiveSync MeetingResponse or EWS AcceptItem/TentativelyAcceptItem/DeclineItem).
abstract interface class MailMeetingResponder {
  Future<MailResult<String?>> respondToMeetingMessage(
    MailRemoteIdentity message,
    EwsMeetingResponse response, {
    required MailOperationLease lease,
  });
}

/// Optional port for server-assisted SmartReply / SmartForward so Exchange can
/// reuse original server-side bodies and attachments without re-uploading.
abstract interface class MailSmartComposeProvider {
  Future<MailSubmissionResult> sendSmartReplyOrForward({
    required bool forward,
    required MailRemoteIdentity source,
    required MailPreparedMessage message,
    required String attemptId,
    required MailOperationLease lease,
    bool replaceMime = false,
  });
}

/// Server-side inbox rule model (Exchange EWS `GetInboxRules` / Microsoft
/// Graph `messageRules`).
final class MailServerRule {
  MailServerRule({
    this.id,
    required this.displayName,
    this.enabled = true,
    this.sequence = 1,
    List<String> senderContains = const [],
    List<String> subjectContains = const [],
    this.moveToFolderId,
    this.markAsRead = false,
    this.stopProcessingRules = false,
  }) : senderContains = List.unmodifiable(senderContains),
       subjectContains = List.unmodifiable(subjectContains);

  final String? id;
  final String displayName;
  final bool enabled;
  final int sequence;
  final List<String> senderContains;
  final List<String> subjectContains;
  final String? moveToFolderId;
  final bool markAsRead;
  final bool stopProcessingRules;
}

/// Optional server-side Inbox Rules management port (Exchange EWS & Graph).
abstract interface class MailServerRulesProvider {
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  });

  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  });

  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  });
}

/// Optional Exchange Public Folders browsing port (`FindFolder` over
/// `publicfoldersroot` and `FindItem` header listing).
abstract interface class EwsPublicFolderProvider {
  Future<MailResult<List<MailMailbox>>> listPublicFolders({
    String? parentFolderId,
    required MailOperationLease lease,
  });

  Future<MailResult<MailHeaderPage>> fetchPublicFolderHeaders(
    MailMailboxId folder, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  });
}
