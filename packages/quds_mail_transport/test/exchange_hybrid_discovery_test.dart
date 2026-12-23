import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/activesync/client.dart';
import 'package:quds_mail_transport/src/activesync/wbxml.dart';
import 'package:quds_mail_transport/src/ews/native/http_client.dart';
import 'package:quds_mail_transport/src/ews/native/provider.dart';
import 'package:test/test.dart';

import 'support/tls_server.dart';

final class _Vault implements MailCredentialStore {
  _Vault(this._secret);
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

final class _FakeEwsHttpClient implements EwsHttpClient {
  _FakeEwsHttpClient(this._handler);
  final Future<String> Function(String action, String envelope) _handler;
  final actions = <String>[];

  @override
  bool get mutationStarted => false;

  @override
  void abort() {}

  void close() {}

  @override
  Future<String> post(String action, String envelope, {bool mutation = false}) {
    actions.add(action);
    return _handler(action, envelope);
  }
}

void main() {
  test(
    'ActiveSync Hybrid Modern Auth sends Authorization: Bearer and rejects NTLM',
    () async {
      EasTransport.clearCachedPolicies();
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));

      final seenAuth = <String>[];
      server.listen((request) async {
        final auth = request.headers.value(HttpHeaders.authorizationHeader);
        if (auth != null) seenAuth.add(auth);
        final cmd = request.uri.queryParameters['Cmd'];
        if (cmd == 'FolderSync') {
          final resp = encodeEas(
            EasElement(0x716, [
              EasElement.value(0x70c, '1'),
              EasElement.value(0x712, 'sk1'),
              EasElement(0x70e, [
                EasElement.value(0x717, '1'),
                EasElement(0x70f, [
                  EasElement.value(0x708, 'inbox-1'),
                  EasElement.value(0x709, '0'),
                  EasElement.value(0x707, 'Inbox'),
                  EasElement.value(0x70a, '2'),
                ]),
              ]),
            ]),
          );
          request.response.statusCode = 200;
          request.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/vnd.ms-sync.wbxml',
          );
          request.response.add(resp);
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final acct = MailAccountId(
        'eas-hma',
        profile: MailProfileId('ews', hostId: '127.0.0.1'),
      );
      final endpoint = Uri.parse(
        'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
      );
      final config = MailEwsConfiguration(
        account: acct,
        endpoint: endpoint,
        username: 'user@corp.test',
        credential: MailCredentialReference(account: acct, key: 'oauth'),
        authentication: MailEwsAuthentication.bearer,
      );

      final provider = createMailEwsProvider(
        configuration: config,
        credentialStore: _Vault('eyJ.hybrid.token'),
      );
      final session = MailAccountSession(acct);
      final clients = [HttpClient(context: localTlsTrustContext())].iterator;

      await HttpOverrides.runZoned(
        () async {
          final boxes = await provider.listMailboxes(session.begin());
          expect(boxes, isA<MailSuccess<List<MailMailbox>>>());
          expect(
            (boxes as MailSuccess<List<MailMailbox>>).value.single.displayName,
            'Inbox',
          );
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
      expect(seenAuth, ['Bearer eyJ.hybrid.token']);

      // NTLM on ActiveSync remains rejected.
      final ntlmConfig = MailEwsConfiguration(
        account: acct,
        endpoint: endpoint,
        username: 'user@corp.test',
        credential: MailCredentialReference(account: acct, key: 'pw'),
        authentication: MailEwsAuthentication.ntlm,
      );
      expect(
        () => EasTransport(ntlmConfig, _Vault('pw'), const MailEwsLimits()),
        throwsArgumentError,
      );
    },
  );

  test(
    'EWS MailFolderPushProvider subscribes, parses streaming notifications, and unsubscribes',
    () async {
      final acct = MailAccountId(
        'ews-push',
        profile: MailProfileId('ews', hostId: 'mail.corp.test'),
      );
      final config = MailEwsConfiguration(
        account: acct,
        endpoint: Uri.parse('https://mail.corp.test/EWS/Exchange.asmx'),
        username: 'alice',
        credential: MailCredentialReference(account: acct, key: 'pw'),
        authentication: MailEwsAuthentication.basic,
      );

      late _FakeEwsHttpClient client;
      final provider = NativeMailEwsProvider(
        configuration: config,
        credentialStore: _Vault('secret'),
        codec: const QudsMimeCodec(),
        clientFactory:
            ({
              required MailEwsConfiguration configuration,
              required String secret,
              required MailEwsLimits limits,
            }) {
              client = _FakeEwsHttpClient((action, envelope) async {
                if (action == 'Subscribe') {
                  return '''
<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:SubscribeResponse>
      <m:ResponseMessages>
        <m:SubscribeResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:SubscriptionId>sub-streaming-1</m:SubscriptionId>
        </m:SubscribeResponseMessage>
      </m:ResponseMessages>
    </m:SubscribeResponse>
  </s:Body>
</s:Envelope>''';
                }
                if (action == 'GetStreamingEvents') {
                  // Simulate two concatenated SOAP envelopes (heartbeat + NewMailEvent).
                  return '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:GetStreamingEventsResponse>
      <m:ResponseMessages>
        <m:GetStreamingEventsResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:ConnectionStatus>OK</m:ConnectionStatus>
        </m:GetStreamingEventsResponseMessage>
      </m:ResponseMessages>
    </m:GetStreamingEventsResponse>
  </s:Body>
</s:Envelope>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:GetStreamingEventsResponse>
      <m:ResponseMessages>
        <m:GetStreamingEventsResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:Notifications>
            <m:Notification>
              <t:SubscriptionId>sub-streaming-1</t:SubscriptionId>
              <t:NewMailEvent>
                <t:ItemId Id="item-1" ChangeKey="ck-1"/>
                <t:ParentFolderId Id="inbox-folder-1" ChangeKey="fck-1"/>
              </t:NewMailEvent>
            </m:Notification>
          </m:Notifications>
          <m:ConnectionStatus>Closed</m:ConnectionStatus>
        </m:GetStreamingEventsResponseMessage>
      </m:ResponseMessages>
    </m:GetStreamingEventsResponse>
  </s:Body>
</s:Envelope>''';
                }
                if (action == 'Unsubscribe') {
                  return '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
  <s:Body>
    <m:UnsubscribeResponse>
      <m:ResponseMessages>
        <m:UnsubscribeResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
        </m:UnsubscribeResponseMessage>
      </m:ResponseMessages>
    </m:UnsubscribeResponse>
  </s:Body>
</s:Envelope>''';
                }
                throw StateError('Unexpected action $action');
              });
              return client;
            },
      );

      final session = MailAccountSession(acct);
      final res = await provider.waitForFolderChanges(
        MailMailboxId('inbox-folder-1', account: acct),
        heartbeatSeconds: 60,
        lease: session.begin(),
      );
      expect(res, isA<MailSuccess<MailPushNotification>>());
      final note = (res as MailSuccess<MailPushNotification>).value;
      expect(note.hasChanges, isTrue);
      expect(note.changedFolderIds, ['inbox-folder-1']);
      expect(note.recommendedHeartbeatSeconds, 60);
      expect(client.actions, [
        'Subscribe',
        'GetStreamingEvents',
        'Unsubscribe',
      ]);
    },
  );

  test(
    'Account discovery parsers handle Autoconfig XML, Autodiscover v2 JSON, and SRV hints safely',
    () {
      const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<clientConfig version="1.1">
  <emailProvider id="example.org">
    <displayName>Example Mail</displayName>
    <incomingServer type="imap">
      <hostname>imap.example.org</hostname>
      <port>993</port>
      <socketType>SSL</socketType>
      <username>%EMAILADDRESS%</username>
    </incomingServer>
    <incomingServer type="imap">
      <hostname>insecure.example.org</hostname>
      <port>143</port>
      <socketType>plain</socketType>
      <username>%EMAILADDRESS%</username>
    </incomingServer>
    <outgoingServer type="smtp">
      <hostname>smtp.example.org</hostname>
      <port>587</port>
      <socketType>STARTTLS</socketType>
      <username>%EMAILLOCALPART%</username>
    </outgoingServer>
  </emailProvider>
</clientConfig>''';

      final parsed = parseThunderbirdAutoconfigXml(
        xml,
        emailAddress: 'alice@example.org',
      );
      expect(parsed.displayName, 'Example Mail');
      expect(parsed.endpoints, hasLength(2)); // plain 143 refused
      expect(parsed.endpoints[0].protocol, MailDiscoveredProtocol.imap);
      expect(parsed.endpoints[0].host, 'imap.example.org');
      expect(parsed.endpoints[0].port, 993);
      expect(parsed.endpoints[0].tlsMode, MailDiscoveredTlsMode.implicitTls);
      expect(parsed.endpoints[0].username, 'alice@example.org');
      expect(parsed.endpoints[1].protocol, MailDiscoveredProtocol.smtp);
      expect(parsed.endpoints[1].tlsMode, MailDiscoveredTlsMode.startTls);
      expect(parsed.endpoints[1].username, 'alice');

      final eas = parseAutodiscoverV2Json(
        '{"Protocol":"ActiveSync","Url":"https://outlook.office365.com/Microsoft-Server-ActiveSync"}',
        protocol: MailDiscoveredProtocol.activeSync,
        emailAddress: 'alice@contoso.com',
      );
      expect(eas, isNotNull);
      expect(eas!.host, 'outlook.office365.com');
      expect(
        eas.url.toString(),
        'https://outlook.office365.com/Microsoft-Server-ActiveSync',
      );

      // Plain HTTP Autodiscover URLs are rejected.
      expect(
        parseAutodiscoverV2Json(
          '{"Protocol":"EWS","Url":"http://evil.example/EWS/Exchange.asmx"}',
          protocol: MailDiscoveredProtocol.ews,
          emailAddress: 'alice@contoso.com',
        ),
        isNull,
      );

      final srv = parseSrvRecordHint(
        service: '_carddavs._tcp',
        target: 'dav.example.org.',
        port: 443,
        emailAddress: 'alice@example.org',
      );
      expect(srv, isNotNull);
      expect(srv!.protocol, MailDiscoveredProtocol.carddav);
      expect(srv.url.toString(), 'https://dav.example.org/.well-known/carddav');
    },
  );

  test(
    'Live read-only Autoconfig + Autodiscover v2 smoke test (opt-in)',
    () async {
      final mbox = Platform.environment['MBOX_LOGIN'] ?? '';
      if (mbox.isNotEmpty) {
        final res = await discoverMailServer(
          emailAddress: mbox,
          queryAutoconfig: true,
          queryAutodiscover: false,
          querySrv: true,
        );
        expect(res, isA<MailSuccess<MailDiscoveryResult>>());
        final discovery = (res as MailSuccess<MailDiscoveryResult>).value;
        expect(discovery.requiresUserConfirmation, isTrue);
        expect(
          discovery.endpoints.any(
            (e) => e.protocol == MailDiscoveredProtocol.imap,
          ),
          isTrue,
        );
        expect(
          discovery.endpoints.any(
            (e) => e.protocol == MailDiscoveredProtocol.smtp,
          ),
          isTrue,
        );
      }

      final o365 = Platform.environment['O365_LOGIN'] ?? '';
      if (o365.isNotEmpty) {
        final res = await discoverMailServer(
          emailAddress: o365,
          queryAutoconfig: false,
          queryAutodiscover: true,
          includeOutlookAutodiscover: true,
        );
        expect(res, isA<MailSuccess<MailDiscoveryResult>>());
        final discovery = (res as MailSuccess<MailDiscoveryResult>).value;
        expect(
          discovery.endpoints.any(
            (e) =>
                e.protocol == MailDiscoveredProtocol.activeSync ||
                e.protocol == MailDiscoveredProtocol.ews,
          ),
          isTrue,
        );
      }
    },
    skip: Platform.environment['CRISPOFFICE_LIVE_TESTS'] != '1'
        ? 'Set CRISPOFFICE_LIVE_TESTS=1 with MBOX_LOGIN/O365_LOGIN to run live discovery test'
        : false,
  );
}
