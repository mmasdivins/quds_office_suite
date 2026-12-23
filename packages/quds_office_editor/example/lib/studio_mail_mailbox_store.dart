import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';

import 'studio_ocr_model.dart';

/// Background copies accept every message that can be opened, so a click never
/// has to wait for a download that could have happened before.
const studioMailBackgroundBodyBudget = MailReadBudget();

abstract interface class StudioMailAttachmentOcrStore {
  Future<bool> loadAttachmentOcrEnabled();
  Future<void> saveCachePolicyWithOcr(MailCachePolicy policy, bool enabled);
  ValueListenable<StudioMailOcrScan?> get attachmentOcrScan;
  bool startAttachmentOcrScan();
  void cancelAttachmentOcr();
}

enum StudioMailOcrScanState { running, complete, stopped, failed }

typedef StudioMailOcrScan = ({
  StudioMailOcrScanState state,
  int messages,
  int indexed,
  int withoutText,
});

/// Account-owned controls for the cache that the message reader and sync share.
abstract interface class StudioMailCacheManagerStore {
  Future<MailCachePolicy> loadCachePolicy();
  Future<MailCacheUsage> loadCacheUsage();
  Future<void> saveCachePolicy(MailCachePolicy policy);
  Future<int> evictCachedBodies();
}

/// Optional per-folder rules shared by the connected and offline readers.
abstract interface class StudioMailFolderOfflineStore {
  Future<MailFolderOfflinePolicy> loadFolderOfflinePolicy(
    MailMailboxId mailbox,
  );
  Future<MailFolderOfflineCoverage> loadFolderOfflineCoverage(
    MailMailboxId mailbox,
  );
  Future<void> saveFolderOfflineSettings(
    MailCachePolicy accountPolicy,
    MailMailboxId mailbox,
    MailFolderOfflinePolicy folderPolicy, {
    bool? attachmentOcr,
  });
}

abstract interface class StudioMailOfflineScanStore {
  Future<List<MailMailboxId>> listAutomaticOfflineFolders();
  Future<int> loadOfflineScanOffset(MailMailboxId mailbox);
  Future<void> saveOfflineScanOffset(
    MailMailboxId mailbox,
    int offset, {
    required MailFolderOfflinePolicy expectedRule,
    required MailOperationLease lease,
  });
}

abstract interface class StudioMailOfflineDownloadStore
    implements StudioMailMailboxStore {
  Future<MailOfflineDownloadRequest?> readOfflineDownload();
  Future<MailOfflineDownloadRequest> enqueueOfflineDownload(
    MailMailboxId mailbox,
    List<MailMessageId> messages, {
    required MailOperationLease lease,
  });
  Future<List<MailHeaderRecord>> resolveOfflineDownload(
    MailOfflineDownloadRequest request, {
    required MailOperationLease lease,
  });
  Future<void> removeOfflineDownload(
    MailOfflineDownloadRequest request, {
    required MailOperationLease lease,
  });

  @override
  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    required MailOperationLease lease,
    MailOfflineDownloadRequest? offlineDownload,
  });
}

/// Optional mailbox access through the already-owned local draft repository.
/// The enclosing draft store retains sole responsibility for closing it.
abstract interface class StudioMailMailboxStoreOwner {
  StudioMailMailboxStore get mailboxStore;
}

/// Optional live repository views. Hosts that supply an in-memory store can
/// continue to expose one-shot reads through [StudioMailMailboxStore].
abstract interface class StudioMailMailboxWatchStore {
  Stream<MailResult<List<MailCachedMailboxSummary>>> watchViews();
  Stream<MailResult<MailCachedMailboxView?>> watchView(MailMailboxId mailbox);
}

/// Optional bounded discovery over all retained headers in this account.
/// The existing draft owner serializes reads and retains its exclusive lease.
abstract interface class StudioMailCachedHeaderSearchStore {
  MailAccountId get account;
  Future<MailCachedHeaderSearchPage> searchCachedHeaders(
    String query, {
    MailCachedHeaderSearchCursor? cursor,
    int limit = 100,
    int scanLimit = 500,
  });
}

abstract interface class StudioMailRecentRecipientsStore {
  Future<List<MailRecentCorrespondent>> recentCorrespondents({
    required List<MailMailboxId> sentMailboxes,
    required List<MailMailboxId> excludedMailboxes,
    required List<MailMailboxId> prioritizedMailboxes,
  });
}

typedef StudioMailRecentRecipientLoader =
    Future<List<MailRecentCorrespondent>> Function();

bool studioMailExcludedRecentRecipientFolder(String name) => const {
  'drafts',
  'entwürfe',
  'مسودات',
  'المسودات',
  'junk',
  'junk email',
  'spam',
  'unerwünscht',
  'junk-e-mail',
  'البريد العشوائي',
  'trash',
  'deleted items',
  'gelöschte elemente',
  'papierkorb',
  'العناصر المحذوفة',
}.contains(name.trim().toLowerCase());

/// Binds the lazy compose lookup to the draft owner's current account.
StudioMailRecentRecipientLoader? studioMailRecentRecipientLoader(
  StudioMailMailboxStore? store, {
  required bool Function() isCurrent,
  String? sentPath,
  String? inboxPath,
  List<String> excludedPaths = const [],
  Future<List<MailRecentCorrespondent>>? history,
}) {
  if (store is! StudioMailRecentRecipientsStore) {
    return history == null
        ? null
        : () async {
            final people = await history;
            return isCurrent() ? people : const [];
          };
  }
  final mailbox = store!;
  final source = store as StudioMailRecentRecipientsStore;
  final account = mailbox.account;
  final sent = <MailMailboxId>[
    if (sentPath != null) MailMailboxId(sentPath, account: account),
  ];
  final excluded = <MailMailboxId>[
    for (final path in excludedPaths.take(32))
      MailMailboxId(path, account: account),
  ];
  return () async {
    if (!isCurrent()) return const [];
    final localSent = [...sent];
    final localExcluded = [...excluded];
    if (mailbox is StudioMailFolderScopedHeaderSearchStore &&
        (sent.isEmpty || excluded.isEmpty)) {
      final folders = await (mailbox as StudioMailFolderScopedHeaderSearchStore)
          .listSearchFolders();
      if (!isCurrent()) return const [];
      if (sent.isEmpty) {
        localSent.addAll(
          folders
              .where(
                (folder) => const {
                  'sent',
                  'sent items',
                  'sent mail',
                  '[gmail]/sent mail',
                  'sent messages',
                  'gesendet',
                  'gesendete elemente',
                  'المرسلة',
                  'العناصر المرسلة',
                }.contains(folder.displayName.trim().toLowerCase()),
              )
              .map((folder) => folder.id)
              .take(8),
        );
      }
      if (excluded.isEmpty) {
        localExcluded.addAll(
          folders
              .where(
                (folder) =>
                    studioMailExcludedRecentRecipientFolder(folder.displayName),
              )
              .map((folder) => folder.id)
              .take(32),
        );
      }
    }
    final matches = await source.recentCorrespondents(
      sentMailboxes: localSent,
      excludedMailboxes: localExcluded,
      prioritizedMailboxes: [
        if (inboxPath != null) MailMailboxId(inboxPath, account: account),
      ],
    );
    // Stored mail stays usable when the server history is slow or offline.
    final people = await history?.timeout(
      const Duration(seconds: 5),
      onTimeout: () => const [],
    );
    if (!isCurrent()) return const [];
    if (people == null || people.isEmpty) return matches;
    int age(MailRecentCorrespondent entry) =>
        entry.observedAt?.microsecondsSinceEpoch ?? 0;
    return [...matches, ...people]..sort((a, b) => age(b).compareTo(age(a)));
  };
}

/// Optional local tag/category assignment for retained messages. This is local
/// metadata only; it never writes provider keywords or changes membership.
abstract interface class StudioMailTagStore {
  MailAccountId get account;
  Future<List<MailTag>> loadMessageTags(MailMessageId message);
  Future<List<MailTag>> listMessageTags();
  Future<void> setMessageTags(
    MailMessageId message,
    Iterable<String> tags, {
    MailOperationLease? lease,
  });
}

/// Ordered local rules over retained headers. Rules only change local tags and
/// never contact a provider.
abstract interface class StudioMailRuleStore {
  MailAccountId get account;
  Future<List<MailRule>> listMailRules();
  Future<void> replaceMailRules(
    Iterable<MailRule> rules, {
    MailOperationLease? lease,
  });
  Future<void> setMessageTagsBatch(
    Map<MailMessageId, Iterable<String>> updates, {
    MailOperationLease? lease,
  });
}

/// Published string-ID capability retained for existing hosts. Missing folders
/// fail the legacy query instead of returning partial folder coverage. New
/// hosts can implement [StudioMailFolderScopedHeaderSearchStore] to expose the
/// bounded local catalog and account-bound IDs through the same query engine.
abstract interface class StudioMailScopedHeaderSearchStore
    implements StudioMailCachedHeaderSearchStore {
  Future<MailCachedHeaderSearchPage> searchCachedHeadersInFolders(
    String query, {
    required List<String> folderIds,
    MailCachedHeaderSearchCursor? cursor,
    int limit = 100,
    int scanLimit = 500,
  });
}

/// Optional exact-folder discovery. Older hosts retain account-wide search;
/// callers must never emulate an unsupported explicit scope by broadening it.
abstract interface class StudioMailFolderScopedHeaderSearchStore {
  MailAccountId get account;

  /// Known local folders, including catalog rows without retained headers.
  /// This neither contacts a provider nor reads message bodies or credentials.
  Future<List<MailMailbox>> listSearchFolders();

  Future<MailCachedHeaderSearchPage> searchCachedHeadersInFolders(
    String query, {
    required List<MailMailboxId> mailboxIds,
    MailCachedHeaderSearchCursor? cursor,
    int limit = 100,
    int scanLimit = 500,
  });
}

abstract interface class StudioMailMailboxStore {
  MailAccountId get account;
  Future<List<MailCachedMailboxSummary>> listViews();
  Future<MailCachedMailboxView?> loadView(MailMailboxId mailbox);
  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
    required MailOperationLease lease,
  });
  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    required MailOperationLease lease,
  });
  Future<MailMessage?> loadMessage(MailHeaderRecord header);

  /// Explicit local recovery, bounded to one step. No provider is contacted.
  Future<MailCacheCleanupReport> clearCache();
}

/// Chronological pages over the exact folder's retained browse and sync headers.
abstract interface class StudioMailSavedInboxStore {
  Future<MailMailboxId?> savedInbox();
}

abstract interface class StudioMailSavedFolderHeaderStore {
  Future<MailSavedFolderHeaderPage> listSavedFolderHeaders(
    MailMailboxId mailbox, {
    MailSavedFolderHeaderCursor? cursor,
    int limit = 50,
  });
}

/// Indexed words over the account's locally saved folder memberships.
abstract interface class StudioMailIndexedSearchStore
    implements StudioMailMailboxStore {
  Future<MailCachedHeaderSearchPage> searchIndexedMail(
    String query, {
    MailMailboxId? mailbox,
    MailCachedHeaderSearchCursor? cursor,
    int limit = 50,
  });
}

/// Lightweight cache presence for background prefetch checks.
abstract interface class StudioMailCachedBodyPresence {
  Future<bool> hasCachedBody(MailHeaderRecord header);
}

abstract interface class StudioMailCachedBodyWindow {
  Future<Set<MailMessageId>> missingBodiesInWindow(
    MailMailboxId mailbox,
    int revision,
  );
}

/// Durable synchronization is separate from a saved foreground browse window.
/// The draft owner keeps the same exclusive repository lease for both ports.
abstract interface class StudioMailSyncStore implements MailSyncRepository {
  MailAccountId get account;
  Future<MailResult<MailUnit>> saveSyncMailbox(MailMailbox mailbox);
  Future<MailResult<MailMailboxSyncSnapshot?>> loadSyncMailbox(
    MailMailboxId mailbox, {
    int limit = 100,
    int offset = 0,
  });
  Future<MailResult<List<MailMailboxSyncSummary>>> listSyncMailboxes();
  Stream<MailResult<MailMailboxSyncSnapshot?>> watchSyncMailbox(
    MailMailboxId mailbox, {
    int limit = 100,
    int offset = 0,
  });
  Stream<MailResult<List<MailMailboxSyncSummary>>> watchSyncMailboxes();
}

/// One local ID for a remote message, shared by browse captures and sync pages.
/// The account is the enclosing repository namespace; RFC Message-ID is not an
/// identity. Keeping this encoding unchanged preserves previously cached bodies.
MailHeaderRecord studioMailCachedHeader(MailHeaderRecord source) {
  return MailHeaderRecord(
    id: studioMailCachedMessageId(source.remote),
    remote: source.remote,
    envelope: source.envelope,
    flags: source.flags,
    conversationId: source.conversationId,
    tags: source.tags,
  );
}

/// Uses the same stable identity for browsed, synchronized and moved headers.
/// Provider-local IDs must be translated before writing into Studio's cache.
MailMessageId studioMailCachedMessageId(MailRemoteIdentity remote) {
  final key = jsonEncode([
    'studio-mail-cache-v1',
    remote.provider.name,
    switch (remote) {
      MailImapIdentity(:final mailbox, :final uidValidity, :final uid) => [
        mailbox.value,
        uidValidity,
        uid,
      ],
      MailOpaqueIdentity(:final value) => [value],
    },
  ]);
  return MailMessageId(sha256.convert(utf8.encode(key)).toString());
}

final class StudioMailMailboxStoreException implements Exception {
  const StudioMailMailboxStoreException(this.code);
  final MailProblemCode code;

  @override
  String toString() => 'StudioMailMailboxStoreException(${code.name})';
}

typedef StudioMailStorageQueue =
    Future<T> Function<T>(Future<T> Function() action);

/// Shares the draft owner's serialization and exclusive SQLite lease. A body
/// never gets persisted under a different remote identity or local account.
final class SqliteStudioMailMailboxStore
    implements
        StudioMailMailboxStore,
        StudioMailCachedBodyPresence,
        StudioMailCachedBodyWindow,
        StudioMailCacheManagerStore,
        StudioMailFolderOfflineStore,
        StudioMailOfflineScanStore,
        StudioMailOfflineDownloadStore,
        StudioMailAttachmentOcrStore,
        StudioMailMailboxWatchStore,
        StudioMailCachedHeaderSearchStore,
        StudioMailIndexedSearchStore,
        StudioMailSavedFolderHeaderStore,
        StudioMailSavedInboxStore,
        StudioMailRecentRecipientsStore,
        StudioMailScopedHeaderSearchStore,
        StudioMailFolderScopedHeaderSearchStore,
        StudioMailTagStore,
        StudioMailRuleStore,
        StudioMailSyncStore,
        MailSyncSnapshotRepository {
  SqliteStudioMailMailboxStore({
    required this._repository,
    required this.account,
    required this._serialize,
    StudioOcrModel? ocrModel,
  }) : _ocrModel = ocrModel ?? studioOcrModel;

  final SqliteMailRepository _repository;
  final StudioMailStorageQueue _serialize;
  final StudioOcrModel _ocrModel;
  bool _ocrPending = false;
  int _ocrGeneration = 0;
  Completer<void>? _ocrScanStop;
  final _ocrScan = ValueNotifier<StudioMailOcrScan?>(null);
  static const _ocrVersion = 1;
  @override
  final MailAccountId account;

  static T _value<T>(MailResult<T> result) => switch (result) {
    MailSuccess<T>(:final value) => value,
    MailFailure<T>(:final problem) => throw StudioMailMailboxStoreException(
      problem.code,
    ),
  };

  void _scope(MailAccountId value) {
    if (value != account) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.permissionDenied,
      );
    }
  }

  @override
  Future<MailCachedHeaderSearchPage> searchCachedHeaders(
    String query, {
    MailCachedHeaderSearchCursor? cursor,
    int limit = 100,
    int scanLimit = 500,
  }) => _serialize(
    () async => _value(
      await _repository.searchCachedHeaders(
        account,
        query,
        cursor: cursor,
        limit: limit,
        scanLimit: scanLimit,
      ),
    ),
  );

  @override
  Future<List<MailTag>> loadMessageTags(MailMessageId message) => _serialize(
    () async => _value(await _repository.loadMessageTags(account, message)),
  );

  @override
  Future<List<MailTag>> listMessageTags() => _serialize(
    () async => _value(await _repository.listMessageTags(account)),
  );

  @override
  Future<void> setMessageTags(
    MailMessageId message,
    Iterable<String> tags, {
    MailOperationLease? lease,
  }) => _serialize(() async {
    _value(
      await _repository.setMessageTags(account, message, tags, lease: lease),
    );
  });

  @override
  Future<List<MailRule>> listMailRules() =>
      _serialize(() async => _value(await _repository.listMailRules(account)));

  @override
  Future<void> replaceMailRules(
    Iterable<MailRule> rules, {
    MailOperationLease? lease,
  }) => _serialize(() async {
    _value(await _repository.replaceMailRules(account, rules, lease: lease));
  });

  @override
  Future<void> setMessageTagsBatch(
    Map<MailMessageId, Iterable<String>> updates, {
    MailOperationLease? lease,
  }) => _serialize(() async {
    _value(
      await _repository.setMessageTagsBatch(account, updates, lease: lease),
    );
  });

  @override
  Future<List<MailRecentCorrespondent>> recentCorrespondents({
    required List<MailMailboxId> sentMailboxes,
    required List<MailMailboxId> excludedMailboxes,
    required List<MailMailboxId> prioritizedMailboxes,
  }) => _serialize(
    () async => _value(
      await _repository.recentCorrespondents(
        account,
        sentMailboxes: sentMailboxes,
        excludedMailboxes: excludedMailboxes,
        prioritizedMailboxes: prioritizedMailboxes,
      ),
    ),
  );

  @override
  Future<MailMailboxId?> savedInbox() =>
      _serialize(() async => _value(await _repository.savedInbox(account)));

  @override
  Future<MailSavedFolderHeaderPage> listSavedFolderHeaders(
    MailMailboxId mailbox, {
    MailSavedFolderHeaderCursor? cursor,
    int limit = 50,
  }) => _serialize(() async {
    _scope(mailbox.account);
    return _value(
      await _repository.listSavedFolderHeaders(
        mailbox,
        cursor: cursor,
        limit: limit,
      ),
    );
  });

  @override
  Future<MailCachedHeaderSearchPage> searchIndexedMail(
    String query, {
    MailMailboxId? mailbox,
    MailCachedHeaderSearchCursor? cursor,
    int limit = 50,
  }) {
    if (mailbox != null) _scope(mailbox.account);
    return _serialize(
      () async => _value(
        await _repository.searchCachedHeaders(
          account,
          query,
          mailboxIds: mailbox == null ? null : [mailbox],
          indexedWords: true,
          cursor: cursor,
          limit: limit,
          scanLimit: limit,
        ),
      ),
    );
  }

  @override
  Future<List<MailMailbox>> listSearchFolders() => _serialize(
    () async => _value(await _repository.listCachedSearchMailboxes(account)),
  );

  @override
  Future<MailCachedHeaderSearchPage> searchCachedHeadersInFolders(
    String query, {
    List<MailMailboxId>? mailboxIds,
    List<String>? folderIds,
    MailCachedHeaderSearchCursor? cursor,
    int limit = 100,
    int scanLimit = 500,
  }) {
    if ((mailboxIds == null) == (folderIds == null)) {
      throw const StudioMailMailboxStoreException(MailProblemCode.invalidInput);
    }
    // Capture the caller's selection before the owner's queue can yield.
    final selected = mailboxIds == null
        ? null
        : List<MailMailboxId>.unmodifiable(mailboxIds);
    final legacy = folderIds == null
        ? null
        : List<String>.unmodifiable(folderIds);
    for (final mailbox in selected ?? const <MailMailboxId>[]) {
      _scope(mailbox.account);
    }
    return _serialize(
      () async => _value(
        await _repository.searchCachedHeaders(
          account,
          query,
          mailboxIds: selected,
          folderIds: legacy,
          cursor: cursor,
          limit: limit,
          scanLimit: scanLimit,
        ),
      ),
    );
  }

  Future<MailResult<T>> _sync<T>(
    MailAccountId account,
    Future<MailResult<T>> Function() action,
  ) async {
    try {
      _scope(account);
      return await _serialize(action);
    } on StudioMailMailboxStoreException catch (error) {
      return MailFailure(MailProblem(error.code));
    } on MailCancelled catch (error) {
      return MailFailure(
        MailProblem(
          error.reason == MailCancellationReason.user ||
                  error.reason == MailCancellationReason.budgetExpired
              ? MailProblemCode.cancelled
              : MailProblemCode.staleOperation,
        ),
      );
    } on Object {
      return const MailFailure(MailProblem(MailProblemCode.storageFailure));
    }
  }

  @override
  Future<MailResult<MailUnit>> saveSyncMailbox(MailMailbox mailbox) =>
      _sync(mailbox.id.account, () => _repository.saveMailbox(mailbox));

  @override
  Future<MailResult<MailCursor?>> readCursor(MailMailboxId mailbox) =>
      _sync(mailbox.account, () => _repository.readCursor(mailbox));

  @override
  Future<MailResult<MailSyncRepositorySnapshot>> readSyncSnapshot(
    MailMailboxId mailbox,
  ) => _sync(mailbox.account, () => _repository.readSyncSnapshot(mailbox));

  @override
  Future<MailResult<MailUnit>> commitSyncPage(
    MailSyncPage page, {
    required MailCursor? expectedCursor,
    required MailOperationLease lease,
  }) => _commitSyncPage(
    page,
    lease,
    (cached) => _repository.commitSyncPage(
      cached,
      expectedCursor: expectedCursor,
      lease: lease,
    ),
  );

  @override
  Future<MailResult<MailUnit>> commitSyncPageWithSnapshot(
    MailSyncPage page, {
    required MailSyncRepositorySnapshot expectedSnapshot,
    required MailOperationLease lease,
  }) => _commitSyncPage(
    page,
    lease,
    (cached) => _repository.commitSyncPageWithSnapshot(
      cached,
      expectedSnapshot: expectedSnapshot,
      lease: lease,
    ),
  );

  Future<MailResult<MailUnit>> _commitSyncPage(
    MailSyncPage page,
    MailOperationLease lease,
    Future<MailResult<MailUnit>> Function(MailSyncPage) write,
  ) => _sync(page.mailbox.account, () async {
    _scope(lease.account);
    lease.checkCurrent();
    final ids = <MailMessageId>{};
    if (page.upserts.any((header) => !ids.add(header.id))) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return write(
      MailSyncPage(
        mailbox: page.mailbox,
        upserts: [
          for (final header in page.upserts) studioMailCachedHeader(header),
        ],
        tombstones: page.tombstones,
        next: page.next,
        hasMore: page.hasMore,
        resetRequired: page.resetRequired,
        imapRange: page.imapRange,
      ),
    );
  });

  @override
  Future<MailResult<MailMailboxSyncSnapshot?>> loadSyncMailbox(
    MailMailboxId mailbox, {
    int limit = 100,
    int offset = 0,
  }) => _sync(
    mailbox.account,
    () => _repository.loadSyncMailbox(mailbox, limit: limit, offset: offset),
  );

  @override
  Future<MailResult<List<MailMailboxSyncSummary>>> listSyncMailboxes() =>
      _sync(account, () => _repository.listSyncMailboxes(account));

  @override
  Stream<MailResult<MailMailboxSyncSnapshot?>> watchSyncMailbox(
    MailMailboxId mailbox, {
    int limit = 100,
    int offset = 0,
  }) {
    if (mailbox.account != account) {
      return Stream.value(
        const MailFailure(MailProblem(MailProblemCode.permissionDenied)),
      );
    }
    return _repository.watchSyncMailbox(mailbox, limit: limit, offset: offset);
  }

  @override
  Stream<MailResult<List<MailMailboxSyncSummary>>> watchSyncMailboxes() =>
      _repository.watchSyncMailboxes(account);

  @override
  Future<List<MailCachedMailboxSummary>> listViews() => _serialize(
    () async => _value(await _repository.listMailboxViews(account)),
  );

  @override
  Stream<MailResult<List<MailCachedMailboxSummary>>> watchViews() =>
      _repository.watchMailboxViews(account);

  @override
  Stream<MailResult<MailCachedMailboxView?>> watchView(MailMailboxId mailbox) {
    if (mailbox.account != account) {
      return Stream.value(
        const MailFailure(MailProblem(MailProblemCode.permissionDenied)),
      );
    }
    return _repository.watchMailboxView(mailbox);
  }

  @override
  Future<MailCachedMailboxView?> loadView(MailMailboxId mailbox) =>
      _serialize(() async {
        _scope(mailbox.account);
        return _value(await _repository.loadMailboxView(mailbox));
      });

  @override
  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
    required MailOperationLease lease,
  }) {
    final snapshot = List<MailHeaderRecord>.unmodifiable(headers);
    return _serialize(() async {
      _scope(mailbox.id.account);
      _scope(lease.account);
      lease.checkCurrent();
      final previous = _value(await _repository.loadMailboxView(mailbox.id));
      lease.checkCurrent();
      return _value(
        await _repository.saveMailboxView(
          mailbox,
          snapshot,
          expectedRevision: previous?.revision,
          hasMore: hasMore,
          lease: lease,
        ),
      );
    });
  }

  @override
  Future<MailOfflineDownloadRequest?> readOfflineDownload() => _serialize(
    () async => _value(await _repository.readOfflineDownload(account)),
  );

  @override
  Future<MailOfflineDownloadRequest> enqueueOfflineDownload(
    MailMailboxId mailbox,
    List<MailMessageId> messages, {
    required MailOperationLease lease,
  }) {
    _scope(mailbox.account);
    final frozen = List<MailMessageId>.of(messages);
    return _serialize(
      () async => _value(
        await _repository.enqueueOfflineDownload(mailbox, frozen, lease: lease),
      ),
    );
  }

  @override
  Future<List<MailHeaderRecord>> resolveOfflineDownload(
    MailOfflineDownloadRequest request, {
    required MailOperationLease lease,
  }) {
    _scope(request.mailbox.account);
    return _serialize(
      () async => _value(
        await _repository.resolveOfflineDownload(request, lease: lease),
      ),
    );
  }

  @override
  Future<void> removeOfflineDownload(
    MailOfflineDownloadRequest request, {
    required MailOperationLease lease,
  }) {
    _scope(request.mailbox.account);
    return _serialize(() async {
      _value(await _repository.removeOfflineDownload(request, lease: lease));
    });
  }

  @override
  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    required MailOperationLease lease,
    MailOfflineDownloadRequest? offlineDownload,
  }) async {
    await _serialize(() async {
      _scope(header.remote.account);
      _scope(lease.account);
      lease.checkCurrent();
      if (message.remoteIdentity != header.remote ||
          message.localId != header.id) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      _value(
        await _repository.cacheMessage(
          account,
          header.id,
          message,
          lease: lease,
          offlineDownload: offlineDownload,
        ),
      );
    });
    _scheduleAttachmentOcr(header.id, message, lease: lease);
  }

  @override
  Future<Set<MailMessageId>> missingBodiesInWindow(
    MailMailboxId mailbox,
    int revision,
  ) => _serialize(() async {
    _checkOfflineFolder(mailbox);
    return _value(
      await _repository.missingMailboxViewBodies(mailbox, revision: revision),
    );
  });

  @override
  Future<bool> hasCachedBody(MailHeaderRecord header) => _serialize(() async {
    _scope(header.remote.account);
    return _value(await _repository.hasCachedMessage(account, header.id));
  });

  @override
  Future<MailMessage?> loadMessage(MailHeaderRecord header) async {
    final message = await _serialize(() async {
      _scope(header.remote.account);
      final message = _value(
        await _repository.loadCachedMessage(account, header.id),
      );
      if (message != null &&
          (message.remoteIdentity != header.remote ||
              message.localId != header.id)) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      return message;
    });
    if (message != null) _scheduleAttachmentOcr(header.id, message);
    return message;
  }

  void _scheduleAttachmentOcr(
    MailMessageId id,
    MailMessage message, {
    MailOperationLease? lease,
  }) {
    if (_ocrPending || _ocrModel.busy || _ocrModel.scanReserved) return;
    final candidates = message.attachments
        .where(
          (part) => canRecognizeMailAttachment(
            part.mediaType,
            part.displayName,
            part.content.length,
          ),
        )
        .take(mailAttachmentOcrMaxParts)
        .toList();
    if (candidates.isEmpty) return;
    final generation = _ocrGeneration;
    _ocrPending = true;
    unawaited(() async {
      bool current() {
        lease?.checkCurrent();
        return generation == _ocrGeneration;
      }

      try {
        final digest = message.raw.sha256;
        final completed = await _serialize(
          () async => _value(
            await _repository.cachedAttachmentOcrProgress(
              account,
              id,
              rawHash: digest,
              extractorVersion: _ocrVersion,
            ),
          ),
        );
        if (completed == null || !current()) return;
        for (final part in candidates) {
          if (!current() || _ocrModel.scanReserved) return;
          final hash = part.content.sha256;
          if (!completed.add(hash)) continue;
          final text = await _ocrModel.recognize(
            part.content.bytes,
            owner: this,
            pdf: isMailPdfAttachment(
              part.mediaType.split(';').first.trim().toLowerCase(),
              part.displayName,
            ),
          );
          if (text == null) continue;
          await _serialize(() async {
            if (!current()) return;
            _value(
              await _repository.saveCachedAttachmentOcr(
                account,
                id,
                rawHash: digest,
                attachmentHash: hash,
                extractorVersion: _ocrVersion,
                text: text,
              ),
            );
          });
        }
      } on Object {
        // Optional recognition cannot fail mailbox reads or refreshes.
      } finally {
        _ocrPending = false;
      }
    }());
  }

  Future<int> expireMailboxViews(DateTime capturedBefore) => _serialize(
    () async => _value(
      await _repository.expireMailboxViews(
        account,
        capturedBefore: capturedBefore,
        limit: _repository.limits.maxPageSize.clamp(1, 100),
      ),
    ),
  );

  @override
  Future<MailCachePolicy> loadCachePolicy() => _serialize(
    () async => _value(await _repository.loadCachePolicy(account)),
  );

  @override
  Future<MailCacheUsage> loadCacheUsage() =>
      _serialize(() async => _value(await _repository.loadCacheUsage(account)));

  @override
  Future<void> saveCachePolicy(MailCachePolicy policy) {
    if (!policy.retainBodies) cancelAttachmentOcr();
    return _serialize(() async {
      _value(await _repository.saveCachePolicy(account, policy));
    });
  }

  void _checkOfflineFolder(MailMailboxId mailbox) {
    if (mailbox.account != account) {
      throw const StudioMailMailboxStoreException(MailProblemCode.invalidInput);
    }
  }

  @override
  Future<MailFolderOfflinePolicy> loadFolderOfflinePolicy(
    MailMailboxId mailbox,
  ) => _serialize(() async {
    _checkOfflineFolder(mailbox);
    return _value(await _repository.loadFolderOfflinePolicy(mailbox));
  });

  @override
  Future<MailFolderOfflineCoverage> loadFolderOfflineCoverage(
    MailMailboxId mailbox,
  ) => _serialize(() async {
    _checkOfflineFolder(mailbox);
    return _value(await _repository.loadFolderOfflineCoverage(mailbox));
  });

  @override
  Future<List<MailMailboxId>> listAutomaticOfflineFolders() => _serialize(
    () async => _value(await _repository.listAutomaticOfflineFolders(account)),
  );

  @override
  Future<int> loadOfflineScanOffset(MailMailboxId mailbox) =>
      _serialize(() async {
        _checkOfflineFolder(mailbox);
        return _value(await _repository.loadOfflineScanOffset(mailbox));
      });

  @override
  Future<void> saveOfflineScanOffset(
    MailMailboxId mailbox,
    int offset, {
    required MailFolderOfflinePolicy expectedRule,
    required MailOperationLease lease,
  }) => _serialize(() async {
    _checkOfflineFolder(mailbox);
    _value(
      await _repository.saveOfflineScanOffset(
        mailbox,
        offset,
        expectedRule: expectedRule,
        lease: lease,
      ),
    );
  });

  @override
  Future<void> saveFolderOfflineSettings(
    MailCachePolicy accountPolicy,
    MailMailboxId mailbox,
    MailFolderOfflinePolicy folderPolicy, {
    bool? attachmentOcr,
  }) {
    _checkOfflineFolder(mailbox);
    if (!accountPolicy.retainBodies || attachmentOcr != null) {
      cancelAttachmentOcr();
    }
    return _serialize(() async {
      _value(
        await _repository.saveCachePolicy(
          account,
          accountPolicy,
          attachmentOcr: attachmentOcr,
          folder: (mailbox: mailbox, policy: folderPolicy),
        ),
      );
    });
  }

  @override
  Future<bool> loadAttachmentOcrEnabled() => _serialize(
    () async => _value(await _repository.loadAttachmentOcrEnabled(account)),
  );

  @override
  Future<void> saveCachePolicyWithOcr(MailCachePolicy policy, bool enabled) {
    cancelAttachmentOcr();
    return _serialize(() async {
      _value(
        await _repository.saveCachePolicy(
          account,
          policy,
          attachmentOcr: enabled,
        ),
      );
    });
  }

  @override
  ValueListenable<StudioMailOcrScan?> get attachmentOcrScan => _ocrScan;

  @override
  bool startAttachmentOcrScan() {
    if (!_ocrModel.mailInstalled || !_ocrModel.reserveScan(this)) return false;
    cancelAttachmentOcr();
    final stop = _ocrScanStop = Completer<void>();
    unawaited(_scanSavedAttachments(_ocrGeneration, stop));
    return true;
  }

  Future<void> _scanSavedAttachments(
    int generation,
    Completer<void> stop,
  ) async {
    var messages = 0;
    var indexed = 0;
    var withoutText = 0;
    var state = StudioMailOcrScanState.running;
    void publish() => _ocrScan.value = (
      state: state,
      messages: messages,
      indexed: indexed,
      withoutText: withoutText,
    );
    bool current() => generation == _ocrGeneration && _ocrModel.mailInstalled;
    publish();
    try {
      await Future.any([_ocrModel.waitForRecognition(), stop.future]);
      MailMessageId? after;
      while (current()) {
        final page = await _serialize(
          () async => _value(
            await _repository.listCachedOcrMessages(
              account,
              after: after,
              limit: _repository.limits.maxPageSize.clamp(1, 32),
            ),
          ),
        );
        if (page.isEmpty) break;
        for (final message in page) {
          if (!current()) break;
          final attempted = <String>{};
          while (current()) {
            final part = await _serialize(
              () async => _value(
                await _repository.loadNextCachedOcrPart(
                  account,
                  message,
                  extractorVersion: _ocrVersion,
                  attempted: attempted,
                ),
              ),
            );
            if (part == null || !current()) break;
            attempted.add(part.hash);
            final text = await _ocrModel.recognize(
              part.bytes.bytes,
              pdf: part.pdf,
              owner: this,
            );
            if (!current()) break;
            if (text == null) {
              withoutText++;
            } else {
              await _serialize(() async {
                if (!current()) return;
                final result = await _repository.saveCachedAttachmentOcr(
                  account,
                  message.id,
                  rawHash: message.rawHash,
                  attachmentHash: part.hash,
                  extractorVersion: _ocrVersion,
                  text: text,
                );
                // Sync can replace or evict the cache entry during recognition.
                if (result case MailFailure(
                  :final problem,
                ) when problem.code == MailProblemCode.conflict) {
                  return;
                }
                _value(result);
                indexed++;
              });
            }
            publish();
          }
          if (current()) messages++;
          after = message.id;
        }
        publish();
      }
      state = current()
          ? StudioMailOcrScanState.complete
          : StudioMailOcrScanState.stopped;
    } on Object {
      state = current()
          ? StudioMailOcrScanState.failed
          : StudioMailOcrScanState.stopped;
    } finally {
      _ocrScanStop = null;
      _ocrModel.releaseScan(this);
      publish();
    }
  }

  @override
  void cancelAttachmentOcr() {
    _ocrGeneration++;
    if (_ocrScanStop case final stop? when !stop.isCompleted) stop.complete();
    _ocrModel.cancelRecognition(this);
  }

  @override
  Future<int> evictCachedBodies() {
    cancelAttachmentOcr();
    return _serialize(
      () async => _value(
        await _repository.evictCache(
          account,
          limit: _repository.limits.maxPageSize.clamp(1, 100),
        ),
      ),
    );
  }

  @override
  Future<MailCacheCleanupReport> clearCache() {
    cancelAttachmentOcr();
    return _serialize(
      () async => _value(
        await _repository.clearMailboxCache(
          account,
          limit: _repository.limits.maxPageSize < 1000
              ? _repository.limits.maxPageSize
              : 1000,
        ),
      ),
    );
  }
}

/// One live connection's write authority into a stable account namespace.
/// Provider cursors are deliberately not persisted or rewritten. Every remote
/// identity is checked in its original session before it is rebound for local
/// storage. Reconnects get a new lease even when their stable account is equal.
final class StudioMailMailboxCapture {
  StudioMailMailboxCapture({
    required this.store,
    required this.sourceAccount,
    required this.provider,
    required this._isCurrent,
  }) : _session = MailAccountSession(store.account);

  final StudioMailMailboxStore store;
  final MailAccountId sourceAccount;
  final MailProviderKind provider;
  final bool Function() _isCurrent;
  final MailAccountSession _session;
  int _windowGeneration = 0;
  MailCancellationSource? _prefetch;
  DateTime? _prefetchRetryAfter;
  final _oversizedPrefetchBodies = <MailRemoteIdentity>{};

  // Messages the server could not deliver. Later passes try them last, so one
  // of them cannot keep the messages below it from being saved.
  final _failedPrefetchBodies = <MailRemoteIdentity>{};
  MailCachedMailboxView? _savedWindow;
  Map<MailMessageId, MailHeaderRecord> _sources = const {};
  int _projectedRevision = 0;

  void dispose() {
    invalidateView();
    _session.dispose();
  }

  /// Retires this window before a refresh, folder change or subscription close.
  /// Cached rows cannot become remote command identities by themselves.
  void invalidateView() {
    cancelBodyPrefetch();
    _windowGeneration++;
    _savedWindow = null;
    _sources = const {};
    _projectedRevision = 0;
  }

  MailMailboxId cachedMailboxId(MailMailboxId source) {
    _check();
    if (source.account != sourceAccount) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.permissionDenied,
      );
    }
    return MailMailboxId(source.value, account: store.account);
  }

  /// Projects persisted metadata only onto this successfully saved window's
  /// original provider identities. A cache from an earlier connection, a
  /// partial membership or a changed IMAP generation cannot authorize actions.
  List<MailHeaderRecord> projectView(MailCachedMailboxView view) {
    _check();
    final saved = _savedWindow;
    if (saved == null ||
        view.mailbox.id != saved.mailbox.id ||
        view.revision < saved.revision ||
        view.revision < _projectedRevision ||
        view.revision > 9007199254740991 ||
        view.headers.length != _sources.length) {
      throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
    }
    final seen = <MailMessageId>{};
    final projected = <MailHeaderRecord>[];
    for (final cached in view.headers) {
      final source = _sources[cached.id];
      if (source == null ||
          !seen.add(cached.id) ||
          cached.remote != _remote(source.remote)) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      projected.add(
        MailHeaderRecord(
          id: source.id,
          remote: source.remote,
          envelope: source.envelope,
          flags: cached.flags,
          conversationId: cached.conversationId ?? source.conversationId,
          tags: cached.tags,
        ),
      );
    }
    _projectedRevision = view.revision;
    return List.unmodifiable(projected);
  }

  void _check() {
    if (!_isCurrent()) _session.dispose();
    _session.begin().checkCurrent();
  }

  MailRemoteIdentity _remote(MailRemoteIdentity source) {
    if (source.account != sourceAccount || source.provider != provider) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.permissionDenied,
      );
    }
    return switch (source) {
      MailImapIdentity(:final mailbox, :final uidValidity, :final uid) =>
        MailImapIdentity(
          mailbox: MailMailboxId(mailbox.value, account: store.account),
          uidValidity: uidValidity,
          uid: uid,
        ),
      MailOpaqueIdentity(:final value) => MailOpaqueIdentity(
        account: store.account,
        provider: provider,
        value: value,
      ),
    };
  }

  MailHeaderRecord _header(MailHeaderRecord source) {
    final remote = _remote(source.remote);
    return studioMailCachedHeader(
      MailHeaderRecord(
        id: source.id,
        remote: remote,
        envelope: source.envelope,
        flags: source.flags,
      ),
    );
  }

  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
  }) async {
    _check();
    invalidateView();
    final generation = _windowGeneration;
    if (mailbox.id.account != sourceAccount) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.permissionDenied,
      );
    }
    final local = MailMailbox(
      id: MailMailboxId(mailbox.id.value, account: store.account),
      displayName: mailbox.displayName,
      isLabel: mailbox.isLabel,
      isInbox: mailbox.isInbox,
    );
    final mapped = [for (final header in headers) _header(header)];
    final sourceIds = <MailMessageId>{};
    final sources = <MailMessageId, MailHeaderRecord>{};
    int? uidValidity;
    for (var i = 0; i < mapped.length; i++) {
      if (!sourceIds.add(headers[i].id) || sources.containsKey(mapped[i].id)) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      if (headers[i].remote case MailImapIdentity(
        mailbox: final sourceBox,
        uidValidity: final validity,
      )) {
        if (sourceBox != mailbox.id ||
            uidValidity != null && uidValidity != validity) {
          throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
        }
        uidValidity = validity;
      }
      sources[mapped[i].id] = headers[i];
    }
    final saved = await store.saveView(
      local,
      mapped,
      hasMore: hasMore,
      lease: _session.begin(),
    );
    _check();
    if (generation != _windowGeneration ||
        saved.mailbox.id != local.id ||
        saved.revision < 1 ||
        saved.revision > 9007199254740991) {
      throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
    }
    _sources = Map.unmodifiable(sources);
    _savedWindow = saved;
    try {
      projectView(saved);
    } on Object {
      invalidateView();
      rethrow;
    }
    return saved;
  }

  Future<MailMessage?> loadMessage(MailHeaderRecord header) async {
    _check();
    final message = await store.loadMessage(_header(header));
    _check();
    if (message == null) return null;
    return MailMessage(
      raw: message.raw,
      envelope: header.envelope,
      body: message.body,
      attachments: message.attachments,
      localId: header.id,
      remoteIdentity: header.remote,
    );
  }

  void cancelBodyPrefetch() {
    _prefetch?.cancel(MailCancellationReason.accountChanged);
    _prefetch = null;
  }

  // Warm recent rows without blocking the foreground reader. Already saved
  // rows do not consume the network budget, so later refreshes can continue.
  Future<void> prefetchBodies(
    List<MailHeaderRecord> headers,
    Future<MailResult<MailMessage>> Function(
      MailRemoteIdentity,
      MailReadBudget,
      MailOperationLease,
    )
    fetch, {
    MailMailbox? mailbox,
    DateTime? now,
    void Function(int saved, DateTime? retryAt)? onProgress,
  }) async {
    if (!_isCurrent() || _session.isDisposed) return;
    final startedAt = now ?? DateTime.now();
    if (_prefetchRetryAfter case final retryAt?
        when startedAt.isBefore(retryAt)) {
      return;
    }
    cancelBodyPrefetch();
    final cancellation = MailCancellationSource();
    _prefetch = cancellation;
    final session = MailAccountSession(sourceAccount);
    final lease = session.begin(cancellation: cancellation.token);
    const budget = studioMailBackgroundBodyBudget;
    try {
      if (store case final StudioMailCacheManagerStore manager) {
        final policy = await manager.loadCachePolicy();
        if (!policy.retainBodies || !policy.automaticDownload) return;
        final usage = await manager.loadCacheUsage();
        if (usage.messages >= policy.maxMessages ||
            usage.bytes >= policy.maxBytes) {
          return;
        }
      }
      var folderPolicy = MailFolderOfflinePolicy.accountDefault;
      if ((mailbox, store) case (
        final folder?,
        final StudioMailFolderOfflineStore folders,
      )) {
        final local = cachedMailboxId(folder.id);
        if (_savedWindow?.mailbox.id != local) return;
        folderPolicy = await folders.loadFolderOfflinePolicy(local);
      }
      if (folderPolicy == MailFolderOfflinePolicy.manual ||
          folderPolicy == MailFolderOfflinePolicy.accountDefault &&
              mailbox?.isInbox == false) {
        return;
      }
      final age = folderPolicy.maxAgeDays;
      final cutoff = age == null
          ? null
          : startedAt.subtract(Duration(days: age));
      const maxRequests = 100;
      const maxFailuresInARow = 2;
      const longestWait = Duration(seconds: 10);
      const maxDefaultCandidates = 100;
      Iterable<MailHeaderRecord> candidates = headers.take(
        maxDefaultCandidates,
      );
      if ((_savedWindow, store) case (
        final window?,
        final StudioMailCachedBodyWindow windowStore,
      ) when folderPolicy != MailFolderOfflinePolicy.accountDefault) {
        final sources = _sources;
        final missing = await windowStore.missingBodiesInWindow(
          window.mailbox.id,
          _projectedRevision,
        );
        lease.checkCurrent();
        candidates = [
          for (final entry in sources.entries)
            if (missing.contains(entry.key)) entry.value,
        ];
      }
      var requests = 0;
      var saved = 0;
      var failures = 0;
      final ordered = candidates.toList();
      for (final header in [
        for (final header in ordered)
          if (!_failedPrefetchBodies.contains(header.remote)) header,
        for (final header in ordered)
          if (_failedPrefetchBodies.contains(header.remote)) header,
      ]) {
        final sent = header.envelope.sentAt;
        if (cutoff != null && (sent == null || sent.isBefore(cutoff))) continue;
        if (requests == maxRequests) break;
        lease.checkCurrent();
        if (header.flags?.isDraft == true ||
            _oversizedPrefetchBodies.contains(header.remote)) {
          continue;
        }
        final retained = switch (store) {
          StudioMailCachedBodyPresence presence => await presence.hasCachedBody(
            _header(header),
          ),
          _ => await loadMessage(header) != null,
        };
        if (retained) continue;
        lease.checkCurrent();
        requests++;
        onProgress?.call(saved, null);
        final result = await fetch(header.remote, budget, lease);
        lease.checkCurrent();
        switch (result) {
          case MailSuccess(:final value):
            failures = 0;
            _failedPrefetchBodies.remove(header.remote);
            if (value.raw.length > budget.maxRawBytes) {
              _rememberOversizedPrefetchBody(header.remote);
              continue;
            }
            await cacheMessage(header, value, cancellation: cancellation.token);
            onProgress?.call(++saved, null);
          case MailFailure(:final problem):
            if (problem.code == MailProblemCode.quotaExceeded &&
                problem.retryAfter == null) {
              _rememberOversizedPrefetchBody(header.remote);
              continue;
            }
            _rememberPrefetchBody(_failedPrefetchBodies, header.remote);
            final delay = problem.retryAfter;
            if (delay != null &&
                delay > Duration.zero &&
                delay <= longestWait &&
                ++failures < maxFailuresInARow) {
              await Future<void>.delayed(delay);
              continue;
            }
            if (delay != null && delay > Duration.zero) {
              _prefetchRetryAfter = (now ?? DateTime.now()).add(delay);
              onProgress?.call(saved, _prefetchRetryAfter);
              return;
            }
            if (problem.code == MailProblemCode.unavailable ||
                problem.code == MailProblemCode.providerFailure) {
              _prefetchRetryAfter = (now ?? DateTime.now()).add(
                const Duration(minutes: 1),
              );
              onProgress?.call(saved, _prefetchRetryAfter);
              return;
            }
            if (problem.code != MailProblemCode.conflict &&
                    problem.code != MailProblemCode.invalidInput &&
                    problem.code != MailProblemCode.unsupported ||
                ++failures >= maxFailuresInARow) {
              return;
            }
        }
      }
    } on MailCancelled {
      // The view or session was retired while an operation was in flight.
    } on Object {
      // A failed prefetch leaves foreground and explicit downloads available.
    } finally {
      session.dispose();
      if (identical(_prefetch, cancellation)) _prefetch = null;
    }
  }

  void _rememberOversizedPrefetchBody(MailRemoteIdentity identity) =>
      _rememberPrefetchBody(_oversizedPrefetchBodies, identity);

  void _rememberPrefetchBody(
    Set<MailRemoteIdentity> bodies,
    MailRemoteIdentity identity,
  ) {
    const maxRemembered = 100;
    if (bodies.length == maxRemembered) {
      bodies.remove(bodies.first);
    }
    bodies.add(identity);
  }

  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    MailCancellationToken? cancellation,
  }) async {
    _check();
    if (message.remoteIdentity != header.remote ||
        message.localId != null && message.localId != header.id) {
      throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
    }
    final local = _header(header);
    await store.cacheMessage(
      local,
      MailMessage(
        raw: message.raw,
        envelope: message.envelope,
        body: message.body,
        attachments: message.attachments,
        localId: local.id,
        remoteIdentity: local.remote,
      ),
      lease: _session.begin(cancellation: cancellation),
    );
    _check();
  }
}
