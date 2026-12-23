import 'dart:async';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:test/test.dart';

final class _FakePlatformAdapter implements MailBackgroundPlatformAdapter {
  MailBackgroundSyncSchedule? registeredSchedule;
  String? cancelledTaskId;

  @override
  Future<bool> registerPeriodicSync(MailBackgroundSyncSchedule schedule) async {
    registeredSchedule = schedule;
    return true;
  }

  @override
  Future<void> cancelPeriodicSync(String taskIdentifier) async {
    cancelledTaskId = taskIdentifier;
  }

  @override
  Future<String?> registerPushToken() async => 'apns-token-123';
}

void main() {
  test('Task 21: MailBackgroundSyncDispatcher registers, deduplicates, isolates errors, and enforces timeouts', () async {
    final adapter = _FakePlatformAdapter();
    final dispatcher = MailBackgroundSyncDispatcher(
      platformAdapter: adapter,
      perAccountTimeout: const Duration(milliseconds: 120),
    );
    addTearDown(dispatcher.dispose);

    expect(await dispatcher.enablePeriodicSync(), isTrue);
    expect(
      adapter.registeredSchedule?.taskIdentifier,
      'com.crispoffice.mail.backgroundSync',
    );

    final acctA = MailAccountId(
      'acc-a',
      profile: MailProfileId('ews', hostId: 'mail.example.com'),
    );
    final acctB = MailAccountId(
      'acc-b',
      profile: MailProfileId('imap', hostId: 'imap.example.com'),
    );

    var aCalls = 0;
    final gate = Completer<void>();
    dispatcher.registerAccount(acctA, (lease, {folderId}) async {
      aCalls++;
      await gate.future;
      return 3;
    });
    dispatcher.registerAccount(acctB, (lease, {folderId}) async {
      throw StateError('network down');
    });

    // Two concurrent wakes for acctA must deduplicate into one worker call!
    final w1 = dispatcher.handleWake(
      const MailPushWakePayload(platform: 'apns', accountId: 'acc-a'),
    );
    final w2 = dispatcher.handleWake(
      const MailPushWakePayload(platform: 'apns', accountId: 'acc-a'),
    );
    gate.complete();
    final r1 = await w1;
    final r2 = await w2;
    expect(aCalls, 1);
    expect(r1.single.succeeded, isTrue);
    expect(r1.single.changedCount, 3);
    expect(r2.single.changedCount, 3);

    // Broadcast wake isolates acctB failure while acctA succeeds
    final allReports = await dispatcher.handleWake(
      const MailPushWakePayload(platform: 'background_fetch'),
    );
    expect(allReports, hasLength(2));
    expect(
      allReports.firstWhere((r) => r.accountId == acctA).succeeded,
      isTrue,
    );
    expect(
      allReports.firstWhere((r) => r.accountId == acctB).succeeded,
      isFalse,
    );

    // Timeout enforcement
    final acctSlow = MailAccountId(
      'acc-slow',
      profile: MailProfileId('jmap', hostId: 'jmap.example.com'),
    );
    dispatcher.registerAccount(acctSlow, (lease, {folderId}) async {
      await Future<void>.delayed(const Duration(seconds: 2));
      return 1;
    });
    final slowReport = await dispatcher.handleWake(
      const MailPushWakePayload(platform: 'fcm', accountId: 'acc-slow'),
    );
    expect(slowReport.single.succeeded, isFalse);

    await dispatcher.disablePeriodicSync();
    expect(adapter.cancelledTaskId, 'com.crispoffice.mail.backgroundSync');
  });
}
