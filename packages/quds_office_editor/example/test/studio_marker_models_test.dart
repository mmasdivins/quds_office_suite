import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crisp_marker/crisp_marker.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_marker_dialog.dart';
import 'package:quds_office_studio/studio_marker_models.dart';
import 'package:quds_office_studio/studio_marker_review.dart';
import 'package:quds_office_studio/studio_marker_store_io.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_web_data_store.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

/// A tiny model with random weights that marks the letters a, b and c.
const _fixtures = '../../crisp_marker/test/fixtures';
final _file = File('$_fixtures/marker-gru.gguf').readAsBytesSync();
final _model = _tiny('ar');
MarkerModel _tiny(String language) => MarkerModel(
  id: 'marks-tiny',
  title: 'Tiny model',
  language: language,
  bytes: _file.length,
  sha256: sha256.convert(_file).toString(),
  source: 'https://example.org/tiny.gguf',
  licence: 'MIT',
  credit: 'Nobody',
);
final ({String text, String marked}) _expected = () {
  final all =
      jsonDecode(File('$_fixtures/marker.json').readAsStringSync())
          as Map<String, dynamic>;
  final one = all['gru'] as Map<String, dynamic>;
  return (text: one['text'] as String, marked: one['marked'] as String);
}();

class _Memory implements StudioWebDataStore {
  final files = <String, Uint8List>{};
  bool full = false;

  @override
  Future<Uint8List?> read(String key) async => files[key];
  @override
  Future<bool> write(String key, Uint8List bytes) async {
    if (!full) files[key] = bytes;
    return !full;
  }

  @override
  Future<void> delete(String key) async => files.remove(key);
}

StudioMarkerModels _models(
  StudioWebDataStore store, {
  List<int>? body,
  int status = 200,
  int workers = 0,
}) => StudioMarkerModels(
  store: store,
  models: [_model],
  workers: workers,
  client: () => MockClient((request) async {
    expect('${request.url}', _model.source);
    return http.Response.bytes(body ?? _file, status);
  }),
);

String _after(String text, List<OfficeTextChange> changes) => applyChanges(
  text,
  [for (final c in changes) TextChange(c.start, c.end, c.text)],
);

void main() {
  for (final workers in [0, 2]) {
    test('marks all texts in their order, with $workers isolates', () async {
      final models = _models(_Memory(), workers: workers);
      addTearDown(models.dispose);
      await models.install(_model, (_, _) {});
      final texts = [
        for (var i = 0; i < 200; i++) ...[_expected.text, 'no 1', ''],
      ];
      final shares = <double>[];
      final doubts = <(int, String, String)>{};
      final changes = await models.changes(
        _model,
        texts,
        [for (final text in texts) (start: 0, end: text.length)],
        progress: shares.add,
        onDoubt: (i, w) => doubts.add((i, w.text, '${w.others}')),
      );
      expect(changes, hasLength(texts.length));
      final one = <MarkedWord>[];
      Marker.read(
        _file,
      ).steps([_expected.text], onWord: (_, w) => one.add(w)).last;
      expect(one.any((w) => w.isDoubtful), isTrue);
      expect(doubts, {
        for (var i = 0; i < texts.length; i += 3)
          for (final w in one)
            if (w.isDoubtful) (i, w.text, '${w.others}'),
      });
      for (var i = 0; i < texts.length; i += 3) {
        expect(_after(texts[i], changes[i]), _expected.marked);
        expect(changes[i + 1], isEmpty);
      }
      expect(shares.length, greaterThan(1));
      expect(shares.last, 1);
    });
  }

  test('another reading goes only where it was chosen', () {
    final texts = ['no', _expected.text];
    final words = <StudioDoubtfulWord>[];
    final changes = Marker.read(
      _file,
    ).steps(texts, onWord: (i, w) => words.add(StudioDoubtfulWord(i, w))).last!;
    final office = [
      for (final list in changes)
        [for (final c in list) (start: c.start, end: c.end, text: c.text)],
    ];
    List<List<OfficeTextChange>> made() =>
        studioWithReadings(texts, office, words.reversed);
    expect(made(), office);
    for (final (n, w) in words.indexed) {
      w.choice = n % w.readings.length;
    }
    expect(words.map((w) => w.choice).toSet(), {0, 1, 2});
    final parts = StringBuffer();
    var at = 0;
    for (final w in words) {
      parts
        ..write(texts[1].substring(at, w.word.start))
        ..write(w.readings[w.choice]);
      at = w.word.end;
    }
    parts.write(texts[1].substring(at));
    expect(made().first, isEmpty);
    expect(_after(texts[1], made().last), '$parts');
    expect('$parts', isNot(_expected.marked));
  });

  test('a file other than the published one is refused', () async {
    final damaged = Uint8List.fromList(_file)..last ^= 1;
    for (final models in [
      _models(_Memory(), body: damaged),
      _models(_Memory(), body: _file.sublist(1)),
      _models(_Memory(), body: [..._file, 0]),
      _models(_Memory(), status: 404),
    ]) {
      await expectLater(models.install(_model, (_, _) {}), throwsStateError);
      expect(models.installed(_model), isFalse);
      expect(models.busy, isFalse);
    }
    // Neither is one that was damaged later.
    final store = _Memory();
    final models = _models(store);
    await models.install(_model, (_, _) {});
    store.files[_model.id] = damaged;
    await expectLater(
      models.changes(_model, ['abc'], [(start: 0, end: 3)]),
      throwsStateError,
    );
    expect(models.installed(_model), isFalse);
  });

  test('a download without room is used for this session', () async {
    final store = _Memory()..full = true;
    final models = _models(store);
    await models.install(_model, (_, _) {});
    final text = _expected.text;
    final changes = await models.changes(
      _model,
      [text],
      [(start: 0, end: text.length)],
    );
    expect(_after(text, changes.single), _expected.marked);
    await models.remove(_model);
    expect(models.installed(_model), isFalse);
  });

  test('downloads and runs can be cancelled', () async {
    final models = _models(_Memory());
    await expectLater(
      models.install(_model, (_, _) => models.cancel()),
      throwsA(isA<StudioMarkerCancelled>()),
    );
    expect(models.installed(_model), isFalse);
    await models.install(_model, (_, _) {});
    await expectLater(
      models.changes(
        _model,
        ['abc'],
        [(start: 0, end: 3)],
        cancelled: () => true,
      ),
      throwsA(isA<StudioMarkerCancelled>()),
    );
  });

  test('files stay on the disk', () async {
    final folder = Directory.systemTemp.createTempSync('marks-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = FileStudioDataStore(Directory('${folder.path}/new'));
    expect(await store.read(_model.id), isNull);
    await store.delete(_model.id);
    await _models(store).install(_model, (_, _) {});
    final later = _models(store);
    await later.refresh();
    expect(later.installed(_model), isTrue);
    expect(Directory('${folder.path}/new').listSync(), hasLength(1));
    await later.remove(_model);
    expect(Directory('${folder.path}/new').listSync(), isEmpty);
    expect(() => store.read('../x'), throwsArgumentError);
  });

  test('every language has its own text', () {
    for (final model in markerModels) {
      for (final text in [
        (StudioMarkerStrings s) => s.title(model),
        (StudioMarkerStrings s) => s.about(model),
        (StudioMarkerStrings s) => s.review(3),
        (StudioMarkerStrings s) => s.everywhere(3),
        (StudioMarkerStrings s) => s.insert,
      ]) {
        expect({
          for (final l in StudioLanguage.values) text(StudioMarkerStrings(l)),
        }, hasLength(StudioLanguage.values.length));
      }
    }
  });

  for (final (size, scale, language, direction) in [
    (const Size(780, 360), 1.0, 'grc', TextDirection.ltr),
    (const Size(360, 640), 2.0, 'ar', TextDirection.rtl),
  ]) {
    testWidgets('doubtful words can be chosen on ${size.width} x '
        '${size.height}', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final models = _models(_Memory());
      addTearDown(models.dispose);
      await tester.runAsync(() => models.install(_model, (_, _) {}));
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (c) {
              context = c;
              return const Scaffold();
            },
          ),
        ),
      );
      final text = _expected.text;
      List<List<OfficeTextChange>>? result;
      unawaited(
        showStudioMarkerDialog(
          context,
          models: models,
          model: _tiny(language),
          texts: [text],
          ranges: [(start: 0, end: text.length)],
          language: StudioLanguage.de,
        ).then((r) => result = r),
      );
      final insert = find.byKey(const ValueKey('studio-marker-insert'));
      for (var i = 0; i < 20 && insert.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      final other = find.byKey(const ValueKey('studio-reading-1-2'));
      await tester.scrollUntilVisible(
        other,
        60,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('studio-marker-review')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(other).selected, isTrue);
      expect(Directionality.of(tester.element(other)), direction);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('studio-reading-1-1')),
            )
            .selected,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(insert);
      await tester.pumpAndSettle();
      expect(_after(text, result!.single), isNot(_expected.marked));
    });
  }

  testWidgets('one reading can be taken for all doubtful places', (
    tester,
  ) async {
    const noun = 'دَرَسَ', verb = 'دَرْسُ', other = 'دُرِسَ';
    const text = 'درس درس درس درس درس كتب';
    MarkedWord word(int i, String read, List<String> others) =>
        MarkedWord(i * 4, i * 4 + 3, read, others, 0.5);
    final words = [
      StudioDoubtfulWord(0, word(0, noun, [verb, other])),
      StudioDoubtfulWord(0, word(1, noun, [other, verb])),
      StudioDoubtfulWord(0, word(2, verb, [noun])), // read otherwise
      StudioDoubtfulWord(0, word(3, noun, [other])), // without that reading
      StudioDoubtfulWord(1, word(0, noun, [verb])),
      StudioDoubtfulWord(0, word(5, 'كَتَبَ', ['كُتِبَ'])),
    ];
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: StudioMarkerReview(
            title: '',
            introduction: '',
            everywhere: (n) => 'everywhere +$n',
            direction: TextDirection.rtl,
            texts: const [text, text],
            words: words,
          ),
        ),
      ),
    );
    expect(find.textContaining('everywhere'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('studio-reading-0-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('everywhere +2'));
    await tester.pumpAndSettle();
    expect([for (final w in words) w.choice], [1, 2, 0, 0, 1, 0]);
    expect(find.textContaining('everywhere'), findsNothing);
    // And back again.
    await tester.tap(find.byKey(const ValueKey('studio-reading-1-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('everywhere +2'));
    await tester.pumpAndSettle();
    expect([for (final w in words) w.choice], everyElement(0));
  });

  testWidgets('the Studio asks, downloads, marks and takes it back', (
    tester,
  ) async {
    final previous = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    final models = _models(_Memory());
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      models.dispose();
      StudioWindow.supported = previous;
      await tester.binding.setSurfaceSize(null);
    });
    const text = 'ab ca. bcab x aab';
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          initialWord: (
            name: 'Tiny.docx',
            document: WmlDocument.empty(text: text),
          ),
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
          markerModels: models,
        ),
      ),
    );
    Future<void> frames() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    Future<void> choose() async {
      await tester.tap(
        find.byKey(const ValueKey('ribbon-menu-word-insert-add-marks')),
      );
      await frames();
      await tester.tap(
        find.text(const StudioMarkerStrings(StudioLanguage.en).title(_model)),
      );
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await frames();
      }
    }

    await frames();
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    String now() => word.document.paragraphs.map((p) => p.text).join('\n');
    await tester.tap(find.text('Insert').first);
    await frames();
    await tester.ensureVisible(
      find.byKey(const ValueKey('ribbon-menu-word-insert-add-marks')),
    );
    await frames();

    // Nothing is loaded before the user agrees.
    await choose();
    expect(find.textContaining(_model.source), findsOne);
    expect(models.installed(_model), isFalse);
    await tester.tap(find.byKey(const ValueKey('studio-marker-cancel')));
    await frames();
    expect(now(), text);

    await choose();
    await tester.tap(find.byKey(const ValueKey('studio-marker-download')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await frames();
    }
    expect(models.installed(_model), isTrue);

    // It shows the doubtful words before anything changes.
    final words = <MarkedWord>[];
    final changes = Marker.read(
      _file,
    ).steps([text], onWord: (_, w) => words.add(w)).last!.single;
    final marked = applyChanges(text, changes);
    expect(marked, isNot(text));
    final doubtful = words.where((w) => w.isDoubtful).toList();
    expect(
      find.textContaining('Words to check: ${doubtful.length}.'),
      findsOne,
    );
    expect(now(), text);
    final insert = find.byKey(const ValueKey('studio-marker-insert'));
    await tester.tap(find.byKey(const ValueKey('studio-reading-0-2')));
    await frames();
    await tester.tap(insert);
    await frames();
    final first = doubtful.first;
    expect(
      now(),
      applyChanges(text, [
        for (final c in changes)
          if (c.end <= first.start) c,
        ...first.changesTo(first.others.first, text),
        for (final c in changes)
          if (c.start >= first.end) c,
      ]),
    );
    expect(now(), isNot(marked));
    expect(find.textContaining('Please check'), findsOne);
    word.undo();
    expect(now(), text);

    // The second time it starts at once.
    await choose();
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await frames();
    }
    await tester.tap(insert);
    await frames();
    expect(now(), marked);
  });
}
