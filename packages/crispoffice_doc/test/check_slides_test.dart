import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('doc-slides-'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('check finds slide layout problems and suggests fixes', () async {
    final deck = '${directory.path}/deck.pptx';
    File(deck).writeAsBytesSync(sampleDeck(1));
    final clean = (await docCheck(deck)).result;
    expect(clean['kind'], 'pptx');
    expect(
      (clean['issues']! as List).where(
        (i) => (i! as Map)['code'] != 'no_title',
      ),
      isEmpty,
    );

    final broken = '${directory.path}/broken.pptx';
    await docApply(
      deck,
      output: broken,
      plan: jsonEncode({
        'version': 1,
        'name': 'break',
        'format': 'pptx',
        'steps': [
          {
            'tool': 'pptx.shapeText',
            'arguments': {
              'slide': 0,
              'shape': 1,
              'text': List.filled(60, 'A long sentence of words.').join(' '),
            },
          },
          {
            'tool': 'pptx.shapeFormat',
            'arguments': {'slide': 0, 'shape': 1, 'size': 32},
          },
          {
            'tool': 'pptx.shapeGeometry',
            'arguments': {'slide': 0, 'shape': 0, 'x': 600, 'y': 40},
          },
        ],
      }),
    );
    final issues = ((await docCheck(broken)).result['issues']! as List)
        .cast<Map<String, Object?>>();
    final codes = issues.map((i) => i['code']).toSet();
    expect(codes, containsAll(['off_slide', 'text_overflow']));
    final overflow = issues.firstWhere((i) => i['code'] == 'text_overflow');
    expect((overflow['fix']! as Map)['tool'], 'pptx.shapeFormat');
  });

  test('check reports broken packages', () async {
    final package = OpcPackage.openBytes(sampleDocx());
    package
        .relationshipsFor('/word/document.xml')
        .add(type: RelationshipTypes.image, target: 'media/missing.png');
    package.createPart(
      '/word/extra.xml',
      'application/xml',
      utf8.encode('<broken><x></broken>'),
    );
    final path = '${directory.path}/broken.docx';
    File(path).writeAsBytesSync(package.save());
    final codes = ((await docCheck(path)).result['issues']! as List)
        .map((i) => (i! as Map)['code'])
        .toSet();
    expect(codes, containsAll(['missing_part', 'malformed_xml']));
    final clean = '${directory.path}/clean.docx';
    File(clean).writeAsBytesSync(sampleDocx());
    final ok = ((await docCheck(clean)).result['issues']! as List).map(
      (i) => (i! as Map)['code'],
    );
    expect(ok, isNot(contains('missing_part')));
    expect(ok, isNot(contains('malformed_xml')));
  });

  test('operations accept paragraph anchors from inspect', () async {
    final path = '${directory.path}/doc.docx';
    File(path).writeAsBytesSync(sampleDocx());
    final paragraphs =
        ((await docInspect(path)).result['document']! as Map)['paragraphs']!
            as List;
    final last = paragraphs.last! as Map;
    final out = '${directory.path}/out.docx';
    await docApply(
      path,
      output: out,
      plan: jsonEncode({
        'version': 1,
        'name': 'anchors',
        'format': 'docx',
        'steps': [
          // Inserting first shifts indexes; the anchor still finds the target.
          {
            'tool': 'docx.paragraphInsert',
            'arguments': {'section': 0, 'index': 0, 'text': 'New first'},
          },
          {
            'tool': 'docx.replaceText',
            'arguments': {'paragraph': last['anchor'], 'text': 'Changed last'},
          },
        ],
      }),
    );
    final texts =
        ((await docInspect(out)).result['document']! as Map)['paragraphs']!
            as List;
    expect((texts.first! as Map)['text'], 'New first');
    expect((texts.last! as Map)['text'], 'Changed last');
    await expectLater(
      docApply(
        path,
        output: '${directory.path}/bad.docx',
        plan: jsonEncode({
          'version': 1,
          'name': 'stale',
          'format': 'docx',
          'steps': [
            {
              'tool': 'docx.replaceText',
              'arguments': {'paragraph': 'p:00000000', 'text': 'x'},
            },
          ],
        }),
      ),
      throwsA(isA<DocException>()),
    );
  });
}
