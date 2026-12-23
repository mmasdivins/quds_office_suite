import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

String _write(Directory directory, String name, List<String> paragraphs) {
  final document = WmlDocument.empty(text: paragraphs.first);
  for (final text in paragraphs.skip(1)) {
    document.sections.first.blocks.add(
      WmlParagraph(inlines: [WmlRun(text: text)]),
    );
  }
  final path = '${directory.path}/$name';
  File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
  return path;
}

List<String> _texts(String path) => [
  for (final p
      in WordDeserializer().readBytes(File(path).readAsBytesSync()).paragraphs)
    p.text,
];

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('doc-cmp-'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('compare writes a redline that accepts into AFTER', () async {
    final before = _write(directory, 'before.docx', [
      'Title',
      'The quick brown fox jumps.',
      'This paragraph goes away entirely.',
      'Unchanged closing line.',
    ]);
    final after = _write(directory, 'after.docx', [
      'Title',
      'The quick red fox leaps.',
      'Unchanged closing line.',
      'A new last line.',
    ]);
    final out = '${directory.path}/redline.docx';
    final result = (await docCompare(before, after, output: out)).result;
    expect(result['same'], isFalse);
    expect(result['changedParagraphs'], 1);
    expect(result['deletedParagraphs'], 1);
    expect(result['insertedParagraphs'], 1);
    expect(result['revisions'], greaterThan(3));

    final accepted = '${directory.path}/accepted.docx';
    await docApply(out, output: accepted, plan: _plan('revisionAccept'));
    expect(_texts(accepted).where((t) => t.isNotEmpty), [
      'Title',
      'The quick red fox leaps.',
      'Unchanged closing line.',
      'A new last line.',
    ]);
    final rejected = '${directory.path}/rejected.docx';
    await docApply(out, output: rejected, plan: _plan('revisionReject'));
    expect(_texts(rejected).where((t) => t.isNotEmpty), [
      'Title',
      'The quick brown fox jumps.',
      'This paragraph goes away entirely.',
      'Unchanged closing line.',
    ]);

    final same = (await docCompare(
      before,
      before,
      output: '${directory.path}/same.docx',
    )).result;
    expect(same['same'], isTrue);
  });

  test('compare marks a moved paragraph as a move', () async {
    final before = _write(directory, 'm1.docx', [
      'Alpha paragraph moves.',
      'Beta stays.',
      'Gamma stays.',
      'Delta stays.',
    ]);
    final after = _write(directory, 'm2.docx', [
      'Beta stays.',
      'Gamma stays.',
      'Alpha paragraph moves.',
      'Delta stays, edited.',
    ]);
    final out = '${directory.path}/moved.docx';
    final outcome = await docCompare(before, after, output: out);
    expect(outcome.result['movedParagraphs'], 1);
    expect(outcome.result['deletedParagraphs'], 0);
    final kinds = WordDeserializer()
        .readBytes(File(out).readAsBytesSync())
        .revisions
        .map((r) => r.kind)
        .toSet();
    expect(kinds, containsAll([WmlRevisionKind.moveFrom, WmlRevisionKind.moveTo]));
    final accepted = '${directory.path}/moved-accepted.docx';
    await docApply(out, output: accepted, plan: _plan('revisionAccept'));
    expect(_texts(accepted).where((t) => t.isNotEmpty), [
      'Beta stays.',
      'Gamma stays.',
      'Alpha paragraph moves.',
      'Delta stays, edited.',
    ]);
  });

  test('diff lists structural changes beside the text', () async {
    final before = _write(directory, 'a.docx', ['Title', 'Body text.']);
    final document = WordDeserializer().readBytes(
      File(before).readAsBytesSync(),
    );
    document.paragraphs.first.properties.styleId = 'Heading1';
    final after = '${directory.path}/b.docx';
    File(after).writeAsBytesSync(WordSerializer().writeBytes(document));
    final outcome = await docDiff(before, after);
    expect(outcome.result['same'], isFalse);
    final paths = [
      for (final change in outcome.result['structure']! as List)
        (change! as Map)['path'],
    ];
    expect(paths, contains(startsWith(r'$.paragraphStyles')));
    final same = await docDiff(before, before);
    expect(same.result['same'], isTrue);
    expect(same.result['structure'], isEmpty);
  });

  test('compare marks formatting and merges several reviewers', () async {
    final before = _write(directory, 'base.docx', [
      'Intro line.',
      'Second paragraph stays.',
      'Third paragraph here.',
    ]);
    // Reviewer one makes the intro bold; reviewer two edits the third line,
    // and both rewrite the second (a conflict).
    final bold = WordDeserializer().readBytes(File(before).readAsBytesSync());
    bold.paragraphs.first.inlines.whereType<WmlRun>().first.properties.bold =
        true;
    bold.paragraphs.elementAt(1).inlines.whereType<WmlRun>().first.text =
        'Second paragraph by Ada.';
    final ada = '${directory.path}/Ada.docx';
    File(ada).writeAsBytesSync(WordSerializer().writeBytes(bold));
    final bo = _write(directory, 'Bo.docx', [
      'Intro line.',
      'Second paragraph by Bo.',
      'Third paragraph changed here.',
    ]);
    final out = '${directory.path}/merged.docx';
    final outcome = await docConsolidate(before, [ada, bo], output: out);
    final result = outcome.result;
    expect(result['formattedParagraphs'], 1);
    expect(result['authors'], ['Ada', 'Bo']);
    expect((result['conflicts']! as List).single, containsPair('kept', 'Ada'));
    final merged = WordDeserializer().readBytes(File(out).readAsBytesSync());
    expect(merged.revisions.map((r) => r.author).toSet(), {'Ada', 'Bo'});
    expect(
      merged.revisions.map((r) => r.kind),
      contains(WmlRevisionKind.runFormat),
    );
    final accepted = '${directory.path}/merged-accepted.docx';
    await docApply(out, output: accepted, plan: _plan('revisionAccept'));
    expect(_texts(accepted), [
      'Intro line.',
      'Second paragraph by Ada.',
      'Third paragraph changed here.',
    ]);
    final first = WordDeserializer()
        .readBytes(File(accepted).readAsBytesSync())
        .paragraphs
        .first;
    expect(first.inlines.whereType<WmlRun>().first.properties.bold, isTrue);
  });

  test('merge writes one file per record or one combined file', () async {
    final template = _write(directory, 'letter.docx', [
      'Dear {{name}},',
      'Your total is {{total}}.',
    ]);
    final data = '${directory.path}/data.json';
    File(data).writeAsStringSync(
      jsonEncode([
        {'name': 'Ada', 'total': 3},
        {'name': 'Bo', 'total': 5},
      ]),
    );
    final result = (await docMerge(
      template,
      data: data,
      outputDirectory: directory.path,
      nameField: 'name',
    )).result;
    final outputs = (result['outputs']! as List).cast<String>();
    expect(outputs.map((p) => p.split(RegExp(r'[\\/]')).last), [
      'Ada.docx',
      'Bo.docx',
    ]);
    expect(_texts(outputs.last), ['Dear Bo,', 'Your total is 5.']);

    final csv = '${directory.path}/data.csv';
    File(csv).writeAsStringSync('name,total\nCy,"1,5"\nDi,2\n');
    final combined = '${directory.path}/all.docx';
    await docMerge(template, data: csv, output: combined);
    expect(_texts(combined).where((t) => t.trim().isNotEmpty), [
      'Dear Cy,',
      'Your total is 1,5.',
      'Dear Di,',
      'Your total is 2.',
    ]);

    File(csv).writeAsStringSync('other\nx\n');
    expect(
      () => docMerge(template, data: csv, output: '${directory.path}/bad.docx'),
      throwsA(isA<DocException>()),
    );
  });
}

String _plan(String op) => jsonEncode({
  'version': 1,
  'name': 'resolve',
  'format': 'docx',
  'steps': [
    {'tool': 'docx.$op', 'arguments': <String, Object?>{}},
  ],
});
