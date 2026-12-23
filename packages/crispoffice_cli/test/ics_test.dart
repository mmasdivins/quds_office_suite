import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:test/test.dart';

const _newYork = '''
BEGIN:VTIMEZONE
TZID:New York
BEGIN:DAYLIGHT
DTSTART:20070311T020000
TZOFFSETFROM:-0500
TZOFFSETTO:-0400
RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU
END:DAYLIGHT
BEGIN:STANDARD
DTSTART:20071104T020000
TZOFFSETFROM:-0400
TZOFFSETTO:-0500
RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU
END:STANDARD
END:VTIMEZONE
''';

IcsImport _read(String body, {DateTime? from, DateTime? until}) => readIcs(
  'BEGIN:VCALENDAR\nVERSION:2.0\n$body\nEND:VCALENDAR\n',
  from: from ?? DateTime.utc(2026),
  until: until ?? DateTime.utc(2027, 12, 31),
);

String _event(String lines) => 'BEGIN:VEVENT\nUID:a\n$lines\nEND:VEVENT';

List<String> _days(String rule, {String start = '20260105', DateTime? until}) =>
    [
      for (final event in _read(
        _event('SUMMARY:X\nDTSTART;VALUE=DATE:$start\n$rule'),
        until: until,
      ).events)
        event.start.toIso8601String().substring(0, 10),
    ];

void main() {
  test('expands the common rules', () {
    expect(_days('RRULE:FREQ=DAILY;INTERVAL=2;COUNT=3'), [
      '2026-01-05', '2026-01-07', '2026-01-09', //
    ]);
    expect(_days('RRULE:FREQ=WEEKLY;BYDAY=MO,TH;UNTIL=20260115'), [
      '2026-01-05', '2026-01-08', '2026-01-12', '2026-01-15', //
    ]);
    // A month without a 31st is skipped.
    expect(_days('RRULE:FREQ=MONTHLY;COUNT=3', start: '20260131'), [
      '2026-01-31', '2026-03-31', '2026-05-31', //
    ]);
    expect(_days('RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=2', start: '20260130'), [
      '2026-01-30',
      '2026-02-27',
    ]);
    expect(
      _days(
        'RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=2',
        start: '20260130',
      ),
      ['2026-01-30', '2026-02-27'],
    );
    expect(
      _days('RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=2', start: '20260131'),
      ['2026-01-31', '2026-02-28'],
    );
    // Thanksgiving.
    expect(
      _days(
        'RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH;COUNT=2',
        start: '20261126',
      ),
      ['2026-11-26', '2027-11-25'],
    );
    expect(
      _days(
        'RRULE:FREQ=YEARLY;COUNT=2',
        start: '20240229',
        until: DateTime.utc(2030),
      ),
      ['2028-02-29'],
      reason: 'the first instance is before the range',
    );
  });

  test('biweekly rules respect the first day of the week', () {
    // The example from RFC 5545.
    String rule(String day) =>
        'RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=$day';
    expect(_days(rule('MO'), start: '20260106'), [
      '2026-01-06', '2026-01-11', '2026-01-20', '2026-01-25', //
    ]);
    expect(_days(rule('SU'), start: '20260106'), [
      '2026-01-06', '2026-01-18', '2026-01-20', '2026-02-01', //
    ]);
  });

  test('applies exceptions, extra dates, and changed instances', () {
    final (:events, :cut) = _read(
      '${_event('SUMMARY:Kurs\nDTSTART:20260105T090000Z\n'
      'DTEND:20260105T100000Z\nRRULE:FREQ=WEEKLY;COUNT=4\n'
      'EXDATE:20260112T090000Z\nRDATE:20260107T090000Z')}\n'
      '${_event('SUMMARY:Verlegt\nRECURRENCE-ID:20260119T090000Z\n'
      'DTSTART:20260120T090000Z\nDTEND:20260120T100000Z')}\n'
      '${_event('STATUS:CANCELLED\nRECURRENCE-ID:20260126T090000Z\n'
      'DTSTART:20260126T090000Z')}',
    );
    expect(cut, isEmpty);
    expect(
      [for (final event in events) (event.title, event.start.day)],
      [('Kurs', 5), ('Kurs', 7), ('Verlegt', 20)],
    );
  });

  test('keeps the wall clock of another time zone across its changes', () {
    final events = _read(
      '$_newYork${_event('SUMMARY:Call\n'
      'DTSTART;TZID=New York:20260301T090000\n'
      'DTEND;TZID=New York:20260301T093000\n'
      'EXDATE:20260315T130000Z\n'
      'RRULE:FREQ=WEEKLY;UNTIL=20260322T130000Z')}',
    ).events;
    expect(
      [for (final event in events) event.start],
      [
        DateTime.utc(2026, 3, 1, 14),
        // Daylight saving time starts on 8 March.
        DateTime.utc(2026, 3, 8, 13),
        DateTime.utc(2026, 3, 22, 13),
      ],
    );
    expect(events.first.end, DateTime.utc(2026, 3, 1, 14, 30));
  });

  test('stops an endless series and reports it', () {
    final (:events, :cut) = _read(
      _event(
        'SUMMARY:Geburtstag\nDTSTART;VALUE=DATE:19900315\nRRULE:FREQ=YEARLY',
      ),
    );
    expect([for (final event in events) event.start.year], [2026, 2027]);
    expect(cut, {'Geburtstag'});
    expect(_days('RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30'), ['2026-01-05']);
  });

  test('reads folded lines, escapes, and categories', () {
    final event = _read(
      _event(
        'SUMMARY:Ein\\, zwei\\; dr\n ei\nCATEGORIES:A\\,B,C\n'
        'DTSTART:20260105T090000Z\nDURATION:PT1H30M\n'
        'X-NOTE;X="a:b;c":ignored',
      ),
    ).events.single;
    expect(event.title, 'Ein, zwei; drei');
    expect(event.tags, ['A,B', 'C']);
    expect(event.end, DateTime.utc(2026, 1, 5, 10, 30));
  });

  test('refuses what it cannot represent', () {
    for (final lines in [
      'DTSTART:20260105T090000Z\nRRULE:FREQ=HOURLY',
      'DTSTART:20260105T090000Z\nRRULE:FREQ=YEARLY;BYWEEKNO=3',
      'DTSTART:20260105T090000Z\nRRULE:FREQ=DAILY;INTERVAL=0',
      'DTSTART:morgen',
      'SUMMARY:ohne Beginn',
    ]) {
      expect(() => _read(_event(lines)), throwsA(isA<CliException>()));
    }
    expect(
      () =>
          readIcs('Hallo', from: DateTime.utc(2026), until: DateTime.utc(2027)),
      throwsA(isA<CliException>()),
    );
  });
}
