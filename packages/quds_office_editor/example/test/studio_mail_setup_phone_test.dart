import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/studio_connections_dialog.dart';
import 'package:quds_office_studio/studio_credential_settings.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_credential_vault_unlock.dart';
import 'package:quds_office_studio/studio_mail_crypto_keyring.dart';
import 'package:quds_office_studio/studio_mail_rules_dialog.dart';
import 'package:quds_office_studio/studio_material_theme.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_editor/quds_office_editor.dart' show OfficeTheme;
import 'package:shared_preferences/shared_preferences.dart';

/// The dialogs around mail accounts on a small phone, in every language.
void main() {
  for (final language in StudioLanguage.values) {
    final strings = StudioStrings(language);
    final busy = find.byType(LinearProgressIndicator);

    Future<void> open(
      WidgetTester tester,
      void Function(BuildContext context) show,
    ) async {
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: studioMaterialTheme(
            ThemeData(fontFamily: 'Segoe UI', fontFamilyFallback: ['Cairo']),
            office: OfficeTheme.light,
            accent: Colors.indigo,
            dark: false,
          ),
          debugShowCheckedModeBanner: false,
          locale: Locale(language.name),
          supportedLocales: [
            for (final language in StudioLanguage.values) Locale(language.name),
          ],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => show(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      // What is stored is read outside the clock of the test.
      for (var i = 0; i < 50 && busy.evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    Finder said(String text) => find.text(strings.productivity(text));

    /// The dialog must also be usable while the keyboard is on the screen.
    Future<void> withKeyboard(WidgetTester tester) async {
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    testWidgets('server rules on a phone (${language.name})', (tester) async {
      final provider = _Rules();
      final session = MailAccountSession(
        MailAccountId(
          'account',
          profile: MailProfileId('ews', hostId: 'mail.example.com'),
        ),
      );
      addTearDown(session.dispose);
      await open(
        tester,
        (context) => showStudioServerRulesDialog(
          context,
          strings: strings,
          provider: provider,
          beginLease: session.begin,
        ),
      );
      expect(said('Server Inbox Rules'), findsOneWidget);
      expect(
        find.textContaining(strings.productivity('Mark as read')),
        findsOneWidget,
      );
      await tapKey(tester, 'studio-server-rule-add');
      expect(said('New Server Inbox Rule'), findsOneWidget);
      await withKeyboard(tester);
      await tapKey(tester, 'studio-server-rule-save');
      expect(
        said('Enter a rule name and at least one sender or subject match.'),
        findsOneWidget,
      );
    });

    testWidgets('the key ring on a phone (${language.name})', (tester) async {
      final store = StudioMailCryptoKeyringStore();
      await open(
        tester,
        (context) => showStudioMailKeyringDialog(
          context,
          strings: strings,
          store: store,
          initialEmail: 'somebody.with.a.long.name@mail.example.com',
          generateBitLength: 1024,
        ),
      );
      expect(said('S/MIME & OpenPGP Keys'), findsOneWidget);
      await tapKey(tester, 'keyring-generate-button');
      await withKeyboard(tester);
      await tapKey(tester, 'keyring-gen-confirm');
      final entry = store.entries.single;
      await tapKey(tester, 'keyring-more-${entry.id}');
      await tapKey(tester, 'keyring-delete-${entry.id}');
      expect(
        find.text(strings.filled('Delete “{}”?', [entry.label])),
        findsOneWidget,
      );
      await tapKey(tester, 'keyring-delete-confirm');
      expect(store.entries, isEmpty);
    });

    testWidgets('accounts and passwords on a phone (${language.name})', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await open(
        tester,
        (context) => showStudioConnections(context, language: language),
      );
      expect(said('Account settings'), findsOneWidget);
      await tapKey(tester, 'studio-connections-add-more');
      await tester.tap(said('Add JMAP (mail, calendar, contacts)'));
      await tester.pumpAndSettle();
      expect(said('Add JMAP account'), findsOneWidget);
      await withKeyboard(tester);

      await tester.pumpWidget(const SizedBox());
      final manager = StudioCredentialStorage.instance;
      await open(
        tester,
        (context) => showStudioCredentialSettings(
          context,
          manager: manager,
          strings: strings,
        ),
      );
      expect(said('Credential storage'), findsOneWidget);
      await withKeyboard(tester);

      await tester.pumpWidget(const SizedBox());
      await open(
        tester,
        (context) => showDialog<void>(
          context: context,
          builder: (_) =>
              StudioVaultUnlockDialog(manager: manager, strings: strings),
        ),
      );
      await tapKey(tester, 'studio-mail-vault-unlock');
      expect(said('Enter the master password.'), findsOneWidget);
      await withKeyboard(tester);
    });
  }
}

final class _Rules implements MailServerRulesProvider {
  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) async => MailSuccess([
    MailServerRule(
      id: 'one',
      displayName: 'Newsletters',
      senderContains: const ['news@example.com'],
      markAsRead: true,
    ),
  ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
