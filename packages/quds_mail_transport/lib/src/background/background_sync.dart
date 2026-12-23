import 'dart:async';

import 'package:quds_mail_core/quds_mail_core.dart';

/// Configuration for OS-scheduled periodic background mail fetch
/// (`BGAppRefreshTask` on iOS, `WorkManager` on Android).
final class MailBackgroundSyncSchedule {
  const MailBackgroundSyncSchedule({
    this.taskIdentifier = 'com.crispoffice.mail.backgroundSync',
    this.minimumInterval = const Duration(minutes: 15),
    this.requiresNetwork = true,
    this.requiresCharging = false,
  });

  final String taskIdentifier;
  final Duration minimumInterval;
  final bool requiresNetwork;
  final bool requiresCharging;
}

/// Incoming mobile silent push wakeup payload (APNs content-available / FCM
/// high-priority data message) requesting a bounded delta sync.
final class MailPushWakePayload {
  const MailPushWakePayload({
    required this.platform,
    this.accountId,
    this.folderId,
    this.providerHint,
  });

  /// Platform source (`apns`, `fcm`, `background_fetch`).
  final String platform;

  /// Optional account identifier; when `null`, all registered accounts sync.
  final String? accountId;
  final String? folderId;
  final String? providerHint;
}

/// Outcome of one bounded background sync pass for a single account.
final class MailBackgroundSyncReport {
  const MailBackgroundSyncReport({
    required this.accountId,
    required this.changedCount,
    required this.succeeded,
    required this.duration,
  });

  final MailAccountId accountId;
  final int changedCount;
  final bool succeeded;
  final Duration duration;
}

/// Host/platform bridge for OS background scheduler & APNs/FCM registration.
abstract interface class MailBackgroundPlatformAdapter {
  Future<bool> registerPeriodicSync(MailBackgroundSyncSchedule schedule);
  Future<void> cancelPeriodicSync(String taskIdentifier);
  Future<String?> registerPushToken();
}

/// Account-scoped bounded sync worker invoked during an OS background wake.
typedef MailBackgroundSyncWorker =
    Future<int> Function(MailOperationLease lease, {String? folderId});

/// Coordinates OS background fetch & APNs/FCM silent push wakes across
/// registered mail accounts with per-account deduplication, error isolation,
/// and strict per-wake time budgets (compatible with iOS 30s background limits).
final class MailBackgroundSyncDispatcher {
  MailBackgroundSyncDispatcher({
    this.platformAdapter,
    this.perAccountTimeout = const Duration(seconds: 25),
  });

  final MailBackgroundPlatformAdapter? platformAdapter;
  final Duration perAccountTimeout;

  final Map<MailAccountId, MailBackgroundSyncWorker> _workers = {};
  final Map<MailAccountId, Future<MailBackgroundSyncReport>> _inFlight = {};
  bool _disposed = false;

  Set<MailAccountId> get registeredAccounts => Set.unmodifiable(_workers.keys);

  void registerAccount(
    MailAccountId account,
    MailBackgroundSyncWorker worker,
  ) {
    if (_disposed) return;
    _workers[account] = worker;
  }

  void unregisterAccount(MailAccountId account) {
    _workers.remove(account);
  }

  Future<bool> enablePeriodicSync([
    MailBackgroundSyncSchedule schedule = const MailBackgroundSyncSchedule(),
  ]) async {
    final adapter = platformAdapter;
    if (adapter == null || _disposed) return false;
    return adapter.registerPeriodicSync(schedule);
  }

  Future<void> disablePeriodicSync([
    String taskIdentifier = 'com.crispoffice.mail.backgroundSync',
  ]) async {
    final adapter = platformAdapter;
    if (adapter == null) return;
    await adapter.cancelPeriodicSync(taskIdentifier);
  }

  /// Dispatches an OS background fetch or APNs/FCM silent push wake to matching
  /// registered accounts concurrently, deduplicating any already-running wake
  /// for the same account.
  Future<List<MailBackgroundSyncReport>> handleWake(
    MailPushWakePayload payload,
  ) async {
    if (_disposed || _workers.isEmpty) return const [];
    final targets = payload.accountId == null
        ? _workers.entries.toList()
        : _workers.entries
              .where((e) => e.key.value == payload.accountId)
              .toList();
    if (targets.isEmpty) return const [];
    return Future.wait([
      for (final entry in targets)
        _runAccount(entry.key, entry.value, folderId: payload.folderId),
    ]);
  }

  Future<MailBackgroundSyncReport> _runAccount(
    MailAccountId account,
    MailBackgroundSyncWorker worker, {
    String? folderId,
  }) {
    final existing = _inFlight[account];
    if (existing != null) return existing;

    final future = () async {
      final sw = Stopwatch()..start();
      final session = MailAccountSession(account);
      final lease = session.begin();
      try {
        final count = await worker(lease, folderId: folderId).timeout(
          perAccountTimeout,
          onTimeout: () {
            session.dispose();
            throw TimeoutException('Background sync timed out.');
          },
        );
        return MailBackgroundSyncReport(
          accountId: account,
          changedCount: count,
          succeeded: true,
          duration: sw.elapsed,
        );
      } on Object {
        return MailBackgroundSyncReport(
          accountId: account,
          changedCount: 0,
          succeeded: false,
          duration: sw.elapsed,
        );
      } finally {
        session.dispose();
        _inFlight.remove(account);
      }
    }();
    _inFlight[account] = future;
    return future;
  }

  void dispose() {
    _disposed = true;
    _workers.clear();
  }
}
