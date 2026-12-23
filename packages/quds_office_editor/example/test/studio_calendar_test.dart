import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/credentials/keychain_interaction.dart';
import 'package:quds_office_studio/credentials/secure_storage_service.dart';
import 'package:quds_office_studio/studio_calendar.dart';
import 'package:quds_office_studio/studio_calendar_grid.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_credentials.dart';
import 'package:quds_office_studio/studio_productivity_accounts.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_local_accounts.dart';
import 'package:quds_office_studio/studio_mail_ews_credentials.dart';
import 'package:quds_office_studio/studio_organizer_exchange.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _login = 'mailbox@example.test';
const _password = 'dav-fixture-password';

Future<void> _seedDav(SecureStorage vault) => vault.write(
  studioTasksLegacyKey,
  jsonEncode({
    'id': 'saved',
    'provider': 'caldav',
    'url': 'https://dav.example.test/',
    'collection': 'https://dav.example.test/home/tasks/',
    'login': _login,
    'secret': _password,
    'davProfile': 'caldav',
  }),
);

String _multi(String href, String props) =>
    '<D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
    '<D:response><D:href>$href</D:href><D:propstat><D:prop>$props</D:prop>'
    '<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
    '</D:multistatus>';

final class _CalendarQuietStorage extends InMemorySecureStorage {
  final readsAllowingPrompts = <bool>[];

  @override
  Future<String?> read(String key) {
    readsAllowingPrompts.add(studioKeychainPromptsAllowed);
    return super.read(key);
  }
}

final class _ExchangeDirectory implements StudioMailLocalAccountStore {
  _ExchangeDirectory(this.identity);
  final StudioMailDraftAccount identity;

  @override
  Future<List<MailLocalAccountRecord>> load() async => [
    MailLocalAccountRecord(
      id: identity.account.value,
      provider: MailProviderKind.ews,
      endpoint: identity.endpoint,
      login: identity.login,
      sender: identity.sender,
      lastConnectedAt: DateTime.utc(2026, 12, 3),
    ),
  ];

  @override
  Future<void> remember(StudioMailDraftAccount identity) async =>
      throw UnsupportedError('read-only fixture');

  @override
  Future<void> forget(MailLocalAccountRecord record) async =>
      throw UnsupportedError('read-only fixture');
}

void main() {
  _writeWorkflow();
  testWidgets(
    'Calendar opens in Month and remembers an explicit Week selection',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StudioCredentialStorage(
        systemStorageFactory: () async => InMemorySecureStorage(),
      );
      addTearDown(storage.dispose);
      Widget calendar() => MaterialApp(
        home: StudioCalendarPage(
          title: 'Calendar',
          chromeBuilder: (_) => const SizedBox.shrink(),
          openConnections: () {},
          credentialStorage: storage,
        ),
      );
      await tester.pumpWidget(calendar());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Range: Month'), findsOneWidget);
      expect(find.byTooltip('Next month'), findsOneWidget);
      await tester.tap(find.byTooltip('Range: Month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Week'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Range: Week'), findsOneWidget);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString(studioCalendarPeriodPreferenceKey), 'week');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(calendar());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Range: Week'), findsOneWidget);
      expect(find.byTooltip('Next week'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'Organizer reuses the saved Mail authentication and honors credential removal',
    () async {
      SharedPreferences.setMockInitialValues({});
      final vault = InMemorySecureStorage();
      final storage = StudioCredentialStorage(
        systemStorageFactory: () async => vault,
      );
      addTearDown(storage.dispose);
      final identity = StudioMailDraftAccount(
        provider: 'ews',
        endpoint: 'https://exchange.example.test/EWS/Exchange.asmx',
        login: jsonEncode(['WORK', 'user']),
        sender: 'work@example.test',
      );
      final store = StudioMailEwsCredentials(storage);
      final snapshot = await store.open(identity, MailEwsAuthentication.basic);
      await snapshot.save('fixture-secret', isCurrent: () => true);
      final catalog = await StudioTaskAccountCatalog.load(vault);
      final directory = _ExchangeDirectory(identity);
      final routes = await loadStudioOrganizerExchange(
        storage,
        catalog,
        directory: directory,
      );
      final route = routes.values.single;
      expect(route.authentication, MailEwsAuthentication.basic);
      expect(await route.readPassword(), 'fixture-secret');
      expect(route.taskRecord.containsKey('secret'), isFalse);
      final id = studioOrganizerTaskPreference(route.taskId);
      await setStudioOrganizerDefault(StudioProductivityService.tasks, id);
      expect(await studioOrganizerDefault(StudioProductivityService.tasks), id);
      expect(
        await studioOrganizerDefault(StudioProductivityService.calendar),
        isNull,
      );

      final latest = await store.open(identity, MailEwsAuthentication.basic);
      await latest.forget(isCurrent: () => true);
      expect(await route.readPassword(), isNull);
      expect(
        await loadStudioOrganizerExchange(
          storage,
          catalog,
          directory: directory,
        ),
        isEmpty,
      );
    },
  );

  test(
    'connections group matching Mail and DAV accounts without exposing secrets',
    () async {
      final vault = InMemorySecureStorage();
      await _seedDav(vault);
      final saved = await StudioMailAccountsStore(storage: () async => vault)
          .saveAccount(
            const StudioMailCredentials(
              email: _login,
              password: 'mail-fixture-password',
              imapHost: 'imap.example.test',
              smtpHost: 'smtp.example.test',
              manual: true,
              startTls: false,
            ),
          );
      expect(saved.isSuccess, isTrue);
      final result = await loadStudioProductivityAccounts(vault);
      expect(result.single.label, _login);
      expect(result.single.services, StudioProductivityService.values.toSet());
      final [mail, dav] = result.single.connections;
      expect(mail.id, isNull);
      expect(mail.services, {StudioProductivityService.mail});
      expect(dav.available, {
        StudioProductivityService.tasks,
        StudioProductivityService.calendar,
      });
      await saveStudioAccountServices(vault, dav.id!, {
        StudioProductivityService.calendar,
      });
      final changed = (await loadStudioProductivityAccounts(vault)).single;
      expect(changed.services, {
        StudioProductivityService.mail,
        StudioProductivityService.calendar,
      });
      expect(result.toString(), isNot(contains('password')));
      expect(await vault.read(studioTasksLegacyKey), isNotNull);
    },
  );

  test(
    'enables EWS Mail explicitly and keeps legacy task and calendar defaults',
    () async {
      final vault = InMemorySecureStorage();
      await vault.write(
        studioTasksLegacyKey,
        jsonEncode({
          'id': 'exchange',
          'provider': 'ews',
          'url': 'https://exchange.example.test/EWS/Exchange.asmx',
          'login': 'work-user',
          'mailbox': 'work@example.test',
          'secret': 'shared-secret',
        }),
      );
      final defaults = (await loadStudioProductivityAccounts(
        vault,
      )).single.connections.single;
      expect(defaults.services, {
        StudioProductivityService.tasks,
        StudioProductivityService.calendar,
      });
      expect(defaults.available, StudioProductivityService.values.toSet());
      final id = defaults.id!;
      await saveStudioAccountServices(vault, id, {
        StudioProductivityService.mail,
      });
      final saved = (await loadStudioProductivityAccounts(vault)).single;
      expect(saved.services, {StudioProductivityService.mail});
      expect(saved.toString(), isNot(contains('shared-secret')));
      await resetStudioAccountServices(vault, id);
      expect(
        (await loadStudioProductivityAccounts(vault)).single.services,
        defaults.services,
      );
    },
  );

  testWidgets('Calendar reads the saved Tasks DAV account and shows its events', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      studioCalendarPeriodPreferenceKey: StudioCalendarPeriod.week.name,
    });
    final vault = _CalendarQuietStorage();
    await _seedDav(vault);
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async {
        expect(studioKeychainPromptsAllowed, isFalse);
        return vault;
      },
    );
    addTearDown(storage.dispose);
    final paths = <String>[];
    final reports = <String>[];
    final firstReport = Completer<void>();
    const event =
        'BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\n'
        'UID:fixture\nDTSTART;VALUE=DATE:20261125\nSUMMARY:Fixture appointment\nDESCRIPTION:Bring the signed form\n'
        'CATEGORIES:Planning,Work\nORGANIZER;CN=Alex:mailto:alex@example.test\n'
        'ATTENDEE;CN=Bea;PARTSTAT=ACCEPTED:mailto:bea@example.test\n'
        'END:VEVENT\nBEGIN:VEVENT\nUID:repeat\nDTSTART;VALUE=DATE:20261125\n'
        'RRULE:FREQ=DAILY;COUNT=2\nSUMMARY:Recurring appointment\nEND:VEVENT\nEND:VCALENDAR';

    await tester.pumpWidget(
      MaterialApp(
        home: StudioCalendarPage(
          title: 'Calendar',
          initialDate: DateTime(2026, 11, 25),
          chromeBuilder: (_) => const Text('Shared window chrome'),
          openConnections: () {},
          credentialStorage: storage,
          openDavClient: () => MockClient((request) async {
            paths.add(request.url.path);
            expect(
              request.headers['authorization'],
              'Basic ${base64.encode(utf8.encode('$_login:$_password'))}',
            );
            final response = switch (request.url.path) {
              '/' => _multi(
                '/',
                '<C:calendar-home-set><D:href>/home/</D:href></C:calendar-home-set>',
              ),
              '/home/' => _multi(
                '/home/events/',
                '<D:resourcetype><C:calendar/></D:resourcetype>'
                    '<D:displayname>Personal calendar</D:displayname>'
                    '<C:supported-calendar-component-set><C:comp name="VEVENT"/></C:supported-calendar-component-set>',
              ),
              '/home/events/' => _multi(
                '/home/events/fixture.ics',
                '<C:calendar-data>$event</C:calendar-data>',
              ),
              _ => throw StateError('Unexpected calendar request.'),
            };
            if (request.method == 'REPORT') {
              expect(request.body, contains('<C:expand'));
              reports.add(request.body);
              await firstReport.future;
            }
            return http.Response(response, 207, request: request);
          }),
        ),
      ),
    );
    for (var attempt = 0; reports.isEmpty && attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();
    expect(find.text('Updating calendars · 0/1'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0,
    );
    firstReport.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-sync-progress')), findsNothing);
    expect(find.text('Shared window chrome'), findsOneWidget);
    expect(find.text('Personal calendar'), findsOneWidget);
    expect(find.text('Fixture appointment'), findsOneWidget);
    expect(find.text('Recurring appointment'), findsNWidgets(2));
    expect(paths, ['/', '/home/', '/home/events/']);
    expect(vault.readsAllowingPrompts, isNotEmpty);
    expect(vault.readsAllowingPrompts, everyElement(isFalse));
    await tester.tap(find.text('Fixture appointment'));
    await tester.pumpAndSettle();
    expect(find.text('Bring the signed form'), findsOneWidget);
    expect(find.text('Planning, Work'), findsOneWidget);
    expect(find.text('Alex (alex@example.test)'), findsOneWidget);
    expect(find.text('Bea (bea@example.test) · Accepted'), findsOneWidget);
    expect(find.text('Read-only'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    await tester.tap(find.text('Create follow-up task'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'Fixture appointment'),
      findsOneWidget,
    );
    expect(find.text('2026-11-25'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Range: Week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(paths, [
      '/',
      '/home/',
      '/home/events/',
      '/home/events/',
      '/home/events/',
      '/home/events/',
    ]);
    expect(reports.toSet(), hasLength(4));

    await tester.tap(find.byTooltip('Show grid'));
    await tester.pumpAndSettle();
    expect(find.byType(StudioCalendarGrid), findsOneWidget);
    expect(reports, hasLength(4));
    await tester.tap(find.byTooltip('Show agenda'));
    await tester.pumpAndSettle();
    expect(find.byType(StudioCalendarGrid), findsNothing);
    expect(reports, hasLength(4));
    await tester.tap(find.byTooltip('Show grid'));
    await tester.pumpAndSettle();
    final grid = tester.widget<StudioCalendarGrid>(
      find.byType(StudioCalendarGrid),
    );
    grid.openDay(DateTime(2026, 12, 14));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Range: Day'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString(studioCalendarPeriodPreferenceKey), 'month');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _writeWorkflow() {
  _testWriteWorkflow(StudioLanguage.en);
  _testWriteWorkflow(StudioLanguage.de);
}

void _testWriteWorkflow(StudioLanguage language) {
  final german = language == StudioLanguage.de;
  String label(String english, String germanText) =>
      german ? germanText : english;
  final description =
      'Calendar creates, edits and deletes an event in ${language.name}';
  testWidgets(description, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final vault = InMemorySecureStorage();
    await _seedDav(vault);
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async => vault,
    );
    addTearDown(storage.dispose);
    String? raw;
    String? href;
    var revision = 0;
    var deletions = 0;
    var rejectUpdate = false;
    String tag() => '"v$revision"';
    final options =
        '<D:resourcetype><C:calendar/></D:resourcetype>'
        '<D:displayname>Writable calendar</D:displayname>'
        '<C:supported-calendar-component-set><C:comp name="VEVENT"/>'
        '</C:supported-calendar-component-set><D:current-user-privilege-set>'
        '<D:privilege><D:write/></D:privilege></D:current-user-privilege-set>';

    await tester.pumpWidget(
      MaterialApp(
        home: StudioCalendarPage(
          title: 'Calendar',
          language: language,
          initialDate: DateTime(2026, 11, 25),
          chromeBuilder: (_) => const SizedBox.shrink(),
          openConnections: () {},
          credentialStorage: storage,
          openDavClient: () => MockClient((request) async {
            http.Response reply(
              String body,
              int status, {
              Map<String, String> headers = const {},
            }) =>
                http.Response(body, status, headers: headers, request: request);
            switch (request.method) {
              case 'PROPFIND':
                return request.url.path == '/'
                    ? reply(
                        _multi(
                          '/',
                          '<C:calendar-home-set><D:href>/home/</D:href>'
                              '</C:calendar-home-set>',
                        ),
                        207,
                      )
                    : reply(_multi('/home/events/', options), 207);
              case 'REPORT':
                return reply(
                  raw == null
                      ? '<D:multistatus xmlns:D="DAV:"/>'
                      : _multi(
                          href!,
                          '<D:getetag>${tag()}</D:getetag>'
                          '<C:calendar-data><![CDATA[$raw]]></C:calendar-data>',
                        ),
                  207,
                );
              case 'PUT':
                if (raw == null) {
                  expect(request.headers['if-none-match'], '*');
                  expect(request.body, contains('DTSTART;VALUE=DATE:20261125'));
                  expect(request.body, contains('DTEND;VALUE=DATE:20261126'));
                  href = request.url.path;
                } else {
                  expect(request.url.path, href);
                  expect(request.headers['if-match'], tag());
                  if (rejectUpdate) return reply('', 412);
                }
                raw = request.body;
                revision++;
                return reply('', revision == 1 ? 201 : 204);
              case 'GET':
                expect(request.url.path, href);
                return reply(raw!, 200, headers: {'etag': tag()});
              case 'DELETE':
                expect(request.url.path, href);
                expect(request.headers['if-match'], tag());
                raw = null;
                deletions++;
                return reply('', 204);
              default:
                throw StateError('Unexpected event workflow request.');
            }
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(label('New event', 'Neuer Termin')));
    await tester.pumpAndSettle();
    if (german) {
      Future<void> checkPicker(Finder picker, Finder open) async {
        await tester.tap(open);
        await tester.pumpAndSettle();
        final pickerContext = tester.element(picker);
        expect(Localizations.localeOf(pickerContext), const Locale('de'));
        expect(
          MaterialLocalizations.of(pickerContext).cancelButtonLabel,
          'Abbrechen',
        );
        await tester.tap(
          find.descendant(of: picker, matching: find.text('Abbrechen')),
        );
        await tester.pumpAndSettle();
      }

      await checkPicker(
        find.byType(DatePickerDialog),
        find.byTooltip('Startdatum'),
      );
      await checkPicker(find.byType(TimePickerDialog), find.text('09:00'));
    }
    await tester.enterText(
      find.widgetWithText(TextField, label('Title', 'Titel')),
      'Dental check',
    );
    await tester.tap(
      find.widgetWithText(SwitchListTile, label('All day', 'Ganztägig')),
    );
    await tester.pumpAndSettle();
    if (german) {
      await tester.tap(find.widgetWithText(TextField, 'Titel'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    } else {
      await tester.tap(find.text('Save event'));
    }
    await tester.pumpAndSettle();
    expect(find.text('Dental check'), findsOneWidget);
    expect(
      find.text(label('Event created.', 'Termin erstellt.')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip(label('Edit event', 'Termin bearbeiten')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, label('Title', 'Titel')),
      'Checkup',
    );
    await tester.enterText(
      find.widgetWithText(TextField, label('Categories', 'Kategorien')),
      'Personal, Medical',
    );
    await tester.tap(find.text(label('Save event', 'Termin speichern')));
    await tester.pumpAndSettle();
    expect(raw, contains('CATEGORIES:Personal,Medical'));
    expect(find.text('Checkup'), findsOneWidget);
    expect(
      find.text(label('Event saved.', 'Termin gespeichert.')),
      findsOneWidget,
    );

    rejectUpdate = true;
    await tester.tap(find.text('Checkup'));
    await tester.pumpAndSettle();
    final details = find.byType(AlertDialog);
    for (final text in [
      label('Starts', 'Beginn'),
      label('Categories', 'Kategorien'),
      label('Create follow-up task', 'Folgeaufgabe erstellen'),
    ]) {
      expect(
        find.descendant(of: details, matching: find.text(text)),
        findsOneWidget,
      );
    }
    expect(find.text('Personal, Medical'), findsOneWidget);
    if (german) {
      expect(find.text('Mi., 25. Nov. · Ganztägig'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    } else {
      await tester.tap(find.text('Edit'));
    }
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, label('Title', 'Titel')),
      'Unsaved draft',
    );
    await tester.tap(find.text(label('Save event', 'Termin speichern')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Unsaved draft'), findsOneWidget);
    expect(
      find.text(
        label(
          'The event changed on the server. Refresh the calendar.',
          'Der Termin wurde auf dem Server geändert. Aktualisieren Sie den Kalender.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(
              FilledButton,
              label('Save event', 'Termin speichern'),
            ),
          )
          .onPressed,
      isNull,
    );
    if (german) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    } else {
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
    }
    await tester.pumpAndSettle();
    expect(find.text('Checkup'), findsOneWidget);

    Future<void> confirmDelete() async {
      await tester.tap(find.text('Checkup'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(TextButton, label('Delete', 'Löschen')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(label('Delete event?', 'Termin löschen?')),
        findsOneWidget,
      );
    }

    await confirmDelete();
    await tester.tap(find.text(label('Cancel', 'Abbrechen')));
    await tester.pumpAndSettle();
    expect(deletions, 0);
    await confirmDelete();
    await tester.tap(find.text(label('Delete event', 'Termin löschen')));
    await tester.pumpAndSettle();
    expect(deletions, 1);
    expect(find.text('Checkup'), findsNothing);
    expect(
      find.text(label('Event deleted.', 'Termin gelöscht.')),
      findsOneWidget,
    );
  });
}
