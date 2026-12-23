import 'package:flutter/foundation.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';

import 'studio_mail_body_download.dart';
import 'studio_mail_mailbox_store.dart';

typedef StudioMailAutomaticDownloadStatus = ({
  MailMailboxId mailbox,
  int? downloaded,
});

/// One account-owned pass over an explicitly configured folder. The existing
/// sync cursor and complete cached bodies survive process restarts. The local
/// scan position is a durable hint, since folder membership can move underneath it.
final class StudioMailOfflineHistory extends ChangeNotifier {
  static const _pageSize = 24;
  static const _bodyLimit = 4;
  MailCancellationSource? _active;
  MailAccountId? _account;
  String? _lastOtherFolder;
  final _folderRetry = <MailMailboxId, DateTime>{};
  DateTime? _accountRetry;
  int _cancellationRevision = 0;

  bool _disposed = false;
  Object? _statusOwner;
  StudioMailAutomaticDownloadStatus? _status;
  ({MailMailboxId mailbox, DateTime at})? _recentRetry;
  int _coverageRevision = 0;

  StudioMailAutomaticDownloadStatus? get status => _status;
  int get coverageRevision => _coverageRevision;

  DateTime? retryAtFor(MailMailboxId mailbox) {
    final recent = _recentRetry;
    final dates = [
      ?_accountRetry,
      ?_folderRetry[mailbox],
      if (recent != null && recent.mailbox == mailbox) recent.at,
    ];
    return dates.fold<DateTime?>(
      null,
      (last, date) => last == null || date.isAfter(last) ? date : last,
    );
  }

  void cacheChanged() {
    if (_disposed) return;
    _coverageRevision++;
    notifyListeners();
  }

  void _show(Object owner, MailMailboxId mailbox, int? downloaded) {
    if (_disposed) return;
    final next = (mailbox: mailbox, downloaded: downloaded);
    if (_status == next && identical(_statusOwner, owner)) return;
    _statusOwner = owner;
    _status = next;
    notifyListeners();
  }

  void _finish(Object? owner) {
    if (_status == null || !identical(_statusOwner, owner)) return;
    _statusOwner = null;
    _status = null;
    cacheChanged();
  }

  void cancel() {
    _cancellationRevision++;
    _active?.cancel(MailCancellationReason.accountChanged);
    _finish(_statusOwner);
  }

  void reset() {
    cancel();
    _account = null;
    _lastOtherFolder = null;
    _folderRetry.clear();
    _accountRetry = null;
    _recentRetry = null;
    cacheChanged();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }

  Future<void> prefetchRecent(
    MailMailboxId mailbox,
    Future<void> Function(void Function(int saved, DateTime? retryAt)) run,
  ) async {
    final owner = Object();
    final revision = _cancellationRevision;
    try {
      await run((saved, retryAt) {
        if (_disposed || revision != _cancellationRevision) return;
        if (retryAt != null) {
          _recentRetry = (mailbox: mailbox, at: retryAt);
        } else {
          _show(owner, mailbox, saved);
        }
      });
    } finally {
      _finish(owner);
    }
  }

  /// Keep the current folder's normal prefetch and advance at most one other
  /// configured folder per refresh, rotating through the current catalog.
  Future<void> advanceAfterRefresh({
    required MailMailbox mailbox,
    required Iterable<MailMailbox> availableFolders,
    required MailAccountSession session,
    required StudioMailMailboxStore store,
    required MailProvider Function() openProvider,
    required bool Function() isCurrent,
    Future<void> Function()? prefetchCurrent,
    DateTime Function()? clock,
  }) async {
    final revision = _cancellationRevision;
    bool current() =>
        revision == _cancellationRevision && !session.isDisposed && isCurrent();
    final now = clock ?? DateTime.now;
    final handled = await advance(
      mailbox: mailbox,
      session: session,
      store: store,
      openProvider: openProvider,
      isCurrent: current,
      clock: now,
    );
    if (!current() || _isBackingOff(now())) return;
    if (!handled && prefetchCurrent != null) await prefetchCurrent();
    if (!current() ||
        session.account != store.account ||
        store is! StudioMailOfflineScanStore ||
        _isBackingOff(now())) {
      return;
    }

    try {
      final configured = await (store as StudioMailOfflineScanStore)
          .listAutomaticOfflineFolders();
      if (!current()) return;
      final catalog = {
        for (final folder in availableFolders)
          if (folder.id.account == store.account) folder.id: folder,
      };
      final today = now();
      // Resolve saved rules through the provider catalog. Rules may outlive
      // their folders and cannot on their own authorize a network request.
      final eligible = [
        for (final id in configured)
          if (id != mailbox.id && !_isBackingOff(today, mailbox: id))
            ?catalog[id],
      ]..sort((a, b) => a.id.value.compareTo(b.id.value));
      if (eligible.isEmpty) return;
      final last = _lastOtherFolder;
      final next = eligible.firstWhere(
        (folder) => last == null || folder.id.value.compareTo(last) > 0,
        orElse: () => eligible.first,
      );
      _lastOtherFolder = next.id.value;
      await advance(
        mailbox: next,
        session: session,
        store: store,
        openProvider: openProvider,
        isCurrent: current,
        clock: now,
      );
    } on Object {
      // The account remains readable while its optional offline store closes.
    }
  }

  /// Returns false when this folder uses the ordinary Inbox policy instead.
  Future<bool> advance({
    required MailMailbox mailbox,
    required MailAccountSession session,
    required StudioMailMailboxStore store,
    required MailProvider Function() openProvider,
    required bool Function() isCurrent,
    DateTime Function()? clock,
  }) async {
    if (store is! StudioMailSyncStore ||
        store is! StudioMailFolderOfflineStore ||
        store is! StudioMailCacheManagerStore ||
        store is! StudioMailOfflineScanStore) {
      return false;
    }
    if (_disposed || _active != null || !isCurrent()) return true;
    final folders = store as StudioMailFolderOfflineStore;
    final manager = store as StudioMailCacheManagerStore;
    final sync = store as StudioMailSyncStore;
    final scan = store as StudioMailOfflineScanStore;
    final cancellation = MailCancellationSource();
    _active = cancellation;
    final now = clock ?? DateTime.now;
    try {
      final lease = session.begin(cancellation: cancellation.token);
      void check() {
        lease.checkCurrent();
        if (!isCurrent()) {
          throw const MailCancelled(MailCancellationReason.accountChanged);
        }
      }

      check();
      if (mailbox.id.account != sync.account || lease.account != sync.account) {
        return true;
      }
      if (_account != sync.account) {
        _account = sync.account;
        _lastOtherFolder = null;
        _folderRetry.clear();
        _accountRetry = null;
      }
      final today = now();
      _folderRetry.removeWhere((_, retryAt) => !today.isBefore(retryAt));
      final rule = await folders.loadFolderOfflinePolicy(mailbox.id);
      check();
      if (rule == MailFolderOfflinePolicy.accountDefault) return false;
      if (rule == MailFolderOfflinePolicy.manual) return true;
      if (_isBackingOff(today, mailbox: mailbox.id)) return true;

      final policy = await manager.loadCachePolicy();
      check();
      if (!policy.retainBodies || !policy.automaticDownload) return true;
      final usage = await manager.loadCacheUsage();
      check();
      if (usage.messages >= policy.maxMessages ||
          usage.bytes >= policy.maxBytes) {
        return true;
      }
      final provider = openProvider();
      check();
      final registration = await sync.saveSyncMailbox(mailbox);
      check();
      if (registration is MailFailure<MailUnit>) return true;
      _show(cancellation, mailbox.id, null);
      final report = await const MailSyncRunner().run(
        provider: provider,
        repository: sync,
        session: session,
        mailbox: mailbox.id,
        pageSize: _pageSize,
        maxPages: 1,
        cancellation: cancellation.token,
      );
      check();
      if (report.problem case final problem?) {
        if (problem.code == MailProblemCode.unsupported ||
            problem.code == MailProblemCode.permissionDenied) {
          return false;
        }
        _delay(mailbox.id, problem, now());
        return true;
      }

      final offset = await scan.loadOfflineScanOffset(mailbox.id);
      check();
      final result = await sync.loadSyncMailbox(
        mailbox.id,
        limit: _pageSize,
        offset: offset,
      );
      check();
      if (result case MailSuccess<MailMailboxSyncSnapshot?>(
        value: final window?,
      )) {
        final maxAge = rule.maxAgeDays;
        final oldest = maxAge == null
            ? null
            : today.subtract(Duration(days: maxAge));
        final downloads = MailBodyDownloadRunner(
          provider: provider,
          cache: StudioMailBodyDownloadCache(store),
          session: session,
          budget: studioMailBackgroundBodyBudget,
          maxMessages: 1,
        );
        var examined = 0;
        var requests = 0;
        var downloaded = 0;
        final presence = store is StudioMailCachedBodyPresence
            ? store as StudioMailCachedBodyPresence
            : null;
        for (final header in window.headers) {
          if (requests >= _bodyLimit) break;
          check();
          examined++;
          final sent = header.envelope.sentAt;
          if (header.flags?.isDraft == true ||
              (oldest != null && (sent == null || sent.isBefore(oldest)))) {
            continue;
          }
          final cached = presence == null
              ? await store.loadMessage(header) != null
              : await presence.hasCachedBody(header);
          check();
          if (cached) continue;
          requests++;
          _show(cancellation, mailbox.id, downloaded);
          final download = await downloads.run(
            mailbox: mailbox.id,
            headers: [header],
            cancellation: cancellation.token,
            isCurrent: isCurrent,
          );
          check();
          downloaded += download.downloaded;
          _show(cancellation, mailbox.id, downloaded);
          if (download.problem case final problem?
              when problem.code != MailProblemCode.quotaExceeded ||
                  problem.retryAfter != null) {
            _delay(mailbox.id, problem, now());
            examined--; // Retry a transient failure at the next eligible pass.
            break;
          }
        }
        // Wrap after the end so future sync pages inserted before our offset
        // still get a turn. Already saved bodies are skipped on subsequent scans.
        final next = window.offset + examined;
        final resumeAt = next < window.headerCount ? next : 0;
        if (resumeAt != offset) {
          await scan.saveOfflineScanOffset(
            mailbox.id,
            resumeAt,
            expectedRule: rule,
            lease: lease,
          );
        }
      }
      return true;
    } on MailCancelled {
      return true;
    } on Object {
      _folderRetry[mailbox.id] = now().add(const Duration(minutes: 1));
      return true;
    } finally {
      cancellation.cancel(MailCancellationReason.disposed);
      _active = null;
      _finish(cancellation);
    }
  }

  bool _isBackingOff(DateTime now, {MailMailboxId? mailbox}) {
    final accountRetry = _accountRetry;
    final folderRetry = _folderRetry[mailbox];
    return (accountRetry != null && now.isBefore(accountRetry)) ||
        (folderRetry != null && now.isBefore(folderRetry));
  }

  void _delay(MailMailboxId mailbox, MailProblem problem, DateTime now) {
    final delay = problem.retryAfter;
    if (delay != null && delay > Duration.zero) {
      _accountRetry = now.add(delay);
    } else {
      _folderRetry[mailbox] = now.add(const Duration(minutes: 1));
    }
  }
}
