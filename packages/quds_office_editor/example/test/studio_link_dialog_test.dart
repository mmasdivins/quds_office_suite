import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_chrome.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

void main() {
  testWidgets('link dialogs start empty and offer the headings', (
    tester,
  ) async {
    final previous = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      StudioWindow.supported = previous;
      tester.view.reset();
    });
    WmlParagraph heading(String text) => WmlParagraph(
      properties: WmlParagraphProps(styleId: 'Heading1'),
      inlines: [WmlRun(text: text)],
    );
    final document = WmlDocument.empty(text: 'Start');
    document.sections.first.blocks
      ..add(heading('First part'))
      ..add(heading('Second part'));
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          initialWord: (name: 'Open.docx', document: document),
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
        ),
      ),
    );
    Future<void> frames() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    await frames();
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    word.proofing
      ..enabled = false
      ..configure(OfficeProofingService(providers: []));
    tester
        .widgetList<StudioTabChip>(find.byType(StudioTabChip))
        .singleWhere((tab) => tab.label == 'Insert')
        .onTap();
    await frames();
    Future<void> open(String label) async {
      final command = [
        for (final menu in tester.widgetList<StudioCommandMenu>(
          find.byType(StudioCommandMenu, skipOffstage: false),
        ))
          ...menu.commands,
      ].singleWhere((command) => command.label == label);
      command.onPressed!();
      await frames();
    }

    List<WmlHyperlink> links() => [
      for (final paragraph in word.document.paragraphs)
        for (final inline in paragraph.inlines)
          if (inline is WmlRun) ?inline.hyperlink,
    ];

    final insert = find.byKey(const ValueKey('studio-link-insert'));
    final target = find.byKey(const ValueKey('studio-link-target'));
    for (final label in ['File link', 'Web link']) {
      await open(label);
      expect(tester.widget<TextField>(target).controller!.text, '');
      expect(tester.widget<FilledButton>(insert).onPressed, isNull);
      if (label == 'Web link') break;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames();
    }
    // The address is the text if there is none, and gets its scheme.
    await tester.enterText(target, 'example.org/a');
    await tester.pump();
    await tester.tap(insert);
    await frames();
    expect(links().single.url, 'https://example.org/a');
    expect(
      word.document.paragraphs.map((p) => p.text).join(),
      contains('example.org/a'),
    );

    await open('Cross-ref');
    await tester.tap(find.byKey(const ValueKey('studio-link-headings')));
    await frames();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Second part'));
    await frames();
    expect(
      tester.widget<TextField>(target).controller!.text,
      WordLink.headingBookmark('Second part', 1),
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Second part'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
