import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/cloud/graph_calendar.dart';
import 'package:quds_mail_transport/src/cloud/graph_contacts.dart';
import 'package:quds_mail_transport/src/cloud/http.dart';
import 'package:quds_mail_transport/src/cloud/native/http.dart';
import 'package:quds_mail_transport/src/cloud/provider.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

final class _FakeTokenSource implements MailCloudTokenSource {
  @override
  Future<MailResult<MailCloudAccessToken>> accessToken(
    MailOperationLease lease, {
    bool forceRefresh = false,
  }) async => MailSuccess(
    MailCloudAccessToken(
      value: forceRefresh ? 'refreshed-token' : 'graph-token',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    ),
  );

  @override
  void dispose() {}
}

final class _FakeHttpTransport implements MailCloudHttpTransport {
  _FakeHttpTransport(this.handler);

  final MailCloudHttpResponse Function(MailCloudHttpRequest req) handler;
  final requests = <MailCloudHttpRequest>[];

  @override
  Future<MailCloudHttpResponse> send(
    MailCloudHttpRequest request, {
    required MailOperationLease lease,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    requests.add(request);
    return handler(request);
  }

  @override
  void close() {}
}

MailCloudHttpResponse _jsonResponse(Object? body, {int status = 200}) =>
    MailCloudHttpResponse(
      statusCode: status,
      headers: const {'content-type': 'application/json'},
      body: body == null ? const [] : utf8.encode(jsonEncode(body)),
    );

void main() {
  test(
    'MailOAuthConfiguration preserves minimal default scopes and opts in explicitly',
    () {
      final minimal = MailOAuthConfiguration(
        service: MailCloudService.microsoft365,
        clientId: 'client-1',
      );
      expect(minimal.scopes, [
        'https://graph.microsoft.com/Mail.ReadWrite',
        'https://graph.microsoft.com/Mail.Send',
        'https://graph.microsoft.com/User.Read',
        'offline_access',
      ]);

      final full = MailOAuthConfiguration(
        service: MailCloudService.microsoft365,
        clientId: 'client-1',
        includeTasks: true,
        includeCalendar: true,
        includeContacts: true,
        includeMailboxSettings: true,
      );
      expect(
        full.scopes,
        containsAll([
          'https://graph.microsoft.com/Tasks.ReadWrite',
          'https://graph.microsoft.com/Calendars.ReadWrite',
          'https://graph.microsoft.com/Contacts.ReadWrite',
          'https://graph.microsoft.com/People.Read',
          'https://graph.microsoft.com/MailboxSettings.ReadWrite',
        ]),
      );

      expect(
        () => MailOAuthConfiguration(
          service: MailCloudService.gmail,
          clientId: 'g-1',
          includeMailboxSettings: true,
        ),
        throwsArgumentError,
      );

      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse('https://graph.microsoft.com/v1.0/me/calendars'),
        ),
        isTrue,
      );
      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse('https://graph.microsoft.com/v1.0/me/mailboxSettings'),
        ),
        isTrue,
      );
      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse('https://graph.microsoft.com/v1.0/users?%24top=25'),
        ),
        isTrue,
      );
    },
  );

  test(
    'Graph CloudMailProvider supports OOF, folder CRUD, and meeting RSVP',
    () async {
      final acct = MailAccountId(
        'm365-1',
        profile: MailProfileId('m365', hostId: 'graph.microsoft.com'),
      );
      final session = MailAccountSession(acct);
      Map<String, Object?>? savedOof;
      String? deletedFolderId;
      String? rsvpAction;

      final transport = _FakeHttpTransport((req) {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/v1.0/me') {
          return _jsonResponse({
            'id': 'u1',
            'mail': 'alice@contoso.test',
            'userPrincipalName': 'alice@contoso.test',
          });
        }
        if (req.method == 'GET' && path == '/v1.0/me/mailboxSettings') {
          return _jsonResponse({
            'automaticRepliesSetting': {
              'status': 'scheduled',
              'externalAudience': 'contactsOnly',
              'scheduledStartDateTime': {
                'dateTime': '2026-12-24T08:00:00',
                'timeZone': 'UTC',
              },
              'scheduledEndDateTime': {
                'dateTime': '2026-12-27T08:00:00',
                'timeZone': 'UTC',
              },
              'internalReplyMessage': 'Internal OOF',
              'externalReplyMessage': 'External OOF',
            },
          });
        }
        if (req.method == 'PATCH' && path == '/v1.0/me/mailboxSettings') {
          savedOof = jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          return _jsonResponse(savedOof);
        }
        if (req.method == 'POST' && path == '/v1.0/me/mailFolders') {
          final body =
              jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          return _jsonResponse({
            'id': 'fld-new',
            'displayName': body['displayName'],
          }, status: 201);
        }
        if (req.method == 'PATCH' && path == '/v1.0/me/mailFolders/fld-new') {
          final body =
              jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          return _jsonResponse({
            'id': 'fld-new',
            'displayName': body['displayName'],
          });
        }
        if (req.method == 'DELETE' && path == '/v1.0/me/mailFolders/fld-new') {
          deletedFolderId = 'fld-new';
          return _jsonResponse(null, status: 204);
        }
        if (req.method == 'GET' && path == '/v1.0/me/messages/msg-invite-1') {
          return _jsonResponse({
            'id': 'msg-invite-1',
            'event': {'id': 'evt-42'},
          });
        }
        if (req.method == 'POST' && path == '/v1.0/me/events/evt-42/accept') {
          rsvpAction = 'accept';
          return _jsonResponse(null, status: 202);
        }
        return _jsonResponse({'error': 'unexpected $path'}, status: 404);
      });

      final provider = ApiMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: acct,
          service: MailCloudService.microsoft365,
          mailboxAddress: 'alice@contoso.test',
        ),
        tokenSource: _FakeTokenSource(),
        transport: transport,
      );

      final oofRes = await provider.getOutOfOffice(lease: session.begin());
      final oof = (oofRes as MailSuccess<MailOofSettings>).value;
      expect(oof.state, MailOofState.scheduled);
      expect(oof.internal?.body, 'Internal OOF');
      expect(oof.externalKnown?.enabled, isTrue);
      expect(oof.externalUnknown?.enabled, isFalse);

      final setRes = await provider.setOutOfOffice((
        state: MailOofState.enabled,
        startTime: null,
        endTime: null,
        internal: (enabled: true, body: 'Away', html: false),
        externalKnown: (enabled: true, body: 'Away ext', html: false),
        externalUnknown: (enabled: true, body: 'Away ext', html: false),
      ), lease: session.begin());
      expect(setRes, isA<MailSuccess<MailUnit>>());
      final sentAuto =
          savedOof!['automaticRepliesSetting']! as Map<String, Object?>;
      expect(sentAuto['status'], 'alwaysEnabled');
      expect(sentAuto['externalAudience'], 'all');

      final createdFolder =
          (await provider.createMailFolder(
                    displayName: 'Projects',
                    lease: session.begin(),
                  )
                  as MailSuccess<MailMailbox>)
              .value;
      expect(createdFolder.id.value, 'fld-new');
      expect(createdFolder.displayName, 'Projects');

      expect(
        await provider.renameMailFolder(
          mailbox: createdFolder.id,
          displayName: 'Projects 2027',
          lease: session.begin(),
        ),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(
        await provider.deleteMailFolder(
          mailbox: createdFolder.id,
          lease: session.begin(),
        ),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(deletedFolderId, 'fld-new');

      final rsvpRes = await provider.respondToMeetingMessage(
        MailOpaqueIdentity(
          value: 'msg-invite-1',
          account: acct,
          provider: MailProviderKind.graph,
        ),
        EwsMeetingResponse.accept,
        lease: session.begin(),
      );
      expect((rsvpRes as MailSuccess<String?>).value, 'evt-42');
      expect(rsvpAction, 'accept');

      // Gmail returns typed unsupported for Graph-only OOF/folder/meeting ports.
      final gmailAcct = MailAccountId(
        'gmail-1',
        profile: MailProfileId('gmail', hostId: 'gmail.googleapis.com'),
      );
      final gmail = ApiMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: gmailAcct,
          service: MailCloudService.gmail,
          mailboxAddress: 'bob@gmail.com',
        ),
        tokenSource: _FakeTokenSource(),
        transport: transport,
      );
      final gSession = MailAccountSession(gmailAcct);
      final gOof = await gmail.getOutOfOffice(lease: gSession.begin());
      expect((gOof as MailFailure).problem.code, MailProblemCode.unsupported);
    },
  );

  test(
    'ApiGraphCalendarReader lists, reads, mutates, handles 412 conflict, and RSVPs',
    () async {
      final mailAcct = MailAccountId(
        'm365-cal',
        profile: MailProfileId('m365', hostId: 'graph.microsoft.com'),
      );
      final taskAcct = TaskAccountId('m365-cal', provider: 'graph');
      final session = MailAccountSession(mailAcct);
      var currentChangeKey = '"ck1"';

      final transport = _FakeHttpTransport((req) {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/v1.0/me/calendars') {
          return _jsonResponse({
            'value': [
              {'id': 'cal-1', 'name': 'Calendar', 'isDefaultCalendar': true},
            ],
          });
        }
        if (req.method == 'GET' &&
            path == '/v1.0/me/calendars/cal-1/calendarView') {
          return _jsonResponse({
            'value': [
              {
                'id': 'evt-1',
                'subject': 'Team Sync',
                'isAllDay': false,
                'start': {'dateTime': '2026-12-21T09:00:00', 'timeZone': 'UTC'},
                'end': {'dateTime': '2026-12-21T10:00:00', 'timeZone': 'UTC'},
                'location': {'displayName': 'Room A'},
                'body': {'contentType': 'text', 'content': 'Agenda notes'},
                'categories': ['Work'],
                'type': 'occurrence',
                'attendees': [
                  {
                    'emailAddress': {'address': 'teammate@contoso.test'},
                  },
                ],
                'changeKey': currentChangeKey,
              },
            ],
          });
        }
        if (req.method == 'POST' && path == '/v1.0/me/calendars/cal-1/events') {
          return _jsonResponse({
            'id': 'evt-2',
            'changeKey': '"ck2"',
          }, status: 201);
        }
        if (req.method == 'PATCH' && path == '/v1.0/me/events/evt-1') {
          if (req.headers['If-Match'] != currentChangeKey) {
            return _jsonResponse({'error': 'stale'}, status: 412);
          }
          currentChangeKey = '"ck3"';
          return _jsonResponse({'id': 'evt-1', 'changeKey': currentChangeKey});
        }
        if (req.method == 'POST' &&
            path == '/v1.0/me/events/evt-1/tentativelyAccept') {
          return _jsonResponse(null, status: 202);
        }
        if (req.method == 'DELETE' && path == '/v1.0/me/events/evt-1') {
          return _jsonResponse(null, status: 204);
        }
        return _jsonResponse({'error': 'not found'}, status: 404);
      });

      final reader = ApiGraphCalendarReader(
        account: taskAcct,
        mailAccount: mailAcct,
        tokens: _FakeTokenSource(),
        transport: transport,
      );

      final cals =
          (await reader.calendars(session.begin())
                  as TaskSuccess<List<EwsCalendar>>)
              .value;
      expect(cals.single.name, 'Calendar');

      final events =
          (await reader.agenda(
                    cals.single.id,
                    start: DateTime.utc(2026, 12, 20),
                    end: DateTime.utc(2026, 12, 27),
                    lease: session.begin(),
                  )
                  as TaskSuccess<List<EwsCalendarEvent>>)
              .value;
      expect(events.single.title, 'Team Sync');
      expect(events.single.location, 'Room A');
      expect(events.single.categories, ['Work']);
      expect(events.single.isRecurring, isTrue);
      expect(events.single.isMeeting, isTrue);

      expect(
        await reader.createAppointment(
          cals.single.id,
          (
            title: 'Lunch',
            start: DateTime.utc(2026, 12, 21, 12),
            end: DateTime.utc(2026, 12, 21, 13),
            location: 'Cafe',
            description: null,
            allDay: false,
          ),
          session.begin(),
          categories: const ['Personal'],
        ),
        isA<TaskSuccess<TaskUnit>>(),
      );

      expect(
        await reader.updateAppointment(cals.single.id, events.single, (
          title: 'Team Sync Updated',
          start: DateTime.utc(2026, 12, 21, 9, 30),
          end: DateTime.utc(2026, 12, 21, 10, 30),
          location: 'Room B',
          description: 'Updated',
          allDay: false,
        ), session.begin()),
        isA<TaskSuccess<TaskUnit>>(),
      );

      // Repeating with stale changeKey triggers conflict.
      final conflict = await reader.updateAppointment(
        cals.single.id,
        events.single,
        events.single.appointmentFields,
        session.begin(),
      );
      expect((conflict as TaskFailure).problem.code, TaskProblemCode.conflict);

      final rsvp = await reader.respondToMeetingInvite(
        cals.single.id,
        events.single,
        EwsMeetingResponse.tentative,
        session.begin(),
      );
      expect((rsvp as TaskSuccess<String?>).value, 'evt-1');

      expect(
        await reader.deleteAppointment(
          cals.single.id,
          events.single,
          session.begin(),
        ),
        isA<TaskSuccess<TaskUnit>>(),
      );
    },
  );

  test(
    'ApiGraphContactProvider lists, searches People/Users, and performs CRUD with ETag',
    () async {
      final acct = MailAccountId(
        'm365-contacts',
        profile: MailProfileId('m365', hostId: 'graph.microsoft.com'),
      );
      final session = MailAccountSession(acct);
      var peopleForbidden = false;
      var etag = '"c1"';

      final transport = _FakeHttpTransport((req) {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/v1.0/me/contacts') {
          return _jsonResponse({
            'value': [
              {
                'id': 'ct-1',
                'changeKey': etag,
                'displayName': 'Jane Doe',
                'givenName': 'Jane',
                'surname': 'Doe',
                'companyName': 'Contoso',
                'jobTitle': 'Lead',
                'emailAddresses': [
                  {'address': 'jane@contoso.test'},
                ],
                'businessPhones': ['+1-555-0100'],
                'mobilePhone': '+1-555-0199',
              },
            ],
          });
        }
        if (req.method == 'GET' && path == '/v1.0/me/people') {
          if (peopleForbidden) {
            return _jsonResponse({'error': 'denied'}, status: 403);
          }
          return _jsonResponse({
            'value': [
              {
                'displayName': 'Dir Person',
                'companyName': 'Contoso',
                'scoredEmailAddresses': [
                  {'address': 'dir@contoso.test'},
                ],
              },
            ],
          });
        }
        if (req.method == 'GET' && path == '/v1.0/users') {
          return _jsonResponse({
            'value': [
              {
                'displayName': 'Tenant User',
                'mail': 'tenant@contoso.test',
                'businessPhones': ['+1-555-0200'],
              },
            ],
          });
        }
        if (req.method == 'POST' && path == '/v1.0/me/contacts') {
          return _jsonResponse({
            'id': 'ct-2',
            'changeKey': '"c2"',
            'displayName': 'New Contact',
            'emailAddresses': [
              {'address': 'new@contoso.test'},
            ],
          }, status: 201);
        }
        if (req.method == 'PATCH' && path == '/v1.0/me/contacts/ct-1') {
          if (req.headers['If-Match'] != etag) {
            return _jsonResponse({'error': 'stale'}, status: 412);
          }
          etag = '"c3"';
          return _jsonResponse({
            'id': 'ct-1',
            'changeKey': etag,
            'displayName': 'Jane Updated',
            'emailAddresses': [
              {'address': 'jane@contoso.test'},
            ],
          });
        }
        if (req.method == 'DELETE' && path == '/v1.0/me/contacts/ct-1') {
          return _jsonResponse(null, status: 204);
        }
        return _jsonResponse({'error': 'unexpected'}, status: 404);
      });

      final provider = ApiGraphContactProvider(
        account: acct,
        tokens: _FakeTokenSource(),
        transport: transport,
      );

      final list =
          (await provider.contacts(session.begin())
                  as MailSuccess<List<EwsContact>>)
              .value;
      expect(list.single.label, 'Jane Doe');
      expect(list.single.emails, ['jane@contoso.test']);
      expect(list.single[EwsContactField.mobilePhone], '+1-555-0199');

      final people =
          (await provider.searchDirectory('dir', session.begin())
                  as MailSuccess<List<EwsContact>>)
              .value;
      expect(people.single.id, isNull);
      expect(people.single.emails, ['dir@contoso.test']);

      // Falls back to /v1.0/users when /me/people returns 403.
      peopleForbidden = true;
      final users =
          (await provider.searchDirectory('tenant', session.begin())
                  as MailSuccess<List<EwsContact>>)
              .value;
      expect(users.single.emails, ['tenant@contoso.test']);

      final created =
          (await provider.createContact({
                    EwsContactField.displayName: 'New Contact',
                    EwsContactField.email1: 'new@contoso.test',
                  }, session.begin())
                  as MailSuccess<EwsContact>)
              .value;
      expect(created.id, 'ct-2');

      final updated =
          (await provider.updateContact(list.single, {
                    EwsContactField.displayName: 'Jane Updated',
                    EwsContactField.email1: 'jane@contoso.test',
                  }, session.begin())
                  as MailSuccess<EwsContact>)
              .value;
      expect(updated.revision, '"c3"');

      final stale = await provider.updateContact(list.single, {
        EwsContactField.displayName: 'Stale',
      }, session.begin());
      expect((stale as MailFailure).problem.code, MailProblemCode.conflict);

      expect(
        await provider.deleteContact(updated, session.begin()),
        isA<MailSuccess<MailUnit>>(),
      );
    },
  );
}
