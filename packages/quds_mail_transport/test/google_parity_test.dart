import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/cloud/google_calendar.dart';
import 'package:quds_mail_transport/src/cloud/google_contacts.dart';
import 'package:quds_mail_transport/src/cloud/http.dart';
import 'package:quds_mail_transport/src/cloud/native/http.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

final class _FakeTokenSource implements MailCloudTokenSource {
  @override
  Future<MailResult<MailCloudAccessToken>> accessToken(
    MailOperationLease lease, {
    bool forceRefresh = false,
  }) async => MailSuccess(
    MailCloudAccessToken(
      value: 'google-token',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    ),
  );

  @override
  void dispose() {}
}

final class _FakeTransport implements MailCloudHttpTransport {
  _FakeTransport(this.handler);
  final MailCloudHttpResponse Function(MailCloudHttpRequest req) handler;

  @override
  Future<MailCloudHttpResponse> send(
    MailCloudHttpRequest request, {
    required MailOperationLease lease,
    required Duration timeout,
    required int maxResponseBytes,
  }) async => handler(request);

  @override
  void close() {}
}

MailCloudHttpResponse _json(Object? body, {int status = 200}) =>
    MailCloudHttpResponse(
      statusCode: status,
      headers: const {'content-type': 'application/json'},
      body: body == null ? const [] : utf8.encode(jsonEncode(body)),
    );

void main() {
  test(
    'Google OAuth scopes opt into calendar/contacts and allowlist API hosts',
    () {
      final rw = MailOAuthConfiguration(
        service: MailCloudService.gmail,
        clientId: 'g-1',
        includeCalendar: true,
        includeContacts: true,
      );
      expect(rw.scopes, [
        'https://www.googleapis.com/auth/gmail.modify',
        'https://www.googleapis.com/auth/calendar',
        'https://www.googleapis.com/auth/contacts',
      ]);

      final ro = MailOAuthConfiguration(
        service: MailCloudService.gmail,
        clientId: 'g-1',
        includeCalendar: true,
        includeContacts: true,
        googleCalendarReadOnly: true,
        googleContactsReadOnly: true,
      );
      expect(ro.scopes, [
        'https://www.googleapis.com/auth/gmail.modify',
        'https://www.googleapis.com/auth/calendar.readonly',
        'https://www.googleapis.com/auth/contacts.readonly',
      ]);

      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse(
            'https://www.googleapis.com/calendar/v3/users/me/calendarList',
          ),
        ),
        isTrue,
      );
      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse(
            'https://www.googleapis.com/calendar/v3/calendars/primary/events',
          ),
        ),
        isTrue,
      );
      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse('https://people.googleapis.com/v1/people/me/connections'),
        ),
        isTrue,
      );
      expect(
        NativeMailCloudHttpTransport.allowedUri(
          Uri.parse('https://people.googleapis.com/v1/people:createContact'),
        ),
        isTrue,
      );
    },
  );

  test(
    'ApiGoogleCalendarReader handles pagination, all-day vs timed events, CRUD, conflict, and RSVP',
    () async {
      final mailAcct = MailAccountId(
        'g-cal',
        profile: MailProfileId('gmail', hostId: 'gmail.googleapis.com'),
      );
      final taskAcct = TaskAccountId('g-cal', provider: 'google');
      final session = MailAccountSession(mailAcct);
      var etag = '"e1"';
      String? patchedResponseStatus;

      final transport = _FakeTransport((req) {
        final path = req.uri.path;
        if (req.method == 'GET' &&
            path == '/calendar/v3/users/me/calendarList') {
          return _json({
            'items': [
              {'id': 'primary', 'summary': 'Primary'},
            ],
          });
        }
        if (req.method == 'GET' &&
            path == '/calendar/v3/calendars/primary/events') {
          final page = req.uri.queryParameters['pageToken'];
          if (page == null) {
            return _json({
              'nextPageToken': 'p2',
              'items': [
                {
                  'id': 'ev-allday',
                  'summary': 'Holiday',
                  'etag': '"ad1"',
                  'start': {'date': '2026-12-25'},
                  'end': {'date': '2026-12-26'},
                },
              ],
            });
          }
          return _json({
            'items': [
              {
                'id': 'ev-timed',
                'summary': 'Standup',
                'etag': etag,
                'start': {'dateTime': '2026-12-26T09:00:00Z'},
                'end': {'dateTime': '2026-12-26T09:30:00Z'},
                'location': 'Meet',
                'recurringEventId': 'series-1',
                'attendees': [
                  {
                    'email': 'me@gmail.com',
                    'self': true,
                    'responseStatus': 'needsAction',
                  },
                ],
              },
            ],
          });
        }
        if (req.method == 'GET' &&
            path == '/calendar/v3/calendars/primary/events/ev-timed') {
          return _json({
            'id': 'ev-timed',
            'summary': 'Standup',
            'etag': etag,
            'start': {'dateTime': '2026-12-26T09:00:00Z'},
            'end': {'dateTime': '2026-12-26T09:30:00Z'},
            'attendees': [
              {
                'email': 'me@gmail.com',
                'self': true,
                'responseStatus': 'needsAction',
              },
            ],
          });
        }
        if (req.method == 'POST' &&
            path == '/calendar/v3/calendars/primary/events') {
          return _json({'id': 'ev-new', 'etag': '"new1"'}, status: 201);
        }
        if (req.method == 'PATCH' &&
            path == '/calendar/v3/calendars/primary/events/ev-timed') {
          if (req.headers['If-Match'] != etag) {
            return _json({'error': 'precondition failed'}, status: 412);
          }
          final body =
              jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          if (body['attendees'] is List<Object?>) {
            final first =
                (body['attendees']! as List<Object?>).first
                    as Map<String, Object?>;
            patchedResponseStatus = first['responseStatus'] as String?;
          }
          etag = '"e2"';
          return _json({'id': 'ev-timed', 'etag': etag});
        }
        if (req.method == 'DELETE' &&
            path == '/calendar/v3/calendars/primary/events/ev-timed') {
          return _json(null, status: 204);
        }
        return _json({'error': 'unexpected $path'}, status: 404);
      });

      final reader = ApiGoogleCalendarReader(
        account: taskAcct,
        mailAccount: mailAcct,
        tokens: _FakeTokenSource(),
        transport: transport,
      );

      final cals =
          (await reader.calendars(session.begin())
                  as TaskSuccess<List<EwsCalendar>>)
              .value;
      expect(cals.single.name, 'Primary');

      final events =
          (await reader.agenda(
                    cals.single.id,
                    start: DateTime.utc(2026, 12, 24),
                    end: DateTime.utc(2026, 12, 28),
                    lease: session.begin(),
                  )
                  as TaskSuccess<List<EwsCalendarEvent>>)
              .value;
      expect(events, hasLength(2));
      expect(events[0].title, 'Holiday');
      expect(events[0].allDayStart, DateTime.utc(2026, 12, 25));
      expect(events[0].allDayEnd, DateTime.utc(2026, 12, 26));
      expect(events[1].title, 'Standup');
      expect(events[1].isRecurring, isTrue);
      expect(events[1].isMeeting, isTrue);

      expect(
        await reader.createAppointment(cals.single.id, (
          title: 'Offsite',
          start: DateTime.utc(2026, 12, 27),
          end: DateTime.utc(2026, 12, 28),
          location: null,
          description: null,
          allDay: true,
        ), session.begin()),
        isA<TaskSuccess<TaskUnit>>(),
      );

      final rsvp = await reader.respondToMeetingInvite(
        cals.single.id,
        events[1],
        EwsMeetingResponse.accept,
        session.begin(),
      );
      expect((rsvp as TaskSuccess<String?>).value, 'ev-timed');
      expect(patchedResponseStatus, 'accepted');

      // Stale ETag on updateAppointment triggers conflict (etag already advanced to "e2").
      final conflict = await reader.updateAppointment(
        cals.single.id,
        events[1],
        events[1].appointmentFields,
        session.begin(),
      );
      expect((conflict as TaskFailure).problem.code, TaskProblemCode.conflict);

      expect(
        await reader.deleteAppointment(
          cals.single.id,
          events[1],
          session.begin(),
        ),
        isA<TaskSuccess<TaskUnit>>(),
      );
    },
  );

  test(
    'ApiGoogleContactProvider lists, searches, and performs CRUD with ETag conflict detection',
    () async {
      final acct = MailAccountId(
        'g-contacts',
        profile: MailProfileId('gmail', hostId: 'gmail.googleapis.com'),
      );
      final session = MailAccountSession(acct);
      var etag = '%EgUBAi43PRoEAQIFByIMMTIz';

      final transport = _FakeTransport((req) {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/v1/people/me/connections') {
          return _json({
            'connections': [
              {
                'resourceName': 'people/c1',
                'etag': etag,
                'names': [
                  {
                    'displayName': 'Ada Lovelace',
                    'givenName': 'Ada',
                    'familyName': 'Lovelace',
                  },
                ],
                'emailAddresses': [
                  {'value': 'ada@example.test'},
                ],
                'phoneNumbers': [
                  {'value': '+44-1234', 'type': 'mobile'},
                ],
                'organizations': [
                  {'name': 'Analytical Engine', 'title': 'Architect'},
                ],
              },
            ],
          });
        }
        if (req.method == 'GET' && path == '/v1/people:searchContacts') {
          return _json({
            'results': [
              {
                'person': {
                  'resourceName': 'people/c1',
                  'names': [
                    {'displayName': 'Ada Lovelace'},
                  ],
                  'emailAddresses': [
                    {'value': 'ada@example.test'},
                  ],
                },
              },
            ],
          });
        }
        if (req.method == 'POST' && path == '/v1/people:createContact') {
          return _json({
            'resourceName': 'people/c2',
            'etag': 'e-new',
            'names': [
              {'displayName': 'Grace Hopper'},
            ],
            'emailAddresses': [
              {'value': 'grace@example.test'},
            ],
          }, status: 200);
        }
        if (req.method == 'PATCH' && path == '/v1/people/c1:updateContact') {
          final body =
              jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          if (body['etag'] != etag) {
            return _json({
              'error': {'message': 'person etag mismatch'},
            }, status: 400);
          }
          etag = 'e-updated';
          return _json({
            'resourceName': 'people/c1',
            'etag': etag,
            'names': [
              {'displayName': 'Ada Updated'},
            ],
            'emailAddresses': [
              {'value': 'ada@example.test'},
            ],
          });
        }
        if (req.method == 'DELETE' && path == '/v1/people/c1:deleteContact') {
          return _json(null, status: 200);
        }
        return _json({'error': 'unexpected $path'}, status: 404);
      });

      final provider = ApiGoogleContactProvider(
        account: acct,
        tokens: _FakeTokenSource(),
        transport: transport,
      );

      final list =
          (await provider.contacts(session.begin())
                  as MailSuccess<List<EwsContact>>)
              .value;
      expect(list.single.id, 'people/c1');
      expect(list.single.label, 'Ada Lovelace');
      expect(list.single[EwsContactField.company], 'Analytical Engine');
      expect(list.single[EwsContactField.mobilePhone], '+44-1234');

      final search =
          (await provider.searchDirectory('ada', session.begin())
                  as MailSuccess<List<EwsContact>>)
              .value;
      expect(search.single.id, isNull);
      expect(search.single.emails, ['ada@example.test']);

      final created =
          (await provider.createContact({
                    EwsContactField.displayName: 'Grace Hopper',
                    EwsContactField.email1: 'grace@example.test',
                  }, session.begin())
                  as MailSuccess<EwsContact>)
              .value;
      expect(created.id, 'people/c2');

      final updated =
          (await provider.updateContact(list.single, {
                    EwsContactField.displayName: 'Ada Updated',
                    EwsContactField.email1: 'ada@example.test',
                  }, session.begin())
                  as MailSuccess<EwsContact>)
              .value;
      expect(updated.revision, 'e-updated');

      final conflict = await provider.updateContact(list.single, {
        EwsContactField.displayName: 'Stale',
      }, session.begin());
      expect((conflict as MailFailure).problem.code, MailProblemCode.conflict);

      expect(
        await provider.deleteContact(updated, session.begin()),
        isA<MailSuccess<MailUnit>>(),
      );
    },
  );
}
