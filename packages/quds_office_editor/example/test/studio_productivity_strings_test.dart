import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_catalog_strings.dart';
import 'package:quds_office_studio/studio_language_tools_strings.dart';
import 'package:quds_office_studio/studio_mail_setup_strings.dart';
import 'package:quds_office_studio/studio_productivity_strings.dart';
import 'package:quds_office_studio/studio_shortcuts.dart';
import 'package:quds_office_studio/studio_strings.dart';

const _files = [
  'studio_tasks.dart',
  'studio_calendar.dart',
  'studio_calendar_assistant.dart',
  'studio_calendar_grid.dart',
  'studio_productivity_export.dart',
];

/// Accounts, server rules, keys and passwords.
const _setupFiles = [
  'studio_connections_dialog.dart',
  'studio_credential_settings.dart',
  'studio_credential_vault_unlock.dart',
  'studio_mail_crypto_keyring.dart',
  'studio_mail_ews.dart',
  'studio_mail_native.dart',
  'studio_mail_rules_dialog.dart',
];

/// Text analysis, dictionaries, font packs and live access.
const _languageToolFiles = [
  'studio_font_pack_setup.dart',
  'studio_hunspell_setup.dart',
  'studio_linguistic_analysis.dart',
  'studio_live_productivity.dart',
  'studio_mcp_mail_actions.dart',
  'studio_spacy_setup.dart',
];

/// Names of services.
const _untranslated = {
  'CalDAV',
  'Microsoft To Do',
  'Google Tasks',
  'Exchange EWS',
};

String _source(String file) => File('lib/$file').readAsStringSync();

void main() {
  bool translated(String text) {
    final german = const StudioStrings(StudioLanguage.de).productivity(text);
    final arabic = const StudioStrings(StudioLanguage.ar).productivity(text);
    return german != text && arabic != text;
  }

  test('every text that Tasks and Calendar look up is translated', () {
    // The first text of a call; both texts of `flag ? 'One' : 'Other'`.
    final call = RegExp(
      r"(?:\b_label|\btext|\btranslate|\bproductivity)\(\s*(?:\w+\s*\?\s*'([^'$\n]+)'\s*:\s*)?'([^'$\n]+)',?\s*\)",
    );
    final found = {
      for (final file in _files)
        for (final match in call.allMatches(_source(file))) ...[
          ?match[1],
          match[2]!,
        ],
    };
    expect(found.length, greaterThan(100));
    expect(found.where((text) => !translated(text)), isEmpty);
    for (final period in ['day', 'week', 'month']) {
      for (final text in [
        'Previous $period',
        'Next $period',
        'No events this $period.',
        'No more events this $period.',
      ]) {
        expect(translated(text), isTrue, reason: text);
      }
    }
  });

  test('every text of accounts, server rules and keys is translated', () {
    final call = RegExp(
      r"\b(?:productivity|filled)\(\s*(?:[\w.]+\s*\?\s*'([^'$\n]+)'\s*:\s*)?'([^'$\n]+)'",
    );
    final found = {
      for (final file in _setupFiles)
        for (final match in call.allMatches(_source(file))) ...[
          ?match[1],
          match[2]!,
        ],
    };
    expect(found.length, greaterThan(100));
    expect(found.where((text) => !translated(text)), isEmpty);
    expect(
      studioMailSetupTexts.keys.where(
        (text) => !_setupFiles.any((file) => _source(file).contains("'$text'")),
      ),
      isEmpty,
      reason: 'nobody uses these',
    );
  });

  test('every text of shortcuts, analysis and downloads is translated', () {
    // Any text in these files that is one from the list, or is looked up.
    final call = RegExp(
      r"\b(?:_text|_filled|productivity|filled|_cancel|FormatException)\(\s*(?:[\w.= ]+\s*\?\s*'([^'$\n]+)'\s*:\s*)?'([^'$\n]+)'",
    );
    final found =
        {
          for (final action in StudioShortcutCatalog.actions) action.label,
          for (final file in _languageToolFiles)
            for (final match in call.allMatches(_source(file))) ...[
              ?match[1],
              match[2]!,
            ],
        }..removeAll(const {
          // For developers and MCP clients.
          'Result identity mismatch.',
          'Invalid plain-text email',
          'Analysis closed.',
        });
    expect(found.length, greaterThan(150));
    // The same word in the other language, or nothing to translate.
    expect(
      found.where(
        (text) =>
            !translated(text) && !studioLanguageToolsTexts.containsKey(text),
      ),
      isEmpty,
    );
    final sources = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('_strings.dart'))
          file.readAsStringSync(),
      for (final path in [
        '../lib/src/embed/office_font_pack_catalog.dart',
        '../../quds_proofing_spacy/lib/src/bundle.dart',
        '../../quds_proofing_spacy/lib/src/grammar_families.dart',
      ])
        File(path).readAsStringSync(),
    ];
    expect(
      studioLanguageToolsTexts.keys.where(
        (text) => !sources.any((source) => source.contains("'$text'")),
      ),
      isEmpty,
      reason: 'nobody uses these',
    );
  });

  test('a name stands where the language wants it', () {
    String deleted(StudioLanguage language) =>
        StudioStrings(language).filled('Deleted {}.', ['a{}b']);
    expect(deleted(StudioLanguage.en), 'Deleted a{}b.');
    expect(deleted(StudioLanguage.de), 'a{}b gelöscht.');
    expect(deleted(StudioLanguage.ar), 'حُذف \u2068a{}b\u2069.');
    expect(
      const StudioStrings(
        StudioLanguage.ar,
      ).filled('{} messages currently loaded in this folder.', [3]),
      endsWith(': 3.'),
    );
  });

  test('no text is shown in English only', () {
    final literal = RegExp(
      r"(?:\bText\(|\b(?:tooltip|hintText|labelText|helperText|title):)\s*'([A-Z][^']+)'",
    );
    expect([
      for (final file in [..._files, ..._setupFiles, ..._languageToolFiles])
        for (final match in literal.allMatches(_source(file)))
          if (!_untranslated.contains(match[1])) '$file: ${match[1]}',
    ], isEmpty);
  });

  test('no text is in Arabic and English only', () {
    // `arabic ? 'نص' : 'Text'` leaves German out.
    final pair = RegExp(r"\b\w*[aA]rabic\s*\?\s*'[^']*'\s*:\s*'([^']+)'");
    expect([
      for (final file in Directory('lib').listSync())
        if (file is File &&
            file.path.endsWith('.dart') &&
            !RegExp('sample|gallery|template').hasMatch(file.path))
          for (final match in pair.allMatches(file.readAsStringSync()))
            '${file.path}: ${match[1]}',
    ], isEmpty);
  });

  test('the names of styles, equations and motion are in German', () {
    final names = {
      for (final style in WordStyles.catalog) style.name,
      for (final item in OmmlGallery.items)
        if (item.id != 'blank') item.en,
      for (final kind in PmlMotionCatalog.transitions)
        PmlMotionCatalog.transitionLabel(kind, arabic: false),
      for (final preset in PmlAnimPreset.values)
        PmlMotionCatalog.animLabel(preset, arabic: false),
    };
    expect(names.difference(studioGermanCatalog.keys.toSet()), isEmpty);
    expect(studioGermanCatalog.keys.toSet().difference(names), isEmpty);
  });

  test('a number or name has a place in each language', () {
    for (final MapEntry(key: english, value: (german, arabic)) in {
      ...studioProductivityTexts,
      ...studioMailSetupTexts,
      ...studioLanguageToolsTexts,
    }.entries) {
      final places = '{}'.allMatches(english).length;
      expect('{}'.allMatches(german), hasLength(places), reason: english);
      expect('{}'.allMatches(arabic), hasLength(places), reason: english);
    }
  });
}
