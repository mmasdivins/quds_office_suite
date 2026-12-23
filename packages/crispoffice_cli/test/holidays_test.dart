import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:test/test.dart';

DateTime _d(int year, int month, int day) => DateTime.utc(year, month, day);

void main() {
  test('Easter matches published dates', () {
    expect(easterSunday(2024), _d(2024, 3, 31));
    expect(easterSunday(2025), _d(2025, 4, 20));
    expect(easterSunday(2027), _d(2027, 3, 28));
    expect(easterSunday(2028), _d(2028, 4, 16));
    // The earliest and latest dates of the surrounding centuries.
    expect(easterSunday(1818), _d(1818, 3, 22));
    expect(easterSunday(2038), _d(2038, 4, 25));
  });

  test('Baden-Württemberg has twelve statutory holidays', () {
    final days = {
      for (final holiday in publicHolidays(2027)) holiday.title: holiday.start,
    };
    expect(days, hasLength(12));
    expect(days['Karfreitag'], _d(2027, 3, 26));
    expect(days['Ostermontag'], _d(2027, 3, 29));
    expect(days['Christi Himmelfahrt'], _d(2027, 5, 6));
    expect(days['Pfingstmontag'], _d(2027, 5, 17));
    expect(days['Fronleichnam'], _d(2027, 5, 27));
  });

  test('published periods are ordered and do not overlap', () {
    for (final periods in [schoolHolidays, tuebingenBreaks]) {
      for (var i = 0; i < periods.length; i++) {
        expect(periods[i].end.isAfter(periods[i].start), isTrue);
        if (i > 0) {
          expect(periods[i].start.isBefore(periods[i - 1].end), isFalse);
        }
      }
    }
    expect(schoolHolidays.last.lastDay, schoolDataEnd);
    expect(tuebingenBreaks.last.lastDay, tuebingenDataEnd);
  });

  test('a range includes periods that have already started', () {
    final entries = holidaysBetween(_d(2027, 1, 5), _d(2027, 1, 6), {
      ...HolidaySet.values,
    });
    expect(entries.map((entry) => entry.title), [
      'Weihnachtsferien BW',
      'Weihnachtspause Uni Tübingen',
      'Heilige Drei Könige',
    ]);
  });
}
