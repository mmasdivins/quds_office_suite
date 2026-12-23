import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A calendar that expands nothing and keeps events in memory.
final class _Calendar implements CalendarClient {
  final entries = <CalendarEntry>[];
  int? failAfter;
  var _next = 0;

  @override
  Future<List<CalendarInfo>> calendars() async => [
    (id: 'main', name: 'Kalender', canWrite: true),
    (id: 'team', name: 'Team', canWrite: false),
  ];

  @override
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  ) async => [...entries];

  @override
  Future<void> create(CalendarInfo calendar, CalendarDraft draft) async {
    if (failAfter == entries.length) {
      throw const CliException('The server could not be reached.');
    }
    entries.add(CalendarEntry('event-${_next++}', draft, editable: true));
  }

  @override
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  ) async => entries[entries.indexOf(entry)] = CalendarEntry(
    entry.id,
    draft,
    editable: true,
  );

  @override
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry) async =>
      entries.remove(entry);

  @override
  Future<List<String>> tags() async => ['Lehre'];

  @override
  void close() {}
}

void main() {
  late Directory directory;
  late MemorySecretStore store;
  late _Calendar calendar;
  late File environment;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crispoffice-cli');
    store = MemorySecretStore();
    calendar = _Calendar();
    environment = File(p.join(directory.path, 'account.env'));
    await environment.writeAsString(
      'export EWS_SERVER=mail.example.test\n'
      'EWS_DOMAIN="EXAMPLE"\n'
      "EWS_LOGIN='ada'\n"
      'EWS_MAIL=ada@example.test\n'
      'EWS_PW=s3cret=#value\r\n',
    );
  });
  tearDown(() => directory.delete(recursive: true));

  Future<({int code, String out, String err})> run(
    List<String> arguments,
  ) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCrispOffice(
      arguments,
      output: out,
      errors: err,
      openStore: () => store,
      connect: (_) => calendar,
      now: () => DateTime(2026, 12, 14, 12),
    );
    return (code: code, out: '$out', err: '$err');
  }

  Future<void> addAccount() async => expect(
    (await run(['accounts', 'add', '--env-file', environment.path])).code,
    0,
  );

  group('accounts', () {
    test(
      'saves the record the desktop app reads and hides the password',
      () async {
        await addAccount();
        final saved =
            jsonDecode((await store.read(AccountCatalog.key))!)
                as Map<String, Object?>;
        final record =
            (saved['accounts']! as List<Object?>).single!
                as Map<String, Object?>;
        expect(record, containsPair('provider', 'ews'));
        expect(
          record,
          containsPair('url', 'https://mail.example.test/EWS/Exchange.asmx'),
        );
        expect(record, containsPair('login', 'ada'));
        expect(record, containsPair('domain', 'EXAMPLE'));
        expect(record, containsPair('mailbox', 'ada@example.test'));
        expect(record, containsPair('secret', 's3cret=#value'));
        expect(record['services'], ['tasks', 'calendar', 'mail']);
        expect(saved['active'], ['ews', record['id']]);

        for (final arguments in [
          ['accounts', 'list'],
          ['--json', 'accounts', 'list'],
        ]) {
          final listed = await run(arguments);
          expect(listed.out, contains('ada@example.test'));
          expect(listed.out, isNot(contains('s3cret')));
        }
      },
    );

    test('updates the same route and keeps fields set by the app', () async {
      await addAccount();
      final saved =
          jsonDecode((await store.read(AccountCatalog.key))!)
              as Map<String, Object?>;
      ((saved['accounts']! as List<Object?>).single!
          as Map<String, Object?>)['lists'] = [
        'kept',
      ];
      await store.update({AccountCatalog.key: jsonEncode(saved)});
      await environment.writeAsString(
        'EWS_SERVER=mail.example.test\nEWS_DOMAIN=EXAMPLE\nEWS_LOGIN=ada\n'
        'EWS_MAIL=ada@example.test\nEWS_PW=changed\n',
      );
      await addAccount();
      final accounts = (await AccountCatalog(store).load()).accounts;
      expect(accounts.single.secret, 'changed');
      expect(accounts.single.record['lists'], ['kept']);
    });

    test('chooses services and removes the account with its secrets', () async {
      await addAccount();
      expect(
        (await run(['accounts', 'services', 'ada', '--use', 'calendar'])).out,
        'calendar\n',
      );
      expect((await run(['accounts', 'remove', 'ada'])).code, 1);
      expect((await run(['accounts', 'remove', 'ada', '--yes'])).code, 0);
      final saved = await store.read(AccountCatalog.key);
      expect(jsonDecode(saved!), {'active': null, 'accounts': <Object?>[]});
    });

    test('a Windows store survives reopening and is encrypted', () async {
      final file = File(p.join(directory.path, 'app', 'store.dat'));
      await WindowsSecretStore(file).update({'first': 'grün', 'second': 'b'});
      await WindowsSecretStore(file).update({'second': null});
      expect(await WindowsSecretStore(file).read('first'), 'grün');
      expect(await WindowsSecretStore(file).read('second'), isNull);
      expect(latin1.decode(await file.readAsBytes()), isNot(contains('first')));
      expect(file.parent.listSync(), hasLength(1));

      await file.writeAsString('damaged');
      await expectLater(
        WindowsSecretStore(file).update({'first': 'lost'}),
        throwsA(isA<CliException>()),
      );
      expect(await file.readAsString(), 'damaged');
    }, testOn: 'windows');
  });

  group('calendar', () {
    setUp(addAccount);

    test('adds a tagged all-day event once', () async {
      final arguments = [
        'calendar',
        'add',
        '--title',
        'Klausur',
        '--date',
        '2027-02-08',
        '--through',
        '2027-02-10',
        '--tag',
        'Lehre,Prüfung',
      ];
      expect((await run(arguments)).code, 0);
      final event = calendar.entries.single.event;
      expect(event.start, DateTime.utc(2027, 2, 8));
      expect(event.end, DateTime.utc(2027, 2, 11));
      expect(event.tags, ['Lehre', 'Prüfung']);
      expect((await run(arguments)).out, '0 added, 1 already present.\n');
      expect(calendar.entries, hasLength(1));
    });

    test('an account adds its own tags to new events', () async {
      final rule = ['accounts', 'tags', 'ada', '--add', 'Feiertag=Frei'];
      expect((await run(rule)).out, 'Feiertag: Frei\n');
      // Updating the password keeps the rules.
      await addAccount();
      await run([
        'calendar', 'holidays', '--set', 'public', //
        '--from', '2027-03-26', '--to', '2027-03-26',
      ]);
      await run([
        'calendar', 'add', '--title', 'X', //
        '--date', '2027-02-08', '--tag', 'Lehre',
      ]);
      expect(
        [for (final entry in calendar.entries) entry.event.tags],
        [
          ['Feiertag', 'Frei'],
          ['Lehre'],
        ],
      );
      expect(
        (await run(['accounts', 'tags', 'ada', '--add', 'Feiertag'])).code,
        64,
      );
      final removed = ['accounts', 'tags', 'ada', '--remove', 'Feiertag'];
      expect((await run(removed)).out, isEmpty);
    });

    test('rejects impossible dates and mixed event kinds', () async {
      for (final extra in [
        ['--date', '2027-02-30'],
        ['--date', '2027-02-03', '--through', '2027-02-01'],
        ['--date', '2027-02-03', '--start', '2027-02-03T10:00'],
        ['--start', '2027-02-03T10:00', '--end', '2027-02-03T09:00'],
        ['--start', '2027-02-03T25:00', '--end', '2027-02-04T09:00'],
      ]) {
        final result = await run(['calendar', 'add', '--title', 'X', ...extra]);
        expect(result.code, 64, reason: '$extra');
      }
      expect(calendar.entries, isEmpty);
    });

    test('edits only the given fields', () async {
      await run([
        'calendar', 'add', '--title', 'Alt', //
        '--start', '2027-02-03T10:00', '--end', '2027-02-03T11:00',
        '--tag', 'Lehre',
      ]);
      final before = calendar.entries.single;
      final result = await run([
        'calendar', 'edit', '--id', before.id, //
        '--on', '2027-02-03', '--title', 'Neu',
      ]);
      expect(result.code, 0);
      final after = calendar.entries.single.event;
      expect(after.title, 'Neu');
      expect(after.start, before.event.start);
      expect(after.tags, ['Lehre']);
    });

    test('lists offered and used tags', () async {
      await run([
        'calendar', 'add', '--title', 'X', //
        '--date', '2027-02-08', '--tag', 'Neu,Lehre',
      ]);
      expect((await run(['calendar', 'tags'])).out, 'Lehre\nNeu\n');
    });

    test('previews deletion until it is confirmed', () async {
      for (final (title, tag) in [('A', 'x'), ('B', 'y')]) {
        await run([
          'calendar', 'add', '--title', title, //
          '--date', '2027-02-08', '--tag', tag,
        ]);
      }
      expect((await run(['calendar', 'delete'])).code, 64);
      final preview = await run(['--json', 'calendar', 'delete', '--tag', 'x']);
      final revision = (jsonDecode(preview.out) as Map)['revision'] as String;
      expect(calendar.entries, hasLength(2));
      final stale = await run([
        'calendar',
        'delete',
        '--tag',
        'x',
        '--yes',
        '--expect-revision',
        'sha256:stale',
      ]);
      expect(stale.code, 1);
      expect(calendar.entries, hasLength(2));
      final deleted = await run([
        'calendar',
        'delete',
        '--tag',
        'x',
        '--yes',
        '--expect-revision',
        revision,
      ]);
      expect(deleted.code, 0);
      expect(calendar.entries.single.event.title, 'B');
    });

    test(
      'export and import keep dates, tags, and special characters',
      () async {
        await run([
          'calendar', 'add', '--title', 'Tag; mit, Zeichen', //
          '--date', '2027-02-08', '--tag', 'Feiertag',
        ]);
        await run([
          'calendar', 'add', '--title', 'Termin', //
          '--start', '2027-07-03T10:00', '--end', '2027-07-03T11:30',
        ]);
        final before = [for (final entry in calendar.entries) entry.event];
        final path = p.join(directory.path, 'events.ics');
        expect((await run(['calendar', 'export', path])).err, isEmpty);
        calendar.entries.clear();
        expect(
          (await run(['calendar', 'import', path, '--tag', 'neu'])).code,
          0,
        );
        expect(calendar.entries, hasLength(2));
        for (final (index, entry) in calendar.entries.indexed) {
          expect(entry.event.sameSlot(before[index]), isTrue);
          expect(entry.event.tags, [...before[index].tags, 'neu']);
        }
      },
    );

    test(
      'a dry run writes nothing, and a failed run can be repeated',
      () async {
        final arguments = ['calendar', 'holidays', '--to', '2027-12-31'];
        final preview = await run([...arguments, '--dry-run']);
        expect(preview.out, contains('Would add  2027-03-26  Karfreitag'));
        expect(calendar.entries, isEmpty);

        calendar.failAfter = 5;
        final failed = await run(arguments);
        expect(failed.code, 1);
        expect(failed.err, contains('5 of'));
        calendar.failAfter = null;
        expect((await run(arguments)).out, contains('5 already present.'));
        expect(
          calendar.entries.map((entry) => entry.event.title),
          containsAll([
            'Karfreitag',
            'Osterferien BW',
            'Semesterferien Uni Tübingen',
          ]),
        );
      },
    );

    test('a read-only calendar is refused', () async {
      final result = await run([
        'calendar', 'add', '--calendar', 'team', //
        '--title', 'X', '--date', '2027-02-08',
      ]);
      expect(result.code, 1);
      expect(result.err, contains('read-only'));
    });
  });
}
