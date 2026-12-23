import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:quds_office_studio/studio_mail_offline_downloads.dart';
import 'package:quds_office_studio/studio_mail_offline_history.dart';
import 'package:quds_office_studio/studio_mail_offline_status.dart';
import 'package:quds_office_studio/studio_mail_sync_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';

class _CoverageStore extends Fake implements StudioMailFolderOfflineStore {
  int calls = 0;
  @override
  Future<MailFolderOfflineCoverage> loadFolderOfflineCoverage(
    MailMailboxId mailbox,
  ) async {
    calls++;
    return (headers: 12800, readable: 6123);
  }
}

void main() {
  testWidgets(
    'offline footer uses compact coverage and displays scoped retry',
    (tester) async {
      final mailbox = MailMailboxId(
        'INBOX',
        account: MailAccountId(
          'one',
          profile: MailProfileId('fixtures', hostId: 'offline-status'),
        ),
      );
      final store = _CoverageStore();
      final history = StudioMailOfflineHistory();
      final downloads = StudioMailOfflineDownloads();
      final gate = Completer<void>();
      final done = Completer<void>();
      addTearDown(history.dispose);
      addTearDown(downloads.dispose);
      const strings = StudioStrings(StudioLanguage.en);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(
                width: 150,
                child: StudioMailOfflineStatus(
                  store: store,
                  mailbox: mailbox,
                  history: history,
                  downloads: downloads,
                  strings: strings,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Offline 6.1k/12.8k'), findsOneWidget);
      expect(
        find.byTooltip(strings.mailSyncOfflineCoverage(6123, 12800)),
        findsOneWidget,
      );

      final retry = DateTime.now().add(const Duration(minutes: 2));
      final pending = history.prefetchRecent(mailbox, (progress) async {
        progress(0, null);
        await gate.future;
        progress(12, null);
        await done.future;
        progress(12, retry);
      });
      await tester.pump();
      expect(find.text(strings.mailOfflineCaching), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      gate.complete();
      await tester.pump();
      expect(find.text('Saving mail offline · 12'), findsOneWidget);
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        isNull,
      );
      done.complete();
      await pending;
      await tester.pump();
      expect(find.textContaining('Offline retry at'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, contains('Retry after'));
      expect(
        tooltip.message,
        contains(strings.mailSyncOfflineCoverage(6123, 12800)),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(store.calls, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
