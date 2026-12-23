import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/credentials/secure_storage_service.dart';
import 'package:quds_office_studio/studio_contact_editor.dart';
import 'package:quds_office_studio/studio_contact_suggestions.dart';
import 'package:quds_office_studio/studio_contacts.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_compose_request.dart';
import 'package:quds_office_studio/studio_mail_recipient_field.dart';
import 'package:quds_office_studio/studio_productivity_accounts.dart';
import 'package:shared_preferences/shared_preferences.dart';

EwsContact _person(String? id, String name, String email, {String? company}) =>
    EwsContact(
      id: id,
      revision: id == null ? null : 'one',
      fields: {
        EwsContactField.displayName: name,
        EwsContactField.email1: email,
        EwsContactField.company: ?company,
      },
    );

final class _Contacts implements EwsContactProvider {
  _Contacts(this.account);

  @override
  final MailAccountId account;
  List<EwsContact> people = [
    _person('a', 'Alex Example', 'alex@example.test', company: 'Press'),
    _person('b', 'Bea Sample', 'bea@example.test'),
  ];
  List<EwsContact> directory = [
    _person(null, 'Dana Directory', 'dana@example.test'),
  ];
  MailProblem? problem;
  final calls = <String>[];
  final leases = <MailOperationLease>[];

  MailResult<T> _answer<T>(String call, MailOperationLease lease, T value) {
    calls.add(call);
    leases.add(lease);
    final problem = this.problem;
    return problem == null ? MailSuccess(value) : MailFailure(problem);
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => _answer('contacts', lease, people);

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => _answer('directory $query', lease, directory);

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _answer(
    'create ${fields[EwsContactField.displayName]}',
    lease,
    EwsContact(id: 'new', revision: 'one', fields: fields),
  );

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _answer(
    'update ${observed.id} ${fields[EwsContactField.displayName]}',
    lease,
    EwsContact(id: observed.id, revision: 'two', fields: fields),
  );

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async => _answer('delete ${observed.id}', lease, MailUnit.value);
}

Future<void> _enter(WidgetTester tester, EwsContactField field, String text) =>
    tester.enterText(
      find.byKey(ValueKey('studio-contact-${field.name}')),
      text,
    );

void main() {
  late _Contacts contacts;
  late List<String> written;

  Future<void> open(WidgetTester tester, {bool account = true}) async {
    SharedPreferences.setMockInitialValues({});
    final vault = InMemorySecureStorage();
    if (account) {
      await vault.write(
        studioTasksAccountsKey,
        jsonEncode({
          'active': ['ews', 'work'],
          'accounts': [
            {
              'id': 'work',
              'provider': 'ews',
              'url': 'https://exchange.example.test/EWS/Exchange.asmx',
              'login': 'work-login',
              'domain': 'WORK',
              'secret': 'exchange-secret',
            },
          ],
        }),
      );
    }
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async => vault,
    );
    addTearDown(storage.dispose);
    written = [];
    await tester.pumpWidget(
      MaterialApp(
        home: StudioContactsPage(
          chromeBuilder: (_) => const SizedBox.shrink(),
          openConnections: () {},
          writeMail: written.add,
          credentialStorage: storage,
          providerFactory: (configuration, _) =>
              contacts = _Contacts(configuration.account),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists, filters and writes to contacts', (tester) async {
    await open(tester);
    expect(find.text('Alex Example'), findsOneWidget);
    expect(find.text('alex@example.test · Press'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('studio-contacts-search')),
      'sample BEA',
    );
    await tester.pumpAndSettle();
    expect(find.text('Alex Example'), findsNothing);
    await tester.tap(find.byTooltip('Write mail'));
    expect(written, ['bea@example.test']);
    // Typing alone never asks the server.
    expect(contacts.calls, ['contacts']);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(contacts.leases.every((lease) => !lease.isCurrent), isTrue);
  });

  testWidgets('finds people in the directory and adds them', (tester) async {
    await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('studio-contacts-search')),
      'dana',
    );
    await tester.pumpAndSettle();
    expect(find.text('No contact matches the search.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('studio-contacts-directory')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dana Directory'));
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    await tester.tap(find.text('Add to contacts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(contacts.calls, [
      'contacts',
      'directory dana',
      'create Dana Directory',
    ]);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
  });

  testWidgets('keeps the entered text when saving fails', (tester) async {
    await open(tester);
    await tester.tap(find.text('Alex Example'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await _enter(tester, EwsContactField.email1, 'not an address');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('This is not a valid e-mail address.'), findsOneWidget);
    expect(contacts.calls, ['contacts']);

    await _enter(tester, EwsContactField.email1, 'new@example.test');
    await _enter(tester, EwsContactField.givenName, 'Sam');
    contacts.problem = const MailProblem(
      MailProblemCode.conflict,
      mutationMayHaveOccurred: false,
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('changed or deleted elsewhere'), findsOneWidget);
    expect(find.text('new@example.test'), findsOneWidget);

    contacts.problem = null;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(StudioContactEditor), findsNothing);
    expect(find.text('Sam'), findsOneWidget);
    expect(contacts.calls.last, 'update a Sam');
  });

  testWidgets('deletes only after confirmation', (tester) async {
    await open(tester);
    for (final answer in ['Cancel', 'Delete']) {
      await tester.tap(find.text('Bea Sample'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(contacts.calls, ['contacts']);
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
    }
    expect(contacts.calls, ['contacts', 'delete b']);
    expect(find.text('Bea Sample'), findsNothing);
  });

  testWidgets('explains that an Exchange account is needed', (tester) async {
    await open(tester, account: false);
    expect(find.textContaining('Exchange accounts'), findsOneWidget);
  });

  test('the display name follows the name until it was set', () {
    String? display(
      Map<EwsContactField, String> entered, [
      EwsContact? original,
    ]) => studioContactValues(original, entered)[EwsContactField.displayName];
    const names = {
      EwsContactField.givenName: 'Alex',
      EwsContactField.surname: 'Example',
    };
    expect(display(names), 'Alex Example');
    expect(display({...names, EwsContactField.displayName: 'Lex'}), 'Lex');
    final known = EwsContact(
      id: 'a',
      revision: 'one',
      fields: const {...names, EwsContactField.displayName: 'Lex'},
    );
    expect(
      display({...known.fields, EwsContactField.company: 'X'}, known),
      'Lex',
    );
    expect(
      display({...known.fields, EwsContactField.surname: 'Other'}, known),
      'Alex Other',
    );
  });

  test('a request addresses one message only', () {
    requestStudioMailTo('alex@example.test');
    expect(takeStudioMailRequest()?.recipients.to, ['alex@example.test']);
    expect(takeStudioMailRequest(), isNull);
  });

  test('suggestions read again only after a change', () async {
    final account = MailAccountId(
      'work',
      profile: MailProfileId('mail', hostId: 'office'),
    );
    final provider = _Contacts(account);
    final session = MailAccountSession(account);
    final suggestions = StudioContactSuggestions(provider, session);
    expect(
      (await suggestions.contacts()).map((entry) => entry.mailbox.address),
      ['alex@example.test', 'bea@example.test'],
    );
    await suggestions.contacts();
    expect(await suggestions.searchDirectory('Dana '), hasLength(1));
    await suggestions.searchDirectory('dana');
    expect(provider.calls, ['contacts', 'directory dana']);
    studioContactsRevision++;
    await suggestions.contacts();
    expect(provider.calls.last, 'contacts');
    session.dispose();
  });

  testWidgets('directory people follow the known recipients', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final queries = <String>[];
    final answer = Completer<List<MailAddress>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailRecipientField(
            controller: controller,
            decoration: const InputDecoration(),
            loadRecent: () async => const [
              MailAddress('dana@site.test', displayName: 'Dana'),
            ],
            searchDirectory: (query) {
              queries.add(query);
              return answer.future;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    for (final text in ['da', 'dan', 'dana']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(queries, isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(queries, ['dana']);
    answer.complete(const [
      MailAddress('DANA@site.test', displayName: 'Dana'),
      MailAddress('dd@site.test', displayName: 'Second'),
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('@site.test'), findsNWidgets(2));
    await tester.tap(find.text('Second · dd@site.test'));
    await tester.pumpAndSettle();
    expect(controller.text, 'dd@site.test; ');
  });
}
