import 'dart:io';

import 'package:quds_tasks_caldav/quds_tasks_caldav_native.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

Map<String, String> _loadEnv() {
  final out = <String, String>{...Platform.environment};
  for (final candidate in ['../../../.env', '../../.env', '../.env']) {
    final file = File(candidate);
    if (!file.existsSync()) continue;
    for (final raw in file.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final k = line.substring(0, eq).trim();
      var v = line.substring(eq + 1).trim();
      if (v.length >= 2 &&
          ((v.startsWith('"') && v.endsWith('"')) ||
              (v.startsWith("'") && v.endsWith("'")))) {
        v = v.substring(1, v.length - 1);
      }
      out.putIfAbsent(k, () => v);
    }
    break;
  }
  return out;
}

void main() {
  final env = _loadEnv();
  final liveEnabled = env['CRISPOFFICE_LIVE_TESTS'] == '1';
  final mboxLogin = env['MBOX_LOGIN'] ?? '';
  final mboxPw = env['MBOX_PW'] ?? '';

  test(
    'Live read-only CalDAV Calendar + Tasks discovery against dav.mailbox.org',
    () async {
      final client = createNativeCalDavClient();
      addTearDown(client.close);

      final settings = CalDavConnectionSettings(
        profile: CalDavServerProfile.mailboxOrg,
        username: mboxLogin,
      );
      final account = TaskAccountId('live-mbox-caldav', provider: 'caldav');

      final calProvider = CalDavCalendarProvider(
        account: account,
        settings: settings,
        client: client,
        appPassword: () async => mboxPw,
      );
      final calsRes = await calProvider.discoverCalendars();
      expect(
        calsRes,
        isA<TaskSuccess<List<CalDavCalendar>>>(),
        reason: calsRes is TaskFailure<List<CalDavCalendar>>
            ? 'CalDAV discoverCalendars failed: ${calsRes.problem.code}'
            : null,
      );
      final cals = (calsRes as TaskSuccess<List<CalDavCalendar>>).value;
      expect(cals, isNotEmpty);

      final now = DateTime.now().toUtc();
      final agendaRes = await calProvider.agenda(
        cals.first,
        start: now.subtract(const Duration(days: 7)),
        end: now.add(const Duration(days: 14)),
      );
      expect(agendaRes, isA<TaskSuccess<CalDavAgenda>>());

      final taskProvider = CalDavTaskProvider(
        account: account,
        settings: settings,
        client: client,
        appPassword: () async => mboxPw,
      );
      final listsRes = await taskProvider.discoverLists();
      expect(
        listsRes,
        isA<TaskSuccess<List<CalDavTaskList>>>(),
        reason: listsRes is TaskFailure<List<CalDavTaskList>>
            ? 'CalDAV discoverLists failed: ${listsRes.problem.code}'
            : null,
      );
      final lists = (listsRes as TaskSuccess<List<CalDavTaskList>>).value;
      if (lists.isNotEmpty) {
        final syncRes = await taskProvider.pull(
          lists.first,
          knownRevisions: const {},
        );
        expect(syncRes, isA<TaskSuccess<TaskSyncPage>>());
      }
    },
    skip: (liveEnabled && mboxLogin.isNotEmpty && mboxPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live CalDAV test',
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
