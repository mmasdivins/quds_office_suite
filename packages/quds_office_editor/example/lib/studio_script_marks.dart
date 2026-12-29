import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:crisp_marker/crisp_marker.dart' show MarkedWord, MarkerModel;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_arabic_check.dart';
import 'studio_greek_check.dart';
import 'studio_greek_readings.dart';
import 'studio_hebrew_check.dart';
import 'studio_hebrew_readings.dart';
import 'studio_marker_review.dart' show StudioDoubtfulWord, studioWithReadings;
import 'studio_marks_review_dialog.dart'
    show StudioFaultyWord, StudioRuleWord, StudioSpelledWord;

/// A change of the marks or letters of a text.
sealed class StudioScriptChange {
  const StudioScriptChange();
}

/// Adds points, accents or vowel signs by rules.
final class StudioAddMarks extends StudioScriptChange {
  const StudioAddMarks(
    this.script, {
    this.amount = Amount.full,
    this.options = const {},
    this.learned = const {},
    this.readings,
  });
  final MarkedScript script;
  final Amount amount;
  final Set<MarkOption> options;

  /// Readings that the user has chosen before for words that the rules do not
  /// know.
  final Map<String, String> learned;

  /// The list for [StudioHebrewReadings] or [studioGreekList], for a review.
  final Uint8List? readings;
}

/// Adds points or vowel signs with a language model, which the user may have
/// to download first.
final class StudioAddMarksByModel extends StudioScriptChange {
  const StudioAddMarksByModel(this.model);
  final MarkerModel model;
}

/// Looks for words whose marks cannot be right, in [script] or in all scripts.
final class StudioCheckMarks extends StudioScriptChange {
  const StudioCheckMarks({this.script, this.readings});
  final MarkedScript? script;

  /// The list for [StudioHebrewReadings] or [studioGreekList].
  final Uint8List? readings;
}

/// Takes marks away.
final class StudioRemoveMarks extends StudioScriptChange {
  const StudioRemoveMarks(this.kinds);
  final Set<MarkKind> kinds;
}

/// Reads Beta Code as Greek.
final class StudioBetaCodeToGreek extends StudioScriptChange {
  const StudioBetaCodeToGreek();
}

/// Reads Latin letters as Arabic.
final class StudioLatinToArabic extends StudioScriptChange {
  const StudioLatinToArabic({this.review = false, this.learned = const {}});

  /// Whether the user chooses between the spellings.
  final bool review;

  /// Spellings that the user has chosen before.
  final Map<String, String> learned;

  /// What changes in a part of [text], with the words of [reader].
  List<TextChange> changes(
    LatinToArabic reader,
    String text,
    int start,
    int end,
  ) {
    final out = <TextChange>[];
    TextChange? own; // The word before, if it is in [learned]
    for (final change in reader.changes(text, start: start, end: end)) {
      // The space goes only after "and" and the article.
      if (change.text.isEmpty &&
          own?.end == change.start &&
          !LatinToArabic.joinsNext(own!.text)) {
        own = null;
        continue;
      }
      final spelling = learned[text.substring(change.start, change.end)];
      own = spelling == null
          ? null
          : TextChange(change.start, change.end, spelling);
      out.add(own ?? change);
    }
    return out;
  }
}

typedef StudioScriptJob = ({
  StudioScriptChange change,
  Uint8List? rules,
  List<String> texts,
  List<({int start, int end})> ranges,
});

/// Works out what a [StudioScriptChange] does to texts, on this device.
final class StudioScriptMarks {
  const StudioScriptMarks._();

  /// The words of [script] with several readings.
  static String? readingsOf(MarkedScript script) => switch (script) {
    MarkedScript.hebrew ||
    MarkedScript.greek => 'assets/readings/${script.name}.xz',
    _ => null,
  };
  static const _assets = 'packages/crisp_diacritics/assets';

  static Future<Uint8List> _load(
    String file, {
    String folder = '$_assets/',
  }) async {
    // Large and used once: not kept by the bundle.
    final data = await rootBundle.load('$folder$file');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// The words that Arabic in Latin letters is looked up in.
  static Future<LatinToArabic> loadArabic() async =>
      compute(LatinToArabic.read, await _load('arabic_words.xz'));

  /// The changes for each of [texts], within its range of [ranges]. The rest of
  /// a text tells how to read the part.
  static Future<List<List<OfficeTextChange>>> changes(
    StudioScriptChange change,
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    final file = switch (change) {
      StudioAddMarks(:final script) => '${script.name}.cdr',
      StudioLatinToArabic() => 'arabic_words.xz',
      _ => null,
    };
    final remembers = change is StudioAddMarks && change.learned.isNotEmpty;
    return compute(remembers ? remembered : work, (
      change: change,
      rules: file == null ? null : await _load(file),
      texts: texts,
      ranges: ranges,
    ));
  }

  /// The changes that a review proposes: what the rules say, but the words that
  /// they do not know as the user read them before.
  @visibleForTesting
  static List<List<OfficeTextChange>> remembered(StudioScriptJob job) {
    final (changes, words) = reviewed(job);
    return studioWithReadings(job.texts, changes, [
      for (final word in words)
        if (word.learned case final reading? when reading != word.marked)
          StudioDoubtfulWord(
            word.text,
            MarkedWord(word.start, word.end, word.marked, [reading], 1),
          )..choice = 1,
    ]);
  }

  /// [changes] and the words that they add marks to.
  static Future<(List<List<OfficeTextChange>>, List<StudioRuleWord>)> review(
    StudioAddMarks change,
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    final readings = readingsOf(change.script);
    return compute(reviewed, (
      change: readings == null
          ? change
          : StudioAddMarks(
              change.script,
              amount: change.amount,
              options: change.options,
              learned: change.learned,
              readings: await _load(readings, folder: ''),
            ),
      rules: await _load('${change.script.name}.cdr'),
      texts: texts,
      ranges: ranges,
    ));
  }

  /// The words of all scripts whose marks cannot be right, with what could be
  /// meant.
  static Future<List<StudioFaultyWord>> check(
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    Future<List<StudioFaultyWord>> one(MarkedScript script) async =>
        compute(checked, (
          change: StudioCheckMarks(
            script: script,
            readings: switch (readingsOf(script)) {
              final file? => await _load(file, folder: ''),
              null => null,
            },
          ),
          rules: await _load('${script.name}.cdr'),
          texts: texts,
          ranges: ranges,
        ));
    final found = await Future.wait([
      for (final script in MarkedScript.values)
        if (texts.any((text) => hasLetters(text, script))) one(script),
    ]);
    return [for (final words in found) ...words]
      ..sort((a, b) => a.text == b.text ? a.start - b.start : a.text - b.text);
  }

  @visibleForTesting
  static List<StudioFaultyWord> checked(StudioScriptJob job) {
    final StudioCheckMarks(script: script!, :readings) =
        job.change as StudioCheckMarks;
    final greek = script == MarkedScript.greek;
    final rules = Diacritizer.read(job.rules!);
    final greekList = greek && readings != null
        ? studioGreekList(readings)
        : const <String, List<String>>{};
    final hebrewList = StudioHebrewReadings.read(
      script == MarkedScript.hebrew ? readings : null,
    );
    final out = <StudioFaultyWord>[];
    for (final (index, text) in job.texts.indexed) {
      final range = job.ranges[index];
      final faults = <({int start, int end, Enum fault})>[
        for (final one in switch (script) {
          MarkedScript.greek => studioGreekFaults(text),
          MarkedScript.hebrew => studioHebrewFaults(text),
          MarkedScript.arabic => studioArabicFaults(text),
        })
          if (one.start >= range.start && one.end <= range.end) one,
      ];
      if (faults.isEmpty) continue;
      // The rules read these words anew, among the others as they are.
      final bared = StringBuffer(), places = <(int, int)>[];
      var at = 0;
      for (final (:start, :end, fault: _) in faults) {
        bared.write(text.substring(at, start));
        final from = bared.length;
        bared.write(withoutMarks(text.substring(start, end), _checkedMarks));
        places.add((from, bared.length));
        at = end;
      }
      bared.write(text.substring(at));
      final source = '$bared';
      final changes = rules.changes(
        source,
        options: greek ? const {MarkOption.bareWordsOnly} : const {},
      );
      for (final (i, (:start, :end, :fault)) in faults.indexed) {
        final (from, to) = places[i];
        final word = text.substring(start, end);
        final ruled = applyChanges(source.substring(from, to), [
          for (final c in changes)
            if (c.start >= from && c.end <= to)
              TextChange(c.start - from, c.end - from, c.text),
        ]);
        out.add((
          text: index,
          start: start,
          end: end,
          fault: fault,
          repairs: switch (fault) {
            StudioGreekFault() => studioGreekRepairs(
              word,
              text.substring(end),
              fault,
              ruled,
              list: greekList,
            ),
            StudioHebrewFault() => studioHebrewRepairs(
              word,
              text.substring(0, start),
              ruled,
              hebrewList,
            ),
            _ => studioArabicRepairs(word, text.substring(0, start), ruled),
          },
        ));
      }
    }
    return out;
  }

  /// The changes that Latin letters to Arabic makes, and its words with their
  /// other spellings.
  static Future<(List<List<OfficeTextChange>>, List<StudioSpelledWord>)>
  spellings(
    StudioLatinToArabic change,
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async => compute(spelled, (
    change: change,
    rules: await _load('arabic_words.xz'),
    texts: texts,
    ranges: ranges,
  ));

  /// Below this distance to the second spelling the first one is in doubt. In
  /// the word list of the tests that is a third of the words, with four out of
  /// five that are read wrong.
  static const _doubtful = 1.25;

  @visibleForTesting
  static (List<List<OfficeTextChange>>, List<StudioSpelledWord>) spelled(
    StudioScriptJob job,
  ) {
    final reader = LatinToArabic.read(job.rules!);
    final convert = job.change as StudioLatinToArabic;
    final changes = <List<OfficeTextChange>>[];
    final words = <StudioSpelledWord>[];
    for (final (index, text) in job.texts.indexed) {
      final range = job.ranges[index], list = <OfficeTextChange>[];
      for (final change in convert.changes(
        reader,
        text,
        range.start,
        range.end,
      )) {
        list.add((start: change.start, end: change.end, text: change.text));
        final latin = text.substring(change.start, change.end);
        if (!latin.contains(_latin)) continue;
        // Phrases of several words have one spelling.
        final found = latin.contains(' ')
            ? const <ArabicSuggestion>[]
            : reader.suggest(latin, limit: 5);
        words.add((
          text: index,
          start: change.start,
          end: change.end,
          spellings: {change.text, for (final s in found) s.text}.toList(),
          unsure:
              found.isNotEmpty &&
              !convert.learned.containsKey(latin) &&
              found.first.source != ArabicSource.phrase &&
              (found.first.source == ArabicSource.spelled ||
                  found.length > 1 &&
                      found[1].cost - found.first.cost < _doubtful),
        ));
      }
      changes.add(list);
    }
    return (changes, words);
  }

  static final _latin = RegExp('[A-Za-z]');

  static final _word = RegExp(r"[\p{L}\p{M}'’ʼ᾽׳״]+", unicode: true);

  /// Greek words with several readings that the rules often confuse, without
  /// marks. In ten works from the sources of CrispFolio one in ten or more of
  /// each was wrong. In ten others these are 7 % of the words with marks, and
  /// 38 % of the wrong ones.
  static final _ambiguous = {
    ...'αιτια ακοη αλλη απαντα αρ αρα αυται αυτη γη δευτερα '
            'διανοια διαφορα διαφορας διαφορων ειπε εισι εισιν εκαστη '
            'εκατερα ενεργεια ενι επιστημων εστι εστιν ετερα ευθυ η ην '
            'ιδια κοινη μια μονας μονη ο οια οιδε οικεια ολη ομοια ον '
            'ορα ορος ορων οτε ου ουδεμια παντη πη ποια ποιας ποιον '
            'πολλη ποσον προτερα πρωτη πως τεχνη τι τινα τινες τινος '
            'τοτε υλη φης φησι φησιν ων'
        .split(' '),
  };

  /// Greek words that the rules got wrong in three of ten places or more, and
  /// three times at least, in nine works that they were not made from, all by
  /// Aristotle and his commentators. Five more places with the average of words
  /// like it were added to those of each word.
  static final _oftenWrong = {
    ...'αιδια αιδιοις αιδιος αιδιων αιρει αιτια αιτιων ακολουθια '
            'ακριβεστερα αλω αμεσα αναγκαια ανατολη ανδρεια αξια απαγωγη '
            'απατη απορια απουσια ασθενεστερα αστρονομια ατρειδη αυλον '
            'αυλου αυλους αυτη αφελης γεωμετρια γραμματικη γωνια διαφορα '
            'διαφορων διπλασια εισι ειτ εκαστη εκατερα εναργεια ενδεια '
            'ενεργεια επαγωγη εχομενη ηδε ηπερ ηρεμουν θερινη θερμη '
            'θερμην θεωρια ιδια καλω κατασκευη κατηγορει κατηγορηται '
            'κεφαλη κοινη κολλα κρατη κυριωτερα μαχη μνημη μονη μουσικη '
            'οια οιδε οιλεως ολη ομοια ομωνυμια ορα ορος ορους ορων οτε '
            'ουδετερα παγη παραγωγη παρμενιδη παρουσια περιπατω πη πληγη '
            'ποι ποια ποιας ποιοι ποιον ποιω ποσον που πραγματεια '
            'πρεσβυτερα προσθηκη προτερα σιμος συμπλοκη συνεχει σφαιρα '
            'σωζειν σωζεται ταυτοτητος ταχυτητι τελειοι τινα τινας τινες '
            'τινι τινος τινων τισι τισιν τοσαυτη τριτη τυφων υει υπερωα '
            'υς φαμεν φασιν φασις φημι φης φθορα φωνη ψυξιν ψυχρας '
            'ωρισμενη'
        .split(' '),
  };
  static const _checkedMarks = {
    MarkKind.arabicVowels,
    ..._greekMarks,
    MarkKind.hebrewPoints,
    MarkKind.hebrewAccents,
  };
  static const _greekMarks = {
    MarkKind.greekAccents,
    MarkKind.greekBreathings,
    MarkKind.greekOther,
  };
  static const _marks = {
    ..._greekMarks,
    MarkKind.hebrewPoints,
    MarkKind.hebrewAccents,
  };
  static final _apostrophe = RegExp('[\'’ʼ᾽]');
  static final _label = RegExp(r'^[Α-Ω]$');

  @visibleForTesting
  static (List<List<OfficeTextChange>>, List<StudioRuleWord>) reviewed(
    StudioScriptJob job,
  ) {
    final change = job.change as StudioAddMarks;
    final changes = work(job);
    // What the rules know, to tell it from what they guess.
    final known =
        change.script == MarkedScript.hebrew &&
            !change.options.contains(MarkOption.knownWordsOnly)
        ? work((
            change: StudioAddMarks(
              change.script,
              amount: change.amount,
              options: {...change.options, MarkOption.knownWordsOnly},
            ),
            rules: job.rules,
            texts: job.texts,
            ranges: job.ranges,
          ))
        : null;
    final words = <StudioRuleWord>[];
    final greek =
        change.script == MarkedScript.greek && change.amount == Amount.full;
    final hebrew =
        change.script == MarkedScript.hebrew &&
        change.amount == Amount.full &&
        !change.options.contains(MarkOption.dageshAndShinOnly);
    final hebrewReadings = StudioHebrewReadings.read(
      hebrew ? change.readings : null,
    );
    final greekList = switch (change.readings) {
      final file? when greek => studioGreekList(file),
      _ => const <String, List<String>>{},
    };
    for (final (index, text) in job.texts.indexed) {
      final added = changes[index], sure = known?[index].toSet();
      final range = job.ranges[index];
      var next = 0;
      for (final match in _word.allMatches(text)) {
        while (next < added.length && added[next].start < match.start) {
          next++;
        }
        final marked = StringBuffer();
        var at = match.start, unsure = false, likely = false;
        for (; next < added.length && added[next].end <= match.end; next++) {
          final one = added[next];
          marked
            ..write(text.substring(at, one.start))
            ..write(one.text);
          at = one.end;
          unsure = unsure || sure != null && !sure.contains(one);
        }
        final letters = match[0]!;
        final bare = marked.isEmpty;
        final after = text.substring(match.end);
        final graves = !change.options.contains(MarkOption.acuteForGrave);
        var others = greek
            ? studioGreekReadings(
                letters,
                after,
                graves: graves,
                list: greekList,
              )
            : const <String>[];
        if (greek && others.length > 1) {
          final key = studioGreekKey(letters).replaceAll(_apostrophe, '');
          likely = _oftenWrong.contains(key);
          unsure = likely || greekList.containsKey(key);
        }
        // An edition with accents in part leaves some words bare on purpose.
        var stays =
            change.options.contains(MarkOption.bareWordsOnly) ||
            withoutMarks(letters, _marks) != letters;
        marked.write(text.substring(at, match.end));
        var unknown = hebrew && unsure;
        likely = likely || unknown;
        String? learned;
        if (unknown) {
          if (change.learned[studioHebrewKey(letters)] case final own?) {
            learned = studioHebrewInPlace(own, letters, '$marked');
          }
        }
        // A word that the rules leave bare is so on purpose.
        if (hebrew && !bare) {
          others = hebrewReadings.of(letters, '$marked');
          unsure =
              unsure || others.isNotEmpty && hebrewReadings.isDoubtful(letters);
          likely =
              likely ||
              others.isNotEmpty && hebrewReadings.isLikelyWrong(letters);
        }
        // A word that the rules do not know: it has no accent.
        final forms = greek
            ? studioGreekForms('$marked', after, graves: graves)
            : const <String>[];
        if (forms.isNotEmpty) {
          others = {...others, ...forms}.toList();
          stays = false;
          unsure = unknown = likely = true;
          if (change.learned[studioGreekKey(letters)] case final own?
              when unknown) {
            learned = studioGreekInPlace(own, '$marked', after, graves: graves);
          }
        }
        if (learned != null) others = {learned, ...others}.toList();
        // A word without new marks is worth a look if it can have some.
        if (bare &&
            (others.length < 2 ||
                stays ||
                match.start < range.start ||
                match.end > range.end)) {
          continue;
        }
        words.add((
          text: index,
          start: match.start,
          end: match.end,
          marked: '$marked',
          others: others,
          unknown: unknown,
          learned: learned,
          likely: likely && learned == null,
          unsure:
              learned == null &&
              (unsure ||
                  bare ||
                  greek &&
                      (_ambiguous.contains(
                            withoutMarks(
                              letters,
                              _greekMarks,
                            ).toLowerCase().replaceAll(_apostrophe, ''),
                          ) ||
                          _label.hasMatch(letters))),
        ));
      }
    }
    return (changes, words);
  }

  @visibleForTesting
  static List<List<OfficeTextChange>> work(StudioScriptJob job) {
    final List<TextChange> Function(String text, int start, int end) read =
        switch (job.change) {
          StudioAddMarks(:final amount, :final options) => () {
            final rules = Diacritizer.read(job.rules!);
            return (String text, int start, int end) => rules.changes(
              text,
              start: start,
              end: end,
              amount: amount,
              options: options,
            );
          }(),
          StudioAddMarksByModel() => throw UnsupportedError(
            'The work of StudioMarkerModels',
          ),
          StudioCheckMarks() => throw UnsupportedError('The work of checked'),
          StudioRemoveMarks(:final kinds) => (text, start, end) => [
            for (final change in removalOf(text, kinds))
              if (change.start >= start && change.end <= end) change,
          ],
          StudioBetaCodeToGreek() => (text, start, end) => betaCodeChanges(
            text,
            start: start,
            end: end,
          ),
          final StudioLatinToArabic convert => () {
            final words = LatinToArabic.read(job.rules!);
            return (String text, int start, int end) =>
                convert.changes(words, text, start, end);
          }(),
        };
    return [
      for (final (index, text) in job.texts.indexed)
        [
          for (final change in read(
            text,
            job.ranges[index].start,
            job.ranges[index].end,
          ))
            (start: change.start, end: change.end, text: change.text),
        ],
    ];
  }
}
