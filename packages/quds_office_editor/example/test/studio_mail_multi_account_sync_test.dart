import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/studio_mail_multi_account_sync.dart';

final class _ConcurrentFakeProvider
    implements MailProvider, MailFolderPushProvider {
  _ConcurrentFakeProvider(
    this.account,
    this.messages, {
    this.failFetch = false,
  });

  @override
  final MailAccountId account;
  List<MailHeaderRecord> messages;
  final bool failFetch;
  final Completer<MailResult<MailPushNotification>> pushGate = Completer();

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(MailCapabilities(const {MailCapability.mail}));

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(
      id: MailMailboxId('inbox', account: account),
      displayName: 'Inbox',
      isInbox: true,
    ),
  ]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (failFetch) {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    }
    return MailSuccess(MailHeaderPage(messages: messages));
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailSyncPage(
      mailbox: mailbox,
      upserts: const [],
      tombstones: const [],
      next: MailCursor(mailbox: mailbox, value: 'c1'),
      hasMore: false,
    ),
  );

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    if (!pushGate.isCompleted) {
      return pushGate.future;
    }
    return const MailFailure(MailProblem(MailProblemCode.cancelled));
  }
}

void main() {
  test('Task 20: StudioMailMultiAccountSyncCoordinator syncs multiple accounts concurrently, isolates errors, and reacts to push', () async {
    final coord = StudioMailMultiAccountSyncCoordinator();
    addTearDown(coord.dispose);

    final acc1 = MailAccountId(
      'acc-1',
      profile: MailProfileId('ews', hostId: 'mail.example.com'),
    );
    final acc2 = MailAccountId(
      'acc-2',
      profile: MailProfileId('jmap', hostId: 'api.fastmail.com'),
    );
    final acc3 = MailAccountId(
      'acc-3',
      profile: MailProfileId('imap', hostId: 'broken.example.com'),
    );

    final p1 = _ConcurrentFakeProvider(acc1, [
      MailHeaderRecord(
        id: MailMessageId('m1'),
        remote: MailOpaqueIdentity(
          account: acc1,
          provider: MailProviderKind.ews,
          value: 'm1',
        ),
        envelope: MailEnvelope(
          subject: 'Older Exchange Mail',
          from: const [MailAddress('boss@example.com')],
          sentAt: DateTime.utc(2026, 12, 20, 9),
        ),
      ),
    ]);
    final p2 = _ConcurrentFakeProvider(acc2, [
      MailHeaderRecord(
        id: MailMessageId('m2'),
        remote: MailOpaqueIdentity(
          account: acc2,
          provider: MailProviderKind.jmap,
          value: 'm2',
        ),
        envelope: MailEnvelope(
          subject: 'Newer JMAP Mail',
          from: const [MailAddress('peer@example.com')],
          sentAt: DateTime.utc(2026, 12, 20, 11),
        ),
      ),
    ]);
    final p3 = _ConcurrentFakeProvider(acc3, const [], failFetch: true);

    coord
      ..addAccount(account: acc1, label: 'Work Exchange', provider: p1)
      ..addAccount(account: acc2, label: 'Personal JMAP', provider: p2)
      ..addAccount(account: acc3, label: 'Offline IMAP', provider: p3);

    await coord.syncAll();

    // Error on acc3 does not block acc1 or acc2; unifiedHeaders is newest-first
    expect(coord.stateFor(acc3)!.lastError, 'unavailable');
    expect(coord.unifiedHeaders, hasLength(2));
    expect(coord.unifiedHeaders.first.header.envelope.subject, 'Newer JMAP Mail');
    expect(coord.unifiedHeaders.last.header.envelope.subject, 'Older Exchange Mail');

    // Push watcher triggers an automatic refresh on acc1
    coord.startPushWatchers();
    p1.messages = [
      ...p1.messages,
      MailHeaderRecord(
        id: MailMessageId('m3'),
        remote: MailOpaqueIdentity(
          account: acc1,
          provider: MailProviderKind.ews,
          value: 'm3',
        ),
        envelope: MailEnvelope(
          subject: 'Instant Push Mail',
          from: const [MailAddress('alert@example.com')],
          sentAt: DateTime.utc(2026, 12, 20, 14),
        ),
      ),
    ];
    p1.pushGate.complete(
      const MailSuccess((
        hasChanges: true,
        changedFolderIds: ['inbox'],
        recommendedHeartbeatSeconds: null,
      )),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(coord.unifiedHeaders, hasLength(3));
    expect(coord.unifiedHeaders.first.header.envelope.subject, 'Instant Push Mail');
  });
}
