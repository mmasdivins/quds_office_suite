import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/cloud/http.dart';
import 'package:quds_mail_transport/src/cloud/provider.dart';
import 'package:quds_mail_transport/src/ews/native/http_client.dart';
import 'package:quds_mail_transport/src/ews/native/provider.dart';
import 'package:test/test.dart';

final class _FakeTokens implements MailCloudTokenSource {
  @override
  Future<MailResult<MailCloudAccessToken>> accessToken(
    MailOperationLease lease, {
    bool forceRefresh = false,
  }) async => MailSuccess(
    MailCloudAccessToken(
      value: 'tok',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    ),
  );
  @override
  void dispose() {}
}

final class _FakeHttp implements MailCloudHttpTransport {
  _FakeHttp(this.handler);
  final MailCloudHttpResponse Function(MailCloudHttpRequest) handler;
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

final class _Vault implements MailCredentialStore {
  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(Uint8List.fromList(utf8.encode('pw'))),
    ),
  );
  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);
  @override
  Future<MailResult<MailUnit>> delete(MailCredentialReference ref) async =>
      const MailSuccess(MailUnit.value);
  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}

final class _FakeEwsClient implements EwsHttpClient {
  _FakeEwsClient(this.handler);
  final Future<String> Function(String action, String envelope) handler;
  @override
  bool get mutationStarted => false;
  @override
  void abort() {}
  @override
  Future<String> post(
    String action,
    String envelope, {
    bool mutation = false,
  }) => handler(action, envelope);
}

void main() {
  test(
    'Microsoft Graph MailServerRulesProvider lists, creates, and deletes inbox rules',
    () async {
      final acct = MailAccountId(
        'g-rules',
        profile: MailProfileId('m365', hostId: 'graph.microsoft.com'),
      );
      final rules = <Map<String, Object?>>[
        {
          'id': 'r-1',
          'displayName': 'Newsletters',
          'sequence': 1,
          'isEnabled': true,
          'conditions': {
            'senderContains': ['news@example.test'],
          },
          'actions': {'moveToFolder': 'fld-news', 'markAsRead': true},
        },
      ];
      final transport = _FakeHttp((req) {
        if (req.uri.path == '/v1.0/me') {
          return MailCloudHttpResponse(
            statusCode: 200,
            body: utf8.encode(
              jsonEncode({'id': 'u1', 'mail': 'alice@contoso.test'}),
            ),
          );
        }
        if (req.method == 'GET' &&
            req.uri.path == '/v1.0/me/mailFolders/inbox/messageRules') {
          return MailCloudHttpResponse(
            statusCode: 200,
            body: utf8.encode(jsonEncode({'value': rules})),
          );
        }
        if (req.method == 'POST' &&
            req.uri.path == '/v1.0/me/mailFolders/inbox/messageRules') {
          final body =
              jsonDecode(utf8.decode(req.body)) as Map<String, Object?>;
          final created = {'id': 'r-2', ...body};
          rules.add(created);
          return MailCloudHttpResponse(
            statusCode: 201,
            body: utf8.encode(jsonEncode(created)),
          );
        }
        if (req.method == 'DELETE' &&
            req.uri.path == '/v1.0/me/mailFolders/inbox/messageRules/r-2') {
          rules.removeWhere((r) => r['id'] == 'r-2');
          return MailCloudHttpResponse(statusCode: 204);
        }
        return MailCloudHttpResponse(statusCode: 404);
      });

      final provider = ApiMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: acct,
          service: MailCloudService.microsoft365,
          mailboxAddress: 'alice@contoso.test',
        ),
        tokenSource: _FakeTokens(),
        transport: transport,
      );
      final session = MailAccountSession(acct);

      final listed =
          (await provider.listInboxRules(lease: session.begin())
                  as MailSuccess<List<MailServerRule>>)
              .value;
      expect(listed.single.displayName, 'Newsletters');
      expect(listed.single.markAsRead, isTrue);

      final created =
          (await provider.createInboxRule(
                    MailServerRule(
                      displayName: 'Receipts',
                      subjectContains: const ['Invoice'],
                      moveToFolderId: 'fld-rec',
                    ),
                    lease: session.begin(),
                  )
                  as MailSuccess<MailServerRule>)
              .value;
      expect(created.id, 'r-2');

      expect(
        await provider.deleteInboxRule('r-2', lease: session.begin()),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(rules, hasLength(1));
    },
  );

  test(
    'Exchange EWS MailServerRulesProvider lists, creates, and deletes inbox rules',
    () async {
      final acct = MailAccountId(
        'ews-rules',
        profile: MailProfileId('ews', hostId: 'mail.corp.test'),
      );
      var hasCreatedRule = false;
      final provider = NativeMailEwsProvider(
        configuration: MailEwsConfiguration(
          account: acct,
          endpoint: Uri.parse('https://mail.corp.test/EWS/Exchange.asmx'),
          username: 'alice@corp.test',
          credential: MailCredentialReference(account: acct, key: 'k'),
          authentication: MailEwsAuthentication.basic,
        ),
        credentialStore: _Vault(),
        codec: const QudsMimeCodec(),
        clientFactory:
            ({
              required MailEwsConfiguration configuration,
              required String secret,
              required MailEwsLimits limits,
            }) => _FakeEwsClient((action, envelope) async {
              if (action == 'GetInboxRules') {
                final extra = hasCreatedRule
                    ? '''
              <t:Rule>
                <t:RuleId>ews-r2</t:RuleId>
                <t:DisplayName>Alerts</t:DisplayName>
                <t:Priority>2</t:Priority>
                <t:IsEnabled>true</t:IsEnabled>
                <t:Conditions><t:ContainsSubjectStrings><t:String>Alert</t:String></t:ContainsSubjectStrings></t:Conditions>
                <t:Actions><t:MarkAsRead>true</t:MarkAsRead></t:Actions>
              </t:Rule>'''
                    : '';
                return '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:GetInboxRulesResponse ResponseClass="Success">
      <m:ResponseCode>NoError</m:ResponseCode>
      <m:InboxRules>
        <t:Rule>
          <t:RuleId>ews-r1</t:RuleId>
          <t:DisplayName>VIP</t:DisplayName>
          <t:Priority>1</t:Priority>
          <t:IsEnabled>true</t:IsEnabled>
          <t:Conditions><t:ContainsSenderStrings><t:String>ceo@corp.test</t:String></t:ContainsSenderStrings></t:Conditions>
          <t:Actions><t:MoveToFolder><t:FolderId Id="fld-vip"/></t:MoveToFolder></t:Actions>
        </t:Rule>
        $extra
      </m:InboxRules>
    </m:GetInboxRulesResponse>
  </s:Body>
</s:Envelope>''';
              }
              if (action == 'UpdateInboxRules') {
                if (envelope.contains('CreateRuleOperation')) {
                  hasCreatedRule = true;
                }
                if (envelope.contains('DeleteRuleOperation')) {
                  hasCreatedRule = false;
                }
                return '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
  <s:Body>
    <m:UpdateInboxRulesResponse ResponseClass="Success">
      <m:ResponseCode>NoError</m:ResponseCode>
    </m:UpdateInboxRulesResponse>
  </s:Body>
</s:Envelope>''';
              }
              throw StateError('Unexpected $action');
            }),
      );
      final session = MailAccountSession(acct);

      final rules =
          (await provider.listInboxRules(lease: session.begin())
                  as MailSuccess<List<MailServerRule>>)
              .value;
      expect(rules.single.displayName, 'VIP');
      expect(rules.single.moveToFolderId, 'fld-vip');

      final created =
          (await provider.createInboxRule(
                    MailServerRule(
                      displayName: 'Alerts',
                      subjectContains: const ['Alert'],
                      markAsRead: true,
                    ),
                    lease: session.begin(),
                  )
                  as MailSuccess<MailServerRule>)
              .value;
      expect(created.id, 'ews-r2');

      expect(
        await provider.deleteInboxRule('ews-r2', lease: session.begin()),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(hasCreatedRule, isFalse);
    },
  );
}
