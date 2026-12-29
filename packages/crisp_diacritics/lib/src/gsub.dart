import 'dart:typed_data';

/// Runs the lookups of an OpenType GSUB table on a line of glyphs, as a text
/// shaper does.
///
/// It knows what the Crisp Diacritics fonts use: single and multiple
/// substitution, chaining context by classes or coverages, reverse chaining, and extension.
/// Anything else is an [UnsupportedError] when the table is read.
class GsubTable {
  GsubTable(
    this._data, {
    required this.glyphCount,
    required Iterable<int> marks,
    required List<int> lookups,
    Map<String, List<int>> options = const {},
  }) : _isMark = Uint8List(glyphCount) {
    for (final glyph in marks) {
      _isMark[glyph] = 1;
    }
    _lookupList = _u16(8);
    _main = [for (final index in lookups) (index, _lookup(index))];
    _options = {
      for (final MapEntry(:key, :value) in options.entries) key: [for (final index in value) (index, _lookup(index))],
    };
  }

  final Uint8List _data;
  final int glyphCount;
  final Uint8List _isMark;
  late final int _lookupList;
  late final List<(int, _Lookup)> _main;
  late final Map<String, List<(int, _Lookup)>> _options;
  final Map<int, _Lookup> _lookups = {};
  final Map<int, Uint16List> _classes = {};
  final Map<int, Int32List> _coverages = {};

  int _u16(int at) => _data[at] << 8 | _data[at + 1];
  int _u32(int at) => _u16(at) * 0x10000 + _u16(at + 2);

  /// Applies the lookups to [run], and those of [options], in the order in which
  /// the table has them.
  void apply(GlyphRun run, {Iterable<String> options = const []}) {
    var lookups = _main;
    if (options.isNotEmpty) {
      lookups = [..._main, for (final option in options) ...?_options[option]]..sort((a, b) => a.$1 - b.$1);
    }
    for (final (_, lookup) in lookups) {
      lookup.apply(run);
    }
  }

  _Lookup _lookup(int index) => _lookups[index] ??= _read(index);

  _Lookup _read(int index) {
    final at = _lookupList + _u16(_lookupList + 2 + 2 * index);
    var type = _u16(at);
    final flags = _u16(at + 2);
    if (flags & ~8 != 0) throw UnsupportedError('Lookup $index has the flags $flags');
    final subtables = [for (var i = 0; i < _u16(at + 4); i++) at + _u16(at + 6 + 2 * i)];
    if (type == 7) {
      type = _u16(subtables.first + 2);
      for (var i = 0; i < subtables.length; i++) {
        subtables[i] += _u32(subtables[i] + 4);
      }
    }
    final skipsMarks = flags & 8 != 0;
    return switch (type) {
      1 || 2 => _Replace(this, skipsMarks, _replacements(type, subtables)),
      6 => _Chain(this, skipsMarks, [for (final at in subtables) _Context(this, at)]),
      8 => _Reverse(this, skipsMarks, [for (final at in subtables) _ReverseContext(this, at)]),
      _ => throw UnsupportedError('Lookup $index is of type $type'),
    };
  }

  /// What each glyph becomes under single or multiple substitution.
  Map<int, List<int>> _replacements(int type, List<int> subtables) {
    final result = <int, List<int>>{};
    for (final at in subtables) {
      final format = _u16(at);
      final coverage = _coverage(at + _u16(at + 2));
      for (var glyph = 0; glyph < glyphCount; glyph++) {
        final i = coverage[glyph];
        if (i < 0 || result.containsKey(glyph)) continue;
        if (type == 1) {
          result[glyph] = [format == 1 ? (glyph + _u16(at + 4)) & 0xFFFF : _u16(at + 6 + 2 * i)];
        } else {
          final sequence = at + _u16(at + 6 + 2 * i);
          result[glyph] = [for (var j = 0; j < _u16(sequence); j++) _u16(sequence + 2 + 2 * j)];
        }
      }
    }
    return result;
  }

  /// The coverage index of each glyph, or -1.
  Int32List _coverage(int at) => _coverages[at] ??= () {
    final result = Int32List(glyphCount)..fillRange(0, glyphCount, -1);
    final count = _u16(at + 2);
    if (_u16(at) == 1) {
      for (var i = 0; i < count; i++) {
        final glyph = _u16(at + 4 + 2 * i);
        if (glyph < glyphCount) result[glyph] = i;
      }
    } else {
      for (var i = 0; i < count; i++) {
        final range = at + 4 + 6 * i, first = _u16(range);
        for (var glyph = first; glyph <= _u16(range + 2); glyph++) {
          if (glyph < glyphCount) result[glyph] = _u16(range + 4) + glyph - first;
        }
      }
    }
    return result;
  }();

  /// The class of each glyph.
  Uint16List _classDef(int at) => _classes[at] ??= () {
    final result = Uint16List(glyphCount);
    if (_u16(at) == 1) {
      final first = _u16(at + 2);
      for (var i = 0; i < _u16(at + 4); i++) {
        result[first + i] = _u16(at + 6 + 2 * i);
      }
    } else {
      for (var i = 0; i < _u16(at + 2); i++) {
        final range = at + 4 + 6 * i;
        result.fillRange(_u16(range), _u16(range + 2) + 1, _u16(range + 4));
      }
    }
    return result;
  }();
}

/// Glyphs in reading order, each with the number of the character it is for.
class GlyphRun {
  GlyphRun(this.glyphs, this.sources) : assert(glyphs.length == sources.length);

  List<int> glyphs;
  List<int> sources;
}

abstract class _Lookup {
  _Lookup(this.table, this.skipsMarks);

  final GsubTable table;
  final bool skipsMarks;

  bool _skips(int glyph) => skipsMarks && table._isMark[glyph] == 1;

  void apply(GlyphRun run);
}

class _Replace extends _Lookup {
  _Replace(super.table, super.skipsMarks, this.replacements);

  final Map<int, List<int>> replacements;

  @override
  void apply(GlyphRun run) {
    final glyphs = <int>[], sources = <int>[];
    for (var i = 0; i < run.glyphs.length; i++) {
      final glyph = run.glyphs[i];
      final replacement = _skips(glyph) ? null : replacements[glyph];
      if (replacement == null) {
        glyphs.add(glyph);
        sources.add(run.sources[i]);
      } else {
        for (final other in replacement) {
          glyphs.add(other);
          sources.add(run.sources[i]);
        }
      }
    }
    run
      ..glyphs = glyphs
      ..sources = sources;
  }
}

/// A chaining context subtable.
sealed class _Context {
  factory _Context(GsubTable table, int at) => switch (table._u16(at)) {
    2 => _ChainClasses(table, at),
    3 => _ChainCoverages(table, at),
    final format => throw UnsupportedError('Chaining context of format $format'),
  };

  /// The glyphs with which a match can begin.
  Int32List get coverage;
}

/// One rule that lists the glyphs of each place.
class _ChainCoverages implements _Context {
  _ChainCoverages(GsubTable table, int at) {
    actionsAt = at + 2;
    List<Int32List> coverages() {
      final count = table._u16(actionsAt);
      actionsAt += 2;
      return [for (var i = 0; i < count; i++, actionsAt += 2) table._coverage(at + table._u16(actionsAt))];
    }

    backtrack = coverages();
    input = coverages();
    lookahead = coverages();
  }

  late int actionsAt;
  late final List<Int32List> backtrack, input, lookahead;

  @override
  Int32List get coverage => input.first;
}

/// A node in the per-set prefix trie over positions `depth = 1, 2, ...`
/// (covering `input[1..]` followed by `lookahead[0..]`).
/// Leaf slices store stride-2 `[rank, ruleOffset]` in ascending OpenType order.
class _RuleNode {
  const _RuleNode.leaf(this.leaf) : byInput = null, byAhead = null, any = null;
  const _RuleNode.branch(this.byInput, this.byAhead, this.any) : leaf = null;

  static const empty = _RuleNode.leaf(null);

  final Int32List? leaf;
  final Map<int, _RuleNode>? byInput;
  final Map<int, _RuleNode>? byAhead;
  final Int32List? any;

  static _RuleNode build(GsubTable table, List<int> entries, int depth) {
    if (entries.length <= 16 || depth >= 12) {
      return _RuleNode.leaf(Int32List.fromList(entries));
    }
    final byInput = <int, List<int>>{};
    final byAhead = <int, List<int>>{};
    final any = <int>[];
    for (var i = 0; i < entries.length; i += 2) {
      final rank = entries[i];
      final rule = entries[i + 1];
      final inputAt = rule + 2 + 2 * table._u16(rule);
      final inputCount = table._u16(inputAt);
      if (depth < inputCount) {
        final cls = table._u16(inputAt + 2 * depth);
        (byInput[cls] ??= [])
          ..add(rank)
          ..add(rule);
      } else {
        final aheadAt = inputAt + 2 * inputCount;
        final aheadCount = table._u16(aheadAt);
        final aheadIdx = depth - inputCount;
        if (aheadIdx < aheadCount) {
          final cls = table._u16(aheadAt + 2 + 2 * aheadIdx);
          (byAhead[cls] ??= [])
            ..add(rank)
            ..add(rule);
        } else {
          any
            ..add(rank)
            ..add(rule);
        }
      }
    }
    if (byInput.isEmpty && byAhead.isEmpty) {
      return _RuleNode.leaf(Int32List.fromList(any));
    }
    return _RuleNode.branch(
      byInput.isEmpty ? null : {for (final e in byInput.entries) e.key: build(table, e.value, depth + 1)},
      byAhead.isEmpty ? null : {for (final e in byAhead.entries) e.key: build(table, e.value, depth + 1)},
      any.isEmpty ? null : Int32List.fromList(any),
    );
  }
}

/// Rules that are written in classes.
class _ChainClasses implements _Context {
  _ChainClasses(GsubTable table, this.at)
    : coverage = table._coverage(at + table._u16(at + 2)),
      backtrack = _classesAt(table, at, 4),
      input = _classesAt(table, at, 6),
      lookahead = _classesAt(table, at, 8),
      setCount = table._u16(at + 10);

  static Uint16List _classesAt(GsubTable table, int at, int field) {
    final offset = table._u16(at + field);
    return offset == 0 ? Uint16List(table.glyphCount) : table._classDef(at + offset);
  }

  final int at;
  @override
  final Int32List coverage;
  final Uint16List backtrack, input, lookahead;
  final int setCount;

  /// Per-set prefix trie, built lazily once on first access to that set.
  List<_RuleNode?>? _sets;

  _RuleNode? rootFor(GsubTable table, int set) {
    final sets = _sets ??= List<_RuleNode?>.filled(setCount, null);
    final cached = sets[set];
    if (cached != null) return identical(cached, _RuleNode.empty) ? null : cached;
    final setOffset = table._u16(at + 12 + 2 * set);
    if (setOffset == 0) {
      sets[set] = _RuleNode.empty;
      return null;
    }
    final setAt = at + setOffset;
    final count = table._u16(setAt);
    if (count == 0) {
      sets[set] = _RuleNode.empty;
      return null;
    }
    final entries = List<int>.filled(count * 2, 0);
    for (var r = 0; r < count; r++) {
      entries[r * 2] = r;
      entries[r * 2 + 1] = setAt + table._u16(setAt + 2 + 2 * r);
    }
    final root = _RuleNode.build(table, entries, 1);
    sets[set] = root;
    return root;
  }
}

class _Chain extends _Lookup {
  _Chain(super.table, super.skipsMarks, this.subtables) {
    for (final subtable in subtables) {
      for (var glyph = 0; glyph < table.glyphCount; glyph++) {
        if (subtable.coverage[glyph] >= 0) (byGlyph[glyph] ??= []).add(subtable);
      }
    }
  }

  final List<_Context> subtables;

  /// The subtables that have rules for a glyph.
  late final List<List<_Context>?> byGlyph = List.filled(table.glyphCount, null);

  // What the matcher works on: what is done, what is to come, and where the
  // glyphs of the match are.
  List<int> _out = [], _outSources = [], _in = [];
  final List<int> _positions = [];

  // Per-start lazy cache of non-skipped glyph indices at depths 0..12.
  final Int32List _aheadIdx = Int32List(13);
  int _aheadFilled = 0;

  // Reusable buffers for collecting and merging candidate leaf slices.
  final List<Int32List> _slices = [];
  final List<int> _slicePos = [];

  int _glyphAt(int depth) {
    while (_aheadFilled <= depth) {
      var pos = _aheadIdx[_aheadFilled - 1];
      if (pos < _in.length) {
        pos++;
        while (pos < _in.length && _skips(_in[pos])) {
          pos++;
        }
      }
      _aheadIdx[_aheadFilled++] = pos;
    }
    final pos = _aheadIdx[depth];
    return pos < _in.length ? _in[pos] : -1;
  }

  @override
  void apply(GlyphRun run) {
    _in = run.glyphs;
    _out = [];
    _outSources = [];
    var i = 0;
    while (i < _in.length) {
      final candidates = _skips(_in[i]) ? null : byGlyph[_in[i]];
      var end = -1;
      if (candidates != null) {
        _aheadIdx[0] = i;
        _aheadFilled = 1;
        for (final subtable in candidates) {
          end = switch (subtable) {
            _ChainClasses() => _tryRules(subtable, i, run.sources),
            _ChainCoverages() => _tryRule(subtable, i, run.sources),
          };
          if (end >= 0) break;
        }
      }
      if (end >= 0) {
        i = end;
      } else {
        _out.add(_in[i]);
        _outSources.add(run.sources[i]);
        i++;
      }
    }
    run
      ..glyphs = _out
      ..sources = _outSources;
  }

  /// Applies the only rule of [rule] if it fits at [start], and returns where
  /// to go on, or -1.
  int _tryRule(_ChainCoverages rule, int start, List<int> sources) {
    var back = _out.length;
    for (final coverage in rule.backtrack) {
      do {
        back--;
      } while (back >= 0 && _skips(_out[back]));
      if (back < 0 || coverage[_out[back]] < 0) return -1;
    }
    _positions.clear();
    var next = start - 1;
    bool step(Int32List coverage) {
      do {
        next++;
      } while (next < _in.length && _skips(_in[next]));
      return next < _in.length && coverage[_in[next]] >= 0;
    }

    for (final coverage in rule.input) {
      if (!step(coverage)) return -1;
      _positions.add(next);
    }
    final end = next + 1;
    if (!rule.lookahead.every(step)) return -1;
    _write(start, end, rule.actionsAt, sources);
    return end;
  }

  void _collectNode(_ChainClasses subtable, _RuleNode node, int depth) {
    final leaf = node.leaf;
    if (leaf != null) {
      _slices.add(leaf);
      return;
    }
    final any = node.any;
    if (any != null) _slices.add(any);
    final glyph = _glyphAt(depth);
    if (glyph < 0) return;
    final inChild = node.byInput?[subtable.input[glyph]];
    if (inChild != null) _collectNode(subtable, inChild, depth + 1);
    final aheadChild = node.byAhead?[subtable.lookahead[glyph]];
    if (aheadChild != null) _collectNode(subtable, aheadChild, depth + 1);
  }

  /// Applies the first rule that fits at [start], and returns where to go on,
  /// or -1.
  int _tryRules(_ChainClasses subtable, int start, List<int> sources) {
    final set = subtable.input[_in[start]];
    if (set >= subtable.setCount) return -1;
    final root = subtable.rootFor(table, set);
    if (root == null) return -1;

    _slices.clear();
    _collectNode(subtable, root, 1);
    final count = _slices.length;
    if (count == 0) return -1;

    // Fast path when only one leaf slice is active (the common case).
    if (count == 1) {
      final slice = _slices[0];
      for (var pos = 0; pos < slice.length; pos += 2) {
        final end = _matchRule(subtable, slice[pos + 1], start, sources);
        if (end >= 0) return end;
      }
      return -1;
    }

    // Merge active slices in ascending OpenType rule rank.
    while (_slicePos.length < count) {
      _slicePos.add(0);
    }
    for (var k = 0; k < count; k++) {
      _slicePos[k] = 0;
    }
    while (true) {
      var bestIdx = -1;
      var bestRank = 0x7FFFFFFF;
      for (var k = 0; k < count; k++) {
        final slice = _slices[k];
        final pos = _slicePos[k];
        if (pos < slice.length) {
          final rank = slice[pos];
          if (rank < bestRank) {
            bestRank = rank;
            bestIdx = k;
          }
        }
      }
      if (bestIdx < 0) return -1;
      final pos = _slicePos[bestIdx];
      _slicePos[bestIdx] = pos + 2;
      final end = _matchRule(subtable, _slices[bestIdx][pos + 1], start, sources);
      if (end >= 0) return end;
    }
  }

  int _matchRule(_ChainClasses subtable, int rule, int start, List<int> sources) {
    final data = table._data;
    var at = rule;
    final backtrackCount = data[at] << 8 | data[at + 1];
    at += 2;
    var back = _out.length - 1;
    for (var k = 0; k < backtrackCount; k++, at += 2, back--) {
      while (back >= 0 && _skips(_out[back])) {
        back--;
      }
      if (back < 0 || subtable.backtrack[_out[back]] != (data[at] << 8 | data[at + 1])) return -1;
    }
    final inputCount = data[at] << 8 | data[at + 1];
    at += 2;
    _positions
      ..clear()
      ..add(start);
    var next = start + 1;
    for (var k = 1; k < inputCount; k++, at += 2, next++) {
      while (next < _in.length && _skips(_in[next])) {
        next++;
      }
      if (next >= _in.length || subtable.input[_in[next]] != (data[at] << 8 | data[at + 1])) return -1;
      _positions.add(next);
    }
    final end = next;
    final lookaheadCount = data[at] << 8 | data[at + 1];
    at += 2;
    for (var k = 0; k < lookaheadCount; k++, at += 2, next++) {
      while (next < _in.length && _skips(_in[next])) {
        next++;
      }
      if (next >= _in.length || subtable.lookahead[_in[next]] != (data[at] << 8 | data[at + 1])) return -1;
    }
    _write(start, end, at, sources);
    return end;
  }

  /// Copies the match to the output and does there what the rule asks for.
  void _write(int start, int end, int at, List<int> sources) {
    final actions = table._u16(at);
    var position = 0;
    for (var i = start; i < end; i++) {
      var glyphs = [_in[i]];
      if (position < _positions.length && _positions[position] == i) {
        for (var a = 0; a < actions; a++) {
          if (table._u16(at + 2 + 4 * a) != position) continue;
          final lookup = table._lookup(table._u16(at + 4 + 4 * a));
          if (lookup is! _Replace) throw UnsupportedError('A chained lookup that is no replacement');
          final replacement = lookup._skips(glyphs.first) ? null : lookup.replacements[glyphs.first];
          if (replacement != null) glyphs = [...replacement, ...glyphs.skip(1)];
        }
        position++;
      }
      for (final glyph in glyphs) {
        _out.add(glyph);
        _outSources.add(sources[i]);
      }
    }
  }
}

class _ReverseContext {
  _ReverseContext(GsubTable table, int at) : coverage = table._coverage(at + table._u16(at + 2)) {
    var p = at + 4;
    List<Int32List> coverages() {
      final count = table._u16(p);
      p += 2;
      return [for (var i = 0; i < count; i++, p += 2) table._coverage(at + table._u16(p))];
    }

    backtrack = coverages();
    lookahead = coverages();
    substitutes = [for (var i = 0; i < table._u16(p); i++) table._u16(p + 2 + 2 * i)];
  }

  final Int32List coverage;
  late final List<Int32List> backtrack, lookahead;
  late final List<int> substitutes;
}

class _Reverse extends _Lookup {
  _Reverse(super.table, super.skipsMarks, this.subtables);

  final List<_ReverseContext> subtables;

  bool _fits(List<int> glyphs, int from, int step, List<Int32List> coverages) {
    var i = from;
    for (final coverage in coverages) {
      i += step;
      while (i >= 0 && i < glyphs.length && _skips(glyphs[i])) {
        i += step;
      }
      if (i < 0 || i >= glyphs.length || coverage[glyphs[i]] < 0) return false;
    }
    return true;
  }

  @override
  void apply(GlyphRun run) {
    final glyphs = run.glyphs = List.of(run.glyphs);
    for (var i = glyphs.length - 1; i >= 0; i--) {
      if (_skips(glyphs[i])) continue;
      for (final subtable in subtables) {
        final index = subtable.coverage[glyphs[i]];
        if (index < 0 || !_fits(glyphs, i, -1, subtable.backtrack) || !_fits(glyphs, i, 1, subtable.lookahead)) {
          continue;
        }
        glyphs[i] = subtable.substitutes[index];
        break;
      }
    }
  }
}
