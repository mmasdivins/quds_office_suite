import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_find_pane.dart';
import 'package:quds_office_studio/studio_strings.dart';

void main() {
  testWidgets('the pane finds words however they are marked', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = WordEditorController(
      document: WmlDocument.empty(
        text:
            'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר וַיְהִי אוֹר וַיַּרְא אֱלֹהִים אֶת הָאוֹר כִּי טוֹב, '
            'שָׁלוֹם שלום',
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioFindPane(
            controller: controller,
            strings: const StudioStrings(StudioLanguage.en),
            accent: Colors.green,
            replaceMode: false,
            onReplaceMode: (_) {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    Future<void> search(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
    }

    await tester.tap(find.text('More >>'));
    await search('schon');
    const option = 'Match points and accents exactly';
    expect(find.text(option), findsNothing);

    await search('שלום');
    expect(find.text('1 of 2'), findsOneWidget);
    // The list shows the match, not the start of a long paragraph.
    final hit = tester
        .widgetList<RichText>(find.byType(RichText))
        .where((text) => text.text.toPlainText().endsWith('שָׁלוֹם שלום'));
    expect(hit, hasLength(2));
    for (final text in hit) {
      expect(text.text.toPlainText(), startsWith('… '));
      expect(text.textDirection, TextDirection.rtl);
    }

    await tester.tap(find.text(option));
    await tester.pump();
    expect(controller.findSession.hits, hasLength(1));
    expect(controller.findSession.options!.matchMarks, isTrue);
  });
}
