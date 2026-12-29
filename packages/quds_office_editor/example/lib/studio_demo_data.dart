import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_studio/credentials/secure_storage_service.dart';
import 'package:quds_office_studio/studio_calendar.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_credentials.dart';
import 'package:quds_office_studio/studio_mail_draft.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_local_accounts.dart';
import 'package:quds_office_studio/studio_mail_message_loader.dart';
import 'package:quds_office_studio/studio_mail_native.dart';
import 'package:quds_office_studio/studio_productivity_accounts.dart';
import 'package:quds_office_studio/studio_strings.dart';

/// Clearly visible marker shown whenever the app runs with fictional data.
const studioDemoBadgeLabel = 'Demo data';

/// Builds the real Mail page with a local in-memory session populated from
/// fictional example.com messages. No credentials or network are used.
Widget buildStudioDemoMail({
  required StudioStrings strings,
  required WidgetBuilder chromeBuilder,
  required VoidCallback onClose,
  required VoidCallback openConnections,
  required ValueChanged<VoidCallback?> registerNewItem,
}) {
  return StudioMailDialog(
    strings: strings,
    chromeBuilder: chromeBuilder,
    onClose: onClose,
    openConnections: openConnections,
    registerNewItem: registerNewItem,
    autoConnectSavedAccount: true,
    clientFactory: (_) => _DemoMailClient(),
    messageLoaderFactory: (_) => _DemoMailLoader(),
    credentialStore: _DemoMailCredentialStore(),
    draftStoreFactory: _DemoMailDrafts().open,
    localAccountStore: _DemoLocalAccountStore(),
  );
}

/// Builds the real Calendar page against a read-only local DAV fixture with
/// fictional appointments around today. No account or network is used.
Widget buildStudioDemoCalendar(
  String title,
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) {
  return _DemoCalendarHost(
    title: title,
    chromeBuilder: chromeBuilder,
    openConnections: openConnections,
    active: active,
    language: language,
    compactRibbon: compactRibbon,
    showCommandLabels: showCommandLabels,
    showGroupLabels: showGroupLabels,
    registerNewItem: registerNewItem,
  );
}

// ---------------------------------------------------------------------------
// Mail fixture (fictional example.com addresses only)

const _demoReportUid = 108;

mail.Mailbox _demoMailbox(
  String name, [
  List<mail.MailboxFlag> flags = const [],
]) => mail.Mailbox(
  encodedName: name,
  encodedPath: name,
  flags: <mail.MailboxFlag>[...flags],
  pathSeparator: '/',
  uidValidity: 41,
);

DateTime _demoNow() => DateTime.now();

DateTime _demoSentAt(int daysAgo, int hour, int minute) {
  final now = _demoNow();
  return DateTime(now.year, now.month, now.day - daysAgo, hour, minute);
}

DateTime _demoLatestMessageTime() {
  final now = _demoNow();
  final latest = now.subtract(const Duration(minutes: 20));
  final preferred = DateTime(now.year, now.month, now.day, 9, 42);
  return latest.isBefore(preferred) ? latest : preferred;
}

String _demoRfcDate(DateTime local) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  String two(int value) => value.toString().padLeft(2, '0');
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '${days[local.weekday - 1]}, ${local.day} ${months[local.month - 1]} '
      '${local.year} ${two(local.hour)}:${two(local.minute)}:00 '
      '$sign${two(minutes ~/ 60)}${two(minutes % 60)}';
}

List<(int, String, String, String, bool)> _demoInbox() {
  final today = _demoLatestMessageTime();
  return <(int, String, String, String, bool)>[
    (
      _demoReportUid,
      'Leo <leo@example.com>',
      'Q4 partner report and agenda for Thursday',
      _demoRfcDate(today),
      false,
    ),
    (
      107,
      'Design Team <design@example.com>',
      'New cover drafts for the style guide',
      _demoRfcDate(
        today.hour >= 2
            ? today.subtract(const Duration(minutes: 87))
            : _demoSentAt(1, 21, 15),
      ),
      false,
    ),
    (
      106,
      'Calendar <calendar@example.com>',
      'Reminder: Editors’ training on Monday',
      _demoRfcDate(_demoSentAt(1, 17, 30)),
      true,
    ),
    (
      105,
      'Mia <mia@example.com>',
      'Glossary: 120 new terms ready for review',
      _demoRfcDate(_demoSentAt(1, 14, 5)),
      true,
    ),
    (
      104,
      'Support <support@example.com>',
      'Your workspace storage report',
      _demoRfcDate(_demoSentAt(2, 11, 20)),
      true,
    ),
    (
      103,
      'Omar <omar@example.com>',
      'Translation of the spring announcement',
      _demoRfcDate(_demoSentAt(4, 16, 48)),
      true,
    ),
    (
      102,
      'Leo <leo@example.com>',
      'Room booking confirmed',
      _demoRfcDate(_demoSentAt(9, 9, 2)),
      true,
    ),
  ];
}

mail.MimeMessage _demoEnvelope((int, String, String, String, bool) entry) {
  final (uid, from, subject, date, seen) = entry;
  final message = mail.MimeMessage.parseFromText(
    'From: $from\r\n'
    'To: Anna <anna@example.com>\r\n'
    'Subject: $subject\r\n'
    'Date: $date\r\n'
    '${uid == _demoReportUid ? 'Content-Type: multipart/mixed; boundary=report-boundary\r\n' : 'Content-Type: text/plain; charset=utf-8\r\n'}'
    '\r\n',
  )..uid = uid;
  message.flags = <String>[if (seen) r'\Seen'];
  return message;
}

String _demoPlainMessage((int, String, String, String, bool) entry) {
  return 'From: ${entry.$2}\r\n'
      'To: Anna <anna@example.com>\r\n'
      'Subject: ${entry.$3}\r\n'
      'Date: ${entry.$4}\r\n'
      'Content-Type: text/plain; charset=utf-8\r\n'
      '\r\n'
      'Hi Anna,\r\n\r\nthis is a fictional demo message for the walkthrough.\r\n';
}

String _demoReportPdf() {
  final content = StringBuffer('BT /F1 9 Tf 40 800 Td 11 TL\n');
  var line = 0;
  while (content.length < 240 * 1024) {
    content.write(
      '(Demo partner report - section ${line ~/ 60 + 1}, line ${line % 60 + 1}: '
      'fictional review times, glossary growth and publication volumes) Tj T*\n',
    );
    line++;
  }
  content.write('ET');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(out.length);
    out.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return out.toString();
}

String _demoReportMessage(String date) {
  final pdf = base64.encode(utf8.encode(_demoReportPdf()));
  final wrapped = StringBuffer();
  for (var index = 0; index < pdf.length; index += 76) {
    wrapped.write(
      '${pdf.substring(index, index + 76 > pdf.length ? pdf.length : index + 76)}\r\n',
    );
  }
  return 'From: Leo <leo@example.com>\r\n'
      'To: Anna <anna@example.com>\r\n'
      'Cc: Design Team <design@example.com>\r\n'
      'Subject: Q4 partner report and agenda for Thursday\r\n'
      'Date: $date\r\n'
      'Message-ID: <q4-report@example.com>\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: multipart/mixed; boundary=report-boundary\r\n'
      '\r\n'
      '--report-boundary\r\n'
      'Content-Type: text/plain; charset=utf-8\r\n'
      'Content-Transfer-Encoding: 8bit\r\n'
      '\r\n'
      'Hi Anna,\r\n'
      '\r\n'
      'This is fictional demo content. Attached is the sample Q4 partner '
      'report. Could you check the summary before Thursday? I have booked the '
      'meeting room from 10:00 to 11:30.\r\n'
      '\r\n'
      'Agenda for Thursday:\r\n'
      '1. Q4 results and the updated style guide\r\n'
      '2. Training plan for new editors\r\n'
      '3. Budget for the spring launch\r\n'
      '\r\n'
      'Thanks,\r\n'
      'Leo\r\n'
      '\r\n'
      '--report-boundary\r\n'
      'Content-Type: application/pdf; name="Q4 Partner Report.pdf"\r\n'
      'Content-Disposition: attachment; filename="Q4 Partner Report.pdf"\r\n'
      'Content-Transfer-Encoding: base64\r\n'
      '\r\n'
      '$wrapped'
      '--report-boundary--\r\n';
}

final class _DemoMailCredentialStore implements StudioMailCredentialStore {
  static const _credentials = StudioMailCredentials(
    email: 'anna@example.com',
    password: 'example-password',
    imapHost: 'imap.example.com',
    smtpHost: 'smtp.example.com',
    manual: true,
    startTls: false,
  );

  @override
  Future<StudioMailCredentials?> load() async => _credentials;

  @override
  Future<bool> save(StudioMailCredentials credentials) async => true;

  @override
  Future<bool> clear() async => true;
}

final class _DemoLocalAccountStore implements StudioMailLocalAccountStore {
  @override
  Future<List<MailLocalAccountRecord>> load() async =>
      const <MailLocalAccountRecord>[];

  @override
  Future<void> remember(StudioMailDraftAccount identity) async {}

  @override
  Future<void> forget(MailLocalAccountRecord record) async {}
}

final class _DemoMailClient implements mail.MailClient {
  final List<mail.Mailbox> boxes = <mail.Mailbox>[
    _demoMailbox('INBOX', [mail.MailboxFlag.inbox]),
    _demoMailbox('Drafts', [mail.MailboxFlag.drafts]),
    _demoMailbox('Sent', [mail.MailboxFlag.sent]),
    _demoMailbox('Archive', [mail.MailboxFlag.archive]),
    _demoMailbox('Projects'),
  ];
  mail.Mailbox? _selected;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  mail.Mailbox? get selectedMailbox => _selected ?? boxes.first;

  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 20),
  }) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<List<mail.Mailbox>> listMailboxes({
    List<mail.MailboxFlag>? order,
  }) async => boxes;

  @override
  Future<List<mail.MimeMessage>> fetchMessages({
    mail.Mailbox? mailbox,
    int count = 20,
    int page = 1,
    mail.FetchPreference fetchPreference =
        mail.FetchPreference.fullWhenWithinSize,
  }) async {
    _selected = mailbox ?? _selected;
    return <mail.MimeMessage>[
      for (final entry in _demoInbox()) _demoEnvelope(entry),
    ];
  }

  @override
  Future<mail.Mailbox> selectMailbox(
    mail.Mailbox mailbox, {
    bool enableCondStore = false,
    mail.QResyncParameters? qresync,
  }) async => _selected = mailbox;

  @override
  Future<mail.MimeMessage> fetchMessageContents(
    mail.MimeMessage message, {
    int? maxSize,
    bool markAsSeen = false,
    List<mail.MediaToptype>? includedInlineTypes,
    Duration? responseTimeout,
  }) async => message;

  @override
  Future<void> sendMessage(
    mail.MimeMessage message, {
    mail.MailAddress? from,
    bool appendToSent = true,
    bool supportUnicode = false,
    mail.Mailbox? sentMailbox,
    bool use8BitEncoding = false,
    List<mail.MailAddress>? recipients,
  }) async {}
}

final class _DemoMailLoader implements StudioMailMessageLoader {
  @override
  Future<Uint8List> fetch(mail.Mailbox mailbox, mail.MimeMessage header) async {
    final uid = header.uid ?? _demoReportUid;
    final inbox = _demoInbox();
    final entry = inbox.firstWhere(
      (item) => item.$1 == uid,
      orElse: () => inbox.first,
    );
    final text = uid == _demoReportUid
        ? _demoReportMessage(entry.$4)
        : _demoPlainMessage(entry);
    return Uint8List.fromList(utf8.encode(text));
  }

  @override
  Future<void> markRead(mail.Mailbox mailbox, mail.MimeMessage header) async {}

  @override
  void cancel() {}

  @override
  void dispose() {}
}

/// In-memory draft store so demo mode never touches the real local drafts.
final class _DemoMailDrafts {
  final records = <String, StudioMailStoredDraft>{};

  Future<StudioMailDraftStore> open(StudioMailDraftAccount account) async =>
      _DemoDraftStore(this, account.account.value);
}

final class _DemoDraftStore implements StudioMailDraftStore {
  _DemoDraftStore(this.owner, this.key);

  final _DemoMailDrafts owner;
  final String key;
  bool closed = false;

  Never _fail() =>
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);

  @override
  Future<StudioMailStoredDraft?> load() async {
    if (closed) _fail();
    return owner.records[key];
  }

  @override
  Future<void> save(
    StudioMailDraft draft, {
    required bool submissionUncertain,
  }) async {
    if (closed) _fail();
    owner.records[key] = StudioMailStoredDraft(
      draft: draft,
      submissionUncertain: submissionUncertain,
    );
  }

  @override
  Future<void> saveRejectedDraft(
    StudioMailDraft draft, {
    required bool wasPreviouslyUncertain,
  }) async {
    if (closed) _fail();
    owner.records[key] = StudioMailStoredDraft(
      draft: draft,
      submissionUncertain: wasPreviouslyUncertain,
    );
  }

  @override
  Future<void> clear() async {
    if (closed) _fail();
    owner.records.remove(key);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

// ---------------------------------------------------------------------------
// Calendar fixture (CalDAV over an in-memory HTTP client)

const _demoCalendarCollection = '/calendars/appointments/';

DateTime _atUtc(DateTime base, int daysFromToday, int hour, int minute) {
  final day = DateTime(
    base.year,
    base.month,
    base.day + daysFromToday,
    hour,
    minute,
  );
  return day.toUtc();
}

String _icsDate(DateTime value) {
  final utc = value.toUtc();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
      'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

final class _DemoEvent {
  _DemoEvent({
    required this.id,
    required this.title,
    required this.description,
    required this.start,
    required this.end,
    required this.location,
  });

  final String id;
  final String title;
  final String description;
  final DateTime start;
  final DateTime end;
  final String location;

  String get ics =>
      'BEGIN:VCALENDAR\r\n'
      'VERSION:2.0\r\n'
      'PRODID:-//CrispOffice//Demo Calendar//EN\r\n'
      'BEGIN:VEVENT\r\n'
      'UID:$id@demo.example.test\r\n'
      'DTSTAMP:${_icsDate(start)}\r\n'
      'DTSTART:${_icsDate(start)}\r\n'
      'DTEND:${_icsDate(end)}\r\n'
      'SUMMARY:$title\r\n'
      'DESCRIPTION:$description\r\n'
      'LOCATION:$location\r\n'
      'END:VEVENT\r\n'
      'END:VCALENDAR';
}

List<_DemoEvent> _demoEvents() {
  final now = _demoNow();
  return <_DemoEvent>[
    _DemoEvent(
      id: 'partner-report-review',
      title: 'Partner report review',
      description: 'Fictional Q4 report review with the editorial team.',
      start: _atUtc(now, 0, 10, 0),
      end: _atUtc(now, 0, 11, 30),
      location: 'Meeting room 2',
    ),
    _DemoEvent(
      id: 'design-standup',
      title: 'Design team stand-up',
      description: 'Fictional weekly design catch-up.',
      start: _atUtc(now, 1, 9, 0),
      end: _atUtc(now, 1, 9, 30),
      location: 'Studio A',
    ),
    _DemoEvent(
      id: 'editors-training',
      title: 'Editors’ training',
      description: 'Fictional training session for new editors.',
      start: _atUtc(now, 2, 14, 0),
      end: _atUtc(now, 2, 15, 0),
      location: 'Workshop room',
    ),
    _DemoEvent(
      id: 'spring-launch-planning',
      title: 'Spring launch planning',
      description: 'Fictional planning session for the spring launch.',
      start: _atUtc(now, 4, 11, 0),
      end: _atUtc(now, 4, 12, 0),
      location: 'Conference room',
    ),
    _DemoEvent(
      id: 'glossary-review',
      title: 'Glossary review',
      description: 'Fictional review of the updated glossary terms.',
      start: _atUtc(now, 7, 15, 0),
      end: _atUtc(now, 7, 16, 0),
      location: 'Online',
    ),
  ];
}

String _davRow(String href, String props) =>
    '<D:response><D:href>$href</D:href><D:propstat><D:prop>$props</D:prop>'
    '<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>';

String _davMulti(String rows) =>
    '<D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
    '$rows</D:multistatus>';

final class _DemoDavClient extends http.BaseClient {
  _DemoDavClient(this.events);

  final List<_DemoEvent> events;

  String? _resourceId(String path) {
    if (!path.startsWith(_demoCalendarCollection) || !path.endsWith('.ics')) {
      return null;
    }
    final name = path.substring(_demoCalendarCollection.length);
    if (name.contains('/')) return null;
    return name.substring(0, name.length - 4);
  }

  http.Response _handle(http.BaseRequest request) {
    final path = request.url.path;
    final eventId = _resourceId(path);
    if (request.method == 'PROPFIND' && path == '/') {
      return http.Response(
        _davMulti(
          _davRow(
            '/',
            '<C:calendar-home-set><D:href>/calendars/</D:href></C:calendar-home-set>',
          ),
        ),
        207,
        headers: <String, String>{
          'content-type': 'application/xml; charset=utf-8',
        },
      );
    }
    if (request.method == 'PROPFIND' && path == '/calendars/') {
      return http.Response(
        _davMulti(
          _davRow(
            _demoCalendarCollection,
            '<D:resourcetype><C:calendar/></D:resourcetype>'
            '<D:displayname>Demo calendar</D:displayname>'
            '<C:supported-calendar-component-set><C:comp name="VEVENT"/>'
            '</C:supported-calendar-component-set>'
            '<D:current-user-privilege-set><D:privilege><D:read/></D:privilege>'
            '</D:current-user-privilege-set>',
          ),
        ),
        207,
        headers: <String, String>{
          'content-type': 'application/xml; charset=utf-8',
        },
      );
    }
    if (request.method == 'REPORT' && path == _demoCalendarCollection) {
      final rows = StringBuffer();
      for (final event in events) {
        final href = '$_demoCalendarCollection${event.id}.ics';
        rows.write(
          _davRow(
            href,
            '<D:getetag>"${event.id}"</D:getetag>'
            '<C:calendar-data><![CDATA[${event.ics}]]></C:calendar-data>',
          ),
        );
      }
      return http.Response(
        _davMulti(rows.toString()),
        207,
        headers: <String, String>{
          'content-type': 'application/xml; charset=utf-8',
        },
      );
    }
    if (request.method == 'GET' && eventId != null) {
      final event = events.firstWhere((item) => item.id == eventId);
      return http.Response(
        event.ics,
        200,
        headers: <String, String>{
          'content-type': 'text/calendar; charset=utf-8',
          'etag': '"${event.id}"',
        },
      );
    }
    if (request.method == 'PUT' && eventId != null) {
      // Demo is read-only; avoid touching external state.
      return http.Response('', 403);
    }
    if (request.method == 'DELETE' && eventId != null) {
      return http.Response('', 403);
    }
    return http.Response('', 404);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = _handle(request);
    final bytes = utf8.encode(response.body);
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      headers: response.headers,
      request: request,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

final class _DemoCalendarHost extends StatefulWidget {
  const _DemoCalendarHost({
    required this.title,
    required this.chromeBuilder,
    required this.openConnections,
    required this.active,
    required this.language,
    required this.compactRibbon,
    required this.showCommandLabels,
    required this.showGroupLabels,
    this.registerNewItem,
  });

  final String title;
  final WidgetBuilder chromeBuilder;
  final VoidCallback openConnections;
  final bool active;
  final StudioLanguage language;
  final bool compactRibbon;
  final bool showCommandLabels;
  final bool showGroupLabels;
  final ValueChanged<VoidCallback?>? registerNewItem;

  @override
  State<_DemoCalendarHost> createState() => _DemoCalendarHostState();
}

final class _DemoCredentialStorage extends StudioCredentialStorage {
  _DemoCredentialStorage(this.vault)
    : super(systemStorageFactory: () async => vault);

  final InMemorySecureStorage vault;

  // Demo mode is session-only even when the real app's saved credential
  // preference points at a custom keychain or encrypted vault.
  @override
  Future<SecureStorage> get storage async => vault;
}

final class _DemoCalendarHostState extends State<_DemoCalendarHost> {
  final InMemorySecureStorage _vault = InMemorySecureStorage();
  late final _DemoCredentialStorage _storage = _DemoCredentialStorage(_vault);
  late final List<_DemoEvent> _events = _demoEvents();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_seed());
  }

  Future<void> _seed() async {
    await _vault.write(
      studioTasksAccountsKey,
      jsonEncode(<String, Object?>{
        'active': <String>['caldav', 'demo'],
        'accounts': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'demo',
            'provider': 'caldav',
            'url': 'https://dav.example.test/',
            'login': 'demo@example.test',
            'label': 'Demo calendar',
            'secret': 'demo-session-only',
          },
        ],
      }),
    );
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    _storage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return ColoredBox(
        color: Colors.white,
        child: Center(
          child: CircularProgressIndicator(color: Colors.blueGrey.shade700),
        ),
      );
    }
    return StudioCalendarPage(
      title: widget.title,
      chromeBuilder: widget.chromeBuilder,
      openConnections: widget.openConnections,
      active: widget.active,
      language: widget.language,
      compactRibbon: widget.compactRibbon,
      showCommandLabels: widget.showCommandLabels,
      showGroupLabels: widget.showGroupLabels,
      registerNewItem: widget.registerNewItem,
      credentialStorage: _storage,
      mailAccountStore: _DemoLocalAccountStore(),
      openDavClient: () => _DemoDavClient(_events),
      initialDate: _demoNow(),
    );
  }
}
