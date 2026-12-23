import 'dart:async';

import 'package:quds_mail_core/quds_mail_core.dart';

/// Work and logical-byte limits, independent of filesystem/browser quotas.
final class MailStoreLimits {
  const MailStoreLimits({
    this.maxBlobBytes = 160 * 1024 * 1024,
    this.maxTransactionBlobBytes = 320 * 1024 * 1024,
    this.maxMetadataCodeUnits = 2 * 1024 * 1024,
    this.maxAccountBytes = 1024 * 1024 * 1024,
    this.maxMessagesPerAccount = 100000,
    this.maxIndexCodeUnits = 65536,
    this.maxQueryCodeUnits = 256,
    this.maxQueryTerms = 16,
    this.maxPageSize = 1000,
    this.maxSearchResults = 200,
  });

  final int maxBlobBytes;
  final int maxTransactionBlobBytes;
  final int maxMetadataCodeUnits;
  final int maxAccountBytes;
  final int maxMessagesPerAccount;
  final int maxIndexCodeUnits;
  final int maxQueryCodeUnits;
  final int maxQueryTerms;
  final int maxPageSize;
  final int maxSearchResults;

  bool get isValid =>
      maxBlobBytes > 0 &&
      maxTransactionBlobBytes >= maxBlobBytes &&
      maxMetadataCodeUnits > 0 &&
      maxAccountBytes > 0 &&
      maxMessagesPerAccount > 0 &&
      maxIndexCodeUnits > 0 &&
      maxQueryCodeUnits > 0 &&
      maxQueryTerms > 0 &&
      maxPageSize > 0 &&
      maxSearchResults > 0;
}

/// Retention controls for complete messages in one account's offline cache.
final class MailCachePolicy {
  const MailCachePolicy({
    required this.maxMessages,
    required this.maxBytes,
    this.retainBodies = true,
    this.automaticDownload = true,
  });

  final bool retainBodies;
  final bool automaticDownload;
  final int maxMessages;
  final int maxBytes;
}

/// Overrides automatic body downloads for one folder. Account storage switches
/// and quotas still apply. The date window refers to the message's sent date.
enum MailFolderOfflinePolicy {
  accountDefault(null),
  manual(null),
  days30(30),
  days90(90),
  days365(365),
  allDates(null);

  const MailFolderOfflinePolicy(this.maxAgeDays);
  final int? maxAgeDays;
}

/// Complete local bodies among the headers in the saved folder list.
typedef MailFolderOfflineCoverage = ({int headers, int readable});

/// Logical bytes attributable to the cache. SQLite pages and other account
/// data (including drafts and the Outbox) are outside this figure.
final class MailCacheUsage {
  const MailCacheUsage({
    required this.messages,
    required this.bytes,
    required this.attachmentIndexBytes,
  });

  final int messages;
  final int bytes;
  final int attachmentIndexBytes;
}

enum MailStoredAccountState { active, loggedOut, removed }

/// Non-secret route observed during a successful foreground connection.
/// This is a local access directory, not an authentication or reconnect record.
/// The host owns [id] and verifies it against its existing draft namespace.
final class MailLocalAccountRecord {
  const MailLocalAccountRecord({
    required this.id,
    required this.provider,
    required this.endpoint,
    required this.login,
    required this.sender,
    required this.lastConnectedAt,
    this.revision = 0,
  });

  final String id;
  final MailProviderKind provider;
  final String endpoint;
  final String login;
  final String sender;
  final DateTime lastConnectedAt;

  /// Monotonic connection revision, independent of wall-clock precision.
  final int revision;

  bool get isValid {
    bool text(String value, int limit) =>
        value.isNotEmpty &&
        value.length <= limit &&
        value == value.trim() &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
    final uri = Uri.tryParse(endpoint);
    return text(id, 1024) &&
        text(endpoint, 4096) &&
        text(login, 4096) &&
        text(sender, 320) &&
        RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(sender) &&
        lastConnectedAt.millisecondsSinceEpoch >= 0 &&
        revision >= 0 &&
        revision <= 9007199254740991 &&
        uri != null &&
        uri.hasAuthority &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.toString() == endpoint &&
        switch (provider) {
          MailProviderKind.imap =>
            (uri.scheme == 'imap' || uri.scheme == 'imaps') && uri.path.isEmpty,
          MailProviderKind.pop3 =>
            (uri.scheme == 'pop3' || uri.scheme == 'pop3s') && uri.path.isEmpty,
          MailProviderKind.ews ||
          MailProviderKind.gmail ||
          MailProviderKind.graph ||
          MailProviderKind.jmap => uri.scheme == 'https',
          _ => false,
        };
  }

  bool hasSameIdentity(MailLocalAccountRecord other) =>
      id == other.id &&
      provider == other.provider &&
      endpoint == other.endpoint &&
      login == other.login &&
      sender == other.sender;

  @override
  String toString() => 'MailLocalAccountRecord(redacted)';
}

/// Configuration contains an opaque vault reference, never a password/token.
final class MailStoreAccount {
  const MailStoreAccount({
    required this.id,
    required this.provider,
    required this.displayName,
    this.credentialReference,
    this.state = MailStoredAccountState.active,
  });

  final MailAccountId id;
  final MailProviderKind provider;
  final String displayName;
  final String? credentialReference;
  final MailStoredAccountState state;
}

/// Metadata for one retained foreground mailbox window. This is a dated local
/// observation of loaded headers, not an authoritative synchronized mailbox.
/// A true [hasMore] means the provider offered additional headers at capture.
final class MailCachedMailboxSummary {
  const MailCachedMailboxSummary({
    required this.mailbox,
    required this.revision,
    required this.capturedAt,
    required this.headerCount,
    required this.hasMore,
  });

  final MailMailbox mailbox;
  final int revision;
  final DateTime capturedAt;
  final int headerCount;
  final bool hasMore;
}

/// An ordered, bounded window retained after successful foreground browsing.
/// Body availability is independent: loadCachedMessage may still return null.
/// Provider synchronization cursors and authoritative memberships are separate.
final class MailCachedMailboxView {
  MailCachedMailboxView({
    required this.mailbox,
    required this.revision,
    required this.capturedAt,
    required List<MailHeaderRecord> headers,
    required this.hasMore,
  }) : headers = List.unmodifiable(headers);

  final MailMailbox mailbox;
  final int revision;
  final DateTime capturedAt;
  final List<MailHeaderRecord> headers;
  final bool hasMore;

  MailCachedMailboxSummary get summary => MailCachedMailboxSummary(
    mailbox: mailbox,
    revision: revision,
    capturedAt: capturedAt,
    headerCount: headers.length,
    hasMore: hasMore,
  );
}

/// The most recent successfully committed synchronization page for a mailbox.
/// [hasMore] describes that page's provider continuation, not whether the server
/// has changed since [updatedAt]. [headerCount] counts retained authoritative
/// memberships, independently of foreground browse windows and body caching.
final class MailMailboxSyncSummary {
  const MailMailboxSyncSummary({
    required this.mailbox,
    required this.revision,
    required this.updatedAt,
    required this.hasMore,
    required this.headerCount,
  });

  final MailMailbox mailbox;
  final int revision;
  final DateTime updatedAt;
  final bool hasMore;
  final int headerCount;
}

/// One transactionally consistent page of synchronized headers and checkpoint
/// metadata. Headers use stable local-message-ID ascending order; dates and
/// other presentation sorting may be applied by the host to a loaded page.
///
/// [hasMoreHeaders] describes local pagination, separately from the provider's
/// continuation in [hasMore]. Neither field promises cached body availability.
final class MailMailboxSyncSnapshot {
  MailMailboxSyncSnapshot({
    required this.summary,
    required List<MailHeaderRecord> headers,
    required this.offset,
    required this.hasMoreHeaders,
  }) : headers = List.unmodifiable(headers);

  final MailMailboxSyncSummary summary;
  final List<MailHeaderRecord> headers;
  final int offset;
  final bool hasMoreHeaders;

  MailMailbox get mailbox => summary.mailbox;
  int get revision => summary.revision;
  DateTime get updatedAt => summary.updatedAt;
  bool get hasMore => summary.hasMore;
  int get headerCount => summary.headerCount;
}

/// A persisted explicit download request in a synchronized folder.
final class MailOfflineDownloadRequest {
  MailOfflineDownloadRequest({
    required this.id,
    required this.mailbox,
    required List<MailMessageId> messages,
  }) : messages = List.unmodifiable(messages);

  final int id;
  final MailMailboxId mailbox;
  final List<MailMessageId> messages;
}

/// The result of one bounded local mailbox-cache cleanup transaction.
/// [hasMore] reports more eligible work; editor-pinned bodies are reported by
/// [retainedBodies] instead, so repeating cleanup never loops on protected data.
final class MailCacheCleanupReport {
  const MailCacheCleanupReport({
    required this.removedViews,
    required this.evictedBodies,
    required this.removedHeaders,
    required this.retainedBodies,
    required this.hasMore,
  });

  final int removedViews;
  final int evictedBodies;
  final int removedHeaders;
  final int retainedBodies;
  final bool hasMore;
}

/// A draft's metadata and revision without its body or attachment payloads.
/// Opening the draft separately verifies and loads its retained blob bytes.
final class MailDraftSummary {
  const MailDraftSummary({
    required this.id,
    required this.account,
    required this.revision,
    required this.envelope,
    required this.attachmentCount,
    this.editorState,
  });

  final String id;
  final MailAccountId account;
  final int revision;
  final MailEnvelope envelope;
  final int attachmentCount;
  final MailDraftEditorState? editorState;
}

/// A bounded, stable-ID-ordered metadata page. A continuation explicitly
/// exposes additional drafts instead of presenting a truncated catalog.
final class MailDraftPage {
  MailDraftPage({required List<MailDraftSummary> drafts, this.nextAfterId})
    : drafts = List.unmodifiable(drafts);

  final List<MailDraftSummary> drafts;
  final String? nextAfterId;
}

final class MailSearchHit {
  const MailSearchHit({
    required this.header,
    required this.preview,
    required this.rank,
  });
  final MailHeaderRecord header;
  final String preview;
  final double rank;
}

enum MailPendingState { queued, applying, applied, reconcile, cancelled }

/// Durable remote intent. Reconciliation never automatically retries a command.
final class MailPendingOperation {
  const MailPendingOperation({
    required this.operation,
    required this.revision,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
  });
  final MailOperation operation;
  final int revision;
  final MailPendingState state;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// A local snapshot remains pinned until the owning editor explicitly releases it.
final class MailBlobPin {
  const MailBlobPin({
    required this.account,
    required this.id,
    required this.hash,
  });
  final MailAccountId account;
  final String id;
  final String hash;
}

/// Durable intent for a host-owned vault deletion, acknowledged after it succeeds.
final class MailCredentialCleanup {
  const MailCredentialCleanup({required this.account, required this.reference});
  final MailAccountId account;
  final String reference;
}

/// Fault injection is optional, content-free, and never used to emulate success.
enum MailStoreCheckpoint {
  migrationCreated,
  afterSyncRecords,
  beforeSyncCursor,
  afterDraftBlobs,
  afterOutboxWrite,
  beforeCommit,
}

typedef MailStoreFaultInjector =
    FutureOr<void> Function(MailStoreCheckpoint checkpoint);
