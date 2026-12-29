import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_studio/studio_locale.dart';
import 'package:quds_office_studio/studio_strings.dart';

void main() {
  testWidgets('a dialog above the workspace has the language of Studio', (
    tester,
  ) async {
    final language = ValueNotifier(StudioLanguage.en);
    addTearDown(language.dispose);
    late BuildContext workspace;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => StudioLocale(child: child!),
        home: ValueListenableBuilder(
          valueListenable: language,
          builder: (context, value, _) {
            workspace = context;
            StudioLocale.show(context, value);
            return const Material(child: TextField());
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'kept');
    showDialog<void>(
      context: workspace,
      builder: (context) => AlertDialog(
        title: Text(StudioStrings.of(context).productivity('Text analysis')),
        content: Text(
          MaterialLocalizations.of(
            context,
          ).formatCompactDate(DateTime(2026, 12, 3)),
        ),
        actions: [Text(MaterialLocalizations.of(context).cancelButtonLabel)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Text analysis'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    language.value = StudioLanguage.de;
    await tester.pumpAndSettle();
    expect(find.text('Textanalyse'), findsOneWidget);
    expect(find.text('Abbrechen'), findsOneWidget);
    expect(find.text('3.12.2026'), findsOneWidget);

    language.value = StudioLanguage.ar;
    await tester.pumpAndSettle();
    expect(find.text('تحليل النص'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('تحليل النص'))),
      TextDirection.rtl,
    );
    expect(find.text('kept', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a workspace without a locale above it stays English', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inner) {
            context = inner;
            StudioLocale.show(inner, StudioLanguage.de);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(StudioStrings.of(context).language, StudioLanguage.en);
  });
}
