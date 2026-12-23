import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'find.dart' show wordDocumentOf;
import 'kind.dart';
import 'limits.dart';

/// Most paragraph pairs one redline compares (paragraphs × paragraphs).
const docCompareMaxCells = 25000000;

/// Paragraphs longer than this many words are replaced whole, not word by
/// word.
const _maxWords = 3000;

/// `compare BEFORE AFTER -o OUT`: a copy of [before] in which every
/// difference to [after] is a tracked change: deleted and inserted words and
/// paragraphs, and changed paragraph styles and character formatting.
/// Accepting every change gives [after]'s text and formatting; rejecting
/// gives [before]. Tracked changes already in either file are compared as
/// accepted, as Word's Compare does. [after] may be any Word document the
/// reader opens (DOCX, DOC, ODT, RTF).
Future<DocOutcome> docCompare(
  String before,
  String after, {
  required String output,
  String author = 'CrispOffice',
  bool force = false,
  DocLimits? limits,
}) => docConsolidate(
  before,
  [after],
  output: output,
  authors: [author],
  force: force,
  limits: limits,
);

/// `compare BASE REVIEWED… -o OUT`: merges several reviewers' copies of
/// [base] into one document whose tracked changes carry each reviewer's
/// name ([authors], default: the file names). Where two reviewers changed
/// the same paragraph, the first one's change is kept and the clash is
/// listed under `conflicts`.
Future<DocOutcome> docConsolidate(
  String base,
  List<String> reviewed, {
  required String output,
  List<String>? authors,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  if (reviewed.isEmpty || reviewed.length > 20) {
    throw const DocException(
      DocErrorCode.usage,
      'compare takes BEFORE and 1–20 changed copies.',
    );
  }
  final names = [
    for (final (i, path) in reviewed.indexed)
      authors != null && i < authors.length
          ? authors[i]
          : reviewed.length == 1
          ? 'CrispOffice'
          : path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.\w+$'), ''),
  ];
  for (final name in names) {
    if (name.trim().isEmpty || name.length > 255) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'An author must be a name of 1–255 characters.',
      );
    }
  }
  final left = readInputFile(base, maxBytes: limit.maxBytes);
  final rights = [
    for (final path in reviewed) readInputFile(path, maxBytes: limit.maxBytes),
  ];
  final kind = detectDocument(left, name: base).kind;
  checkOutput(output, input: base, extensions: {kind.name}, force: force);
  final outcome = await runLimited(() async {
    final format = editFormat(detectDocument(left, name: base));
    if (format != OfficeMacroFormat.docx) {
      throw const DocException(
        DocErrorCode.unsupportedFormat,
        'A redline compares Word documents; BEFORE must be a DOCX.',
      );
    }
    final original = await wordDocumentOf(
      left,
      detectDocument(left, name: base),
    );
    final hadRevisions = original.revisions.length;
    WordRevisions.acceptAll(original);
    final a = [for (final p in original.paragraphs) p.text];
    final plan = _Plan(a.length);
    final conflicts = <Map<String, Object?>>[];
    for (final (r, bytes) in rights.indexed) {
      final revised = await wordDocumentOf(
        bytes,
        detectDocument(bytes, name: reviewed[r]),
      );
      WordRevisions.acceptAll(revised);
      final b = [for (final p in revised.paragraphs) p];
      if (a.length * b.length > docCompareMaxCells) {
        throw const DocException(
          DocErrorCode.tooLarge,
          'The documents have too many paragraphs to compare.',
        );
      }
      final texts = [for (final p in b) p.text];
      final styles = [for (final p in b) p.properties.styleId];
      final edits = _align(a, texts, styles);
      final moved = plan.findMoves(edits, a);
      for (final edit in edits) {
        final clash = plan.add(
          r,
          edit,
          original.paragraphs.toList(),
          b,
          moved,
        );
        if (clash != null) {
          conflicts.add({
            'paragraph': clash,
            'kept': names[plan.owner(clash)!],
            'dropped': names[r],
          });
        }
      }
    }

    final document = OfficeOperationDocument.open(left, format);
    if (hadRevisions > 0) {
      document.apply('docx.revisionAccept', {'track': false});
    }
    var inserted = 0;
    var deleted = 0;
    var changed = 0;
    var formatted = 0;
    final skipped = <Map<String, Object?>>[];
    var moved = 0;
    bool step(String op, Map<String, Object?> arguments, int paragraph) {
      try {
        document.apply('docx.$op', arguments);
        return true;
      } on Object catch (error) {
        skipped.add({'paragraph': paragraph, 'op': op, 'reason': '$error'});
        return false;
      }
    }

    // The document's paragraphs as the steps change them: base paragraphs by
    // index, inserted ones as new objects, and the new places of moved
    // paragraphs as slots, which are not paragraphs yet.
    final shadow = <Object>[for (var i = 0; i < a.length; i++) i];
    int real(Object token) =>
        shadow.takeWhile((t) => !identical(t, token) && t != token)
            .where((t) => t is! _Slot)
            .length;

    // From the last paragraph back, so earlier indexes stay valid.
    for (var at = a.length - 1; at >= -1; at--) {
      for (final (r, texts) in plan.inserts[at + 1].reversed) {
        for (final (text, style, move) in texts.reversed) {
          final target = at < 0 ? 0 : at + 1;
          if (move != null && plan.moves[move] != null) {
            shadow.insert(target, _Slot(move, r));
            continue;
          }
          inserted++;
          final base = at < 0 ? 0 : at;
          if (!step('paragraphSplit', {
            'paragraph': base,
            'offset': at < 0 ? 0 : a[at].length,
            'track': false,
          }, base)) {
            continue;
          }
          shadow.insert(target, Object());
          if (style != null) {
            try {
              document.apply('docx.paragraphStyle', {
                'paragraph': target,
                'name': style,
                'track': false,
              });
            } on Object {
              // The style is not defined in BEFORE; keep the paragraph's.
            }
          }
          if (text.isNotEmpty) {
            step('replaceText', {
              'paragraph': target,
              'start': 0,
              'end': 0,
              'text': text,
              'track': true,
              'author': names[r],
            }, target);
          }
        }
      }
      if (at < 0) break;
      final change = plan.changes[at];
      if (change == null) continue;
      final author = names[change.reviewer];
      switch (change) {
        case _Rewrite(:final text):
          changed++;
          for (final (start, end, words) in _wordEdits(a[at], text).reversed) {
            step('replaceText', {
              'paragraph': at,
              'start': start,
              'end': end,
              'text': words,
              'track': true,
              'author': author,
            }, at);
          }
        case _Remove():
          if (a[at].isEmpty) {
            if (step('paragraphDelete', {
              'paragraph': at,
              'track': false,
            }, at)) {
              shadow.removeAt(at);
            }
          } else {
            deleted++;
            step('paragraphDelete', {
              'paragraph': at,
              'track': true,
              'author': author,
            }, at);
          }
        case _Move():
          // Placed once every other change is in.
          break;
        case _Reformat(:final style, :final runs):
          formatted++;
          if (style != null) {
            step('paragraphStyle', {
              'paragraph': at,
              'name': style,
              'track': true,
              'author': author,
            }, at);
          }
          for (final run in runs) {
            step('runFormat', {
              'paragraph': at,
              ...run,
              'track': true,
              'author': author,
            }, at);
          }
      }
    }
    for (final slot in shadow.whereType<_Slot>().toList()) {
      final from = plan.moves[slot.id]!;
      final before = real(slot);
      final ok = step('paragraphMove', {
        'paragraph': real(from),
        'before': before,
        'track': true,
        'author': names[slot.reviewer],
      }, from);
      final index = shadow.indexOf(slot);
      if (ok) {
        moved++;
        shadow[index] = Object();
      } else {
        shadow.removeAt(index);
      }
    }
    final bytes = await document.save();
    return DocOutcome(
      {
        'kind': kind.name,
        'same': changed + inserted + deleted + formatted + moved == 0,
        'changedParagraphs': changed,
        'insertedParagraphs': inserted,
        'deletedParagraphs': deleted,
        'formattedParagraphs': formatted,
        'movedParagraphs': moved,
        if (hadRevisions > 0) 'acceptedBefore': hadRevisions,
        'revisions': WordDeserializer().readBytes(bytes).revisions.length,
        if (reviewed.length > 1) 'authors': names,
        if (conflicts.isNotEmpty) 'conflicts': conflicts,
        if (skipped.isNotEmpty) 'unmarked': skipped,
        '_bytes': bytes,
      },
      [
        if (skipped.isNotEmpty)
          DocWarning(
            'unmarked_changes',
            '${skipped.length} differences could not be marked as tracked '
                'changes (fields, content controls or table cells); see '
                '"unmarked".',
          ),
        if (conflicts.isNotEmpty)
          DocWarning(
            'conflicts',
            '${conflicts.length} paragraphs were changed by more than one '
                'reviewer; the first change was kept (see "conflicts").',
          ),
      ],
    );
  }, timeout: limit.timeout);
  return writeResult(
    outcome,
    output,
    input: base,
    extensions: {kind.name},
    force: force,
  );
}

/// Where a moved paragraph goes, before it is there.
final class _Slot {
  _Slot(this.id, this.reviewer);
  final int id;
  final int reviewer;
}

sealed class _Change {
  _Change(this.reviewer);
  final int reviewer;
}

final class _Rewrite extends _Change {
  _Rewrite(super.reviewer, this.text);
  final String text;
}

final class _Remove extends _Change {
  _Remove(super.reviewer);
}

/// The paragraph was moved; its new place is an insert with this move id.
final class _Move extends _Change {
  _Move(super.reviewer, this.id);
  final int id;
}

final class _Reformat extends _Change {
  _Reformat(super.reviewer, this.style, this.runs);
  final String? style;
  final List<Map<String, Object?>> runs;
}

/// Every reviewer's changes, by paragraph of the base document.
final class _Plan {
  _Plan(int paragraphs)
    : changes = List.filled(paragraphs, null),
      inserts = List.generate(paragraphs + 1, (_) => []);

  final List<_Change?> changes;

  /// Inserted paragraphs after base paragraph `i - 1` (0: before the first):
  /// reviewer, and text, style and move id of each.
  final List<List<(int, List<(String, String?, int?)>)>> inserts;

  /// Moved paragraphs by move id: the base paragraph moved, or null when
  /// another reviewer changed it (then the text is inserted instead).
  final List<int?> moves = [];

  /// Pairs paragraphs [reviewer] deleted with an identical paragraph they
  /// inserted elsewhere, as moves; returns move ids by text.
  Map<String, int> findMoves(List<_Edit> edits, List<String> base) {
    final deleted = <String, List<int>>{};
    final inserted = <String, int>{};
    for (final edit in edits) {
      if (edit is _Delete) (deleted[base[edit.at]] ??= []).add(edit.at);
      if (edit is _Insert) {
        for (final (text, _) in edit.texts) {
          inserted[text] = (inserted[text] ?? 0) + 1;
        }
      }
    }
    final ids = <String, int>{};
    for (final MapEntry(key: text, value: at) in deleted.entries) {
      if (text.trim().length < 3 || at.length != 1 || inserted[text] != 1) {
        continue;
      }
      ids[text] = moves.length;
      moves.add(at.single);
    }
    return ids;
  }

  int? owner(int paragraph) => changes[paragraph]?.reviewer;

  /// Adds one edit; returns the base paragraph when another reviewer
  /// already changed it.
  int? add(
    int reviewer,
    _Edit edit,
    List<WmlParagraph> base,
    List<WmlParagraph> revised, [
    Map<String, int> moved = const {},
  ]) {
    _Change? change;
    int? at;
    switch (edit) {
      case _Keep(:final at, :final to):
        final format = _formatChange(base[at], revised[to]);
        if (format == null) return null;
        final (style, runs) = format;
        change = _Reformat(reviewer, style, runs);
        return _put(at, change);
      case _Change2(:final at, :final to):
        return _put(at, _Rewrite(reviewer, revised[to].text));
      case _Delete(at: final index):
        at = index;
        final move = moved[base[at].text];
        change = move == null ? _Remove(reviewer) : _Move(reviewer, move);
        final clash = _put(at, change);
        if (clash != null && move != null) moves[move] = null;
        return clash;
      case _Insert(:final after, :final texts):
        inserts[after + 1].add((
          reviewer,
          [for (final (text, style) in texts) (text, style, moved[text])],
        ));
        return null;
    }
  }

  int? _put(int at, _Change change) {
    final existing = changes[at];
    if (existing != null && existing.reviewer != change.reviewer) return at;
    changes[at] = change;
    return null;
  }
}

/// The paragraph style and the character formatting of [to] where they
/// differ from [from], whose text is the same; null when they match.
(String?, List<Map<String, Object?>>)? _formatChange(
  WmlParagraph from,
  WmlParagraph to,
) {
  final style = from.properties.styleId == to.properties.styleId
      ? null
      : to.properties.styleId;
  final before = _signatures(from);
  final runs = <Map<String, Object?>>[];
  var offset = 0;
  for (final run in to.inlines.whereType<WmlRun>()) {
    final end = offset + run.text.length;
    final want = _signature(run.properties);
    var differs = false;
    for (var i = offset; i < end && i < before.length; i++) {
      if (before[i] != want) {
        differs = true;
        break;
      }
    }
    if (differs && end > offset) {
      final p = run.properties;
      runs.add({
        'start': offset,
        'end': end,
        'bold': p.bold,
        'italic': p.italic,
        'strike': p.strike,
        'underline': p.underline.name,
        if (p.fontSizeHalfPoints > 0) 'size': p.fontSizeHalfPoints / 2,
        if (p.asciiFont.isNotEmpty) 'font': p.asciiFont,
        if (RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(p.color)) 'color': p.color,
      });
    }
    offset = end;
  }
  if (style == null && runs.isEmpty) return null;
  return (style, runs);
}

List<String> _signatures(WmlParagraph paragraph) => [
  for (final run in paragraph.inlines.whereType<WmlRun>())
    for (var i = 0; i < run.text.length; i++) _signature(run.properties),
];

String _signature(WmlRunProps p) => [
  p.bold,
  p.italic,
  p.strike,
  p.underline.name,
  p.fontSizeHalfPoints,
  p.asciiFont,
  p.color.toUpperCase(),
].join('|');

sealed class _Edit {}

final class _Keep extends _Edit {
  _Keep(this.at, this.to);
  final int at;
  final int to;
}

final class _Change2 extends _Edit {
  _Change2(this.at, this.to);
  final int at;
  final int to;
}

final class _Delete extends _Edit {
  _Delete(this.at);
  final int at;
}

final class _Insert extends _Edit {
  _Insert(this.after, this.texts);
  final int after;
  final List<(String, String?)> texts;
}

/// Paragraph alignment: equal paragraphs are kept; between them, deleted and
/// inserted paragraphs are paired as changed where they are similar.
List<_Edit> _align(
  List<String> a,
  List<String> b, [
  List<String?> styles = const [],
]) {
  final lcs = List.generate(a.length + 1, (_) => Uint32List(b.length + 1));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] > lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final edits = <_Edit>[];
  var i = 0;
  var j = 0;
  final gapA = <int>[];
  final gapB = <int>[];
  void flush() {
    // Pair similar paragraphs in order; the rest are deleted or inserted.
    var x = 0;
    var y = 0;
    var lastKept = (gapA.isEmpty ? i : gapA.first) - 1;
    final pending = <(String, String?)>[];
    void insertPending() {
      if (pending.isNotEmpty) {
        edits.add(_Insert(lastKept, List.of(pending)));
        pending.clear();
      }
    }

    while (x < gapA.length || y < gapB.length) {
      if (x < gapA.length &&
          y < gapB.length &&
          _similar(a[gapA[x]], b[gapB[y]])) {
        insertPending();
        edits.add(_Change2(gapA[x], gapB[y]));
        lastKept = gapA[x];
        x++;
        y++;
      } else if (x < gapA.length &&
          (y >= gapB.length || gapA.length - x >= gapB.length - y)) {
        insertPending();
        edits.add(_Delete(gapA[x]));
        // Inserted text goes after the deleted paragraph, which stays until
        // the deletion is accepted.
        lastKept = gapA[x];
        x++;
      } else {
        pending.add((
          b[gapB[y]],
          gapB[y] < styles.length ? styles[gapB[y]] : null,
        ));
        y++;
      }
    }
    insertPending();
    gapA.clear();
    gapB.clear();
  }

  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] == b[j]) {
      flush();
      edits.add(_Keep(i, j));
      i++;
      j++;
    } else if (j >= b.length ||
        (i < a.length && lcs[i + 1][j] >= lcs[i][j + 1])) {
      gapA.add(i++);
    } else {
      gapB.add(j++);
    }
  }
  flush();
  return edits;
}

bool _similar(String x, String y) {
  final left = _words(x).map((w) => w.$3).where((w) => w.trim().isNotEmpty);
  final right = _words(y).map((w) => w.$3).where((w) => w.trim().isNotEmpty);
  final common = left.toSet().intersection(right.toSet()).length;
  final total = {...left, ...right}.length;
  return total == 0 || common / total >= 0.3;
}

/// Words and the spaces between them, with their offsets.
List<(int, int, String)> _words(String text) => [
  for (final m in RegExp(
    r'\s+|[\p{L}\p{N}_]+|.',
    unicode: true,
  ).allMatches(text))
    (m.start, m.end, m[0]!),
];

/// `(start, end, replacement)` edits that turn [x] into [y], word by word.
List<(int, int, String)> _wordEdits(String x, String y) {
  final a = _words(x);
  final b = _words(y);
  if (a.length > _maxWords || b.length > _maxWords) {
    return [(0, x.length, y)];
  }
  final lcs = List.generate(a.length + 1, (_) => Uint32List(b.length + 1));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i].$3 == b[j].$3
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] > lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final edits = <(int, int, String)>[];
  var i = 0;
  var j = 0;
  int? start;
  var end = 0;
  final text = StringBuffer();
  void close() {
    if (start != null) {
      edits.add((start!, end, text.toString()));
      start = null;
      text.clear();
    }
  }

  while (i < a.length || j < b.length) {
    final at = i < a.length ? a[i].$1 : x.length;
    if (i < a.length && j < b.length && a[i].$3 == b[j].$3) {
      close();
      i++;
      j++;
    } else if (j >= b.length ||
        (i < a.length && lcs[i + 1][j] >= lcs[i][j + 1])) {
      start ??= at;
      end = a[i].$2;
      i++;
    } else {
      start ??= at;
      end = start == at ? (end < at ? at : end) : end;
      text.write(b[j].$3);
      j++;
    }
  }
  close();
  return edits;
}
