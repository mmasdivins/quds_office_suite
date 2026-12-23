import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// ExcelLLMAddin steering tasks, as `excel-steer` and `run_steering` use them.
final _calcSum = jsonEncode({
  'name': '03-calc-sum',
  'recalc': true,
  'ops': [
    {'op': 'set_value', 'ref': 'A1', 'value': 'Qty'},
    {'op': 'set_value', 'ref': 'A2', 'value': 2},
    {'op': 'set_value', 'ref': 'B2', 'value': 3.5},
    {'op': 'set_value', 'ref': 'A3', 'value': 4},
    {'op': 'set_value', 'ref': 'B3', 'value': 1.25},
    {'op': 'format', 'range': 'C2:D5', 'number_format': '#,##0.00'},
    {'op': 'set_formula', 'range': 'C2:C3', 'formula': '=A2*B2'},
    {'op': 'set_formula', 'range': 'D4', 'formula': '=SUM(C2:C3)'},
    {
      'op': 'format',
      'range': 'A1',
      'bold': true,
      'fill': '#FFEB9C',
      'align': 'center',
    },
    {'op': 'merge', 'range': 'E1:F2', 'center': true},
    {'op': 'column_width', 'col': 'B', 'width': 24},
    {'op': 'row_height', 'row': 1, 'height': 30},
    {'op': 'add_sheet', 'name': 'Extra'},
    {'op': 'rename_sheet', 'from': 'Extra', 'to': 'Notes2'},
    {'op': 'recalculate'},
    {'op': 'assert', 'ref': 'C2', 'equals': 7},
    {'op': 'assert', 'ref': 'D4', 'equals': 12},
  ],
});

void main() {
  late Directory directory;
  late String book;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('doc-steer-');
    book = '${directory.path}/book.xlsx';
    File(book).writeAsBytesSync(sampleXlsx());
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('a steering task runs as a plan and its assertions pass', () async {
    final output = '${directory.path}/out.xlsx';
    final valid = (await docValidate(book, plan: _calcSum)).result;
    expect(valid['valid'], isTrue);
    final result = (await docApply(
      book,
      output: output,
      plan: _calcSum,
    )).result;
    expect(result['assertions'], 2);
    final text = (await docExtract(output)).result['text']! as String;
    expect(text, contains('## Notes2'));
    expect(text, contains('7.00'));
    expect(text, contains('12.00'));
  });

  test('a failing assertion writes nothing', () async {
    final output = '${directory.path}/bad.xlsx';
    final task = jsonEncode({
      'ops': [
        {'op': 'set_value', 'ref': 'A1', 'value': 5},
        {'op': 'assert', 'ref': 'A1', 'equals': 6},
      ],
    });
    await expectLater(
      docApply(book, output: output, plan: task),
      throwsA(
        isA<DocException>()
            .having((e) => e.code, 'code', DocErrorCode.operationInvalid)
            .having((e) => e.detail?['assertions'], 'detail', isNotEmpty),
      ),
    );
    expect(File(output).existsSync(), isFalse);
  });

  test('unknown steering ops are refused with their index', () async {
    final task = jsonEncode({
      'ops': [
        {'op': 'explode'},
      ],
    });
    await expectLater(
      docValidate(book, plan: task),
      throwsA(isA<DocException>().having((e) => e.step, 'step', 0)),
    );
  });
}
