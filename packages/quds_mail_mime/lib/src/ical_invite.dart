import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';

/// User participation response for an iCalendar iTIP invitation (RFC 5545/6047).
enum MailCalendarInviteResponse { accept, tentative, decline }

/// Parsed iCalendar (`VEVENT`) invitation extracted from a `text/calendar`
/// MIME part or `.ics` attachment.
final class MailCalendarInvite {
  MailCalendarInvite({
    required this.uid,
    required this.method,
    required this.summary,
    this.start,
    this.end,
    this.allDay = false,
    this.location,
    this.description,
    this.organizerEmail,
    this.organizerName,
    this.sequence = 0,
    List<String> attendees = const [],
  }) : attendees = List.unmodifiable(attendees);

  final String uid;
  final String method;
  final String summary;
  final DateTime? start;
  final DateTime? end;
  final bool allDay;
  final String? location;
  final String? description;
  final String? organizerEmail;
  final String? organizerName;
  final int sequence;
  final List<String> attendees;

  bool get isRequest => method.toUpperCase() == 'REQUEST';
  bool get isCancellation => method.toUpperCase() == 'CANCEL';
}

/// Extracts the first parseable iCalendar `VEVENT` invite from a parsed
/// [MailMessage]'s attachments (`text/calendar` or `.ics`).
MailCalendarInvite? extractCalendarInvite(MailMessage message) {
  for (final attachment in message.attachments) {
    final media = attachment.mediaType.toLowerCase();
    final name = attachment.displayName.toLowerCase();
    if (media == 'text/calendar' ||
        media == 'application/ics' ||
        name.endsWith('.ics')) {
      final text = utf8.decode(attachment.content.bytes, allowMalformed: true);
      final parsed = parseCalendarInvite(text);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

/// Parses an RFC 5545 `VCALENDAR` containing a `VEVENT` into a
/// [MailCalendarInvite], returning `null` if no valid `VEVENT` with `UID` is present.
MailCalendarInvite? parseCalendarInvite(String ics) {
  final unfolded = _unfoldIcs(ics);
  var method = 'PUBLISH';
  var inEvent = false;
  var foundEvent = false;

  String? uid;
  String? summary;
  DateTime? start;
  DateTime? end;
  var allDay = false;
  String? location;
  String? description;
  String? organizerEmail;
  String? organizerName;
  var sequence = 0;
  final attendees = <String>[];

  for (final line in unfolded) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final upper = trimmed.toUpperCase();
    if (upper == 'BEGIN:VEVENT') {
      inEvent = true;
      foundEvent = true;
      continue;
    }
    if (upper == 'END:VEVENT') {
      inEvent = false;
      break;
    }
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final left = line.substring(0, colon);
    final rawValue = line.substring(colon + 1);
    final parts = left.split(';');
    final prop = parts.first.trim().toUpperCase();
    final params = <String, String>{};
    for (final p in parts.skip(1)) {
      final eq = p.indexOf('=');
      if (eq > 0) {
        final k = p.substring(0, eq).trim().toUpperCase();
        var v = p.substring(eq + 1).trim();
        if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
          v = v.substring(1, v.length - 1);
        }
        params[k] = v;
      }
    }

    if (!inEvent) {
      if (prop == 'METHOD') method = rawValue.trim().toUpperCase();
      continue;
    }

    switch (prop) {
      case 'UID':
        uid = rawValue.trim();
      case 'SUMMARY':
        summary = _unescapeIcs(rawValue);
      case 'LOCATION':
        location = _unescapeIcs(rawValue);
      case 'DESCRIPTION':
        description = _unescapeIcs(rawValue);
      case 'SEQUENCE':
        sequence = int.tryParse(rawValue.trim()) ?? sequence;
      case 'DTSTART':
        final parsed = _parseIcsDate(rawValue.trim(), params);
        start = parsed.date;
        allDay = parsed.allDay;
      case 'DTEND':
        final parsed = _parseIcsDate(rawValue.trim(), params);
        end = parsed.date;
      case 'ORGANIZER':
        organizerEmail = _stripMailto(rawValue.trim());
        organizerName = params['CN'];
      case 'ATTENDEE':
        final email = _stripMailto(rawValue.trim());
        if (email.isNotEmpty) attendees.add(email);
    }
  }

  if (!foundEvent || uid == null || uid.isEmpty) return null;
  return MailCalendarInvite(
    uid: uid,
    method: method,
    summary: summary ?? '',
    start: start,
    end: end,
    allDay: allDay,
    location: location?.isEmpty == true ? null : location,
    description: description?.isEmpty == true ? null : description,
    organizerEmail: organizerEmail?.isEmpty == true ? null : organizerEmail,
    organizerName: organizerName?.isEmpty == true ? null : organizerName,
    sequence: sequence,
    attendees: attendees,
  );
}

/// Generates an RFC 5545 / RFC 6047 `METHOD:REPLY` `VCALENDAR` payload for
/// responding to [invite] over generic email (IMAP/SMTP, JMAP, Gmail).
String buildCalendarInviteReply(
  MailCalendarInvite invite, {
  required String attendeeEmail,
  String? attendeeName,
  required MailCalendarInviteResponse response,
  DateTime? timestamp,
}) {
  final partstat = switch (response) {
    MailCalendarInviteResponse.accept => 'ACCEPTED',
    MailCalendarInviteResponse.tentative => 'TENTATIVE',
    MailCalendarInviteResponse.decline => 'DECLINED',
  };
  final stamp = _formatUtcIcsDateTime((timestamp ?? DateTime.now()).toUtc());
  final cnParam = attendeeName != null && attendeeName.trim().isNotEmpty
      ? ';CN="${_cleanParam(attendeeName)}"'
      : '';
  final buf = StringBuffer()
    ..write('BEGIN:VCALENDAR\r\n')
    ..write('PRODID:-//CrispOffice//Mail iTIP 1.0//EN\r\n')
    ..write('VERSION:2.0\r\n')
    ..write('METHOD:REPLY\r\n')
    ..write('BEGIN:VEVENT\r\n')
    ..write('UID:${_sanitizeLine(invite.uid)}\r\n')
    ..write('DTSTAMP:$stamp\r\n')
    ..write('SEQUENCE:${invite.sequence}\r\n');
  if (invite.start case final start?) {
    if (invite.allDay) {
      buf.write('DTSTART;VALUE=DATE:${_formatIcsDate(start)}\r\n');
    } else {
      buf.write('DTSTART:${_formatUtcIcsDateTime(start.toUtc())}\r\n');
    }
  }
  if (invite.end case final end?) {
    if (invite.allDay) {
      buf.write('DTEND;VALUE=DATE:${_formatIcsDate(end)}\r\n');
    } else {
      buf.write('DTEND:${_formatUtcIcsDateTime(end.toUtc())}\r\n');
    }
  }
  if (invite.summary.isNotEmpty) {
    buf.write('SUMMARY:${_escapeIcs(invite.summary)}\r\n');
  }
  if (invite.organizerEmail case final org?) {
    final orgCn =
        invite.organizerName != null && invite.organizerName!.isNotEmpty
        ? ';CN="${_cleanParam(invite.organizerName!)}"'
        : '';
    buf.write('ORGANIZER$orgCn:mailto:${_sanitizeLine(org)}\r\n');
  }
  buf
    ..write(
      'ATTENDEE$cnParam;PARTSTAT=$partstat:mailto:${_sanitizeLine(attendeeEmail.trim())}\r\n',
    )
    ..write('END:VEVENT\r\n')
    ..write('END:VCALENDAR\r\n');
  return buf.toString();
}

/// Builds a complete RFC 5322 `multipart/alternative` MIME message carrying
/// both a plain-text status summary and the RFC 6047 `text/calendar; method=REPLY`
/// part for submission via any [MailSubmissionProvider].
Uint8List buildCalendarInviteReplyMime(
  MailCalendarInvite invite, {
  required String attendeeEmail,
  String? attendeeName,
  required MailCalendarInviteResponse response,
  DateTime? timestamp,
}) {
  final organizer = invite.organizerEmail;
  if (organizer == null || organizer.trim().isEmpty) {
    throw ArgumentError('Calendar invite has no organizer email address.');
  }
  final verb = switch (response) {
    MailCalendarInviteResponse.accept => 'Accepted',
    MailCalendarInviteResponse.tentative => 'Tentatively accepted',
    MailCalendarInviteResponse.decline => 'Declined',
  };
  final ics = buildCalendarInviteReply(
    invite,
    attendeeEmail: attendeeEmail,
    attendeeName: attendeeName,
    response: response,
    timestamp: timestamp,
  );
  const boundary = 'crispoffice-itip-reply-v1';
  final subj = '$verb: ${_sanitizeLine(invite.summary)}';
  final wire = StringBuffer()
    ..write('From: ${_sanitizeLine(attendeeEmail.trim())}\r\n')
    ..write('To: ${_sanitizeLine(organizer.trim())}\r\n')
    ..write('Subject: $subj\r\n')
    ..write('MIME-Version: 1.0\r\n')
    ..write('Content-Type: multipart/alternative; boundary="$boundary"\r\n\r\n')
    ..write('--$boundary\r\n')
    ..write('Content-Type: text/plain; charset=UTF-8\r\n')
    ..write('Content-Transfer-Encoding: 8bit\r\n\r\n')
    ..write('$verb invitation: ${invite.summary}\r\n')
    ..write('--$boundary\r\n')
    ..write(
      'Content-Type: text/calendar; charset=UTF-8; method=REPLY; name="invite.ics"\r\n',
    )
    ..write('Content-Transfer-Encoding: 8bit\r\n\r\n')
    ..write(ics)
    ..write('--$boundary--\r\n');
  return Uint8List.fromList(utf8.encode(wire.toString()));
}

List<String> _unfoldIcs(String raw) {
  final lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final result = <String>[];
  for (final line in lines) {
    if ((line.startsWith(' ') || line.startsWith('\t')) && result.isNotEmpty) {
      result[result.length - 1] += line.substring(1);
    } else {
      result.add(line);
    }
  }
  return result;
}

({DateTime? date, bool allDay}) _parseIcsDate(
  String value,
  Map<String, String> params,
) {
  final isDateOnly =
      params['VALUE']?.toUpperCase() == 'DATE' ||
      RegExp(r'^\d{8}$').hasMatch(value);
  if (isDateOnly && value.length >= 8) {
    final y = int.tryParse(value.substring(0, 4));
    final m = int.tryParse(value.substring(4, 6));
    final d = int.tryParse(value.substring(6, 8));
    if (y != null && m != null && d != null) {
      return (date: DateTime.utc(y, m, d), allDay: true);
    }
  }
  final match = RegExp(
    r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$',
  ).firstMatch(value);
  if (match != null) {
    final dt = DateTime.utc(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
    );
    return (date: dt, allDay: false);
  }
  return (date: DateTime.tryParse(value)?.toUtc(), allDay: false);
}

String _formatIcsDate(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}'
    '${dt.month.toString().padLeft(2, '0')}'
    '${dt.day.toString().padLeft(2, '0')}';

String _formatUtcIcsDateTime(DateTime dt) =>
    '${_formatIcsDate(dt)}T'
    '${dt.hour.toString().padLeft(2, '0')}'
    '${dt.minute.toString().padLeft(2, '0')}'
    '${dt.second.toString().padLeft(2, '0')}Z';

String _stripMailto(String value) => value.toLowerCase().startsWith('mailto:')
    ? value.substring(7).trim()
    : value;

String _unescapeIcs(String value) => value
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\N', '\n')
    .replaceAll(r'\,', ',')
    .replaceAll(r'\;', ';')
    .replaceAll(r'\\', r'\');

String _escapeIcs(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;');

String _sanitizeLine(String value) =>
    value.replaceAll(RegExp(r'[\r\n\x00-\x1f\x7f]'), '').trim();

String _cleanParam(String value) =>
    _sanitizeLine(value).replaceAll('"', '').replaceAll(';', '');
