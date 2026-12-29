import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:collection/collection.dart';

import 'diacritizer.dart';
import 'latin_arabic_rules.dart';

/// Where an [ArabicSuggestion] comes from.
enum ArabicSource {
  /// A set phrase, such as inshallah for إن شاء الله, or a word with a settled Latin spelling, such as eid.
  phrase,

  /// A word of the list.
  word,

  /// A word of the list behind و, ف, ب, ل or the article.
  prefixed,

  /// Letter by letter, for names and other words that the list lacks.
  spelled,
}

/// One way to write a word in Arabic letters. The lower the [cost], the likelier.
class ArabicSuggestion {
  const ArabicSuggestion(this.text, this.cost, this.source);

  final String text;
  final double cost;
  final ArabicSource source;

  @override
  String toString() => '$text (${cost.toStringAsFixed(2)}, ${source.name})';
}

/// Reads Arabic that is typed as it sounds, with Latin letters and digits:
/// `mar7aba keef 7alak` for مرحبا كيف حالك.
///
/// Of the words in its list it finds those that can be spelled so, and weighs
/// how well the letters fit against how frequent the word is. Reading the list
/// takes a moment, so keep the object.
class LatinToArabic {
  LatinToArabic._(this._firstChild, this._nextSibling, this._letter, this._wordCost, this._bestBelow);

  /// Reads the word list, `lib/assets/arabic_words.xz`.
  factory LatinToArabic.read(Uint8List file) {
    final Uint8List data;
    try {
      data = XZDecoder().decodeBytes(file);
    } catch (error) {
      throw FormatException('Not a word list: $error');
    }
    return LatinToArabic._fromLines(const LineSplitter().convert(utf8.decode(data)));
  }

  /// The words, sorted, as a tree of their letters.
  factory LatinToArabic._fromLines(List<String> lines) {
    final firstChild = <int>[0], nextSibling = <int>[0], letter = <int>[0], wordCost = <int>[_noWord];
    final path = <int>[0]; // The nodes of the last word
    final lastChild = <int>[0];
    for (final line in lines) {
      if (line.isEmpty) continue;
      final shared = line.codeUnitAt(0) - 48;
      if (shared < 0 || shared >= path.length) throw const FormatException('Not a word list');
      path.length = shared + 1;
      var at = 1;
      for (; at < line.length && line.codeUnitAt(at) > 0x39; at++) {
        final node = letter.length, parent = path.last;
        letter.add(line.codeUnitAt(at));
        firstChild.add(0);
        nextSibling.add(0);
        lastChild.add(0);
        wordCost.add(_noWord);
        if (firstChild[parent] == 0) {
          firstChild[parent] = node;
        } else {
          nextSibling[lastChild[parent]] = node;
        }
        lastChild[parent] = node;
        path.add(node);
      }
      wordCost[path.last] = int.parse(line.substring(at));
    }
    if (letter.length == 1) throw const FormatException('Not a word list');
    // Children come after their parents, so going backwards meets them first.
    final best = Int32List.fromList(wordCost);
    for (var node = letter.length - 1; node >= 0; node--) {
      for (var child = firstChild[node]; child != 0; child = nextSibling[child]) {
        if (best[child] < best[node]) best[node] = best[child];
      }
    }
    return LatinToArabic._(
      Int32List.fromList(firstChild),
      Int32List.fromList(nextSibling),
      Uint16List.fromList(letter),
      Int32List.fromList(wordCost),
      best,
    );
  }

  static const _noWord = 1 << 20;

  final Int32List _firstChild, _nextSibling, _wordCost, _bestBelow;
  final Uint16List _letter;

  /// Whether [text] is something that [suggest] can read: Latin letters, with
  /// digits and apostrophes among them.
  static bool isReadable(String text) => _readable.hasMatch(text) && _latinLetter.hasMatch(text);

  static final _readable = RegExp(r"^[A-Za-z0-9'’‘ʼ`-]{1,24}$");
  static final _latinLetter = RegExp('[A-Za-z]');

  /// Whether [arabic] is written together with the next word: "and", the article.
  static bool joinsNext(String arabic) => const {'و', 'ال', 'عال', 'بال', 'لل'}.contains(arabic);

  /// The word in Latin letters at the end of [text], where someone is typing, or
  /// null. With [phrase], as many words as make up a set phrase (in sha allah)
  /// count as one. Capitals alone, as in OR, and parts of longer words are none,
  /// but it may follow what [joinsNext].
  static String? wordAtEnd(String text, {bool phrase = true}) {
    final tail = text.length > 80 ? text.substring(text.length - 80) : text;
    final last = _lastWord.firstMatch(tail)?[0];
    if (last == null || !isReadable(last)) return null;
    if (last.length > 1 && last == last.toUpperCase() && !_digit.hasMatch(last)) return null;
    if (phrase) {
      for (var from = 0; from < tail.length; from++) {
        if (from > 0 && tail[from - 1] != ' ' && tail[from - 1] != '\n') continue;
        final words = _wordsFrom(tail, from, 6);
        if (words.length < 2 || words.length > 5 || words.last.$2 != tail.length) continue;
        final arabic = _phrases[_phraseKey(words.map((w) => w.$1).join())];
        if (arabic != null && _phraseFits(words.length, arabic)) return tail.substring(from);
      }
    }
    return last;
  }

  static final _lastWord = RegExp(
    r"(?<!(?!\p{Script=Arabic})[\p{L}\p{M}\p{N}/@._'’‘ʼ`-])[A-Za-z0-9'’‘ʼ`]+(?:-[A-Za-z0-9'’‘ʼ`]+)*$",
    unicode: true,
  );
  static final _digit = RegExp('[0-9]');

  /// [text] with each word in Latin letters replaced by its first suggestion.
  /// Other text stays; commas, semicolons and question marks beside replaced
  /// words become Arabic.
  String convert(String text) => applyChanges(text, changes(text));

  /// What [convert] changes in [text], word by word, in order. [start] and
  /// [end] limit it to a part of the text.
  List<TextChange> changes(String text, {int start = 0, int? end}) {
    final out = <TextChange>[], stop = end ?? text.length;
    var at = 0;
    for (final piece in _pieces.allMatches(text)) {
      if (piece.start < at || piece.start < start || piece.end > stop) continue;
      // A phrase of several words, the longest first
      var to = piece.end;
      String? arabic;
      final words = _wordsFrom(text, piece.start, 5);
      for (var n = words.length; n > 1 && arabic == null; n--) {
        arabic = _phrases[_phraseKey(words.take(n).map((w) => w.$1).join())];
        if (arabic != null && !_phraseFits(words.take(n).length, arabic)) arabic = null;
        if (arabic != null && words[n - 1].$2 > stop) arabic = null;
        if (arabic != null) to = words[n - 1].$2;
      }
      arabic ??= suggest(piece[0]!, limit: 1).firstOrNull?.text;
      if (arabic == null) continue;
      out.add(TextChange(piece.start, to, arabic));
      at = to;
      final next = at + 1 < stop && text[at] == ' ' ? _pieces.matchAsPrefix(text, at + 1) : null;
      final joins = joinsNext(arabic) && next != null && next.end <= stop && isReadable(next[0]!);
      if (joins) {
        out.add(TextChange(at, ++at, ''));
      } else if (at < stop) {
        final mark = arabicPunctuation[text[at]];
        if (mark != null) out.add(TextChange(at, ++at, mark));
      }
    }
    return out;
  }

  static final _pieces = RegExp(
    r"(?<![\p{L}\p{M}/@._])[A-Za-z0-9'’‘ʼ`]+(?:-[A-Za-z0-9'’‘ʼ`]+)*(?![\p{L}\p{M}/@_]|://|\.[A-Za-z0-9])",
    unicode: true,
  );
  static final _spaces = RegExp(r'[ \u00A0]+');

  static List<(String, int)> _wordsFrom(String text, int start, int count) {
    final words = <(String, int)>[];
    var at = start;
    while (words.length < count) {
      final piece = _pieces.matchAsPrefix(text, at);
      if (piece == null) break;
      words.add((piece[0]!, piece.end));
      final space = _spaces.matchAsPrefix(text, piece.end);
      if (space == null) break;
      at = space.end;
    }
    return words;
  }

  // One Latin word less or more than in Arabic is common (alsalamu alaykum, in sha allah), but not a whole phrase.
  static bool _phraseFits(int latinWords, String arabic) => latinWords <= arabic.split(' ').length + 1;

  static final Map<String, String> _words = {
    for (final MapEntry(key: arabic, value: spellings) in arabicWords.entries)
      for (final spelling in spellings.split(' ')) spelling: arabic,
  };

  /// The phrases by what is left of their spellings without vowels.
  static final Map<String, String> _phrases = {
    for (final MapEntry(key: arabic, value: spellings) in arabicPhrases.entries)
      for (final spelling in spellings.split(' ')) _phraseKey(spelling): arabic,
  };

  /// The consonants of a phrase, without what is spelled in many ways.
  static String _phraseKey(String latin) {
    var key = _normalize(latin).toLowerCase();
    for (final (pattern, replacement) in _phraseFolds) {
      key = key.replaceAll(pattern, replacement);
    }
    return key.replaceAllMapped(_doubled, (m) => m[1]!);
  }

  static final _doubled = RegExp(r'(.)\1+');
  static final _phraseFolds = [
    (RegExp('kh|7\''), '5'),
    (RegExp('ch'), 'sh'),
    (RegExp('th|dh'), 'z'),
    (RegExp('ee|y'), 'i'),
    (RegExp('oo|ou|w'), 'u'),
    (RegExp('o'), 'u'),
    (RegExp('e'), 'i'),
    (RegExp("[2']"), ''),
    (RegExp('7'), 'h'),
    (RegExp('q'), 'k'),
    (RegExp('g'), 'j'),
    (RegExp('aa+'), 'a'),
    (RegExp(r'ah$'), 'a'),
  ];

  static String _normalize(String word) => word.replaceAll(RegExp('[’‘ʼ`]'), "'").replaceAll(RegExp(r"-+|^'+"), '');

  /// The likeliest ways to write [word] in Arabic, the best first. Empty if it
  /// is not [isReadable].
  List<ArabicSuggestion> suggest(String word, {int limit = 8}) {
    if (limit <= 0) return const [];
    if (word.contains(' ')) {
      final phrase = _phrases[_phraseKey(word.replaceAll(_spaces, ''))];
      return [if (phrase != null) ArabicSuggestion(phrase, 0, ArabicSource.phrase)];
    }
    if (!isReadable(word)) return const [];
    final latin = _normalize(word);
    if (!_latinLetter.hasMatch(latin)) return const [];
    final found = <String, ArabicSuggestion>{};
    void add(ArabicSuggestion s) {
      final before = found[s.text];
      if (before == null || s.cost < before.cost) found[s.text] = s;
    }

    final single = _words[latin.toLowerCase()];
    if (single != null) add(ArabicSuggestion(single, 0, ArabicSource.phrase));
    final phrase = _phrases[_phraseKey(latin)];
    if (phrase != null) add(ArabicSuggestion(phrase, 0, ArabicSource.phrase));

    final input = LatinInput(latin);
    _search(input, 0, limit + 4).forEach(add);
    for (final prefix in arabicPrefixes) {
      final start = prefix.match(input.text);
      if (start == null || input.text.length - start < 2) continue;
      for (final s in _search(input, start, 4)) {
        if (s.text.length < 3 || prefix.article && s.text.startsWith('ال')) continue;
        add(ArabicSuggestion('${prefix.arabic}${s.text}', s.cost + prefix.cost, ArabicSource.prefixed));
      }
    }
    for (final (text, cost) in _spell(input)) {
      add(ArabicSuggestion(text, cost + spelledCost, ArabicSource.spelled));
    }
    final result = found.values.toList()..sort((a, b) => a.cost.compareTo(b.cost));
    return result.length > limit ? result.sublist(0, limit) : result;
  }

  /// The words of the list that fit the letters from [start], the cheapest
  /// first: an A* search through the tree of words and the letters at once.
  List<ArabicSuggestion> _search(LatinInput input, int start, int count) {
    final length = input.text.length;
    final queue = HeapPriorityQueue<_State>((a, b) => a.total.compareTo(b.total));
    final done = <int>{};
    final results = <ArabicSuggestion>[];
    double ahead(int node) => _bestBelow[node] * frequencyWeight / 10;
    queue.add(_State(0, start, 0, ahead(0), null, false));
    var steps = 0;
    while (queue.isNotEmpty && results.length < count && steps++ < 40000) {
      final state = queue.removeFirst();
      if (state.isWord) {
        final text = _spelling(state);
        if (!results.any((r) => r.text == text)) {
          results.add(ArabicSuggestion(text, state.total, ArabicSource.word));
        }
        continue;
      }
      if (!done.add(state.node * 64 + state.at)) continue;
      if (state.at == length && _wordCost[state.node] != _noWord) {
        final total = state.cost + _wordCost[state.node] * frequencyWeight / 10;
        queue.add(_State(state.node, state.at, state.cost, total, state, true));
      }
      void move(int node, int at, double cost) {
        if (done.contains(node * 64 + at)) return;
        queue.add(_State(node, at, cost, cost + ahead(node), state, false));
      }

      for (final option in input.optionsAt(state.at, first: state.at == start)) {
        final node = _descend(state.node, option.arabic);
        if (node >= 0) move(node, state.at + option.length, state.cost + option.cost);
      }
      // Letters that nobody typed
      for (var child = _firstChild[state.node]; child != 0; child = _nextSibling[child]) {
        final cost = unwrittenCost(_letter[child], first: state.node == 0, last: state.at == length);
        if (cost != null) move(child, state.at, state.cost + cost);
      }
    }
    return results;
  }

  int _descend(int node, String letters) {
    var at = node;
    for (final unit in letters.codeUnits) {
      var child = _firstChild[at];
      while (child != 0 && _letter[child] != unit) {
        child = _nextSibling[child];
      }
      if (child == 0) return -1;
      at = child;
    }
    return at;
  }

  String _spelling(_State state) {
    // Each step may have gone down several letters; walk from the root again along the nodes.
    final nodes = <int>[];
    for (_State? s = state; s != null; s = s.before) {
      if (nodes.isEmpty || nodes.last != s.node) nodes.add(s.node);
    }
    final units = <int>[];
    for (var i = nodes.length - 1; i > 0; i--) {
      units.addAll(_between(nodes[i], nodes[i - 1]));
    }
    return String.fromCharCodes(units);
  }

  /// The letters from [above] down to [below], at most three.
  List<int> _between(int above, int below) {
    List<int>? find(int node, int depth) {
      for (var child = _firstChild[node]; child != 0; child = _nextSibling[child]) {
        if (child == below) return [_letter[child]];
        // Nodes are numbered in the order of the words, so [below] lies under the last child before it.
        if (depth > 1 && child < below && (_nextSibling[child] == 0 || _nextSibling[child] > below)) {
          final rest = find(child, depth - 1);
          if (rest != null) return [_letter[child], ...rest];
        }
      }
      return null;
    }

    return find(above, 4) ?? const [];
  }

  /// The two likeliest spellings without the list.
  List<(String, double)> _spell(LatinInput input) {
    final length = input.text.length;
    final best = List.generate(length + 1, (_) => <(String, double)>[]);
    best[0].add(('', 0));
    for (var at = 0; at < length; at++) {
      for (final (text, cost) in best[at]) {
        for (final option in input.optionsAt(at, first: at == 0)) {
          final to = best[at + option.length];
          final next = '$text${option.arabic}';
          final total = cost + option.cost + (option.arabic.isEmpty ? guessedOmissionCost : 0);
          final same = to.indexWhere((e) => e.$1 == next);
          if (same >= 0) {
            if (to[same].$2 <= total) continue;
            to.removeAt(same);
          }
          to.add((next, total));
          to.sort((a, b) => a.$2.compareTo(b.$2));
          if (to.length > 12) to.removeLast();
        }
      }
    }
    return best[length].where((e) => e.$1.length > 1).take(2).toList();
  }
}

class _State {
  _State(this.node, this.at, this.cost, this.total, this.before, this.isWord);

  final int node, at;
  final double cost, total;
  final _State? before;
  final bool isWord;
}
