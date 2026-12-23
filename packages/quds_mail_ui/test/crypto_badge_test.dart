import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

void main() {
  testWidgets(
    'MailMessageView renders honest unverified S/MIME and hides badge on plain mail',
    (tester) async {
      const codec = QudsMimeCodec();
      final smimeRaw = utf8.encode(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: Signed Notice\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: multipart/signed; protocol="application/pkcs7-signature"; micalg="sha-256"; boundary="s1"\r\n'
        '\r\n'
        '--s1\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        'Hello signed.\r\n'
        '--s1\r\n'
        'Content-Type: application/pkcs7-signature; name="smime.p7s"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        '\r\n'
        'MIIB\r\n'
        '--s1--\r\n',
      );
      final signedController = MailReaderController(
        result: codec.parse(Uint8List.fromList(smimeRaw)),
      );
      addTearDown(signedController.dispose);

      expect(
        signedController.presentation.cryptoStatus.kind,
        MailCryptoKind.smimeSigned,
      );
      expect(signedController.presentation.cryptoStatus.verified, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MailMessageView(controller: signedController)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mail-crypto-badge')), findsOneWidget);
      expect(find.textContaining('S/MIME signed (unverified)'), findsOneWidget);

      // Plain message hides the badge.
      final plainRaw = utf8.encode(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: Plain\r\n'
        '\r\n'
        'Just text.\r\n',
      );
      final plainController = MailReaderController(
        result: codec.parse(Uint8List.fromList(plainRaw)),
      );
      addTearDown(plainController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MailMessageView(controller: plainController)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mail-crypto-badge')), findsNothing);
    },
  );
}
