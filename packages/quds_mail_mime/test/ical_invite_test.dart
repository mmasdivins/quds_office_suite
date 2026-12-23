import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:test/test.dart';

void main() {
  const codec = QudsMimeCodec();

  test(
    'extracts folded iCalendar METHOD:REQUEST from MIME and builds METHOD:REPLY',
    () {
      const ics =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'METHOD:REQUEST\r\n'
          'BEGIN:VEVENT\r\n'
          'UID:invite-42@example.test\r\n'
          'SEQUENCE:2\r\n'
          'DTSTART:20261222T090000Z\r\n'
          'DTEND:20261222T100000Z\r\n'
          'SUMMARY:Quarterly Planning\r\n'
          '  Meeting\r\n'
          'LOCATION:Room 4B\\, Floor 2\r\n'
          'ORGANIZER;CN="Alice Boss":mailto:alice@example.test\r\n'
          'ATTENDEE;CN="Bob":mailto:bob@example.test\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';

      final raw =
          'From: alice@example.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: Invite: Quarterly Planning\r\n'
          'MIME-Version: 1.0\r\n'
          'Content-Type: multipart/mixed; boundary="b1"\r\n'
          '\r\n'
          '--b1\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          '\r\n'
          'Please join us.\r\n'
          '--b1\r\n'
          'Content-Type: text/calendar; method=REQUEST; name="invite.ics"\r\n'
          '\r\n'
          '$ics'
          '--b1--\r\n';

      final parsed = codec.parse(Uint8List.fromList(utf8.encode(raw)));
      expect(parsed.message, isNotNull);

      final invite = extractCalendarInvite(parsed.message!);
      expect(invite, isNotNull);
      expect(invite!.uid, 'invite-42@example.test');
      expect(invite.isRequest, isTrue);
      expect(invite.summary, 'Quarterly Planning Meeting');
      expect(invite.location, 'Room 4B, Floor 2');
      expect(invite.organizerEmail, 'alice@example.test');
      expect(invite.organizerName, 'Alice Boss');
      expect(invite.sequence, 2);
      expect(invite.start, DateTime.utc(2026, 12, 22, 9));
      expect(invite.end, DateTime.utc(2026, 12, 22, 10));

      final replyIcs = buildCalendarInviteReply(
        invite,
        attendeeEmail: 'bob@example.test',
        attendeeName: 'Bob',
        response: MailCalendarInviteResponse.accept,
        timestamp: DateTime.utc(2026, 12, 20, 12),
      );
      expect(replyIcs, contains('METHOD:REPLY'));
      expect(replyIcs, contains('UID:invite-42@example.test'));
      expect(replyIcs, contains('SEQUENCE:2'));
      expect(
        replyIcs,
        contains('ATTENDEE;CN="Bob";PARTSTAT=ACCEPTED:mailto:bob@example.test'),
      );

      final replyMime = buildCalendarInviteReplyMime(
        invite,
        attendeeEmail: 'bob@example.test',
        attendeeName: 'Bob',
        response: MailCalendarInviteResponse.tentative,
        timestamp: DateTime.utc(2026, 12, 20, 12),
      );
      final reparsed = codec.parse(replyMime);
      expect(reparsed.message, isNotNull);
      expect(
        reparsed.message!.envelope.subject,
        startsWith('Tentatively accepted:'),
      );
      final roundTrip = extractCalendarInvite(reparsed.message!);
      expect(roundTrip?.method, 'REPLY');
      expect(roundTrip?.uid, 'invite-42@example.test');
    },
  );
}
