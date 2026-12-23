@TestOn('vm')
library;

import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/ews/native/http_client.dart';
import 'package:quds_mail_transport/src/ews/native/provider.dart';
import 'package:test/test.dart';

final _account = MailAccountId(
  'exchange',
  profile: MailProfileId('personal', hostId: 'office'),
);
final _reference = MailCredentialReference(account: _account, key: 'secret');

final class _Vault implements MailCredentialStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(utf8.encode('fixture')),
    ),
  );
}

typedef _Step = (String, String Function(String));

final class _Client implements EwsHttpClient {
  _Client(this.steps);
  final List<_Step> steps;

  @override
  bool mutationStarted = false;

  @override
  Future<String> post(
    String action,
    String envelope, {
    bool mutation = false,
  }) async {
    expect(steps, isNotEmpty, reason: 'Unexpected request $action');
    final step = steps.removeAt(0);
    expect(action, step.$1);
    mutationStarted |= mutation;
    return step.$2(envelope);
  }

  @override
  void abort() {}
}

T _value<T>(MailResult<T> result) {
  expect(result, isA<MailSuccess<T>>());
  return (result as MailSuccess<T>).value;
}

void _conflict<T>(MailResult<T> result) {
  expect(result, isA<MailFailure<T>>());
  expect((result as MailFailure<T>).problem.code, MailProblemCode.conflict);
}

String _response(
  String action,
  String content, {
  String kind = 'Success',
  String code = 'NoError',
}) =>
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    'xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages" '
    'xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">'
    '<s:Body><m:${action}Response><m:ResponseMessages>'
    '<m:${action}ResponseMessage ResponseClass="$kind">'
    '<m:ResponseCode>$code</m:ResponseCode>$content'
    '</m:${action}ResponseMessage></m:ResponseMessages></m:${action}Response>'
    '</s:Body></s:Envelope>';

String _contact(String id, String key, String fields) =>
    '<t:Contact><t:ItemId Id="$id" ChangeKey="$key"/>$fields</t:Contact>';

String _items(String action, String content) =>
    _response(action, '<m:Items>$content</m:Items>');

const _alex =
    '<t:DisplayName>Alex Example</t:DisplayName>'
    '<t:EmailAddresses>'
    '<t:Entry Key="EmailAddress1">alex@example.test</t:Entry>'
    '<t:Entry Key="EmailAddress2">/o=internal</t:Entry>'
    '</t:EmailAddresses>'
    '<t:PhoneNumbers><t:Entry Key="MobilePhone">+49 1</t:Entry>'
    '</t:PhoneNumbers><t:Surname>Example</t:Surname>';

void main() {
  late MailAccountSession session;
  setUp(() => session = MailAccountSession(_account));
  tearDown(() => session.dispose());

  EwsContactProvider open(List<_Step> steps) {
    addTearDown(() => expect(steps, isEmpty));
    return NativeEwsContactProvider(
      NativeMailEwsProvider(
        configuration: MailEwsConfiguration(
          account: _account,
          endpoint: Uri.https('exchange.example.test', '/EWS/Exchange.asmx'),
          username: 'reader',
          credential: _reference,
        ),
        credentialStore: _Vault(),
        codec: const QudsMimeCodec(),
        clientFactory:
            ({required configuration, required secret, required limits}) =>
                _Client(steps),
      ),
    );
  }

  test('reads every page and skips distribution lists', () async {
    String page(String content, {int? next}) => _response(
      'FindItem',
      '<m:RootFolder IndexedPagingOffset="${next ?? 3}" '
          'IncludesLastItemInRange="${next == null}"><t:Items>$content'
          '</t:Items></m:RootFolder>',
    );
    final contacts = open([
      (
        'FindItem',
        (body) {
          expect(body, contains('DistinguishedFolderId Id="contacts"'));
          expect(body, contains('FieldIndex="EmailAddress1"'));
          return page(
            '${_contact('b', 'k', '<t:Surname>Zed</t:Surname>')}'
            '<t:DistributionList><t:ItemId Id="list" ChangeKey="k"/>'
            '</t:DistributionList>',
            next: 2,
          );
        },
      ),
      (
        'FindItem',
        (body) {
          expect(body, contains('Offset="2"'));
          return page(_contact('a', 'k', _alex));
        },
      ),
    ]);
    final people = _value(await contacts.contacts(session.begin()));
    expect(people.map((person) => person.label), ['Alex Example', 'Zed']);
    expect(people.first.emails, ['alex@example.test']);
    expect(people.first[EwsContactField.mobilePhone], '+49 1');
  });

  test('the directory returns one, several or no people', () async {
    String match(String name, String address) =>
        '<t:Resolution><t:Mailbox><t:Name>$name</t:Name>'
        '<t:EmailAddress>$address</t:EmailAddress></t:Mailbox>'
        '<t:Contact><t:CompanyName>Example Org</t:CompanyName></t:Contact>'
        '</t:Resolution>';
    for (final (kind, code, content, names) in [
      (
        'Warning',
        'ErrorNameResolutionMultipleResults',
        match('Alex', 'alex@example.test') + match('Room', '/o=internal'),
        ['Alex'],
      ),
      ('Success', 'NoError', match('Sam', 'sam@example.test'), ['Sam']),
      ('Error', 'ErrorNameResolutionNoResults', '', <String>[]),
    ]) {
      final contacts = open([
        (
          'ResolveNames',
          (body) {
            expect(body, contains('SearchScope="ActiveDirectory"'));
            expect(body, contains('>a &amp; b<'));
            return _response(
              'ResolveNames',
              content.isEmpty
                  ? ''
                  : '<m:ResolutionSet>$content</m:ResolutionSet>',
              kind: kind,
              code: code,
            );
          },
        ),
      ]);
      final people = _value(
        await contacts.searchDirectory(' a & b ', session.begin()),
      );
      expect(people.map((person) => person.label), names);
      for (final person in people) {
        expect(person.id, isNull);
        expect(person[EwsContactField.company], 'Example Org');
        expect(person.emails, hasLength(1));
      }
    }
  });

  test('creates a contact in schema order', () async {
    final contacts = open([
      (
        'CreateItem',
        (body) {
          expect(
            body,
            contains(
              '<t:Contact><t:FileAs>Alex Example</t:FileAs>'
              '<t:GivenName>Alex</t:GivenName><t:EmailAddresses>'
              '<t:Entry Key="EmailAddress1">alex@example.test</t:Entry>'
              '<t:Entry Key="EmailAddress2">a2@example.test</t:Entry>'
              '</t:EmailAddresses><t:JobTitle>Editor</t:JobTitle>'
              '<t:Surname>Example</t:Surname></t:Contact>',
            ),
          );
          return _items('CreateItem', _contact('new', 'one', ''));
        },
      ),
    ]);
    final saved = _value(
      await contacts.createContact({
        EwsContactField.surname: 'Example',
        EwsContactField.givenName: ' Alex ',
        EwsContactField.company: ' ',
        EwsContactField.email2: 'a2@example.test',
        EwsContactField.email1: 'alex@example.test',
        EwsContactField.jobTitle: 'Editor',
      }, session.begin()),
    );
    expect((saved.id, saved.revision), ('new', 'one'));
  });

  test('updates only what changed', () async {
    final observed = EwsContact(
      id: 'a',
      revision: 'one',
      fields: const {
        EwsContactField.fileAs: 'Example, Alex',
        EwsContactField.displayName: 'Alex',
        EwsContactField.email1: 'alex@example.test',
        EwsContactField.homePhone: '1',
      },
    );
    final contacts = open([
      ('GetItem', (_) => _items('GetItem', _contact('a', 'one', _alex))),
      (
        'UpdateItem',
        (body) {
          expect(body, contains('ConflictResolution="NeverOverwrite"'));
          expect(body, isNot(contains('DisplayName')));
          expect(body, isNot(contains('<t:FileAs>')));
          expect(
            body,
            contains(
              '<t:Contact><t:EmailAddresses><t:Entry Key="EmailAddress1">'
              'new@example.test</t:Entry></t:EmailAddresses></t:Contact>'
              '</t:SetItemField>',
            ),
          );
          expect(
            body,
            contains(
              '<t:DeleteItemField><t:IndexedFieldURI '
              'FieldURI="contacts:PhoneNumber" FieldIndex="HomePhone"/>'
              '</t:DeleteItemField>',
            ),
          );
          return _items('UpdateItem', _contact('a', 'two', ''));
        },
      ),
    ]);
    final saved = _value(
      await contacts.updateContact(observed, const {
        EwsContactField.displayName: 'Alex',
        EwsContactField.email1: 'new@example.test',
        EwsContactField.homePhone: '',
      }, session.begin()),
    );
    expect(saved.revision, 'two');
    expect(saved.emails, ['new@example.test']);
  });

  test('a new name is also the new sort name', () async {
    final contacts = open([
      ('GetItem', (_) => _items('GetItem', _contact('a', 'one', _alex))),
      (
        'UpdateItem',
        (body) {
          expect(body, contains('<t:FileAs>Sam</t:FileAs>'));
          expect(body, contains('<t:DisplayName>Sam</t:DisplayName>'));
          return _items('UpdateItem', _contact('a', 'two', ''));
        },
      ),
    ]);
    _value(
      await contacts.updateContact(
        EwsContact(
          id: 'a',
          revision: 'one',
          fields: const {
            EwsContactField.fileAs: 'Alex',
            EwsContactField.displayName: 'Alex',
          },
        ),
        const {EwsContactField.displayName: 'Sam'},
        session.begin(),
      ),
    );
  });

  test('never changes or deletes a newer version', () async {
    final observed = EwsContact(
      id: 'a',
      revision: 'old',
      fields: const {EwsContactField.displayName: 'Alex'},
    );
    _Step current(String key) =>
        ('GetItem', (_) => _items('GetItem', _contact('a', key, _alex)));
    _conflict(
      await open([current('new')]).deleteContact(observed, session.begin()),
    );
    _conflict(
      await open([current('new')]).updateContact(observed, const {
        EwsContactField.displayName: 'Other',
      }, session.begin()),
    );
    _value(
      await open([
        current('old'),
        (
          'DeleteItem',
          (body) {
            expect(body, contains('DeleteType="MoveToDeletedItems"'));
            return _response('DeleteItem', '');
          },
        ),
      ]).deleteContact(observed, session.begin()),
    );
  });
}
