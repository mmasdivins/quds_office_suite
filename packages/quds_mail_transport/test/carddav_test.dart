import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:test/test.dart';

import 'support/tls_server.dart';

final class _Vault implements MailCredentialStore {
  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(Uint8List.fromList(utf8.encode('carddav-secret'))),
    ),
  );

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}

void main() {
  test(
    'vCard 3.0/4.0 parses folded lines, phones, emails, and preserves extras',
    () {
      const raw =
          'BEGIN:VCARD\r\n'
          'VERSION:3.0\r\n'
          'UID:uid-42\r\n'
          'FN:Ada Love\r\n lace\r\n'
          'N:Lovelace;Ada;;;\r\n'
          'ORG:Analytical\\, Inc.;R&D\r\n'
          'TITLE:Lead Engineer\r\n'
          'item1.EMAIL;TYPE=INTERNET:ada@example.test\r\n'
          'EMAIL;TYPE=HOME:ada.home@example.test\r\n'
          'TEL;TYPE=CELL:+49 170 1111\r\n'
          'TEL;TYPE=WORK:+49 30 2222\r\n'
          'TEL;TYPE=HOME:+49 30 3333\r\n'
          'BDAY:1815-12-10\r\n'
          'X-CUSTOM:keep-me\r\n'
          'END:VCARD\r\n';
      final parsed = parseVCard(raw);
      expect(parsed.uid, 'uid-42');
      expect(parsed.fields[EwsContactField.displayName], 'Ada Lovelace');
      expect(parsed.fields[EwsContactField.givenName], 'Ada');
      expect(parsed.fields[EwsContactField.surname], 'Lovelace');
      expect(parsed.fields[EwsContactField.company], 'Analytical, Inc.');
      expect(parsed.fields[EwsContactField.jobTitle], 'Lead Engineer');
      expect(parsed.fields[EwsContactField.email1], 'ada@example.test');
      expect(parsed.fields[EwsContactField.email2], 'ada.home@example.test');
      expect(parsed.fields[EwsContactField.mobilePhone], '+49 170 1111');
      expect(parsed.fields[EwsContactField.businessPhone], '+49 30 2222');
      expect(parsed.fields[EwsContactField.homePhone], '+49 30 3333');

      final updated = serializeVCard(
        {...parsed.fields, EwsContactField.jobTitle: 'Principal Engineer'},
        uid: 'uid-42',
        existingRaw: raw,
      );
      expect(updated, contains('TITLE:Principal Engineer'));
      expect(updated, contains('BDAY:1815-12-10'));
      expect(updated, contains('X-CUSTOM:keep-me'));
    },
  );

  test(
    'CardDAV discovers addressbook, queries, searches, and performs conditional CRUD',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));

      final cards = <String, ({String etag, String vcard})>{
        '/books/main/alice.vcf': (
          etag: '"e1"',
          vcard:
              'BEGIN:VCARD\r\nVERSION:3.0\r\nUID:alice-1\r\nFN:Alice Example\r\n'
              'N:Example;Alice;;;\r\nEMAIL:alice@example.test\r\nEND:VCARD\r\n',
        ),
      };
      var etagSeq = 2;

      server.listen((request) async {
        final path = request.uri.path;
        final method = request.method;
        final body = utf8.decode(
          await request.fold<List<int>>(<int>[], (a, b) => a..addAll(b)),
        );

        if (path == '/.well-known/carddav') {
          request.response.statusCode = 301;
          request.response.headers.set('Location', '/dav/');
          await request.response.close();
          return;
        }
        if (method == 'PROPFIND' && path == '/dav/') {
          request.response.statusCode = 207;
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href>'
            '<d:propstat><d:prop><d:current-user-principal><d:href>/principals/user/</d:href>'
            '</d:current-user-principal></d:prop></d:propstat></d:response></d:multistatus>',
          );
          await request.response.close();
          return;
        }
        if (method == 'PROPFIND' && path == '/principals/user/') {
          request.response.statusCode = 207;
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
            '<d:response><d:href>/principals/user/</d:href><d:propstat><d:prop>'
            '<c:addressbook-home-set><d:href>/books/</d:href></c:addressbook-home-set>'
            '</d:prop></d:propstat></d:response></d:multistatus>',
          );
          await request.response.close();
          return;
        }
        if (method == 'PROPFIND' && path == '/books/') {
          request.response.statusCode = 207;
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
            '<d:response><d:href>/books/main/</d:href><d:propstat><d:prop>'
            '<d:resourcetype><d:collection/><c:addressbook/></d:resourcetype>'
            '<d:displayname>Personal</d:displayname></d:prop></d:propstat></d:response>'
            '</d:multistatus>',
          );
          await request.response.close();
          return;
        }
        if (method == 'PROPFIND' && path == '/books/main/') {
          final buf = StringBuffer(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:">'
            '<d:response><d:href>/books/main/</d:href><d:propstat><d:prop>'
            '<d:resourcetype><d:collection/></d:resourcetype>'
            '</d:prop></d:propstat></d:response>',
          );
          for (final entry in cards.entries) {
            buf.write(
              '<d:response><d:href>${entry.key}</d:href><d:propstat><d:prop>'
              '<d:getetag>${entry.value.etag}</d:getetag>'
              '<d:resourcetype/>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          buf.write('</d:multistatus>');
          request.response.statusCode = 207;
          request.response.write(buf.toString());
          await request.response.close();
          return;
        }
        if (method == 'REPORT' && path == '/books/main/') {
          final requestedHrefs = RegExp(
            r'<d:href>([^<]+)</d:href>',
          ).allMatches(body).map((m) => m.group(1)!).toSet();
          final queryMatch = RegExp(
            r'<c:text-match[^>]*>([^<]+)</c:text-match>',
          ).firstMatch(body)?.group(1)?.toLowerCase();
          final buf = StringBuffer(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">',
          );
          for (final entry in cards.entries) {
            if (requestedHrefs.isNotEmpty &&
                !requestedHrefs.contains(entry.key)) {
              continue;
            }
            if (queryMatch != null &&
                !entry.value.vcard.toLowerCase().contains(queryMatch)) {
              continue;
            }
            buf.write(
              '<d:response><d:href>${entry.key}</d:href><d:propstat><d:prop>'
              '<d:getetag>${entry.value.etag}</d:getetag>'
              '<c:address-data>${entry.value.vcard}</c:address-data>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          buf.write('</d:multistatus>');
          request.response.statusCode = 207;
          request.response.write(buf.toString());
          await request.response.close();
          return;
        }
        if (method == 'PUT' && path.startsWith('/books/main/')) {
          final ifNoneMatch = request.headers.value('If-None-Match');
          final ifMatch = request.headers.value('If-Match');
          final existing = cards[path];
          if (ifNoneMatch == '*' && existing != null) {
            request.response.statusCode = 412;
            await request.response.close();
            return;
          }
          if (ifMatch != null &&
              (existing == null || existing.etag != ifMatch)) {
            request.response.statusCode = 412;
            await request.response.close();
            return;
          }
          final nextEtag = '"e${etagSeq++}"';
          cards[path] = (etag: nextEtag, vcard: body);
          request.response.statusCode = existing == null ? 201 : 204;
          request.response.headers.set('ETag', nextEtag);
          await request.response.close();
          return;
        }
        if (method == 'DELETE' && path.startsWith('/books/main/')) {
          final ifMatch = request.headers.value('If-Match');
          final existing = cards[path];
          if (existing == null ||
              (ifMatch != null && existing.etag != ifMatch)) {
            request.response.statusCode = 412;
            await request.response.close();
            return;
          }
          cards.remove(path);
          request.response.statusCode = 204;
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final acct = MailAccountId(
        'carddav-test',
        profile: MailProfileId('carddav', hostId: 'dav.test'),
      );
      final provider = createCardDavContactProvider(
        configuration: CardDavConfiguration(
          account: acct,
          endpoint: Uri.parse('https://127.0.0.1:${server.port}/'),
          username: 'alice',
          credential: MailCredentialReference(account: acct, key: 'k'),
        ),
        credentialStore: _Vault(),
        limits: const CardDavLimits(operationTimeout: Duration(seconds: 5)),
      );
      final session = MailAccountSession(acct);
      final clients = [
        for (var i = 0; i < 16; i++)
          HttpClient(context: localTlsTrustContext()),
      ].iterator;

      await HttpOverrides.runZoned(
        () async {
          final listed =
              (await provider.contacts(session.begin())
                      as MailSuccess<List<EwsContact>>)
                  .value;
          expect(listed.single.label, 'Alice Example');
          expect(listed.single.revision, '"e1"');

          // Create
          final created =
              (await provider.createContact({
                        EwsContactField.displayName: 'Bob Builder',
                        EwsContactField.email1: 'bob@example.test',
                      }, session.begin())
                      as MailSuccess<EwsContact>)
                  .value;
          expect(created.id, contains('/books/main/'));
          expect(created.revision, '"e2"');

          // Search
          final found =
              (await provider.searchDirectory('bob', session.begin())
                      as MailSuccess<List<EwsContact>>)
                  .value;
          expect(found.single.label, 'Bob Builder');

          // Conditional update succeeds with matching ETag
          final updated =
              (await provider.updateContact(created, {
                        EwsContactField.displayName: 'Bob Updated',
                        EwsContactField.email1: 'bob@example.test',
                      }, session.begin())
                      as MailSuccess<EwsContact>)
                  .value;
          expect(updated.revision, '"e3"');

          // Stale ETag update fails with conflict
          final stale = await provider.updateContact(created, {
            EwsContactField.displayName: 'Stale',
          }, session.begin());
          expect(
            (stale as MailFailure<EwsContact>).problem.code,
            MailProblemCode.conflict,
          );

          // Delete with current ETag succeeds
          final deleted = await provider.deleteContact(
            updated,
            session.begin(),
          );
          expect(deleted, isA<MailSuccess<MailUnit>>());
          expect(cards, hasLength(1));
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
    },
  );

  test(
    'Live read-only CardDAV smoke test (opt-in via CRISPOFFICE_LIVE_TESTS=1)',
    () async {
      final login = Platform.environment['MBOX_LOGIN'] ?? '';
      final pw = Platform.environment['MBOX_PW'] ?? '';
      final endpoint =
          Platform.environment['MBOX_CARDDAV_URL'] ??
          'https://dav.mailbox.org/';
      final acct = MailAccountId(
        'live-carddav',
        profile: MailProfileId('carddav', hostId: Uri.parse(endpoint).host),
      );
      final vault = _SecretVault(pw);
      final provider = createCardDavContactProvider(
        configuration: CardDavConfiguration(
          account: acct,
          endpoint: Uri.parse(endpoint),
          username: login,
          credential: MailCredentialReference(account: acct, key: 'live'),
        ),
        credentialStore: vault,
        limits: const CardDavLimits(
          operationTimeout: Duration(seconds: 30),
          maxContacts: 120,
          maxResponseBytes: 16 * 1024 * 1024,
        ),
      );
      final session = MailAccountSession(acct);
      final res = await provider.contacts(session.begin());
      expect(res, isA<MailSuccess<List<EwsContact>>>());
      final list = (res as MailSuccess<List<EwsContact>>).value;
      final search = await provider.searchDirectory('a', session.begin());
      expect(search, isA<MailSuccess<List<EwsContact>>>());
      // Log only counts, never contact PII or credentials.
      printOnFailure('Loaded ${list.length} contacts');
    },
    skip:
        Platform.environment['CRISPOFFICE_LIVE_TESTS'] != '1' ||
            (Platform.environment['MBOX_LOGIN'] ?? '').isEmpty ||
            (Platform.environment['MBOX_PW'] ?? '').isEmpty
        ? 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live test'
        : false,
  );
}

final class _SecretVault implements MailCredentialStore {
  _SecretVault(this._secret);
  final String _secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(Uint8List.fromList(utf8.encode(_secret))),
    ),
  );

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}
