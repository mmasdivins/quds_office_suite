@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs against a real CalDAV server: see tool/ci/caldav.sh.
void main() {
  final url = Platform.environment['CRISPOFFICE_TEST_CALDAV'];

  test('calendar commands work with a CalDAV server', () async {
    final directory = await Directory.systemTemp.createTemp('crispoffice-dav');
    addTearDown(() => directory.delete(recursive: true));
    final store = MemorySecretStore();
    Future<String> run(List<String> arguments) async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runCrispOffice(
        arguments,
        output: out,
        errors: err,
        openStore: () => store,
        connect: (account) =>
            openCalendarClient(account, allowLoopbackHttp: true),
        now: () => DateTime(2026, 12, 14, 12),
      );
      expect('$err', isEmpty, reason: '$arguments');
      expect(code, 0, reason: '$arguments');
      return '$out';
    }

    Future<List<Map<String, Object?>>> list(List<String> arguments) async =>
        (jsonDecode(await run(['--json', 'calendar', 'list', ...arguments]))
                as List<Object?>)
            .cast();

    final environment = File(p.join(directory.path, 'account.env'));
    await environment.writeAsString(
      'CALDAV_URL=$url\nCALDAV_LOGIN=ada\nCALDAV_PW=secret\n',
    );
    await run(['accounts', 'add', '--env-file', environment.path]);
    expect(await run(['accounts', 'test', 'ada']), contains('1 calendar'));

    final holidays = [
      'calendar', 'holidays', '--set', 'public', //
      '--from', '2027-01-01', '--to', '2027-12-31',
    ];
    expect(await run(holidays), contains('12 added, 0 already present.'));
    expect(await run(holidays), contains('0 added, 12 already present.'));

    await run([
      'calendar', 'add', '--title', 'Prüfung; Teil 1, A', //
      '--start', '2027-02-08T10:00', '--end', '2027-02-08T11:30',
      '--tag', 'Lehre', '--location', 'Raum 1',
    ]);
    final added = (await list(['--tag', 'Lehre'])).single;
    expect(added['title'], 'Prüfung; Teil 1, A');
    expect(added['start'], DateTime(2027, 2, 8, 10).toUtc().toIso8601String());
    expect(added['location'], 'Raum 1');

    await run([
      'calendar', 'edit', '--id', added['id']! as String, //
      '--on', '2027-02-08', '--tag', 'Lehre,Neu',
    ]);
    final edited = (await list(['--tag', 'Neu'])).single;
    expect({...edited, 'tags': null}, {...added, 'tags': null});

    final file = File(p.join(directory.path, 'series.ics'));
    await file.writeAsString(
      'BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\nUID:a\nSUMMARY:Kurs\n'
      'DTSTART;VALUE=DATE:20270405\nRRULE:FREQ=WEEKLY;COUNT=3\n'
      'END:VEVENT\nEND:VCALENDAR\n',
    );
    await run(['calendar', 'import', file.path]);
    expect(
      [
        for (final event in await list(['--title', 'Kurs'])) event['start'],
      ],
      ['2027-04-05', '2027-04-12', '2027-04-19'],
    );

    await run(['calendar', 'delete', '--tag', 'Feiertag', '--yes']);
    expect(await list([]), hasLength(4));
  }, skip: url == null);
}
