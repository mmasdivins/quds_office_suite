import 'package:crisp_diacritics/crisp_diacritics.dart'
    show LatinToArabic, MarkedScript, scriptOf;
import 'package:crisp_marker/crisp_marker.dart';
import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_arabic_morph_host.dart';
import 'studio_arabic_check.dart';
import 'studio_greek_check.dart';
import 'studio_greek_readings.dart';
import 'studio_hebrew_check.dart';
import 'studio_hebrew_readings.dart';
import 'studio_marker_review.dart';
import 'studio_reading_editor.dart';
import 'studio_strings.dart';

/// Which of the words get marks by the rules: shows each of [words] with them,
/// in its other readings and as it is, and returns [changes] without those that the user does not
/// want; null if the user cancels. The places of a word that the rules do not
/// know get one reading, unless the user looks at them one by one. [graves] is
/// whether Greek words end in a grave before others.
Future<List<List<OfficeTextChange>>?> showStudioMarksReview(
  BuildContext context, {
  required String title,
  required List<String> texts,
  required List<List<OfficeTextChange>> changes,
  required List<StudioRuleWord> words,
  required MarkedScript script,
  required StudioLanguage language,
  bool graves = true,
  StudioArabicMorphHost? arabicHost,
  void Function(String letters, String reading)? onChosen,
}) async {
  final all = [
    for (final word in words)
      StudioDoubtfulWord(
        word.text,
        MarkedWord(word.start, word.end, word.marked, [
          for (final reading in {
            ...word.others,
            texts[word.text].substring(word.start, word.end),
          })
            if (reading != word.marked) reading,
        ], word.unsure ? 0 : 1),
      ),
  ];
  for (final (i, word) in words.indexed) {
    if (word.learned case final reading?) {
      all[i].choice = all[i].readings.indexOf(reading);
    }
  }
  final likely = {
    for (final (i, word) in words.indexed)
      if (word.unsure && word.likely) all[i],
  };
  final first = <String, StudioDoubtfulWord>{};
  for (final (i, word) in words.indexed) {
    if (!word.unknown) continue;
    final key = _key(script, texts[word.text].substring(word.start, word.end));
    final entry = first[key] ??= all[i];
    if (entry != all[i]) entry.repeats = [...entry.repeats, all[i]];
  }
  String t(String en, String de, String ar) => _in(language, en, de, ar);
  final insert = await _review(
    context,
    title: title,
    introduction: words.any((word) => word.others.isNotEmpty)
        ? t(
            'Which reading is meant?',
            'Welche Lesart ist gemeint?',
            'أي قراءة هي المقصودة؟',
          )
        : t(
            'With marks, or as it is now?',
            'Mit Zeichen oder so, wie es jetzt ist?',
            'بعلامات أم كما هي الآن؟',
          ),
    change: t('Mark all', 'Alle mit Zeichen', 'الكل بعلامات'),
    insert: t('Insert marks', 'Zeichen einfügen', 'إدراج العلامات'),
    texts: texts,
    words: all,
    textDirection: _directionOf(script),
    language: language,
    script: (_) => script,
    graves: graves,
    likely: likely,
    arabicHost: arabicHost,
  );
  if (!insert) return null;
  if (onChosen != null) {
    studioChosenReadings(texts, words, all, script).forEach(onChosen);
  }
  return studioWithReadings(texts, changes, all);
}

/// A word whose marks cannot be right, with what could be meant. [fault] is a
/// [StudioGreekFault], [StudioHebrewFault] or [StudioArabicFault].
typedef StudioFaultyWord = ({
  int text,
  int start,
  int end,
  Enum fault,
  List<String> repairs,
});

/// Shows the [words], of any script, whose marks cannot be right, each with the
/// reason, what could be meant and as it is. Returns the changes that the user wants;
/// null if the user cancels.
Future<List<List<OfficeTextChange>>?> showStudioMarksCheck(
  BuildContext context, {
  required String title,
  required List<String> texts,
  required List<StudioFaultyWord> words,
  required StudioLanguage language,
}) async {
  MarkedScript script(StudioDoubtfulWord word) =>
      scriptOf(texts[word.text].codeUnitAt(word.word.start))!;
  final all = [
    for (final word in words)
      StudioDoubtfulWord(
        word.text,
        MarkedWord(
          word.start,
          word.end,
          [
            ...word.repairs,
            texts[word.text].substring(word.start, word.end),
          ].first,
          [
            ...word.repairs,
            texts[word.text].substring(word.start, word.end),
          ].skip(1).toList(),
          0,
        ),
      )..note = _reason(word.fault, language),
  ];
  for (final word in all) {
    word.direction = _directionOf(script(word));
  }
  String t(String en, String de, String ar) => _in(language, en, de, ar);
  final insert = await _review(
    context,
    title: title,
    introduction: t(
      'The marks of these words cannot be right. What is meant?',
      'Die Zeichen dieser Wörter können nicht stimmen. Was ist gemeint?',
      'لا يمكن أن تكون علامات هذه الكلمات صحيحة. ما المقصود؟',
    ),
    change: t('Correct all', 'Alle berichtigen', 'تصحيح الكل'),
    insert: t('Apply', 'Übernehmen', 'تطبيق'),
    texts: texts,
    words: all,
    textDirection: Directionality.of(context),
    language: language,
    script: script,
  );
  if (!insert) return null;
  final changes = [for (final _ in texts) <OfficeTextChange>[]];
  for (final word in all) {
    for (final c in word.word.changesTo(
      word.readings[word.choice],
      texts[word.text],
    )) {
      changes[word.text].add((start: c.start, end: c.end, text: c.text));
    }
  }
  return changes;
}

TextDirection _directionOf(MarkedScript script) =>
    script == MarkedScript.greek ? TextDirection.ltr : TextDirection.rtl;

String _reason(Enum fault, StudioLanguage language) {
  String t(String en, String de, String ar) => _in(language, en, de, ar);
  return switch (fault) {
    StudioGreekFault.breathing => t(
      'A vowel or ρ at the start needs a breathing; υ and ρ the rough one.',
      'Ein Vokal oder ρ am Anfang braucht ein Hauchzeichen; υ und ρ den '
          'Spiritus asper.',
      'يحتاج حرف العلة أو ρ في أول الكلمة إلى علامة نفَس، وهي الخشنة مع υ وρ.',
    ),
    StudioGreekFault.noAccent => t(
      'The accent is missing.',
      'Der Akzent fehlt.',
      'النبرة ناقصة.',
    ),
    StudioGreekFault.tooFarBack => t(
      'The accent is too far from the end of the word.',
      'Der Akzent steht zu weit vom Wortende entfernt.',
      'النبرة بعيدة أكثر من اللازم عن آخر الكلمة.',
    ),
    StudioGreekFault.circumflex => t(
      'The circumflex cannot stand here.',
      'Der Zirkumflex kann hier nicht stehen.',
      'لا يمكن أن تقع النبرة المنعطفة هنا.',
    ),
    StudioGreekFault.acute => t(
      'A long syllable before a short last one has the circumflex.',
      'Eine lange Silbe vor kurzer Endsilbe hat den Zirkumflex.',
      'المقطع الطويل قبل مقطع أخير قصير يأخذ النبرة المنعطفة.',
    ),
    StudioGreekFault.grave => t(
      'The grave stands only on the last syllable before another word.',
      'Der Gravis steht nur auf der letzten Silbe vor einem weiteren Wort.',
      'لا تقع النبرة الثقيلة إلا على المقطع الأخير قبل كلمة أخرى.',
    ),
    StudioGreekFault.acuteBeforeWord => t(
      'Before another word the last syllable has the grave.',
      'Vor einem weiteren Wort hat die letzte Silbe den Gravis.',
      'قبل كلمة أخرى يأخذ المقطع الأخير النبرة الثقيلة.',
    ),
    StudioGreekFault.twoAccents => t(
      'Two accents stand only before a word that leans on this one.',
      'Zwei Akzente stehen nur vor einem Wort, das sich an dieses anlehnt.',
      'لا تجتمع نبرتان إلا قبل كلمة تستند إلى هذه الكلمة.',
    ),
    StudioHebrewFault.shin => t(
      'ש needs one dot, on the right or on the left.',
      'ש braucht einen Punkt, rechts oder links.',
      'يحتاج حرف ש إلى نقطة واحدة، يمينًا أو يسارًا.',
    ),
    StudioHebrewFault.twoVowels => t(
      'A letter has two vowels.',
      'Ein Buchstabe hat zwei Vokale.',
      'لأحد الحروف حركتان.',
    ),
    StudioHebrewFault.guttural => t(
      'The letters אהחע have no dagesh; only ה at the end can have a dot.',
      'Die Buchstaben אהחע haben kein Dagesch; nur ה am Ende kann einen '
          'Punkt haben.',
      'لا تأخذ الحروف אהחע داجشًا، إلا نقطة ה في آخر الكلمة.',
    ),
    StudioHebrewFault.noVowel => t(
      'A letter within the word has no vowel and no shva.',
      'Ein Buchstabe im Wort hat weder Vokal noch Schwa.',
      'أحد حروف وسط الكلمة بلا حركة ولا شفا.',
    ),
    StudioHebrewFault.finalLetter => t(
      'This final letter has no points.',
      'Dieser Endbuchstabe hat keine Punkte.',
      'لا يأخذ هذا الحرف النهائي تنقيطًا.',
    ),
    StudioHebrewFault.chataf => t(
      'This chataf vowel stands only under the letters אהחע.',
      'Dieser Chatef-Vokal steht nur unter den Buchstaben אהחע.',
      'لا تقع حركة الحطف هذه إلا تحت الحروف אהחע.',
    ),
    StudioHebrewFault.shva => t(
      'At the start, the letters אהחע have a chataf vowel instead of shva.',
      'Am Anfang haben die Buchstaben אהחע statt Schwa einen Chatef-Vokal.',
      'في أول الكلمة تأخذ الحروف אהחע حركة حطف بدل الشفا.',
    ),
    StudioHebrewFault.twoShvas => t(
      'A word cannot start with two shvas.',
      'Ein Wort kann nicht mit zwei Schwas anfangen.',
      'لا يمكن أن تبدأ الكلمة بشفا مرتين.',
    ),
    StudioHebrewFault.article => t(
      'The letter after הַ or שֶׁ has a dagesh.',
      'Der Buchstabe nach הַ oder שֶׁ hat ein Dagesch.',
      'يأخذ الحرف بعد הַ أو שֶׁ داجشًا.',
    ),
    StudioHebrewFault.noPoints => t(
      'This word has no points.',
      'Dieses Wort hat keine Punkte.',
      'هذه الكلمة بلا تنقيط.',
    ),
    StudioHebrewFault.noDagesh => t(
      'The letters בגדכת at the start have a dagesh here.',
      'Die Buchstaben בגדכת haben am Wortanfang hier ein Dagesch.',
      'تأخذ الحروف בגדכת في أول الكلمة داجشًا هنا.',
    ),
    StudioArabicFault.twoVowels => t(
      'A letter has two vowel signs.',
      'Ein Buchstabe hat zwei Vokalzeichen.',
      'لأحد الحروف حركتان.',
    ),
    StudioArabicFault.start => t(
      'A word cannot start with sukun.',
      'Ein Wort kann nicht mit Sukun anfangen.',
      'لا تبدأ الكلمة بساكن.',
    ),
    StudioArabicFault.tanwin => t(
      'Tanwin stands only at the end of a word.',
      'Tanwin steht nur am Wortende.',
      'لا يقع التنوين إلا في آخر الكلمة.',
    ),
    StudioArabicFault.articleTanwin => t(
      'A word with the article has no tanwin.',
      'Ein Wort mit Artikel hat kein Tanwin.',
      'لا يجتمع التنوين مع أل التعريف.',
    ),
    StudioArabicFault.hamza => t(
      'The hamza is above alif for a and u, below for i.',
      'Das Hamza steht bei a und u über dem Alif, bei i darunter.',
      'تُكتب الهمزة فوق الألف مع الفتحة والضمة، وتحتها مع الكسرة.',
    ),
    StudioArabicFault.sunLetter => t(
      'A sun letter after the article has shadda, and the lam has no sign.',
      'Ein Sonnenbuchstabe nach dem Artikel hat Schadda, das Lam kein Zeichen.',
      'يُشدَّد الحرف الشمسي بعد أل، وتبقى اللام بلا علامة.',
    ),
    StudioArabicFault.moonLetter => t(
      'A moon letter after the article has no shadda.',
      'Ein Mondbuchstabe nach dem Artikel hat kein Schadda.',
      'لا يُشدَّد الحرف القمري بعد أل.',
    ),
    StudioArabicFault.taMarbuta => t(
      'The letter before ة has fatha.',
      'Der Buchstabe vor ة hat Fatha.',
      'ما قبل التاء المربوطة مفتوح.',
    ),
    StudioArabicFault.twoSukuns => t(
      'Two letters in a row have sukun.',
      'Zwei Buchstaben hintereinander haben Sukun.',
      'التقى ساكنان.',
    ),
    StudioArabicFault.alif => t(
      'The letter before alif has fatha.',
      'Der Buchstabe vor Alif hat Fatha.',
      'ما قبل الألف مفتوح.',
    ),
    StudioArabicFault.fixed => t(
      'This word is always written with other signs.',
      'Dieses Wort hat immer andere Zeichen.',
      'لهذه الكلمة ضبط واحد غير هذا.',
    ),
    StudioArabicFault.genitive => t(
      'A noun has kasra after a preposition.',
      'Ein Nomen hat nach einer Präposition Kasra.',
      'الاسم المعرّف بأل مجرور بعد حرف الجر.',
    ),
    StudioArabicFault.accusative => t(
      'A noun has fatha after إنّ and its like.',
      'Ein Nomen hat nach إنّ und Ähnlichem Fatha.',
      'الاسم منصوب بعد إنّ وأخواتها.',
    ),
    StudioArabicFault.mood => t(
      'After لَمْ a verb ends in sukun, after لَنْ in fatha.',
      'Ein Verb endet nach لَمْ auf Sukun, nach لَنْ auf Fatha.',
      'المضارع مجزوم بعد لَمْ، ومنصوب بعد لَنْ.',
    ),
    _ => fault.name,
  };
}

/// The readings that the user took for words that the rules do not know, other
/// than what the rules or an earlier choice proposed, and always alike.
Map<String, String> studioChosenReadings(
  List<String> texts,
  List<StudioRuleWord> words,
  List<StudioDoubtfulWord> choices,
  MarkedScript script,
) {
  final taken = <String, Set<String>>{}, changed = <String>{};
  for (final (i, word) in words.indexed) {
    if (!word.unknown) continue;
    final reading = choices[i].readings[choices[i].choice];
    final letters = texts[word.text].substring(word.start, word.end);
    final key = _key(script, letters);
    final alone = _alone(script, reading, word.marked);
    if (reading == letters || alone.isEmpty) continue;
    (taken[key] ??= {}).add(alone);
    if (reading != (word.learned ?? word.marked)) changed.add(key);
  }
  return {
    for (final MapEntry(:key, :value) in taken.entries)
      if (changed.contains(key) && value.length == 1) key: value.single,
  };
}

/// The key of a word that the rules do not know.
String _key(MarkedScript script, String letters) => switch (script) {
  MarkedScript.greek => studioGreekKey(letters),
  MarkedScript.hebrew => studioHebrewKey(letters),
  MarkedScript.arabic => letters,
};

/// [reading], which the user took instead of [marked], as it stands alone.
String _alone(MarkedScript script, String reading, String marked) =>
    switch (script) {
      MarkedScript.greek => studioGreekAlone(reading),
      MarkedScript.hebrew => studioHebrewAlone(reading, marked),
      MarkedScript.arabic => '',
    };

/// The reading that the user takes for [word], as it stands in the place of
/// [other], which has the same letters; null if it does not fit there.
String? studioSameReading(
  List<String> texts,
  StudioDoubtfulWord word,
  StudioDoubtfulWord other,
  MarkedScript script, {
  bool graves = true,
}) {
  String letters(StudioDoubtfulWord w) =>
      texts[w.text].substring(w.word.start, w.word.end);
  final reading = word.readings[word.choice], place = letters(other);
  if (reading == letters(word)) return place;
  final alone = _alone(script, reading, word.word.text);
  // Greek before an enclitic can have two accents.
  for (final one in other.readings) {
    if (one != place && _alone(script, one, other.word.text) == alone) {
      return one;
    }
  }
  return switch (script) {
    MarkedScript.greek => studioGreekInPlace(
      alone,
      place,
      texts[other.text].substring(other.word.end),
      graves: graves,
    ),
    MarkedScript.hebrew => studioHebrewInPlace(alone, place, other.word.text),
    MarkedScript.arabic => null,
  };
}

/// How the words in Latin letters are written in Arabic: shows the spellings
/// of each of [words] and the word as it is, and returns [changes] with those
/// that the user takes; null if the user cancels. [onChosen] is told the Latin
/// letters and the Arabic of each word that got another spelling than the first
/// one, unless the user spells it in several ways.
Future<List<List<OfficeTextChange>>?> showStudioSpellingsReview(
  BuildContext context, {
  required String title,
  required List<String> texts,
  required List<List<OfficeTextChange>> changes,
  required List<StudioSpelledWord> words,
  required StudioLanguage language,
  void Function(String latin, String arabic)? onChosen,
}) async {
  final all = [
    for (final word in words)
      StudioDoubtfulWord(
        word.text,
        MarkedWord(word.start, word.end, word.spellings.first, [
          ...word.spellings.skip(1),
          texts[word.text].substring(word.start, word.end),
        ], word.unsure ? 0 : 1),
      ),
  ];
  String t(String en, String de, String ar) => _in(language, en, de, ar);
  final insert = await _review(
    context,
    title: title,
    introduction: t(
      'Which spelling is meant?',
      'Welche Schreibung ist gemeint?',
      'أي كتابة هي المقصودة؟',
    ),
    change: t('Convert all', 'Alle umwandeln', 'تحويل الكل'),
    insert: t('Convert', 'Umwandeln', 'تحويل'),
    texts: texts,
    words: all,
    textDirection: TextDirection.ltr,
    language: language,
  );
  if (!insert) return null;
  if (onChosen != null) {
    studioChosenSpellings(texts, all).forEach(onChosen);
  }
  return studioWithSpellings(changes, all);
}

/// The words that the user spells otherwise than proposed, and always alike.
Map<String, String> studioChosenSpellings(
  List<String> texts,
  List<StudioDoubtfulWord> words,
) {
  final chosen = <String, Set<int>>{}, out = <String, String>{};
  for (final w in words) {
    final latin = texts[w.text].substring(w.word.start, w.word.end);
    (chosen[latin] ??= {}).add(w.choice);
    out[latin] = w.readings[w.choice];
  }
  return out..removeWhere(
    (latin, arabic) =>
        arabic == latin ||
        chosen[latin]!.length > 1 ||
        chosen[latin]!.single == 0,
  );
}

/// [changes] with the spellings that the user has chosen. The last reading of
/// each word is the word as it was.
List<List<OfficeTextChange>> studioWithSpellings(
  List<List<OfficeTextChange>> changes,
  List<StudioDoubtfulWord> words,
) {
  final byPlace = {for (final w in words) (w.text, w.word.start): w};
  final byEnd = {for (final w in words) (w.text, w.word.end): w};
  bool stays(StudioDoubtfulWord? word) =>
      word != null && word.choice == word.readings.length - 1;
  return [
    for (final (i, list) in changes.indexed)
      [
        for (final change in list)
          if (byPlace[(i, change.start)] case final word?
              when word.word.end == change.end) ...[
            if (!stays(word))
              (
                start: change.start,
                end: change.end,
                text: word.readings[word.choice],
              ),
          ] else if (byEnd[(i, change.start)] case final word?) ...[
            // The space after "and" and the article goes only between Arabic
            // words, and punctuation follows the word before it.
            if (!stays(word) &&
                (change.text.isNotEmpty ||
                    LatinToArabic.joinsNext(word.readings[word.choice]) &&
                        !stays(byPlace[(i, change.end)])))
              change,
          ] else
            change,
      ],
  ];
}

String _in(StudioLanguage language, String en, String de, String ar) =>
    switch (language) {
      StudioLanguage.en => en,
      StudioLanguage.de => de,
      StudioLanguage.ar => ar,
    };

Future<bool> _review(
  BuildContext context, {
  required String title,
  required String introduction,
  required String change,
  required String insert,
  required List<String> texts,
  required List<StudioDoubtfulWord> words,
  required TextDirection textDirection,
  required StudioLanguage language,
  StudioArabicMorphHost? arabicHost,
  MarkedScript Function(StudioDoubtfulWord word)? script,
  bool graves = true,
  Set<StudioDoubtfulWord> likely = const {},
}) async {
  final direction = Directionality.of(context);
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => Directionality(
          textDirection: direction,
          child: _ReviewDialog(
            title: title,
            introduction: introduction,
            change: change,
            insert: insert,
            texts: texts,
            words: words,
            textDirection: textDirection,
            language: language,
            arabicHost: arabicHost,
            script: script,
            graves: graves,
            likely: likely,
          ),
        ),
      ) ??
      false;
}

/// A word in Latin letters with its likeliest [spellings] in Arabic, in the
/// text with the number [text].
typedef StudioSpelledWord = ({
  int text,
  int start,
  int end,
  List<String> spellings,
  bool unsure,
});

/// A word that the rules add marks to, in the text with the number [text].
typedef StudioRuleWord = ({
  int text,
  int start,
  int end,
  String marked,
  List<String> others,

  /// Whether the rules only guess at the word or leave it.
  bool unknown,

  /// The one of [others] that the user took for the word before, if any.
  String? learned,
  bool unsure,

  /// Whether the word is [unsure] and rather wrong than right.
  bool likely,
});

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({
    required this.title,
    required this.introduction,
    required this.change,
    required this.insert,
    required this.texts,
    required this.words,
    required this.textDirection,
    required this.language,
    this.arabicHost,
    this.script,
    this.graves = true,
    this.likely = const {},
  });

  /// [change] is on the button that takes the first reading of all words.
  final String title, introduction, change, insert;
  final List<String> texts;
  final List<StudioDoubtfulWord> words;
  final TextDirection textDirection;
  final StudioLanguage language;

  final StudioArabicMorphHost? arabicHost;

  /// The script of a word, if the user can set its marks themselves.
  final MarkedScript Function(StudioDoubtfulWord word)? script;
  final bool graves;

  /// Those of [words] that are rather wrong than right.
  final Set<StudioDoubtfulWord> likely;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  List<StudioDoubtfulWord> get _all => widget.words;
  late final List<StudioDoubtfulWord> _unsure = [
    for (final word in _all)
      if (word.word.sure == 0) word,
  ];

  /// What the user can look at, the shortest list first.
  late final List<(String, List<StudioDoubtfulWord>)> _lists = [
    if (widget.likely.isNotEmpty && widget.likely.length < _unsure.length)
      (
        _t('Probably wrong', 'Wohl falsch', 'خطأ على الأرجح'),
        [
          for (final word in _unsure)
            if (widget.likely.contains(word)) word,
        ],
      ),
    if (_unsure.isNotEmpty && _unsure.length < _all.length)
      (_t('Uncertain', 'Unsicher', 'غير مؤكدة'), _unsure),
    (_t('All', 'Alle', 'الكل'), _all),
  ];
  int _list = 0;

  List<StudioDoubtfulWord> get _shown => _lists[_list].$2;

  String _t(String en, String de, String ar) =>
      _in(widget.language, en, de, ar);

  Future<String?> _lookup(StudioDoubtfulWord entry) async {
    final host = widget.arabicHost!;
    final key = host.configurationKey;
    final readings = arabicVowelReadings(
      host.morphology,
      widget.texts[entry.text],
      entry.word.start,
      entry.word.end,
      contextual: host.grammarReading == ArabicGrammarReading.contextual,
    );
    final source = host.status.bundle;
    const style = TextStyle(fontFamily: 'Noto Naskh Arabic', fontSize: 24);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(source.displayName),
        content: SizedBox(
          width: 440,
          height: 320,
          child: FutureBuilder<List<ArabicVowelReading>>(
            future: readings,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final items = snapshot.data;
              if (items == null || key != host.configurationKey) {
                return Text(
                  _t(
                    'Dictionary unavailable.',
                    'Wörterbuch nicht verfügbar.',
                    'المعجم غير متاح.',
                  ),
                );
              }
              if (items.isEmpty) {
                return Text(
                  _t(
                    'No reading matches the letters and existing marks.',
                    'Keine Lesart passt zu den Buchstaben und vorhandenen Zeichen.',
                    'لا توجد قراءة توافق الحروف والحركات الحالية.',
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (items.first.rank != null)
                    Text(
                      _t(
                        'Ordered by sentence context',
                        'Nach Satzkontext geordnet',
                        'مرتبة حسب سياق الجملة',
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final item = items[i];
                        return ListTile(
                          title: Text(
                            item.text,
                            style: style,
                            textDirection: TextDirection.rtl,
                          ),
                          subtitle: Text(
                            [
                              if (item.lemma.isNotEmpty)
                                "${_t('Lemma', 'Lemma', 'المدخل')}  ${item.lemma}",
                              if (item.root.isNotEmpty)
                                "${_t('Root', 'Wurzel', 'الجذر')}  ${item.root}",
                            ].join('   ·   '),
                            style: const TextStyle(
                              fontFamilyFallback: ['Noto Naskh Arabic'],
                            ),
                          ),
                          onTap: () => Navigator.pop(context, item.text),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
          ),
        ],
      ),
    );
    return key == host.configurationKey ? choice : null;
  }

  /// Takes the first reading of all words that are shown, or leaves them.
  void _choose({required bool first}) => setState(() {
    for (final word in _shown) {
      word.choice = first
          ? 0
          : word.readings.indexOf(
              widget.texts[word.text].substring(word.word.start, word.word.end),
            );
    }
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    semanticLabel: widget.title,
    // On a phone the words need the room.
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    content: SizedBox(
      width: 520,
      child: StudioMarkerReview(
        title: widget.title,
        introduction: widget.introduction,
        header: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_lists.length > 1)
              DropdownButton<int>(
                key: const ValueKey('studio-marks-review-filter'),
                value: _list,
                isDense: true,
                underline: const SizedBox.shrink(),
                items: [
                  for (final (i, (name, words)) in _lists.indexed)
                    DropdownMenuItem(
                      value: i,
                      child: Text('$name: ${words.length}'),
                    ),
                ],
                onChanged: (list) => setState(() => _list = list!),
              )
            else
              Text(
                _t(
                  'Words: ${_all.length}',
                  'Wörter: ${_all.length}',
                  'الكلمات: ${_all.length}',
                ),
              ),
            TextButton(
              key: const ValueKey('studio-marks-review-all'),
              onPressed: () => _choose(first: true),
              child: Text(widget.change),
            ),
            TextButton(
              key: const ValueKey('studio-marks-review-none'),
              onPressed: () => _choose(first: false),
              child: Text(
                _t('Leave all', 'Alle so lassen', 'إبقاء الكل كما هو'),
              ),
            ),
          ],
        ),
        everywhere: (words) => _t(
          'The same for this word everywhere (+$words)',
          'Bei diesem Wort überall so (+$words)',
          'الأمر نفسه لهذه الكلمة في كل موضع (+$words)',
        ),
        lookup: widget.arabicHost == null ? null : _lookup,
        lookupTooltip: _t(
          'Arabic dictionary readings',
          'Arabische Lesarten im Wörterbuch',
          'قراءات المعجم العربي',
        ),
        write: switch (widget.script) {
          null => null,
          final script => (word) => showStudioReadingEditor(
            context,
            word: word.readings[word.choice],
            script: script(word),
            language: widget.language,
          ),
        },
        writeTooltip: _t('Another reading', 'Andere Lesart', 'قراءة أخرى'),
        same: switch (widget.script) {
          null => null,
          final script =>
            (word, other) => script(word) != script(other)
                ? null
                : studioSameReading(
                    widget.texts,
                    word,
                    other,
                    script(word),
                    graves: widget.graves,
                  ),
        },
        places: widget.script == null
            ? null
            : (places) => _t(
                'Also in other places: $places',
                'Auch an anderen Stellen: $places',
                'في مواضع أخرى أيضًا: $places',
              ),
        direction: widget.textDirection,
        texts: widget.texts,
        words: _shown,
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('studio-marks-review-cancel'),
        onPressed: () => Navigator.pop(context),
        child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
      ),
      FilledButton(
        key: const ValueKey('studio-marks-review-insert'),
        onPressed: () => Navigator.pop(context, true),
        child: Text(widget.insert),
      ),
    ],
  );
}
