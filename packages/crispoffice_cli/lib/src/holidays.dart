import 'calendar_client.dart';

/// Date sets that `calendar holidays` can add.
enum HolidaySet {
  public('Feiertag'),
  school('Schulferien'),
  university('Semesterferien');

  const HolidaySet(this.tag);

  /// Category given to each entry. It also identifies the set for deletion.
  final String tag;
}

DateTime _d(int year, int month, int day) => DateTime.utc(year, month, day);

/// Gregorian Easter Sunday (Meeus/Jones/Butcher).
DateTime easterSunday(int year) {
  final a = year % 19;
  final b = year ~/ 100;
  final c = year % 100;
  final h = (19 * a + b - b ~/ 4 - (b - (b + 8) ~/ 25 + 1) ~/ 3 + 15) % 30;
  final l = (32 + 2 * (b % 4) + 2 * (c ~/ 4) - h - c % 4) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final n = h + l - 7 * m + 114;
  return _d(year, n ~/ 31, n % 31 + 1);
}

/// The twelve statutory holidays under § 1 of the Feiertagsgesetz of
/// Baden-Württemberg.
List<CalendarDraft> publicHolidays(int year) {
  final easter = easterSunday(year);
  CalendarDraft day(String title, DateTime date) =>
      CalendarDraft.days(title, date, date, tags: [HolidaySet.public.tag]);
  DateTime offset(int days) => _d(year, easter.month, easter.day + days);
  return [
    day('Neujahr', _d(year, 1, 1)),
    day('Heilige Drei Könige', _d(year, 1, 6)),
    day('Karfreitag', offset(-2)),
    day('Ostermontag', offset(1)),
    day('Tag der Arbeit', _d(year, 5, 1)),
    day('Christi Himmelfahrt', offset(39)),
    day('Pfingstmontag', offset(50)),
    day('Fronleichnam', offset(60)),
    day('Tag der Deutschen Einheit', _d(year, 10, 3)),
    day('Allerheiligen', _d(year, 11, 1)),
    day('1. Weihnachtsfeiertag', _d(year, 12, 25)),
    day('2. Weihnachtsfeiertag', _d(year, 12, 26)),
  ];
}

const schoolSource = 'https://km.baden-wuerttemberg.de/de/service/ferien';
const tuebingenSource =
    'https://uni-tuebingen.de/studium/studienorganisation/'
    'semester-und-studienplanung/semestertermine/';

/// Last day covered by [schoolHolidays]. Read from [schoolSource] 2026-12-14.
final schoolDataEnd = _d(2030, 9, 7);

/// Last day covered by [tuebingenBreaks]. Read from [tuebingenSource]
/// 2026-12-14, which lists no later semester.
final tuebingenDataEnd = _d(2027, 9, 30);

/// School holidays of Baden-Württemberg, inclusive. The movable days that each
/// school sets itself are not part of the state calendar. Reformation Day 2028
/// and 2029 falls inside the autumn holidays.
final schoolHolidays = <CalendarDraft>[
  for (final (title, first, last) in [
    ('Sommerferien', _d(2026, 7, 30), _d(2026, 9, 12)),
    ('Herbstferien', _d(2026, 10, 26), _d(2026, 10, 30)),
    ('Schulfrei (Reformationsfest)', _d(2026, 10, 31), _d(2026, 10, 31)),
    ('Weihnachtsferien', _d(2026, 12, 23), _d(2027, 1, 9)),
    ('Schulfrei (Gründonnerstag)', _d(2027, 3, 25), _d(2027, 3, 25)),
    ('Osterferien', _d(2027, 3, 30), _d(2027, 4, 3)),
    ('Pfingstferien', _d(2027, 5, 18), _d(2027, 5, 29)),
    ('Sommerferien', _d(2027, 7, 29), _d(2027, 9, 11)),
    ('Herbstferien', _d(2027, 11, 2), _d(2027, 11, 6)),
    ('Weihnachtsferien', _d(2027, 12, 23), _d(2028, 1, 8)),
    ('Schulfrei (Gründonnerstag)', _d(2028, 4, 13), _d(2028, 4, 13)),
    ('Osterferien', _d(2028, 4, 18), _d(2028, 4, 22)),
    ('Pfingstferien', _d(2028, 6, 6), _d(2028, 6, 17)),
    ('Sommerferien', _d(2028, 7, 27), _d(2028, 9, 9)),
    ('Herbstferien', _d(2028, 10, 30), _d(2028, 11, 3)),
    ('Weihnachtsferien', _d(2028, 12, 23), _d(2029, 1, 5)),
    ('Osterferien', _d(2029, 3, 26), _d(2029, 4, 7)),
    ('Pfingstferien', _d(2029, 5, 22), _d(2029, 6, 1)),
    ('Sommerferien', _d(2029, 7, 26), _d(2029, 9, 8)),
    ('Herbstferien', _d(2029, 10, 29), _d(2029, 11, 2)),
    ('Weihnachtsferien', _d(2029, 12, 22), _d(2030, 1, 5)),
    ('Osterferien', _d(2030, 4, 15), _d(2030, 4, 26)),
    ('Pfingstferien', _d(2030, 6, 11), _d(2030, 6, 21)),
    ('Sommerferien', _d(2030, 7, 25), _d(2030, 9, 7)),
  ])
    CalendarDraft.days(
      '$title BW',
      first,
      last,
      tags: [HolidaySet.school.tag],
      description: 'Quelle: $schoolSource',
    ),
];

/// Lecture-free periods of the University of Tübingen, inclusive.
final tuebingenBreaks = <CalendarDraft>[
  for (final (title, first, last, note) in [
    ('Semesterferien', _d(2026, 7, 26), _d(2026, 10, 11), ''),
    ('Weihnachtspause', _d(2026, 12, 23), _d(2027, 1, 6), ''),
    ('Semesterferien', _d(2027, 2, 7), _d(2027, 4, 11), ''),
    ('Pfingstpause', _d(2027, 5, 17), _d(2027, 5, 22), ''),
    (
      'Semesterferien',
      _d(2027, 7, 25),
      _d(2027, 9, 30),
      'Ende des Sommersemesters. Der Vorlesungsbeginn im Wintersemester '
          '2027/28 ist noch nicht veröffentlicht.\n',
    ),
  ])
    CalendarDraft.days(
      '$title Uni Tübingen',
      first,
      last,
      tags: [HolidaySet.university.tag],
      description: '${note}Quelle: $tuebingenSource',
    ),
];

/// All entries of [sets] that overlap the inclusive range.
List<CalendarDraft> holidaysBetween(
  DateTime from,
  DateTime to,
  Set<HolidaySet> sets,
) {
  final all = [
    if (sets.contains(HolidaySet.public))
      for (var year = from.year; year <= to.year; year++)
        ...publicHolidays(year),
    if (sets.contains(HolidaySet.school)) ...schoolHolidays,
    if (sets.contains(HolidaySet.university)) ...tuebingenBreaks,
  ];
  return [
    for (final entry in all)
      if (!entry.start.isAfter(to) && entry.end.isAfter(from)) entry,
  ]..sort((a, b) => a.start.compareTo(b.start));
}
