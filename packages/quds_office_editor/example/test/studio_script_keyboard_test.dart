import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show XZDecoder;
import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:crisp_marker/crisp_marker.dart' show MarkedWord;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_script_keyboard.dart';
import 'package:quds_office_studio/studio_script_keyboard_host.dart';
import 'package:quds_office_studio/studio_script_keyboard_pane.dart';
import 'package:quds_office_studio/studio_arabic_check.dart';
import 'package:quds_office_studio/studio_greek_check.dart';
import 'package:quds_office_studio/studio_greek_readings.dart';
import 'package:quds_office_studio/studio_hebrew_check.dart';
import 'package:quds_office_studio/studio_hebrew_readings.dart';
import 'package:quds_office_studio/studio_reading_editor.dart';
import 'package:quds_office_studio/studio_marker_review.dart';
import 'package:quds_office_studio/studio_marks_review_dialog.dart';
import 'package:quds_office_studio/studio_script_marks.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

final _rules = '../../crisp_diacritics/lib/assets';
final _arabic = LatinToArabic.read(
  File('$_rules/arabic_words.xz').readAsBytesSync(),
);

/// A document editor and a text field with the keyboard below.
Future<(StudioScriptKeyboard, WordEditorController, TextEditingController)>
_mount(WidgetTester tester, {String layout = 'hebrew-biblical'}) async {
  await tester.binding.setSurfaceSize(const Size(1100, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final word = WordEditorController(document: WmlDocument.empty());
  word.proofing.enabled = false;
  final focus = FocusNode();
  final field = TextEditingController();
  final keyboard = StudioScriptKeyboard(
    document: () => word,
    loadArabic: () async => _arabic,
    layoutId: layout,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    keyboard.dispose();
    word.dispose();
    focus.dispose();
    field.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextField(controller: field),
            Expanded(
              child: QudsWordEditor(controller: word, focusNode: focus),
            ),
            StudioScriptKeyboardPane(
              keyboard: keyboard,
              language: StudioLanguage.en,
              accent: Colors.blue,
              onClose: () {},
            ),
          ],
        ),
      ),
    ),
  );
  focus.requestFocus();
  await tester.pump();
  return (keyboard, word, field);
}

String _text(WordEditorController word) =>
    word.document.paragraphs.map((p) => p.text).join('\n');

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey('studio-script-key-$key')));
  await tester.pump();
}

Future<void> _hit(
  WidgetTester tester,
  LogicalKeyboardKey logical,
  PhysicalKeyboardKey physical, {
  String? character,
}) async {
  await tester.sendKeyEvent(
    logical,
    physicalKey: physical,
    character: character,
  );
  await tester.pump();
}

/// Types into the focused field as the platform would, one character at a
/// time, with the space as a key.
Future<void> _write(
  WidgetTester tester,
  TextEditingController field,
  String text,
) async {
  for (final c in text.split('')) {
    if (c == ' ') {
      final handled = await tester.sendKeyEvent(
        LogicalKeyboardKey.space,
        character: ' ',
      );
      await tester.pump();
      if (handled) continue;
    }
    final before = field.text.substring(0, field.selection.end);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: before + c,
        selection: TextSelection.collapsed(offset: before.length + 1),
      ),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('the keys on the screen write into the document', (tester) async {
    final (keyboard, word, _) = await _mount(tester, layout: 'hebrew');
    await _tap(tester, 'KeyA');
    await _tap(tester, 'KeyK');
    expect(_text(word), 'של');
    await _tap(tester, 'backspace');
    expect(_text(word), 'ש');
    // The keyboard shows what a palette offers, and the mark goes on the letter.
    await tester.tap(
      find.byKey(const ValueKey('studio-script-palette-vowels')),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Shin dot'));
    await tester.pump();
    expect(_text(word), 'ש\u05C1');
    expect(keyboard.canType, isTrue);
  });

  testWidgets('shift holds for one key and dead keys wait', (tester) async {
    final (keyboard, word, _) = await _mount(tester, layout: 'greek-beta');
    await _tap(tester, 'shift');
    await _tap(tester, 'KeyA');
    await _tap(tester, 'KeyA');
    expect(_text(word), 'Αα');
    await _tap(tester, 'Slash');
    expect(_text(word), 'Αά');

    keyboard.layoutId = 'greek-polytonic';
    await tester.pump();
    final dead = [
      for (final row in keyboardRows)
        for (final code in row)
          if (keyboard.layout.isDeadKey(code)) code,
    ].first;
    await _tap(tester, dead);
    expect(keyboard.waiting, isNotEmpty);
    await _tap(tester, 'KeyA');
    expect(keyboard.waiting, isEmpty);
    expect(_text(word).length, greaterThan(2));
    expect(_text(word), isNot(endsWith('αα')));
  });

  testWidgets('the keys of the computer write the layout, shortcuts stay', (
    tester,
  ) async {
    final (keyboard, word, field) = await _mount(tester, layout: 'arabic');
    keyboard.usesHardwareKeys = true;
    await _hit(tester, LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF);
    await _hit(tester, LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF);
    final arabic = keyboard.layout.character('KeyF')!;
    expect(_text(word), arabic * 2);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await _hit(tester, LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(_text(word), arabic * 2);

    // A field takes the keys when it has the focus.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await _hit(tester, LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF);
    expect(field.text, arabic);
    expect(_text(word), arabic * 2);

    keyboard.usesHardwareKeys = false;
    await _hit(tester, LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF);
    expect(field.text, arabic);
  });

  testWidgets('one row of icons chooses the layout and the signs', (
    tester,
  ) async {
    final (keyboard, _, _) = await _mount(tester);
    final menu = find.byKey(const ValueKey('studio-script-keyboard-layout'));
    // The space bar names the layout.
    expect(find.text('Biblical Hebrew (Tiro)'), findsOneWidget);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('studio-script-layout-arabic')));
    await tester.pumpAndSettle();
    expect(find.text('Arabic'), findsOneWidget);
    expect(find.text('Vowel signs'), findsNothing);

    // Every vowel sign is seen on a stroke, in a font that has them.
    await tester.tap(
      find.byKey(const ValueKey('studio-script-palette-vowels')),
    );
    await tester.pumpAndSettle();
    final fatha = tester.widget<Text>(find.text('\u0640\u064E').last);
    expect(fatha.style?.fontFamily, 'Noto Naskh Arabic');

    // Latin letters need the computer's keys, other layouts do not.
    Future<void> choose(String id) async {
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('studio-script-layout-$id')));
      await tester.pumpAndSettle();
    }

    await choose(StudioScriptKeyboard.arabicInLatinLetters);
    expect(keyboard.usesHardwareKeys, isTrue);
    await choose('hebrew');
    expect(keyboard.usesHardwareKeys, isFalse);

    // On a phone the letters have the keys to themselves.
    expect(find.text('Q'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(390, 800));
    await tester.pumpAndSettle();
    expect(find.text('Q'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Latin letters become Arabic', (tester) async {
    final (keyboard, _, field) = await _mount(
      tester,
      layout: StudioScriptKeyboard.arabicInLatinLetters,
    );
    expect(find.text('Use on my keyboard'), findsOneWidget);
    await tester.tap(find.byType(TextField));
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-hardware')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('mar7aba'), findsOneWidget);

    await _write(tester, field, 'mar7aba');
    expect(field.text, 'mar7aba');
    expect(keyboard.word?.spellings.first, 'مرحبا');
    await _write(tester, field, ' ');
    expect(field.text, 'مرحبا ');

    // Another spelling, chosen after the space
    await _write(tester, field, 'malik ');
    expect(field.text, 'مرحبا ملك ');
    await tester.tap(find.widgetWithText(ChoiceChip, 'مالك'));
    await tester.pump();
    expect(field.text, 'مرحبا مالك ');

    // It is remembered, and so is a change of mind.
    expect(keyboard.learned, {'malik': 'مالك'});
    await _write(tester, field, 'malik ');
    expect(field.text, 'مرحبا مالك مالك ');
    await tester.tap(find.widgetWithText(ChoiceChip, 'ملك'));
    await tester.pump();
    expect(keyboard.learned, {'malik': 'ملك'});
    await tester.tap(find.widgetWithText(ChoiceChip, 'مالك'));
    await tester.pump();
    expect(keyboard.learned, {'malik': 'مالك'});
    field.text = 'مرحبا مالك ';
    await tester.pump();

    // Escape takes the Latin letters back, and the next space leaves them.
    await _write(tester, field, 'salam ');
    expect(field.text, isNot(contains('salam')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(field.text, 'مرحبا مالك salam ');

    // The article joins its word.
    await _write(tester, field, 'el walad ');
    expect(field.text, 'مرحبا مالك salam الولد ');
  });

  testWidgets('Latin letters become Arabic in the document too', (
    tester,
  ) async {
    final (keyboard, word, _) = await _mount(
      tester,
      layout: StudioScriptKeyboard.arabicInLatinLetters,
    );
    keyboard.usesHardwareKeys = true;
    await tester.pumpAndSettle();
    word.typeText('in sha allah');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space, character: ' ');
    await tester.pump();
    expect(_text(word), 'إن شاء الله ');
    word.undo();
    expect(_text(word), 'in sha allah');
  });

  testWidgets('a phone on its side has room for document and keyboard', (
    tester,
  ) async {
    final (keyboard, word, _) = await _mount(tester, layout: 'arabic');
    for (final size in const [Size(740, 340), Size(340, 640)]) {
      await tester.binding.setSurfaceSize(size);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(QudsWordEditor)).height > 20, isTrue);
    }
    await _tap(tester, 'KeyF');
    expect(_text(word), keyboard.layout.character('KeyF'));
  });

  testWidgets('the keyboard types in Mail, Notes and their dialogs', (
    tester,
  ) async {
    final previous = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    const size = Size(1280, 900);
    await tester.binding.setSurfaceSize(size);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    final body = WordEditorController(document: WmlDocument.empty());
    body.proofing.enabled = false;
    final subject = TextEditingController();
    final bodyFocus = FocusNode();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      body.dispose();
      subject.dispose();
      bodyFocus.dispose();
      StudioWindow.supported = previous;
      tester.view.reset();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => StudioScriptKeyboardHost(child: child!),
        home: SuiteWorkspace(
          initialWord: (
            name: 'Open.docx',
            document: WmlDocument.empty(text: 'open'),
          ),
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
    final organizer = find.byKey(const ValueKey('studio-organizer-menu'));
    tester.widget<PopupMenuButton<int>>(organizer.first).onSelected!(4);
    await frames();
    final pane = find.byKey(const ValueKey('studio-script-keyboard'));
    expect(pane, findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-toggle')).last,
    );
    await frames();
    expect(pane, findsOneWidget);

    // As a message or note is written: in a dialog above the page.
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(SuiteWorkspace)),
        builder: (_) => Dialog(
          child: SizedBox(
            height: 700,
            child: Column(
              children: [
                TextField(controller: subject, autofocus: true),
                Expanded(
                  child: QudsWordEditor(controller: body, focusNode: bodyFocus),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await frames();
    expect(
      tester.getRect(find.byType(Dialog)).bottom,
      lessThanOrEqualTo(tester.getRect(pane).top),
    );
    final arabic = KeyboardLayout.byId('arabic')!;
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-layout')),
    );
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-script-layout-arabic')));
    await frames();
    await _tap(tester, 'KeyF');
    expect(subject.text, arabic.character('KeyF'));

    // The keys of the computer too, in the text of the message.
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-hardware')),
    );
    bodyFocus.requestFocus();
    await frames();
    await _hit(
      tester,
      LogicalKeyboardKey.keyG,
      PhysicalKeyboardKey.keyG,
      character: 'g',
    );
    await _tap(tester, 'KeyF');
    expect(
      _text(body),
      '${arabic.character('KeyG')}${arabic.character('KeyF')}',
    );
    expect(_text(word), 'open');

    // The shortcut hides it, and with it goes the layout.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await frames();
    expect(pane, findsNothing);
    final before = _text(body);
    await _hit(
      tester,
      LogicalKeyboardKey.keyG,
      PhysicalKeyboardKey.keyG,
      character: 'g',
    );
    expect(_text(body), isNot('$before${arabic.character('KeyG')}'));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  test('every layout and palette has a name in every language', () {
    for (final language in StudioLanguage.values) {
      final strings = StudioScriptStrings(language);
      for (final id in StudioScriptKeyboard.layoutIds) {
        expect(strings.layout(id), isNot(id));
      }
      final titles = PaletteTitle.values.map(strings.palette).toSet();
      expect(titles, hasLength(PaletteTitle.values.length));
    }
    expect(studioKeyCodes.values.toSet(), {
      for (final row in keyboardRows) ...row,
    });
  });

  test('marks are added, removed and converted within the range', () {
    List<OfficeTextChange> run(
      StudioScriptChange change,
      String text, {
      String? file,
      int start = 0,
      int? end,
    }) => StudioScriptMarks.work((
      change: change,
      rules: file == null ? null : File('$_rules/$file').readAsBytesSync(),
      texts: [text],
      ranges: [(start: start, end: end ?? text.length)],
    )).single;
    String after(String text, List<OfficeTextChange> changes) => applyChanges(
      text,
      [for (final c in changes) TextChange(c.start, c.end, c.text)],
    );

    const genesis = 'בראשית ברא אלהים';
    final pointed = after(
      genesis,
      run(
        const StudioAddMarks(MarkedScript.hebrew),
        genesis,
        file: 'hebrew.cdr',
      ),
    );
    expect(pointed, 'בְּרֵאשִׁית בָּרָא אֱלֹהִים');
    expect(
      after(
        pointed,
        run(const StudioRemoveMarks({MarkKind.hebrewPoints}), pointed),
      ),
      genesis,
    );
    // Only dagesh and the dots of shin and sin
    const story = 'הדברים האלה שמע ישראל';
    expect(
      after(
        story,
        run(
          const StudioAddMarks(
            MarkedScript.hebrew,
            options: {MarkOption.dageshAndShinOnly},
          ),
          story,
          file: 'hebrew.cdr',
        ),
      ),
      'הדּברים האלּה שׁמע ישׂראל',
    );
    const mishnah = 'רבי יהודה אומר';
    expect(
      after(
        mishnah,
        run(
          const StudioAddMarks(
            MarkedScript.hebrew,
            options: {MarkOption.mishnah},
          ),
          mishnah,
          file: 'hebrew.cdr',
        ),
      ),
      'רְבִּי יְהוּדָה אוֹמֵר',
    );
    const mixed = 'ἁ ἀγαθος, ανθρωπος';
    expect(
      after(
        mixed,
        run(
          const StudioAddMarks(
            MarkedScript.greek,
            options: {MarkOption.bareWordsOnly},
          ),
          mixed,
          file: 'greek.cdr',
        ),
      ),
      'ἁ ἀγαθος, ἄνθρωπος',
    );
    // Only the second word
    final part = run(
      const StudioAddMarks(MarkedScript.hebrew),
      genesis,
      file: 'hebrew.cdr',
      start: 7,
      end: 10,
    );
    expect(after(genesis, part), 'בראשית בָּרָא אלהים');

    const sentence = 'ذهب الرجل إلى المدرسة';
    expect(
      after(
        sentence,
        run(
          const StudioAddMarks(MarkedScript.arabic),
          sentence,
          file: 'arabic.cdr',
        ),
      ),
      'ذَهَبَ الرَّجُلُ إِلَى الْمَدْرَسَةِ',
    );
    expect(
      after('mh=nin', run(const StudioBetaCodeToGreek(), 'mh=nin')),
      'μῆνιν',
    );
    expect(
      after(
        'mar7aba',
        run(const StudioLatinToArabic(), 'mar7aba', file: 'arabic_words.xz'),
      ),
      'مرحبا',
    );
  });

  test('the words that rules add marks to, and which are uncertain', () {
    (List<List<OfficeTextChange>>, List<StudioRuleWord>) run(
      StudioAddMarks change,
      List<String> texts,
    ) => StudioScriptMarks.reviewed((
      change: change,
      rules: File('$_rules/${change.script.name}.cdr').readAsBytesSync(),
      texts: texts,
      ranges: [for (final text in texts) (start: 0, end: text.length)],
    ));

    const hebrew = ['בראשית ברא אלהים', '', 'אמר קרוקודילוס, ברא'];
    final (changes, words) = run(
      const StudioAddMarks(MarkedScript.hebrew),
      hebrew,
    );
    expect(
      [
        for (final w in words)
          (w.text, hebrew[w.text].substring(w.start, w.end)),
      ],
      [
        (0, 'בראשית'),
        (0, 'ברא'),
        (0, 'אלהים'),
        (2, 'אמר'),
        (2, 'קרוקודילוס'),
        (2, 'ברא'),
      ],
    );
    expect(words.first.marked, 'בְּרֵאשִׁית');
    expect(
      [
        for (final w in words)
          if (w.unsure) hebrew[w.text].substring(w.start, w.end),
      ],
      ['קרוקודילוס'],
    );
    // The words together are the whole change.
    for (final (i, text) in hebrew.indexed) {
      var after = text;
      for (final w in words.reversed) {
        if (w.text == i) after = after.replaceRange(w.start, w.end, w.marked);
      }
      expect(
        after,
        applyChanges(text, [
          for (final c in changes[i]) TextChange(c.start, c.end, c.text),
        ]),
      );
    }

    const greek = ['ανθρωπος αυτη Α του λογου, ἀρ’ ἐστιν'];
    final (_, readings) = run(const StudioAddMarks(MarkedScript.greek), greek);
    final unsure = {
      for (final w in readings)
        greek.single.substring(w.start, w.end): w.unsure,
    };
    expect(unsure['ανθρωπος'], isFalse);
    expect(unsure['λογου'], isFalse);
    expect(unsure['του'], isFalse, reason: 'nearly always right');
    expect(unsure['αυτη'], isTrue, reason: 'αὕτη or αὐτή');
    // With its breathing already there, which leaves only some readings
    expect(unsure['ἀρ’'], isTrue);
  });

  test('Greek words come with their other readings', () {
    expect(studioGreekReadings('αυτη', '.'), ['αὕτη', 'αὐτῇ', 'αὐτή', 'αὑτῇ']);
    // A grave before a word, but not before one that leans on it
    expect(studioGreekReadings('αυτη', ' δὲ'), contains('αὐτὴ'));
    expect(studioGreekReadings('αυτη', ' δὲ', graves: false), contains('αὐτή'));
    expect(studioGreekReadings('αυτη', ' τις'), contains('αὐτή'));
    expect(studioGreekReadings('τις', ' λέγει'), ['τις', 'τίς']);
    expect(studioGreekReadings('τινα', ' λόγον'), ['τινα', 'τινὰ', 'τίνα']);
    expect(studioGreekReadings('αρ’', ' οὐκ'), ['ἆρ’', 'ἄρ’']);
    expect(studioGreekReadings('Αυτη', '.'), contains('Αὕτη'));
    expect(studioGreekReadings('αὐτη', '.'), ['αὐτή']);
    for (final word in ['ΑΥΤΗ', 'λογος', '', '12']) {
      expect(studioGreekReadings(word, '.'), isEmpty, reason: word);
    }

    List<StudioRuleWord> words(String text, Set<MarkOption> options) =>
        StudioScriptMarks.reviewed((
          change: StudioAddMarks(MarkedScript.greek, options: options),
          rules: File('$_rules/greek.cdr').readAsBytesSync(),
          texts: [text],
          ranges: [(start: 0, end: text.length)],
        )).$2;
    // A word that the rules leave bare is in the list, too.
    const text = 'ανθρωπος τις ην';
    final bare = words(text, const {})[1];
    expect((bare.marked, bare.unsure), ('τις', true));
    expect(bare.others, ['τις', 'τίς']);
    // Not in an edition where it is bare on purpose
    expect(
      words('ἄνθρωπός τις ην', const {
        MarkOption.bareWordsOnly,
      }).map((w) => w.start),
      [13],
    );
  });

  test('rarer Greek words come with the readings of the list', () {
    final file = File(
      StudioScriptMarks.readingsOf(MarkedScript.greek)!,
    ).readAsBytesSync();
    final list = studioGreekList(file);
    expect(studioGreekReadings('καλλιστω', '.', list: list), [
      'καλλίστῳ',
      'καλλιστώ',
      'καλλίστω',
    ]);
    expect(studioGreekReadings('Διαγωγη', ' δὲ', list: list), [
      'Διαγωγὴ',
      'Διαγωγῇ',
    ]);
    // The marks that are there stay
    expect(studioGreekReadings('αἱρειν', '.', list: list), [
      'αἵρειν',
      'αἱρεῖν',
    ]);
    // Those of the short list come first
    expect(studioGreekReadings('αυτη', '.', list: list), hasLength(4));

    const text = 'διαγωγη λογος διαγωγῃ';
    final (_, words) = StudioScriptMarks.reviewed((
      change: StudioAddMarks(MarkedScript.greek, readings: file),
      rules: File('$_rules/greek.cdr').readAsBytesSync(),
      texts: const [text],
      ranges: const [(start: 0, end: text.length)],
    ));
    expect(words.map((w) => w.unsure), [true, false, false]);
    expect(words.map((w) => w.unknown), everyElement(isFalse));
    expect(words.first.others, ['διαγωγὴ', 'διαγωγῇ']);

    // Often wrong, sometimes wrong, nearly always right, and not known
    const four = 'ορων φησι λογος συμπερασματι.';
    final (_, found) = StudioScriptMarks.reviewed((
      change: StudioAddMarks(MarkedScript.greek, readings: file),
      rules: File('$_rules/greek.cdr').readAsBytesSync(),
      texts: const [four],
      ranges: const [(start: 0, end: four.length)],
    ));
    expect(
      [for (final w in found) (w.unsure, w.likely)],
      [(true, true), (true, false), (false, false), (true, true)],
    );
  });

  test('an unknown Greek word comes with the forms it can have', () {
    for (final (word, after, forms) in const [
      // Three syllables back only before a short last one
      ('λογικος', '.', ['λόγικος', 'λογίκος', 'λογῖκος', 'λογικός']),
      ('λογικων', '.', ['λογίκων', 'λογικών', 'λογικῶν']),
      // Before another word, before one that leans on it
      ('λογικος', ' νοῦς', ['λόγικος', 'λογίκος', 'λογῖκος', 'λογικὸς']),
      ('λογικος', ' τις', ['λόγικός', 'λογίκος', 'λογῖκός', 'λογικός']),
      // A long vowel before a short one has the circumflex
      ('δωρον', '.', ['δῶρον', 'δωρόν']),
      ('λυθη', '.', ['λύθη', 'λυθή', 'λυθῆ', 'λυθῇ']),
      ('πολεως', '.', ['πόλεως', 'πολέως', 'πολεώς', 'πολεῶς']),
      ('Ραβδοι', '.', ['Ῥάβδοι', 'Ῥᾶβδοι', 'Ῥαβδοί', 'Ῥαβδοῖ']),
      ('αιρει', '.', ['αἴρει', 'αἰρεί', 'αἰρεῖ', 'αἵρει', 'αἱρεί', 'αἱρεῖ']),
      // The breathing that is there stays
      ('αἱρει', '.', ['αἵρει', 'αἱρεί', 'αἱρεῖ']),
      ('ὑλων', '.', ['ὕλων', 'ὑλών', 'ὑλῶν']),
    ]) {
      expect(studioGreekForms(word, after), forms, reason: '$word$after');
    }
    for (final word in [
      'λόγος', 'δε', 'ΛΟΓΟΣ', 'κατ’', 'εστε', 'τινα', 'ια', '', 'logos', //
    ]) {
      expect(studioGreekForms(word, '.'), isEmpty, reason: word);
    }

    // The rules leave it bare, or give it only a breathing.
    const text = 'συμπερασματι αφορισθη';
    final (_, words) = StudioScriptMarks.reviewed((
      change: const StudioAddMarks(
        MarkedScript.greek,
        options: {MarkOption.bareWordsOnly},
      ),
      rules: File('$_rules/greek.cdr').readAsBytesSync(),
      texts: const [text],
      ranges: const [(start: 0, end: text.length)],
    ));
    expect(words.map((w) => w.unsure), [true, true]);
    expect(words.first.marked, 'συμπερασματι');
    expect(words.first.others, contains('συμπεράσματι'));
    expect(words.last.others, contains('ἀφορίσθη'));
  });

  test('Greek marks that cannot be right are found', () {
    for (final (word, after, fault) in const [
      ('λόγος', '', null),
      ('ανήρ', '', StudioGreekFault.breathing),
      ('ὐπέρ', '', StudioGreekFault.breathing),
      ('ρῆμα', '', StudioGreekFault.breathing),
      ('ἀνθρωπος', '', StudioGreekFault.noAccent),
      ('και', ' τὸν', StudioGreekFault.noAccent),
      ('ἄνθρωπου', '', StudioGreekFault.tooFarBack),
      ('ἐποίησαμεν', '', StudioGreekFault.tooFarBack),
      ('λῆγομεν', '', StudioGreekFault.circumflex),
      ('λο͂γος', '', StudioGreekFault.circumflex),
      ('δῶρου', '', StudioGreekFault.circumflex),
      ('δώρον', '', StudioGreekFault.acute),
      ('τὸν', '.', StudioGreekFault.grave),
      ('τὸνδε', ' λόγον', StudioGreekFault.grave),
      ('τόν', ' λόγον', StudioGreekFault.acuteBeforeWord),
      ('ἄνθρωπός', ' καλός', StudioGreekFault.twoAccents),
      // Right, though not at first sight
      ('ἄνθρωπός', ' τις', null),
      ('ἄνθρωπός', ' τʼ', null),
      ('ἀγαθόν', ' ἐστιν', null),
      ('τίς', ' λέγει', null),
      ('πόλεως', '', null),
      ('Πηληϊάδεω', '', null),
      ('τούσδε', '', null),
      ('ὥσπερ', '', null),
      ('οὗτινος', '', null),
      ('ὧντινων', '', null),
      ('οἷόνπερ', '', null),
      ('οἷστισιν', '', null),
      ('ἦπου', '', null),
      ('ἄνθρωποι', '', null),
      ('οἴκοι', '', null),
      ('Ἅιδης', '', null),
      ('δίκηισι', '', null),
      ('τιμῆι', '', null),
      ('λήϊον', '', null),
      ('βασιλήιον', '', null),
      ('κἀν', ' τούτῳ', null),
      ('ἐν', ' τῷ', null),
      ('ἐστιν', '', null),
      ('ΛΟΓΟΣ', '', null),
      // At the end of a verse
      ('τὸν', '', null),
    ]) {
      expect(studioGreekFault(word, after), fault, reason: '$word$after');
    }

    List<String> found(String text) => [
      for (final one in studioGreekFaults(text))
        text.substring(one.start, one.end),
    ];
    expect(found('ὁ λογος καὶ ἡ ψυχή'), ['λογος']);
    expect(found('καθ᾿ ἡμᾶς, κατ’ αὐτὸν δι᾽ οὗ, μέρος ιβʹ καὶ γ΄'), isEmpty);
    // Without punctuation
    expect(
      found('Ἀλυάττης δέ ὡς οἱ ταῦτα ἐξαγγέλθη αὐτίκα ἔπεμπε κήρυκα'),
      isEmpty,
    );
    expect(found('Ἀλυάττης δέ ταῦτα ἔπεμπε'), ['δέ']);
    // Modern Greek, and a word in a text without marks
    expect(found('Ο άνθρωπος και η γυναίκα του.'), isEmpty);
    expect(found('ο λογος και η ψυχὴ'), isEmpty);
    expect(found('Hebräisch und English'), isEmpty);
  });

  test('Hebrew points that cannot be right are found', () {
    for (final (word, before, fault) in const [
      ('שָׁלוֹם', '', null),
      ('שָלוֹם', '', StudioHebrewFault.shin),
      ('דָּבָ\u05B7ר', '', StudioHebrewFault.twoVowels),
      ('אָחִּים', '', StudioHebrewFault.guttural),
      ('מֶלךְ', '', StudioHebrewFault.noVowel),
      ('אִלְיון', '', StudioHebrewFault.noVowel),
      ('יָמִיםְ', '', StudioHebrewFault.finalLetter),
      ('מֲלָכִים', '', StudioHebrewFault.chataf),
      ('עְבוֹדָה', '', StudioHebrewFault.shva),
      ('לְמְלָכִים', '', StudioHebrewFault.twoShvas),
      ('שֶׁלִי', '', StudioHebrewFault.article),
      ('הַיוֹם', '', StudioHebrewFault.article),
      ('דָבָר', 'אֵין ', StudioHebrewFault.noDagesh),
      ('דָבָר', 'אָמַר, ', StudioHebrewFault.noDagesh),
      // Right, though not at first sight
      ('דָבָר', 'עָשָׂה ', null),
      ('דָבָר', 'לְךָ ', null),
      ('שֶׁמֶשׁ', '', null),
      ('שֶׁיְּלָדִים', '', null),
      ('הַבְטָחָה', '', null),
      ('הַמְדַבֵּר', '', null),
      ('הָאִישׁ', '', null),
      ('יְרוּשָׁלִַם', '', null),
      ('יִשָּׂשכָר', '', null),
      ('שָׁלשׁ', '', null),
      ('צִפֳּרִים', '', null),
      ('בָּרֲכוּ', '', null),
      ('חַטֹּאות', '', null),
      ('רֹאשׁ', '', null),
      ('גָּבוֹהַּ', '', null),
      ('בָּנָיו', '', null),
      ('חַיָּיב', '', null),
      ('רְאוּבֵן', '', null),
      ('עֲשָׂהאֵל', '', null),
      ('לֵכְןָ', '', null),
      ('יְהוָה', '', null),
      ('סְטְרוֹנְג', '', null),
      ('בָּרֵ֣אשִׁ֖ית', '', null),
    ]) {
      expect(studioHebrewFault(word, before), fault, reason: '$before$word');
    }

    List<String> found(String text) => [
      for (final one in studioHebrewFaults(text))
        text.substring(one.start, one.end),
    ];
    expect(
      found(
        'אָמַר אל הָאִישׁ הַטּוֹב כִּי הוּא חָכָם מְאֹד מִכָּל אָדָם וְאִישׁ',
      ),
      ['אל'],
    );
    expect(found('הוא אמר שָלוֹם לכל האנשים'), isEmpty);
    expect(found('אָמַר רַמְבַּ״ם בְּפֶרֶק י״ב'), isEmpty);
  });

  test('Arabic vowel signs that cannot be right are found', () {
    for (final (word, before, fault) in const [
      ('كَُتِبَ', '', StudioArabicFault.twoVowels),
      ('مُدَّْ', '', StudioArabicFault.twoVowels),
      ('كْتَابٌ', '', StudioArabicFault.start),
      ('كِتٌابِي', '', StudioArabicFault.tanwin),
      ('الْكِتَابٌ', '', StudioArabicFault.articleTanwin),
      ('أِسْلَام', '', StudioArabicFault.hamza),
      ('إَكْل', '', StudioArabicFault.hamza),
      ('الْشَمْسُ', '', StudioArabicFault.sunLetter),
      ('الشَمْسُ', '', StudioArabicFault.sunLetter),
      ('الْقَّمَرُ', '', StudioArabicFault.moonLetter),
      ('مَدِينِةٌ', '', StudioArabicFault.taMarbuta),
      ('مَكْتْبَة', '', StudioArabicFault.twoSukuns),
      ('حِسُاب', '', StudioArabicFault.alif),
      ('لِأَنَهُ', '', StudioArabicFault.fixed),
      ('وَالَّذَي', '', StudioArabicFault.fixed),
      ('الْبَيْتُ', 'فِي ', StudioArabicFault.genitive),
      ('الْبَيْتَ', 'مِنَ ', StudioArabicFault.genitive),
      ('بِالْقَلَمُ', '', StudioArabicFault.genitive),
      ('الْوَلَدُ', 'إِنَّ ', StudioArabicFault.accusative),
      ('يَكْتُبُ', 'لَمْ ', StudioArabicFault.mood),
      ('يَكْتُبُ', 'لَنْ ', StudioArabicFault.mood),
      // Right, though not at first sight, or without all signs
      ('كتاب', '', null),
      ('كِتابًا', '', null),
      ('كِتَاباً', '', null),
      ('الشمس', '', null),
      ('الشَّمْسُ', '', null),
      ('الْقَمَرُ', '', null),
      ('الَّذِي', '', null),
      ('الْتِفَاتٌ', '', null),
      ('الِاجْتِمَاعُ', '', null),
      ('لِاجْتِمَاعٍ', '', null),
      ('بَالِغَةً', '', null),
      ('عَمْرٍو', '', null),
      ('بْنُ', '', null),
      ('مِائَةٌ', '', null),
      ('صَلَاةٌ', '', null),
      ('خَطَأٍ', '', null),
      ('عَبْدِالْعَزِيزِ', '', null),
      ('تْوِيتَرْ', '', null),
      ('الْبَيْتِ', 'فِي ', null),
      ('الْمُسْلِمِينَ', 'مِنَ ', null),
      ('الْبَيْتُ', 'مَنِ ', null),
      ('الْخَمْسَةَ', 'عَلَى ', null),
      ('يَكْتُبْهُ', 'لَمْ ', null),
      ('يَرْجُ', 'لَمْ ', null),
      ('يَكْتُبُ', 'لِمَ ', null),
      ('شَيْـًٔا', '', null),
      ('ٱلْعَٰلَمِينَ', '', null),
      ('مِّن', '', null),
    ]) {
      expect(studioArabicFault(word, before), fault, reason: '$before$word');
    }

    List<StudioFaultyWord> check(String text) => StudioScriptMarks.checked((
      change: const StudioCheckMarks(script: MarkedScript.arabic),
      rules: File('$_rules/arabic.cdr').readAsBytesSync(),
      texts: [text],
      ranges: [(start: 0, end: text.length)],
    ));
    for (final (text, right) in const [
      ('فِي الْبَيْتُ', 'الْبَيْتِ'),
      ('إِنَّ الْوَلَدُ', 'الْوَلَدَ'),
      ('لَمْ يَكْتُبُ', 'يَكْتُبْ'),
      ('لَنْ يَكْتُبُ', 'يَكْتُبَ'),
      ('فَلِأَنَهُ كَبِيرٌ', 'فَلِأَنَّهُ'),
      ('الْشَمْسُ', 'الشَّمْسُ'),
      ('الْكِتَابٌ', 'الْكِتَابُ'),
      ('أِسْلَامٌ', 'إِسْلَامٌ'),
    ]) {
      expect(compose(check(text).single.repairs.first), compose(right));
    }
    expect(check('ذهب الولد إلى المدرسة'), isEmpty);
    // Persian
    expect(check('کْتابِ گُلِستان پْرِس'), isEmpty);
  });

  test('corrections keep the points that can be right', () {
    List<StudioFaultyWord> check(String text) => StudioScriptMarks.checked((
      change: const StudioCheckMarks(script: MarkedScript.hebrew),
      rules: File('$_rules/hebrew.cdr').readAsBytesSync(),
      texts: [text],
      ranges: [(start: 0, end: text.length)],
    ));
    String first(String text) => check(text).single.repairs.first;
    expect(first('הָאִיש הַטּוֹב'), compose('הָאִישׁ'));
    expect(first('הַיוֹם הַטּוֹב'), compose('הַיּוֹם'));
    expect(first('יֵשׁ דָבָר'), compose('דָּבָר'));
    expect(first('הַמֶּלךְ'), compose('הַמֶּלֶךְ'));
    expect(first('אָחִּים טוֹבִים'), compose('אָחִים'));
    // The signs of cantillation stay.
    expect(first('הָאִ֖יש'), compose('הָאִ֖ישׁ'));
  });

  testWidgets('impossible Greek marks are corrected', (tester) async {
    tester.view
      ..physicalSize = const Size(900, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const text = 'Τόν λο\u0342γον καὶ τὴν ψῦχην ὁ ἄνθρωπος οὐ γιγνώσκει.';
    List<StudioFaultyWord> check(int start, int end) =>
        StudioScriptMarks.checked((
          change: const StudioCheckMarks(script: MarkedScript.greek),
          rules: File('$_rules/greek.cdr').readAsBytesSync(),
          texts: const [text],
          ranges: [(start: start, end: end)],
        ));
    final words = check(0, text.length);
    expect(words.map((w) => w.repairs.first), ['Τὸν', 'λόγον', 'ψυχὴν']);
    expect(studioGreekRepairs('ἒχων', ',', StudioGreekFault.grave, 'ἔχων'), [
      'ἔχων',
      'ἐχών',
      'ἐχῶν',
    ]);
    // Only what is selected
    expect(check(4, text.length), hasLength(2));

    List<List<OfficeTextChange>>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showStudioMarksCheck(
              context,
              title: 'Greek',
              texts: const [text],
              words: words,
              language: StudioLanguage.en,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('The circumflex cannot stand here.'), findsNWidgets(2));
    // The first word is to stay.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Τόν'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await tester.pumpAndSettle();
    expect(
      applyChanges(text, [
        for (final c in result!.single) TextChange(c.start, c.end, c.text),
      ]),
      'Τόν λόγον καὶ τὴν ψυχὴν ὁ ἄνθρωπος οὐ γιγνώσκει.',
    );
  });

  testWidgets('one choice serves all places of an unknown word', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(900, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const text =
        'συμπερασματι. συμπερασματι δε συμπερασματι τι συμπερασματι. αυτη';
    final (changes, words) = StudioScriptMarks.reviewed((
      change: const StudioAddMarks(MarkedScript.greek),
      rules: File('$_rules/greek.cdr').readAsBytesSync(),
      texts: const [text],
      ranges: const [(start: 0, end: text.length)],
    ));
    List<List<OfficeTextChange>>? result;
    final chosen = <String, String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showStudioMarksReview(
              context,
              title: 'Greek',
              texts: const [text],
              changes: changes,
              words: words,
              script: MarkedScript.greek,
              language: StudioLanguage.en,
              onChosen: (letters, reading) => chosen[letters] = reading,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> tap(Object finder) async {
      final target = finder is Finder
          ? finder
          : find.byKey(ValueKey('$finder'));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Finder reading(String form) => find.widgetWithText(ChoiceChip, form);

    await tap(find.text('open'));
    // One row for the four places, and one for the other word
    expect(find.text('Also in other places: 3'), findsOne);
    expect(reading('συμπεράσματι'), findsOne);
    await tap(reading('συμπεράσματι'));
    await tap('studio-reading-0-places');
    expect(reading('συμπεράσματι'), findsNWidgets(3));
    expect(
      tester.widget<ChoiceChip>(reading('συμπεράσματί')).selected,
      isTrue,
      reason: 'before an enclitic',
    );
    // The last place is to stay as it is, whatever the first one gets.
    await tap(reading('συμπερασματι').last);
    await tap(reading('συμπερασματί').first);
    await tap('studio-reading-0-places');
    expect(reading('συμπερασματί'), findsOne);
    await tap('studio-marks-review-insert');
    expect(
      applyChanges(text, [
        for (final c in result!.single) TextChange(c.start, c.end, c.text),
      ]),
      startsWith(
        'συμπερασματί. συμπερασματὶ δὲ συμπερασματί τι συμπερασματι. ',
      ),
    );
    expect(chosen, {'συμπερασματι': 'συμπερασματί'});
  });

  testWidgets('the review shows first what is probably wrong', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const text = 'ברא ברא ברא ברא';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showStudioMarksReview(
              context,
              title: 'Hebrew',
              texts: const [text],
              changes: const [[]],
              words: [
                for (var i = 0; i < 4; i++)
                  (
                    text: 0,
                    start: 4 * i,
                    end: 4 * i + 3,
                    marked: 'בָּרָא',
                    others: const ['בָּרֵא'],
                    unknown: false,
                    learned: null,
                    unsure: i < 3,
                    // Only among the uncertain ones
                    likely: i > 1,
                  ),
              ],
              script: MarkedScript.hebrew,
              language: StudioLanguage.de,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Wohl falsch: 1'), findsOne);
    final rows = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => value.endsWith('-own'),
        _ => false,
      },
      skipOffstage: false,
    );
    expect(rows, findsOne);
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Alle: 4').hitTestable(), findsOne);
    await tester.tap(find.text('Unsicher: 3').last);
    await tester.pumpAndSettle();
    expect(rows, findsAtLeast(2));
    expect(tester.takeException(), isNull);
  });

  test('the reading of a word fits its other places', () {
    const text = 'בבלאם בבלאם';
    StudioDoubtfulWord at(int start, String marked) =>
        StudioDoubtfulWord(0, MarkedWord(start, start + 5, marked, [], 0));
    // The first letter keeps the dagesh that the word before calls for.
    final word = at(0, 'בְּבַלְאָם'), other = at(6, 'בְבַלְאָם');
    studioAddReading(
      const [text],
      const [],
      word,
      'בְּבִלְעָם'.replaceAll('ע', 'א'),
    );
    expect(
      studioSameReading(const [text], word, other, MarkedScript.hebrew),
      compose('בְבִלְאָם'),
    );
  });

  test('Hebrew words come with other readings', () {
    final readings = File(
      StudioScriptMarks.readingsOf(MarkedScript.hebrew)!,
    ).readAsBytesSync();
    final list = StudioHebrewReadings.read(readings);
    for (final (word, marked, others) in const [
      ('רוצה', 'רוֹצֶה', ['רוֹצָה']),
      ('רוצה', 'רוֹצָה', ['רוֹצֶה']),
      // A dagesh in the first letter only if the rules set one
      ('בבית', 'בְּבֵית', ['בַּבַּיִת', 'בְּבַיִת', 'בַּבָּיִת']),
      ('בבית', 'בְבֵית', ['בַבַּיִת', 'בְבַיִת', 'בַבָּיִת']),
      // The points that are there stay
      ('שָם', 'שָׁם', ['שָׂם']),
      ('שֵׁם', 'שֵׁם', <String>[]),
      ('קרוקודילוס', 'קְרוֹקוֹדִילוֹס', <String>[]),
    ]) {
      expect(
        list.of(word, marked).map(decompose),
        others.map(decompose),
        reason: '$word $marked',
      );
    }

    // Often wrong, sometimes wrong, and hardly ever
    final signs = StudioHebrewReadings(
      '! בָּרָא בָּרֵא\n? שָׁם שָׂם\nרוֹצֶה רוֹצָה\n',
    );
    expect(
      [
        for (final word in ['ברא', 'שם', 'רוצה'])
          (signs.isLikelyWrong(word), signs.isDoubtful(word)),
      ],
      [(true, true), (false, true), (false, false)],
    );

    List<StudioRuleWord> review(
      String text, {
      Amount amount = Amount.full,
      Set<MarkOption> options = const {},
    }) => StudioScriptMarks.reviewed((
      change: StudioAddMarks(
        MarkedScript.hebrew,
        amount: amount,
        options: options,
        readings: readings,
      ),
      rules: File('$_rules/hebrew.cdr').readAsBytesSync(),
      texts: [text],
      ranges: [(start: 0, end: text.length)],
    )).$2;
    final words = review('בראשית רוצה בבית');
    expect(words.map((w) => w.unsure), [false, false, true]);
    expect(words[1].others, hasLength(1));
    // Other points than these, or not all of them
    for (final other in [
      review('רוצה', amount: Amount.reduced),
      review('רוצה', options: {MarkOption.dageshAndShinOnly}),
    ]) {
      expect(other.expand((w) => w.others), isEmpty);
    }
    // Offered, but not in doubt; and left bare on purpose
    final seldom = StudioHebrewReadings('בָּרָא בָּרֵא\n');
    expect(seldom.of('ברא', 'בָּרָא'), hasLength(1));
    expect(seldom.isDoubtful('ברא'), isFalse);
    expect(list.isDoubtful('בבית'), isTrue);
    expect(review('יהוה', options: {MarkOption.divineNameBare}), isEmpty);
    // Each line has several readings of one word.
    for (final line
        in utf8.decode(XZDecoder().decodeBytes(readings)).trim().split('\n')) {
      final words = line.replaceFirst(RegExp('^[?!] '), '').split(' ');
      expect(words.toSet().length, greaterThan(1), reason: line);
      expect(words.map(studioHebrewKey).toSet(), hasLength(1), reason: line);
    }
  });

  test('the marks of a word change letter by letter', () {
    final greek = StudioReading(MarkedScript.greek, 'ἀρχη’');
    expect(greek.letters, ['α', 'ρ', 'χ', 'η', '’']);
    expect(greek.canMark(3), isTrue);
    expect(greek.canMark(4), isFalse);
    greek
      ..toggle(3, 0x301)
      ..toggle(3, 0x342)
      ..toggle(3, 0x345);
    expect('$greek', 'ἀρχῇ’');
    greek
      ..toggle(0, 0x314)
      ..toggle(3, 0x342);
    expect('$greek', 'ἁρχῃ’');

    final hebrew = StudioReading(MarkedScript.hebrew, 'שלמה')
      ..toggle(0, 0x5B0)
      ..toggle(0, 0x5C1)
      ..toggle(1, 0x5B7)
      ..toggle(1, 0x5B9)
      ..toggle(2, 0x5B9)
      ..toggle(1, 0x5B9)
      ..toggle(2, 0x5B9)
      ..toggle(2, 0x5B8)
      ..toggle(1, 0x5BC);
    expect(decompose('$hebrew'), decompose('שְׁלּמָה'));

    // The hamza belongs to the letter, whether apart from it or not.
    for (final word in ['سأل', 'سا\u0654ل']) {
      final arabic = StudioReading(MarkedScript.arabic, word);
      expect(arabic.letters, hasLength(3));
      arabic
        ..toggle(1, 0x64E)
        ..toggle(1, 0x651);
      expect(withoutMarks('$arabic', {MarkKind.arabicVowels}), 'سأل');
      expect(
        arabic.palette.map((mark) => mark.name),
        isNot(contains('Hamza above')),
      );
    }
    for (final script in MarkedScript.values) {
      expect(StudioReading(script, '').palette, isNotEmpty);
    }
  });

  testWidgets('the user can write a reading of their own', (tester) async {
    const text = 'νους και νους';
    List<List<OfficeTextChange>>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showStudioMarksReview(
              context,
              title: 'Greek',
              texts: const [text],
              changes: const [[]],
              words: [
                for (final start in [0, 9])
                  (
                    text: 0,
                    start: start,
                    end: start + 4,
                    marked: 'νους',
                    others: const ['νούς'],
                    unknown: false,
                    learned: null,
                    unsure: true,
                    likely: false,
                  ),
              ],
              script: MarkedScript.greek,
              language: StudioLanguage.en,
            ),
            child: const Text('review'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('review'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('studio-reading-0-own')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('studio-own-letter-2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('studio-own-mark-342')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('studio-own-reading')))
          .data,
      'νοῦς',
    );
    await tester.tap(find.byKey(const ValueKey('studio-own-reading-take')));
    await tester.pumpAndSettle();
    // The other one can have it, too.
    expect(find.text('νοῦς'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('studio-reading-everywhere')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await tester.pumpAndSettle();
    expect(
      applyChanges(text, [
        for (final c in result!.single) TextChange(c.start, c.end, c.text),
      ]),
      'νοῦς και νοῦς',
    );
  });

  test('readings of unknown words are remembered', () {
    List<StudioRuleWord> review(
      MarkedScript script,
      String text, [
      Map<String, String> learned = const {},
    ]) => StudioScriptMarks.reviewed((
      change: StudioAddMarks(script, learned: learned),
      rules: File('$_rules/${script.name}.cdr').readAsBytesSync(),
      texts: [text],
      ranges: [(start: 0, end: text.length)],
    )).$2;
    Map<String, String> choose(
      MarkedScript script,
      String text,
      Map<int, String> readings, [
      Map<String, String> learned = const {},
    ]) {
      final words = review(script, text, learned);
      final choices = [
        for (final w in words)
          StudioDoubtfulWord(
            0,
            MarkedWord(w.start, w.end, w.marked, w.others, 0),
          ),
      ];
      for (final (i, w) in words.indexed) {
        if (w.learned case final reading?) {
          choices[i].choice = choices[i].readings.indexOf(reading);
        }
      }
      readings.forEach(
        (i, reading) => studioAddReading([text], const [], choices[i], reading),
      );
      return studioChosenReadings([text], words, choices, script);
    }

    // Stored as the word stands alone
    const greek = MarkedScript.greek;
    const two = 'Συμπερασματι λεγει';
    expect(choose(greek, two, {}), isEmpty);
    expect(choose(greek, two, {0: 'Συμπεράσματι'}), {
      'συμπερασματι': 'συμπεράσματι',
    });
    expect(choose(greek, two, {1: 'λεγεί'}), isEmpty, reason: 'known');
    expect(studioGreekAlone('Ἄνθρωπός'), 'ἄνθρωπος');
    expect(studioGreekAlone('σοφὸς'), 'σοφός');
    const unlike = 'συμπερασματι, συμπερασματι';
    expect(
      choose(greek, unlike, {0: 'συμπεράσματι', 1: 'συμπερασμάτι'}),
      isEmpty,
    );

    const learned = {'συμπερασματι': 'συμπερασματί'};
    final again = review(greek, 'Συμπερασματι λεγει', learned).first;
    expect(again.learned, 'Συμπερασματὶ');
    expect(again.others.first, again.learned);
    expect(again.unsure, isFalse);
    expect(
      review(greek, 'συμπερασματι.', learned).single.learned,
      'συμπερασματί',
    );
    expect(choose(greek, two, {}, learned), isEmpty);
    expect(choose(greek, two, {0: 'Συμπεράσματι'}, learned), {
      'συμπερασματι': 'συμπεράσματι',
    });

    const hebrew = MarkedScript.hebrew, name = 'קרוקודילוס';
    const own = 'קרוֹקוֹדיל\u05B9וס';
    expect(choose(hebrew, name, {}), isEmpty);
    final kept = choose(hebrew, name, {0: own});
    expect(kept.keys, [name]);
    expect(review(hebrew, name).single.learned, isNull);
    expect(
      decompose(review(hebrew, name, kept).single.learned!),
      decompose(own),
    );
    // Without a review, too
    for (final (script, text, learned, after) in [
      (greek, two, learned, 'Συμπερασματὶ λέγει'),
      (greek, two, const <String, String>{}, 'Συμπερασματι λέγει'),
      (hebrew, name, kept, own),
    ]) {
      final changes = StudioScriptMarks.remembered((
        change: StudioAddMarks(script, learned: learned),
        rules: File('$_rules/${script.name}.cdr').readAsBytesSync(),
        texts: [text],
        ranges: [(start: 0, end: text.length)],
      ));
      final marked = applyChanges(text, [
        for (final c in changes.single) TextChange(c.start, c.end, c.text),
      ]);
      expect(decompose(marked), decompose(after));
    }
    // Soft only because of the word before
    expect(decompose(studioHebrewAlone('בַר', 'בָר')), decompose('בַּר'));
    expect(decompose(studioHebrewAlone('פַר', 'פָּר')), decompose('פַר'));

    final keyboard =
        StudioScriptKeyboard(
            document: () => null,
            loadArabic: () => throw UnimplementedError(),
          )
          ..learnReading('νους', 'νοῦς')
          ..learnReading('νους', 'λόγος')
          ..learnReading('νους', 'νους');
    expect(keyboard.readings, {'νους': 'νοῦς'});
    keyboard.dispose();
  });

  testWidgets('a reading that the rules did not choose gets into the text', (
    tester,
  ) async {
    const text = 'τις λεγει';
    final results = <List<List<OfficeTextChange>>?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showStudioMarksReview(
                context,
                title: 'Greek',
                texts: const [text],
                changes: const [
                  [(start: 5, end: 6, text: 'έ')],
                ],
                words: const [
                  (
                    text: 0,
                    start: 0,
                    end: 3,
                    marked: 'τις',
                    others: ['τις', 'τίς'],
                    unknown: false,
                    learned: null,
                    unsure: true,
                    likely: false,
                  ),
                  (
                    text: 0,
                    start: 4,
                    end: 9,
                    marked: 'λέγει',
                    others: [],
                    unknown: false,
                    learned: null,
                    unsure: false,
                    likely: false,
                  ),
                ],
                script: MarkedScript.greek,
                language: StudioLanguage.de,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    String after() => applyChanges(text, [
      for (final c in results.last!.single) TextChange(c.start, c.end, c.text),
    ]);
    final insert = find.byKey(const ValueKey('studio-marks-review-insert'));
    await tap(find.text('open'));
    expect(find.text('Welche Lesart ist gemeint?'), findsOne);
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    await tap(find.text('τίς'));
    await tap(insert);
    expect(after(), 'τίς λέγει');
    // As it was, also for the word that was bare anyway
    await tap(find.text('open'));
    await tap(find.text('τίς'));
    await tap(find.byKey(const ValueKey('studio-marks-review-filter')));
    await tap(find.text('Alle: 2').last);
    await tap(find.byKey(const ValueKey('studio-marks-review-none')));
    await tap(insert);
    expect(after(), text);
  });

  test('the spellings of words in Latin letters', () {
    const text = 'ana w enta, bismillah al-rahman 5 keef';
    final (changes, words) = StudioScriptMarks.spelled((
      change: const StudioLatinToArabic(),
      rules: File('$_rules/arabic_words.xz').readAsBytesSync(),
      texts: const [text],
      ranges: const [(start: 0, end: text.length)],
    ));
    expect(
      [for (final w in words) text.substring(w.start, w.end)],
      ['ana', 'w', 'enta', 'bismillah', 'al-rahman', 'keef'],
    );
    expect(words.map((w) => w.spellings.length), everyElement(lessThan(7)));
    expect(words[3].unsure, isFalse, reason: 'a set phrase');

    String after(Map<int, int> choices) {
      final chosen = [
        for (final w in words)
          StudioDoubtfulWord(
            0,
            MarkedWord(w.start, w.end, w.spellings.first, [
              ...w.spellings.skip(1),
              text.substring(w.start, w.end),
            ], 0),
          ),
      ];
      choices.forEach((word, choice) {
        final w = chosen[word];
        w.choice = choice < 0 ? w.readings.length - 1 : choice;
      });
      return applyChanges(text, [
        for (final c in studioWithSpellings(changes, chosen).single)
          TextChange(c.start, c.end, c.text),
      ]);
    }

    expect(after({}), 'أنا وأنت، بسم الله الرحمن 5 كيف');
    // "And" stands alone before a word that stays Latin, and so does the comma.
    expect(after({2: -1}), 'أنا و enta, بسم الله الرحمن 5 كيف');
    expect(after({1: -1}), 'أنا w أنت، بسم الله الرحمن 5 كيف');
    expect(
      after({5: 1}),
      'أنا وأنت، بسم الله الرحمن 5 ${words[5].spellings[1]}',
    );
    expect(after({for (var i = 0; i < words.length; i++) i: -1}), text);

    // What the user has chosen before comes first and is not in doubt.
    final own = words[5].spellings[1];
    final (again, now) = StudioScriptMarks.spelled((
      change: StudioLatinToArabic(learned: {'keef': own, 'w': 'مع'}),
      rules: File('$_rules/arabic_words.xz').readAsBytesSync(),
      texts: const [text],
      ranges: const [(start: 0, end: text.length)],
    ));
    expect(now[5].spellings.first, own);
    expect(now[5].spellings, contains(words[5].spellings.first));
    expect(now[5].unsure, isFalse);
    expect(
      applyChanges(text, [
        for (final c in again.single) TextChange(c.start, c.end, c.text),
      ]),
      'أنا مع أنت، بسم الله الرحمن 5 $own',
    );
  });

  test('only spellings that the user chose, and always alike, are kept', () {
    const texts = ['malik malik keef salam', 'keef'];
    StudioDoubtfulWord word(int text, int start, int end, int choice) =>
        StudioDoubtfulWord(
          text,
          MarkedWord(start, end, 'أ', [
            'ب',
            texts[text].substring(start, end),
          ], 0),
        )..choice = choice;
    expect(
      studioChosenSpellings(texts, [
        word(0, 0, 5, 1),
        word(0, 6, 11, 1),
        word(0, 12, 16, 1),
        word(0, 17, 22, 2),
        word(1, 0, 4, 0),
      ]),
      {'malik': 'ب'},
    );
  });

  testWidgets('the keyboard remembers so many spellings, the latest', (
    tester,
  ) async {
    final (keyboard, _, _) = await _mount(tester);
    for (var i = 0; i <= StudioScriptKeyboard.maxLearned; i++) {
      keyboard.learn('a$i', 'ا');
    }
    expect(keyboard.learned, hasLength(StudioScriptKeyboard.maxLearned));
    expect(keyboard.learned, isNot(contains('a0')));
    keyboard.learn('two words', 'ا');
    expect(keyboard.learned, isNot(contains('two words')));
  });

  for (final language in StudioLanguage.values) {
    testWidgets('the review of the marks on a phone: ${language.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      const text = 'בראשית ברא אלהים ברא';
      final (changes, words) = StudioScriptMarks.reviewed((
        change: const StudioAddMarks(MarkedScript.hebrew),
        rules: File('$_rules/hebrew.cdr').readAsBytesSync(),
        texts: const [text],
        ranges: const [(start: 0, end: text.length)],
      ));
      List<List<OfficeTextChange>>? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: language == StudioLanguage.ar
                ? TextDirection.rtl
                : TextDirection.ltr,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async => chosen = await showStudioMarksReview(
                  context,
                  title: 'Points',
                  texts: const [text],
                  changes: changes,
                  words: [
                    for (final w in words)
                      (
                        text: w.text,
                        start: w.start,
                        end: w.end,
                        marked: w.marked,
                        others: const [], unknown: false, learned: null,
                        // As if it were a guess
                        unsure: w.start == 11,
                        likely: false,
                      ),
                  ],
                  script: MarkedScript.hebrew,
                  language: language,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // First only the uncertain ones
      expect(find.byKey(const ValueKey('studio-reading-0-1')), findsOne);
      expect(find.byKey(const ValueKey('studio-reading-1-1')), findsNothing);
      expect(
        find.byKey(const ValueKey('studio-reading-0-2')).hitTestable(),
        findsOne,
        reason: 'the first word is there without scrolling',
      );
      await tester.tap(find.byKey(const ValueKey('studio-reading-0-2')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('studio-marks-review-insert')),
      );
      await tester.pumpAndSettle();
      expect(
        applyChanges(text, [
          for (final c in chosen!.single) TextChange(c.start, c.end, c.text),
        ]),
        'בְּרֵאשִׁית בָּרָא אלהים בָּרָא',
      );
    });
  }

  testWidgets('the review of Arabic spellings on a phone', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    const text = 'mar7aba keef';
    const changes = [
      [(start: 0, end: 7, text: 'مرحبا'), (start: 8, end: 12, text: 'كيف')],
    ];
    final results = <List<List<OfficeTextChange>>?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showStudioSpellingsReview(
                context,
                title: 'Arabic',
                texts: const [text],
                changes: changes,
                words: const [
                  (
                    text: 0,
                    start: 0,
                    end: 7,
                    spellings: ['مرحبا'],
                    unsure: false,
                  ),
                  (
                    text: 0,
                    start: 8,
                    end: 12,
                    spellings: ['كيف', 'كييف', 'كف'],
                    unsure: true,
                  ),
                ],
                language: StudioLanguage.de,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('open'));
    expect(tester.takeException(), isNull);
    expect(find.text('Unsicher: 1'), findsOne);
    await tap(find.text('كييف'));
    await tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    expect(results.single!.single.map((c) => c.text), ['مرحبا', 'كييف']);
    // Everything stays as it is.
    await tap(find.text('open'));
    await tap(find.byKey(const ValueKey('studio-marks-review-filter')));
    await tap(find.text('Alle: 2').last);
    await tap(find.byKey(const ValueKey('studio-marks-review-none')));
    await tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    expect(results.last!.single, isEmpty);
    await tap(find.text('open'));
    await tap(find.byKey(const ValueKey('studio-marks-review-cancel')));
    expect(results.last, isNull);
  });

  test('a sentence has the direction of most of its letters', () {
    expect(
      studioDirectionOf('Das Wort הַיּוֹם steht hier.'),
      TextDirection.ltr,
    );
    expect(studioDirectionOf('הַיּוֹם, im Text: Tag'), TextDirection.ltr);
    expect(studioDirectionOf('قَالَ لِي (Max) كَلَامًا'), TextDirection.rtl);
    expect(studioDirectionOf('ἐν ἀρχῇ'), TextDirection.ltr);
  });

  testWidgets('the Studio points a document and keeps the layout', (
    tester,
  ) async {
    final previous = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    final backend = MemoryStudioSettingsBackend();
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      StudioWindow.supported = previous;
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => StudioScriptKeyboardHost(child: child!),
        home: SuiteWorkspace(
          initialWord: (
            name: 'Genesis.docx',
            document: WmlDocument.empty(text: 'בראשית ברא אלהים'),
          ),
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(backend: backend),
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

    // The keyboard opens with its shortcut and remembers the layout.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await frames();
    expect(find.byKey(const ValueKey('studio-script-keyboard')), findsOne);
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-layout')),
    );
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-script-layout-syriac')));
    await frames();
    expect(backend.contents, contains('"syriac"'));
    await tester.tap(
      find.byKey(const ValueKey('studio-script-keyboard-hardware')),
    );
    await frames();
    expect(
      find.byKey(const ValueKey('studio-script-keyboard-status')),
      findsOne,
    );

    await tester.tap(find.text('Insert').first);
    await frames();
    final add = find.byKey(const ValueKey('ribbon-menu-word-insert-add-marks'));
    await tester.ensureVisible(add);
    await frames();
    await tester.tap(add);
    await frames();
    await tester.tap(find.text('Hebrew points, all words'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await frames();
    expect(_text(word), 'בְּרֵאשִׁית בָּרָא אֱלֹהִים');
    expect(find.textContaining('Please check'), findsOne);
    word.undo();
    expect(_text(word), 'בראשית ברא אלהים');

    // The words can be checked first.
    await tester.tap(add);
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-review-marks')));
    await frames();
    expect(backend.contents, contains('"ui.reviewMarks": true'));
    await tester.tap(find.text('Hebrew points, all words'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 6)),
    );
    await frames();
    expect(_text(word), 'בראשית ברא אלהים');
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-none')));
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-reading-1-1')));
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'בראשית בָּרָא אלהים');

    // And so can the spellings of Arabic in Latin letters.
    word
      ..selectAll()
      ..insertText('mar7aba keef')
      ..selectAll();
    await frames();
    final convert = find.byKey(
      const ValueKey('ribbon-menu-word-insert-convert-script'),
    );
    await tester.ensureVisible(convert);
    await frames();
    await tester.tap(convert);
    await frames();
    await tester.tap(
      find.text('Latin letters to Arabic, check the words first'),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await frames();
    expect(_text(word), 'mar7aba keef');
    await tester.tap(find.byKey(const ValueKey('studio-reading-1-2')));
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), isNot(anyOf('mar7aba keef', 'مرحبا كيف')));

    // The choice is stored, until the user wants it forgotten.
    expect(backend.contents, contains('"ui.arabicSpellings": {\n'));
    await tester.tap(convert);
    await frames();
    await tester.tap(find.text('Forget my Arabic spellings (1)'));
    await frames();
    expect(backend.contents, contains('"ui.arabicSpellings": {}'));

    // A reading of one's own comes back, until it is forgotten.
    word
      ..selectAll()
      ..insertText('συμπερασματι')
      ..selectAll();
    await frames();
    Future<void> review() async {
      await tester.tap(add);
      await frames();
      await tester.tap(find.text('Greek accents and breathings'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 4)),
      );
      await frames();
    }

    await review();
    await tester.tap(find.widgetWithText(ChoiceChip, 'συμπεράσματι'));
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'συμπεράσματι');
    expect(backend.contents, contains('"συμπερασματι": "συμπεράσματι"'));
    word
      ..selectAll()
      ..insertText('συμπερασματι')
      ..selectAll();
    await frames();
    await review();
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'συμπεράσματι');

    // Accents that cannot be right are found and corrected.
    Future<void> check(String text) async {
      word
        ..selectAll()
        ..insertText(text)
        ..selectAll();
      await frames();
      await tester.tap(add);
      await frames();
      await tester.tap(find.text('Find wrong marks'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 4)),
      );
      await frames();
    }

    await check('τὸν ἀνθρωπον');
    expect(find.text('The accent is missing.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'τὸν ἄνθρωπον');
    // Messages wait for those before them.
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    await frames();
    await check('τὸν ἄνθρωπον');
    expect(
      find.text('No Hebrew, Greek or Arabic marks here are impossible.'),
      findsOneWidget,
    );
    expect(_text(word), 'τὸν ἄνθρωπον');

    await check('הַיוֹם הַטּוֹב');
    expect(
      find.text('The letter after הַ or שֶׁ has a dagesh.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'הַיּוֹם הַטּוֹב');

    await check('فِي الْبَيْتُ');
    expect(find.text('A noun has kasra after a preposition.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'فِي الْبَيْتِ');

    // Several scripts at once
    await check('τὸν ἀνθρωπον הַיוֹם فِي الْبَيْتُ');
    for (final (i, direction) in const [
      (0, TextDirection.ltr),
      (1, TextDirection.rtl),
      (2, TextDirection.rtl),
    ]) {
      final chip = find.byKey(ValueKey('studio-reading-$i-1'));
      expect(Directionality.of(tester.element(chip)), direction);
    }
    await tester.tap(find.byKey(const ValueKey('studio-marks-review-insert')));
    await frames();
    expect(_text(word), 'τὸν ἄνθρωπον הַיּוֹם فِي الْبَيْتِ');

    // And without a review
    word
      ..selectAll()
      ..insertText('συμπερασματι')
      ..selectAll();
    await frames();
    await tester.tap(add);
    await frames();
    await tester.tap(find.byKey(const ValueKey('studio-review-marks')));
    await frames();
    await tester.tap(find.text('Greek accents and breathings'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await frames();
    expect(_text(word), 'συμπεράσματι');
    await tester.tap(convert);
    await frames();
    await tester.tap(find.text('Forget my readings (1)'));
    await frames();
    expect(backend.contents, contains('"ui.markReadings": {}'));
  });
}
