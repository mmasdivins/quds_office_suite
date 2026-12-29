import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_proofing_hunspell/quds_proofing_hunspell.dart';
import 'package:quds_arabic_morph/quds_arabic_morph.dart';
import 'package:quds_proofing_spacy/quds_proofing_spacy.dart';
import 'package:quds_office_studio/studio_marker_models.dart';
import 'package:quds_office_studio/main.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/crisp_office_sample.dart';
import 'package:quds_office_studio/studio_downloads_manager.dart';
import 'package:quds_office_studio/studio_ocr_model.dart';
import 'package:quds_office_studio/studio_hunspell_host.dart';
import 'package:quds_office_studio/studio_arabic_morph_host.dart';
import 'package:quds_office_studio/studio_spacy_host.dart';
import 'package:quds_office_studio/studio_spacy_host_native.dart';
import 'package:quds_office_studio/suite_workspace.dart';
import 'package:quds_proofing_spacy/quds_proofing_spacy_install.dart'
    show SpacyPackageInstaller;

class _Ocr extends StudioOcrModel {
  int installs = 0;
  final extraInstalled = {'pp-ocr-v6-small', 'pp-ocr-v6-medium'};
  String? selected;
  @override
  List<StudioOcrPackage> get packages => studioOcrPackages.take(4).toList();
  @override
  String? get activePackageId => selected ?? super.activePackageId;
  @override
  bool packageInstalled(String id) =>
      extraInstalled.contains(id) || super.packageInstalled(id);
  @override
  Future<void> removePackage(String id) async {
    extraInstalled.remove(id);
    notifyListeners();
  }

  @override
  Future<void> usePackage(String id) async {
    selected = id;
    notifyListeners();
  }

  @override
  bool get available => true;
  @override
  bool get installed => installs > 0;
  @override
  bool get busy => false;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> install(void Function(int, int) progress) async {
    installs++;
    progress(100, 100);
    notifyListeners();
  }

  @override
  void cancel() {}
  @override
  Future<void> remove() async {}
  @override
  Future<String?> recognize(
    Uint8List bytes, {
    required bool pdf,
    Object? owner,
  }) async => null;
}

class _Dictionaries extends StudioHunspellHost {
  final calls = <String>[];
  bool installed = true;
  @override
  List<StudioHunspellStatus> get statuses => <StudioHunspellStatus>[
    StudioHunspellStatus(
      bundle: ayaspellArabic,
      installed: installed,
      location: installed ? '/owned/ar' : null,
    ),
  ];
  @override
  Future<void> refresh() async {
    calls.add('refresh');
  }

  @override
  Future<void> install(
    HunspellBundleDownload bundle, {
    void Function(int, int)? onProgress,
    StudioHunspellCancellation? cancellation,
  }) async {
    calls.add('install');
  }

  @override
  Future<void> remove(HunspellBundleDownload bundle) async {
    calls.add('remove');
    installed = false;
    notifyListeners();
  }

  @override
  List<OfficeProofingProvider> createProviders(
    OfficeProofingVocabulary vocabulary,
  ) => <OfficeProofingProvider>[];
}

class _Morphology extends StudioArabicMorphHost {
  final calls = <String>[];
  @override
  StudioArabicMorphStatus get status =>
      const StudioArabicMorphStatus(bundle: camelMorphMsaProofingBin);
  @override
  Future<void> refresh() async {
    calls.add('refresh');
  }

  @override
  Future<void> install({
    void Function(int, int)? onProgress,
    StudioHunspellCancellation? cancellation,
  }) async {
    calls.add('install');
  }

  @override
  Future<void> remove() async {
    calls.add('remove');
  }

  @override
  ArabicMorphology get morphology => const UnavailableArabicMorphology();
}

class _Models extends StudioSpacyHost {
  _Models({this.bundledLibrary = false, this.package});

  final bool bundledLibrary;
  final SpacyPlatformPackage? package;
  final calls = <String>[];
  bool ner = true;
  @override
  StudioSpacyStatus get status => StudioSpacyStatus(
    platformLabel: 'fixture',
    source: StudioSpacySource.none,
    bundledLibrary: bundledLibrary,
    package: package,
    nerInstalled: ner,
    languages: const <StudioSpacyLanguageStatus>[
      StudioSpacyLanguageStatus(
        language: SpacyLanguage.english,
        download: spacyEnglishDownload,
        installed: true,
        runtimeInstalled: true,
      ),
    ],
  );
  @override
  Future<void> refresh() async {
    calls.add('refresh');
  }

  @override
  Future<void> restoreGrammarOptIn() async {}
  @override
  Future<void> install({
    void Function(int, int)? onProgress,
    StudioSpacyInstallCancellation? cancellation,
  }) async {
    calls.add('install');
  }

  @override
  Future<void> remove() async {
    calls.add('remove');
  }

  @override
  Future<void> removeNer() async {
    calls.add('remove-ner');
    ner = false;
    notifyListeners();
  }

  @override
  Future<void> removeLanguage(SpacyLanguage language) async {
    calls.add('remove-${language.code}');
  }

  @override
  Future<void> setAnalysisEnabled(bool enabled) async {}
  @override
  Future<void> setGrammarEnabled(bool enabled) async {}
  @override
  Future<SpacyTransport> openTransport() async => throw UnimplementedError();
}

void main() {
  testWidgets('models for marks are listed, and wait for the user', (
    tester,
  ) async {
    final markers = StudioMarkerModels(
      client: () => throw StateError('Nothing may be downloaded'),
    );
    addTearDown(markers.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioDownloadsManager(
            hunspell: _Dictionaries(),
            morphology: _Morphology(),
            spacy: _Models(),
            markers: markers,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hebrew'), findsOne);
    for (final model in markers.models) {
      final install = find.byKey(ValueKey('download-${model.id}-install'));
      await tester.ensureVisible(install);
      await tester.tap(install);
      await tester.pumpAndSettle();
      expect(find.textContaining(model.sha256), findsOne);
      expect(find.textContaining(model.credit), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(markers.installed(model), isFalse);
    }
  });

  testWidgets('OCR shares Downloads and waits for explicit model approval', (
    tester,
  ) async {
    final ocr = _Ocr();
    addTearDown(ocr.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioDownloadsManager(
            hunspell: _Dictionaries(),
            morphology: _Morphology(),
            spacy: _Models(),
            ocrModel: ocr,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final install = find.byKey(
      const ValueKey('download-lightonocr-2-q4-install'),
    );
    expect(install, findsOneWidget);
    expect(
      find.byKey(ValueKey('download-${ayaspellArabic.id}-remove')),
      findsOneWidget,
    );
    expect(ocr.installs, 0);
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(find.textContaining(studioOcrModelSha256), findsOneWidget);
    expect(ocr.installs, 0);
    await tester.tap(find.text('Install $studioOcrModelTitle'));
    await tester.pumpAndSettle();
    expect(ocr.installs, 1);
    expect(
      find.byKey(const ValueKey('download-lightonocr-2-q4-remove')),
      findsOneWidget,
    );
    final use = find.byKey(const ValueKey('download-pp-ocr-v6-small-use'));
    await tester.ensureVisible(use);
    await tester.tap(use);
    await tester.pumpAndSettle();
    expect(ocr.activePackageId, 'pp-ocr-v6-small');
    expect(use, findsNothing);
    expect(ocr.installs, 1);
    expect(
      find.byKey(const ValueKey('download-pp-ocr-v6-medium-use')),
      findsNothing,
    );
    final remove = find.byKey(
      const ValueKey('download-pp-ocr-v6-medium-remove'),
    );
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(ocr.packageInstalled('pp-ocr-v6-medium'), isFalse);
    expect(ocr.activePackageId, 'pp-ocr-v6-small');
  });
  test('English sample language survives DOCX export and import', () {
    final document = CrispOfficeSample.build();
    expect(document.proofingLanguage, 'en-GB');
    final bytes = WordSerializer().writeBytes(document);
    final reopened = WordDeserializer().readBytes(bytes);
    expect(reopened.proofingLanguage, 'en-GB');
    expect(
      reopened.paragraphs.map((p) => p.text).join(' '),
      contains('CrispOffice product brief'),
    );
  });
  testWidgets(
    'workspace language change opens support review before any download',
    (tester) async {
      final dictionaries = _Dictionaries();
      final morphology = _Morphology();
      final models = _Models();
      final previousDictionaries = studioHunspellHost;
      final previousMorphology = studioArabicMorphHost;
      final previousModels = studioSpacyHost;
      studioHunspellHost = dictionaries;
      studioArabicMorphHost = morphology;
      studioSpacyHost = models;
      addTearDown(() {
        studioHunspellHost = previousDictionaries;
        studioArabicMorphHost = previousMorphology;
        studioSpacyHost = previousModels;
      });
      await tester.binding.setSurfaceSize(const Size(1440, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const QudsOfficeStudioApp());
      await tester.pump();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final appearance = find.byType(DropdownButtonFormField<SuiteLook>);
      await tester.ensureVisible(appearance);
      await tester.tap(appearance);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Dark').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final editor = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
      expect(editor.controller.document.proofingLanguage, 'en-GB');
      editor.controller.setProofingLanguage('fr-FR');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(StudioDownloadsManager), findsOneWidget);
      final theme = Theme.of(
        tester.element(find.byType(StudioDownloadsManager)),
      );
      expect(theme.brightness, Brightness.dark);
      expect(theme.colorScheme.surface.computeLuminance(), lessThan(0.15));
      expect(theme.colorScheme.onSurface.computeLuminance(), greaterThan(0.6));
      expect(
        find.textContaining('does not provide a French spelling'),
        findsOneWidget,
      );
      expect(dictionaries.calls, isNot(contains('install')));
      expect(models.calls, isNot(contains('install')));
      await tester.tap(find.text('Not now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(StudioDownloadsManager), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'language change review lists coverage and never downloads on open or decline',
    (tester) async {
      final dictionaries = _Dictionaries();
      final morphology = _Morphology();
      final models = _Models();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioDownloadsManager(
              hunspell: dictionaries,
              morphology: morphology,
              spacy: models,
              languages: const <String>{'en-GB', 'fr-FR'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No dictionary download is required'),
        findsOneWidget,
      );
      expect(
        find.textContaining('does not provide a French spelling'),
        findsOneWidget,
      );
      expect(dictionaries.calls, <String>['refresh']);
      expect(morphology.calls, <String>['refresh']);
      expect(models.calls, <String>['refresh']);
      expect(find.text('Not now'), findsOneWidget);
      expect(
        find.byKey(ValueKey('download-${ayaspellArabic.id}-remove')),
        findsOneWidget,
      );
    },
  );
  testWidgets('removing a dictionary leaves models and morphology untouched', (
    tester,
  ) async {
    final dictionaries = _Dictionaries();
    final morphology = _Morphology();
    final models = _Models();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioDownloadsManager(
            hunspell: dictionaries,
            morphology: morphology,
            spacy: models,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final remove = find.byKey(ValueKey('download-${ayaspellArabic.id}-remove'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(dictionaries.calls, <String>['refresh', 'remove']);
    expect(dictionaries.installed, isFalse);
    expect(models.calls, <String>['refresh']);
    expect(morphology.calls, <String>['refresh']);
  });
  testWidgets('NER removal is offered even when the model is not enabled', (
    tester,
  ) async {
    final models = _Models();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioDownloadsManager(
            hunspell: _Dictionaries(),
            morphology: _Morphology(),
            spacy: models,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('German named-entity model (NER)'), findsOneWidget);
    final remove = find.byKey(const ValueKey('download-spacy-ner-de-remove'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(models.calls, <String>['refresh', 'remove-ner']);
    expect(models.ner, isFalse);
  });

  for (final fixture
      in <
        ({String name, bool bundled, SpacyPlatformPackage? package, int bytes})
      >[
        (
          name: 'bundled runtime with a downloadable package',
          bundled: true,
          package: spacyMacosArm64Package,
          bytes: spacyBundleDownload.totalBytes,
        ),
        (
          name: 'bundled runtime without a downloadable package',
          bundled: true,
          package: null,
          bytes: spacyBundleDownload.totalBytes,
        ),
        (
          name: 'downloaded runtime',
          bundled: false,
          package: spacyLinuxX64Package,
          bytes: spacyLinuxX64Package.archiveBytes,
        ),
      ]) {
    testWidgets('German download size reflects ${fixture.name}', (
      tester,
    ) async {
      final models = _Models(
        bundledLibrary: fixture.bundled,
        package: fixture.package,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioDownloadsManager(
              hunspell: _Dictionaries(),
              morphology: _Morphology(),
              spacy: models,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          fixture.bundled
              ? 'German spaCy analysis model'
              : 'German spaCy analysis package',
        ),
        findsOneWidget,
      );
      final card = find.byKey(const ValueKey('download-spacy-de'));
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining(
            '${(fixture.bytes / 1048576).toStringAsFixed(1)} MB',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('No package for this platform'),
        ),
        findsNothing,
      );
      expect(models.calls, <String>['refresh']);
    });
  }

  testWidgets('a bundled library lists only the model download', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioDownloadsManager(
            hunspell: _Dictionaries(),
            morphology: _Morphology(),
            spacy: _Models(bundledLibrary: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('German spaCy analysis model'), findsOneWidget);
    expect(find.text('German spaCy analysis package'), findsNothing);
    expect(
      find.textContaining('Model files only (library built into the app)'),
      findsOneWidget,
    );
  });

  for (final bundled in <bool>[false, true]) {
    test(
      '${bundled ? 'Bundled' : 'Downloaded'} runtime verifies optional NER independently',
      () async {
        final root = Directory.systemTemp.createTempSync('spacy-ner-status-');
        addTearDown(() => root.deleteSync(recursive: true));
        File(
          '${root.path}/settings.json',
        ).writeAsStringSync(jsonEncode(<String, Object>{'ner_enabled': true}));
        final sentinel = File('${root.path}/runtime-sentinel')
          ..writeAsStringSync('keep the native runtime');
        final host = NativeStudioSpacyHost(
          root: root,
          environment: const <String, String>{},
          platform: SpacyPlatform.linuxX64,
          detectBundledLibrary: false,
          bundledLibrary: bundled
              ? const StudioSpacyBundledLibrary(
                  path: '/app/Contents/Frameworks/libcrispembed-spacy.dylib',
                  sha256:
                      '66d54a6090ae65a8fd57d79115d1d1afcc4ab8d8dabcefb8c95bf38717224044',
                )
              : null,
          installer: SpacyPackageInstaller(
            root: root,
            httpClientFactory: () =>
                throw StateError('Refreshing model status must not download.'),
          ),
        );
        addTearDown(host.dispose);
        await host.refresh();
        expect(host.status.bundledLibrary, bundled);
        expect(host.status.nerInstalled, isFalse);
        expect(host.status.nerProblem, isNull);
        expect(host.status.nerEnabled, isFalse);

        final ner = spacyNerDownload!;
        final model = File('${root.path}/ner/${ner.sha256}/ner.gguf')
          ..createSync(recursive: true)
          ..writeAsStringSync('damaged model bytes');
        await host.refresh();
        expect(host.status.nerInstalled, isFalse);
        expect(host.status.nerProblem, isNotNull);
        expect(host.status.nerEnabled, isFalse);
        expect(model.existsSync(), isTrue);

        await host.removeNer();
        expect(model.existsSync(), isFalse);
        expect(host.status.nerInstalled, isFalse);
        expect(host.status.nerProblem, isNull);
        expect(host.status.nerEnabled, isFalse);
        expect(sentinel.readAsStringSync(), 'keep the native runtime');
        final settings =
            jsonDecode(File('${root.path}/settings.json').readAsStringSync())
                as Map<String, Object?>;
        expect(settings['ner_enabled'], isFalse);
      },
    );
  }
}
