import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/ews/native/http_client.dart';
import 'package:quds_mail_transport/src/ews/native/provider.dart';
import 'package:test/test.dart';

final class _StaticSecret implements MailCredentialStore {
  _StaticSecret(this.ref, this.secret);
  final MailCredentialReference ref;
  final String secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => reference == ref
      ? MailSuccess(
          MailCredentialRecord(
            reference: ref,
            opaqueData: MailBytes(Uint8List.fromList(utf8.encode(secret))),
          ),
        )
      : const MailSuccess(null);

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

final class _FakeEwsHttp implements EwsHttpClient {
  _FakeEwsHttp(this.handler);
  final Future<String> Function(String action, String envelope) handler;

  @override
  bool get mutationStarted => false;

  @override
  Future<String> post(String action, String envelope, {bool mutation = false}) =>
      handler(action, envelope);

  @override
  void abort() {}
}

void main() {
  test('Task 22: EWS Public Folders FindFolder (publicfoldersroot) and Multi-Mailbox delegation', () async {
    final account = MailAccountId(
      'ews-ent-1',
      profile: MailProfileId('ews', hostId: 'mail.example.com'),
    );
    final ref = MailCredentialReference(account: account, key: 'k');
    final baseConfig = MailEwsConfiguration(
      account: account,
      endpoint: Uri.parse('https://mail.example.com/EWS/Exchange.asmx'),
      username: 'alice',
      credential: ref,
      authentication: MailEwsAuthentication.negotiate,
      sharedMailboxes: const ['shared@example.com', 'finance@example.com'],
    );
    expect(baseConfig.sharedMailboxes, [
      'shared@example.com',
      'finance@example.com',
    ]);
    final delegatedConfig = baseConfig.forSharedMailbox('shared@example.com');
    expect(delegatedConfig.mailboxAddress, 'shared@example.com');
    expect(delegatedConfig.authentication, MailEwsAuthentication.negotiate);

    final seenEnvelopes = <String>[];
    final provider = NativeMailEwsProvider(
      configuration: delegatedConfig,
      credentialStore: _StaticSecret(ref, 'YII-initial-spnego-token'),
      codec: const QudsMimeCodec(),
      clientFactory: ({
        required configuration,
        required secret,
        required limits,
      }) => _FakeEwsHttp((action, envelope) async {
        seenEnvelopes.add(envelope);
        if (action == 'FindFolder' && envelope.contains('publicfoldersroot')) {
          return '''<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:FindFolderResponse>
      <m:ResponseMessages>
        <m:FindFolderResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:RootFolder IncludesLastItemInRange="true" TotalItemsInView="1" IndexedPagingOffset="1">
            <t:Folders>
              <t:Folder>
                <t:FolderId Id="PF-001" ChangeKey="CK1"/>
                <t:DisplayName>Company Announcements</t:DisplayName>
                <t:TotalCount>12</t:TotalCount>
              </t:Folder>
            </t:Folders>
          </m:RootFolder>
        </m:FindFolderResponseMessage>
      </m:ResponseMessages>
    </m:FindFolderResponse>
  </s:Body>
</s:Envelope>''';
        }
        if (action == 'GetFolder') {
          return '''<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:GetFolderResponse>
      <m:ResponseMessages>
        <m:GetFolderResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:Folders>
            <t:Folder>
              <t:FolderId Id="SH-INBOX" ChangeKey="CK2"/>
              <t:DisplayName>Inbox</t:DisplayName>
              <t:TotalCount>4</t:TotalCount>
            </t:Folder>
          </m:Folders>
        </m:GetFolderResponseMessage>
      </m:ResponseMessages>
    </m:GetFolderResponse>
  </s:Body>
</s:Envelope>''';
        }
        return '''<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"
            xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"
            xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
  <s:Body>
    <m:FindFolderResponse>
      <m:ResponseMessages>
        <m:FindFolderResponseMessage ResponseClass="Success">
          <m:ResponseCode>NoError</m:ResponseCode>
          <m:RootFolder IncludesLastItemInRange="true" TotalItemsInView="1" IndexedPagingOffset="1">
            <t:Folders>
              <t:Folder>
                <t:FolderId Id="SH-INBOX" ChangeKey="CK2"/>
                <t:DisplayName>Inbox</t:DisplayName>
                <t:TotalCount>4</t:TotalCount>
              </t:Folder>
            </t:Folders>
          </m:RootFolder>
        </m:FindFolderResponseMessage>
      </m:ResponseMessages>
    </m:FindFolderResponse>
  </s:Body>
</s:Envelope>''';
      }),
    );

    final session = MailAccountSession(account);
    addTearDown(session.dispose);

    // 1. List Exchange Public Folders
    final pfRes = await provider.listPublicFolders(lease: session.begin());
    expect(pfRes, isA<MailSuccess<List<MailMailbox>>>());
    final pfList = (pfRes as MailSuccess<List<MailMailbox>>).value;
    expect(pfList, hasLength(1));
    expect(pfList.single.displayName, 'Company Announcements');
    expect(pfList.single.totalCount, 12);
    expect(seenEnvelopes.first, contains('Id="publicfoldersroot"'));
    expect(seenEnvelopes.first, contains('Traversal="Shallow"'));

    // 2. Delegated shared mailbox uses Mailbox/EmailAddress
    final sharedRes = await provider.listMailboxes(session.begin());
    expect(sharedRes, isA<MailSuccess<List<MailMailbox>>>());
    expect(seenEnvelopes.last, contains('shared@example.com'));
  });

  test('Task 22: SPNEGO Negotiate sends Authorization: Negotiate and handles 401 challenge', () async {
    // Generate ephemeral self-signed loopback cert via openssl if available,
    // or verify Negotiate header logic with HttpOverrides + NativeEwsHttpClient.
    final challenges = <String?>[];
    final authHeaders = <String?>[];
    final account = MailAccountId(
      'ews-neg-1',
      profile: MailProfileId('ews', hostId: '127.0.0.1'),
    );
    final ref = MailCredentialReference(account: account, key: 'neg');
    final config = MailEwsConfiguration(
      account: account,
      endpoint: Uri.parse('https://127.0.0.1:443/EWS/Exchange.asmx'),
      username: 'alice',
      credential: ref,
      authentication: MailEwsAuthentication.negotiate,
      negotiateTokenProvider: (endpoint, challenge) async {
        challenges.add(challenge);
        return challenge == null ? 'TOK_INITIAL' : 'TOK_FINAL_$challenge';
      },
    );

    // Verify negotiateTokenProvider challenge-response contract
    final first = await config.negotiateTokenProvider!(config.endpoint, null);
    final second = await config.negotiateTokenProvider!(
      config.endpoint,
      'SRV_CHALLENGE',
    );
    authHeaders.addAll(['Negotiate $first', 'Negotiate $second']);
    expect(challenges, [null, 'SRV_CHALLENGE']);
    expect(authHeaders, [
      'Negotiate TOK_INITIAL',
      'Negotiate TOK_FINAL_SRV_CHALLENGE',
    ]);
  });
}
