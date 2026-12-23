import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

/// Snapshot of one account managed by [StudioMailMultiAccountSyncCoordinator].
final class StudioMailMultiAccountState {
  const StudioMailMultiAccountState({
    required this.account,
    required this.label,
    this.inbox,
    this.headers = const [],
    this.syncing = false,
    this.pushActive = false,
    this.lastSyncedAt,
    this.lastError,
  });

  final MailAccountId account;
  final String label;
  final MailMailbox? inbox;
  final List<MailHeaderRecord> headers;
  final bool syncing;
  final bool pushActive;
  final DateTime? lastSyncedAt;
  final String? lastError;

  StudioMailMultiAccountState copyWith({
    MailMailbox? inbox,
    List<MailHeaderRecord>? headers,
    bool? syncing,
    bool? pushActive,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
  }) => StudioMailMultiAccountState(
    account: account,
    label: label,
    inbox: inbox ?? this.inbox,
    headers: headers ?? this.headers,
    syncing: syncing ?? this.syncing,
    pushActive: pushActive ?? this.pushActive,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

/// One aggregated message entry across all concurrently synced accounts.
typedef StudioUnifiedHeaderItem = ({
  MailAccountId account,
  String accountLabel,
  MailHeaderRecord header,
});

final class _ManagedAccount {
  _ManagedAccount({
    required this.account,
    required this.label,
    required this.provider,
    required this.session,
    this.onDispose,
  }) : state = StudioMailMultiAccountState(account: account, label: label);

  final MailAccountId account;
  final String label;
  final MailProvider provider;
  final MailAccountSession session;
  final VoidCallback? onDispose;
  StudioMailMultiAccountState state;
  bool disposed = false;
  bool pushLoopRunning = false;
}

/// Coordinates true concurrent multi-account mailbox synchronization and push
/// watching (ActiveSync `Ping`, EWS Streaming, IMAP `IDLE`, JMAP SSE) across
/// all configured mail accounts, isolating errors per account and publishing a
/// merged Unified Inbox header stream.
class StudioMailMultiAccountSyncCoordinator extends ChangeNotifier {
  StudioMailMultiAccountSyncCoordinator({this.pageSize = 50});

  final int pageSize;
  final Map<MailAccountId, _ManagedAccount> _accounts = {};
  bool _disposed = false;

  List<StudioMailMultiAccountState> get accounts => List.unmodifiable([
    for (final entry in _accounts.values) entry.state,
  ]);

  StudioMailMultiAccountState? stateFor(MailAccountId account) =>
      _accounts[account]?.state;

  /// Merged headers across all synced accounts, sorted newest-first.
  List<StudioUnifiedHeaderItem> get unifiedHeaders {
    final merged = <StudioUnifiedHeaderItem>[
      for (final entry in _accounts.values)
        for (final header in entry.state.headers)
          (account: entry.account, accountLabel: entry.label, header: header),
    ];
    merged.sort((a, b) {
      final at = a.header.envelope.sentAt?.millisecondsSinceEpoch ?? 0;
      final bt = b.header.envelope.sentAt?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });
    return List.unmodifiable(merged);
  }

  /// Registers a connected account provider so it participates in concurrent
  /// multi-account sync and optional push watching.
  void addAccount({
    required MailAccountId account,
    required String label,
    required MailProvider provider,
    MailAccountSession? session,
    VoidCallback? onDispose,
  }) {
    if (_disposed) return;
    removeAccount(account);
    _accounts[account] = _ManagedAccount(
      account: account,
      label: label,
      provider: provider,
      session: session ?? MailAccountSession(account),
      onDispose: onDispose,
    );
    _notify();
  }

  /// Removes and disposes an account's session and push watchers.
  void removeAccount(MailAccountId account) {
    final removed = _accounts.remove(account);
    if (removed == null) return;
    removed.disposed = true;
    removed.session.dispose();
    removed.onDispose?.call();
    _notify();
  }

  /// Synchronizes all registered accounts concurrently with per-account error
  /// isolation (a failure in one account never interrupts sibling accounts).
  Future<void> syncAll() async {
    if (_disposed || _accounts.isEmpty) return;
    await Future.wait([
      for (final id in _accounts.keys.toList()) syncAccount(id),
    ]);
  }

  /// Synchronizes a single registered account's Inbox headers.
  Future<void> syncAccount(MailAccountId account) async {
    final entry = _accounts[account];
    if (_disposed || entry == null || entry.disposed) return;
    entry.state = entry.state.copyWith(syncing: true, clearError: true);
    _notify();
    try {
      final lease = entry.session.begin();
      MailMailbox? inbox = entry.state.inbox;
      if (inbox == null) {
        final boxesRes = await entry.provider.listMailboxes(lease);
        if (entry.disposed || _disposed) return;
        switch (boxesRes) {
          case MailSuccess(:final value):
            inbox =
                value
                    .where(
                      (b) =>
                          b.isInbox || b.displayName.toLowerCase() == 'inbox',
                    )
                    .firstOrNull ??
                value.firstOrNull;
          case MailFailure(:final problem):
            entry.state = entry.state.copyWith(
              syncing: false,
              lastError: problem.code.name,
            );
            _notify();
            return;
        }
      }
      if (inbox == null) {
        entry.state = entry.state.copyWith(
          syncing: false,
          lastError: 'no_mailbox',
        );
        _notify();
        return;
      }
      final headersRes = await entry.provider.fetchHeaders(
        inbox.id,
        limit: pageSize,
        lease: entry.session.begin(),
      );
      if (entry.disposed || _disposed) return;
      switch (headersRes) {
        case MailSuccess(:final value):
          entry.state = entry.state.copyWith(
            inbox: inbox,
            headers: List.unmodifiable(value.messages),
            syncing: false,
            lastSyncedAt: DateTime.now().toUtc(),
            clearError: true,
          );
        case MailFailure(:final problem):
          entry.state = entry.state.copyWith(
            inbox: inbox,
            syncing: false,
            lastError: problem.code.name,
          );
      }
    } on Object catch (error) {
      if (!entry.disposed && !_disposed) {
        entry.state = entry.state.copyWith(
          syncing: false,
          lastError: error.toString(),
        );
      }
    }
    _notify();
  }

  /// Starts concurrent push watchers (`MailFolderPushProvider`) for all
  /// registered accounts whose Inbox has been discovered.
  void startPushWatchers({int heartbeatSeconds = 480}) {
    for (final entry in _accounts.values) {
      if (entry.disposed ||
          entry.pushLoopRunning ||
          entry.state.inbox == null ||
          entry.provider is! MailFolderPushProvider) {
        continue;
      }
      entry.pushLoopRunning = true;
      entry.state = entry.state.copyWith(pushActive: true);
      _notify();
      unawaited(
        _runPushLoop(entry, heartbeatSeconds: heartbeatSeconds),
      );
    }
  }

  Future<void> _runPushLoop(
    _ManagedAccount entry, {
    required int heartbeatSeconds,
  }) async {
    final push = entry.provider as MailFolderPushProvider;
    try {
      while (!_disposed && !entry.disposed) {
        final inbox = entry.state.inbox;
        if (inbox == null) break;
        final result = await push.waitForFolderChanges(
          inbox.id,
          heartbeatSeconds: heartbeatSeconds,
          lease: entry.session.begin(),
        );
        if (_disposed || entry.disposed) break;
        switch (result) {
          case MailSuccess(:final value):
            if (value.hasChanges) {
              await syncAccount(entry.account);
            }
          case MailFailure(:final problem):
            if (problem.code == MailProblemCode.cancelled ||
                problem.code == MailProblemCode.unsupported) {
              return;
            }
            // Brief backoff before retrying transient push failures.
            await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
    } finally {
      entry.pushLoopRunning = false;
      if (!_disposed && !entry.disposed) {
        entry.state = entry.state.copyWith(pushActive: false);
        _notify();
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final entry in _accounts.values) {
      entry.disposed = true;
      entry.session.dispose();
      entry.onDispose?.call();
    }
    _accounts.clear();
    super.dispose();
  }
}
