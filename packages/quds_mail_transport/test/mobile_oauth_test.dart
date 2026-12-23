import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/cloud/http.dart';
import 'package:quds_mail_transport/src/cloud/oauth.dart';
import 'package:test/test.dart';

final class _FakeTokenHttp implements MailCloudHttpTransport {
  String? lastForm;
  bool closed = false;

  @override
  Future<MailCloudHttpResponse> send(
    MailCloudHttpRequest request, {
    required MailOperationLease lease,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    lastForm = utf8.decode(request.body);
    return MailCloudHttpResponse(
      statusCode: 200,
      headers: const {'content-type': 'application/json'},
      body: utf8.encode(
        jsonEncode({
          'token_type': 'Bearer',
          'access_token': 'mob-access-1',
          'refresh_token': 'mob-refresh-1',
          'expires_in': 3600,
          'scope':
              'https://graph.microsoft.com/Mail.ReadWrite https://graph.microsoft.com/Mail.Send https://graph.microsoft.com/User.Read https://graph.microsoft.com/Calendars.ReadWrite offline_access',
        }),
      ),
    );
  }

  @override
  void close() => closed = true;
}

void main() {
  test(
    'authorizeMobileOAuthSession validates reverse-DNS redirect, PKCE state, and exchanges code',
    () async {
      final acct = MailAccountId(
        'mob-1',
        profile: MailProfileId('m365', hostId: 'graph.microsoft.com'),
      );
      final config = MailOAuthConfiguration(
        service: MailCloudService.microsoft365,
        clientId: 'mobile-client-1',
        includeCalendar: true,
      );
      final session = MailAccountSession(acct);
      final redirect = Uri.parse('com.crispoffice.app:/oauth2redirect');
      final transport = _FakeTokenHttp();
      String? savedRefresh;

      final result = await authorizeMobileOAuthSession(
        configuration: config,
        account: acct,
        redirectUri: redirect,
        authenticate: (authUri, scheme) async {
          expect(scheme, 'com.crispoffice.app');
          expect(authUri.queryParameters['code_challenge_method'], 'S256');
          final state = authUri.queryParameters['state']!;
          return redirect.replace(
            queryParameters: {'code': 'auth-code-99', 'state': state},
          );
        },
        lease: session.begin(),
        transport: transport,
        saveRefreshToken: (tok) async => savedRefresh = tok,
      );

      expect(result, isA<MailSuccess<MailCloudTokenSource>>());
      expect(savedRefresh, 'mob-refresh-1');
      expect(transport.lastForm, contains('code=auth-code-99'));
      expect(transport.lastForm, contains('code_verifier='));
      final tokens = (result as MailSuccess<MailCloudTokenSource>).value;
      final access = await tokens.accessToken(session.begin());
      expect(
        (access as MailSuccess<MailCloudAccessToken>).value.value,
        'mob-access-1',
      );
      tokens.dispose();

      // Non-reverse-DNS redirect (e.g. https or http) is rejected before IO.
      final badTransport = _FakeTokenHttp();
      final bad = await authorizeMobileOAuthSession(
        configuration: config,
        account: acct,
        redirectUri: Uri.parse('https://evil.example/cb'),
        authenticate: (_, _) async => null,
        lease: session.begin(),
        transport: badTransport,
      );
      expect((bad as MailFailure).problem.code, MailProblemCode.invalidInput);
      expect(badTransport.closed, isTrue);

      // Mismatched state is rejected cleanly.
      final stateTransport = _FakeTokenHttp();
      final badState = await authorizeMobileOAuthSession(
        configuration: config,
        account: acct,
        redirectUri: redirect,
        authenticate: (_, _) async => redirect.replace(
          queryParameters: const {'code': 'auth-code-99', 'state': 'forged'},
        ),
        lease: session.begin(),
        transport: stateTransport,
      );
      expect(
        (badState as MailFailure).problem.code,
        MailProblemCode.invalidInput,
      );
      expect(stateTransport.closed, isTrue);
    },
  );
}
