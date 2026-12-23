import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/ews/native/time_zone.dart';
import 'package:quds_mail_transport/src/ews/soap.dart';
import 'package:test/test.dart';

void main() {
  final account = MailAccountId(
    'account',
    profile: MailProfileId('profile', hostId: 'test'),
  );
  EwsSoap soap(String? timeZone) => EwsSoap(
    configuration: MailEwsConfiguration(
      account: account,
      endpoint: Uri.parse('https://mail.example.test/EWS/Exchange.asmx'),
      username: 'user',
      credential: MailCredentialReference(account: account, key: 'key'),
    ),
    limits: const MailEwsLimits(),
    timeZone: timeZone,
  );
  // The bounds the editor sends for one all-day event on 26 March.
  final day = (
    title: 'Karfreitag',
    start: DateTime(2027, 3, 26).toUtc(),
    end: DateTime(2027, 3, 27).toUtc(),
    location: null,
    description: null,
    allDay: true,
  );

  test('calendar writes name the zone that defines all-day bounds', () {
    const zone = '<t:TimeZoneDefinition Id="W. Europe Standard Time"/>';
    final codec = soap('W. Europe Standard Time');
    final created = codec.createCalendarAppointment('folder', day);
    expect(created, contains('<t:TimeZoneContext>$zone</t:TimeZoneContext>'));
    expect(
      created,
      contains('<t:Start>${day.start.toIso8601String()}</t:Start>'),
    );
    expect(
      codec.updateCalendarAppointment('id', 'key', {'item:Subject': 'New'}),
      contains(zone),
    );
    expect(codec.getCalendarAppointment('id'), isNot(contains(zone)));
  });

  test('an unknown zone keeps the civil dates and length', () {
    final created = soap(null).createCalendarAppointment('folder', day);
    expect(created, isNot(contains('TimeZoneContext')));
    expect(created, contains('<t:Start>2027-03-26T00:00:00.000Z</t:Start>'));
    expect(created, contains('<t:End>2027-03-27T00:00:00.000Z</t:End>'));
  });

  test('all-day appointments are free and silent, timed ones are not', () {
    final codec = soap('UTC');
    final allDay = codec.createCalendarAppointment('folder', day);
    expect(
      allDay,
      contains('<t:LegacyFreeBusyStatus>Free</t:LegacyFreeBusyStatus>'),
    );
    expect(allDay, contains('<t:ReminderIsSet>false</t:ReminderIsSet>'));
    final timed = codec.createCalendarAppointment('folder', (
      title: day.title,
      start: day.start,
      end: day.end,
      location: null,
      description: null,
      allDay: false,
    ));
    expect(timed, isNot(contains('LegacyFreeBusyStatus')));
    expect(timed, isNot(contains('ReminderIsSet')));
  });

  test('IANA names and zoneinfo paths map to Windows zones', () {
    expect(ewsTimeZoneForIana('Europe/Berlin'), 'W. Europe Standard Time');
    expect(
      ewsTimeZoneForIana('/usr/share/zoneinfo/America/Argentina/Buenos_Aires'),
      'Argentina Standard Time',
    );
    expect(ewsTimeZoneForIana('Mars/Olympus'), isNull);
  });
}
