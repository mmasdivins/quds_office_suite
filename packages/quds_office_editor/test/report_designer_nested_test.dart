import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

// ignore: avoid_relative_lib_imports
import '../../quds_office_engine/test/support/word_report_fixture.dart';

Uint8List docx(String text) => wordDocx(wordParagraph(text));

void main() {
  late ReportDesignerController c;

  Map<String, Object?> data({Object? notes}) => <String, Object?>{
    'company': 'ACME',
    'orders': <Object?>[
      <String, Object?>{'id': 1, 'lines': <Object?>[], 'notes': notes},
      <String, Object?>{
        'id': 2,
        'notes': notes,
        'lines': <Object?>[
          <String, Object?>{'ref': 'A', 'qty': 2},
          <String, Object?>{'ref': 'B', 'qty': 3},
        ],
      },
    ],
  };

  ReportDesignerController open({Object? notes, String bands = ''}) =>
      ReportDesignerController.fromXml(
        '<QudsReport name="t" pageSize="A4"><Bands>'
        '${bands.isEmpty ? '<Detail dataSet="Data.orders" height="10mm"><Text name="id" x="0" y="0" width="20mm" height="6mm">{{item.id}}</Text></Detail>' : bands}'
        '</Bands></QudsReport>',
        sampleData: data(notes: notes),
      )
        ..snapToGrid = false
        ..snapToGuides = false;

  setUp(() => c = open());
  tearDown(() => c.dispose());

  ReportBand detail(int section) =>
      c.template.bandIn(ReportBandKind.detail, section)!;
  List<(String?, int)> lists() => <(String?, int)>[
    for (final ReportSection s in c.template.sections)
      (s.detail!.dataSet, s.detail!.level),
  ];
  void set(String key, String value) => c.setProperty(key, value);

  group('lists inside lists', () {
    test('the list of each row is offered as a table of its own', () {
      final ReportDataTableView lines = c.dataOutline.firstWhere(
        (ReportDataTableView t) => t.name == 'orders.lines',
      );
      expect(
        lines.columns.map((ReportDataColumnView x) => x.name),
        <String>['ref', 'qty'],
      );
      expect(lines.rows, hasLength(2));
    });

    test('dropped on the report it prints inside its rows, in one step', () {
      final ReportElement e = c.insertItem(
        const ReportDragTable('orders.lines'),
        band: ReportBandKind.detail,
        section: 0,
      )!;
      expect(lists(), <(String?, int)>[
        ('Data.orders', 0),
        ('item.lines', 1),
      ]);
      expect((e as ReportTableElement).cells.first.field, 'item.ref');
      expect(
        c.previewLayout!.warnings.where((String w) => !w.startsWith('No font')),
        isEmpty,
      );
      final List<String> texts = <String>[
        for (final ReportPrimitive p
            in c.previewLayout!.pages.single.primitives)
          if (p is ReportTextPrimitive) p.text,
      ];
      expect(texts, <String>['1', '2', 'ref', 'qty', 'A', '2', 'B', '3']);
      c.undo();
      expect(lists(), hasLength(1));
      expect(c.canUndo, isFalse);
    });

    test('columns of its rows and of the outer ones get the right name', () {
      final ReportBand inner = c.addDetailInside(0, dataSet: 'item.lines');
      String drop(String table, String column, int section) =>
          (c.insertItem(
                    ReportDragColumn(table, column),
                    band: ReportBandKind.detail,
                    section: section,
                  )!
                  as ReportTextElement)
              .text;
      expect(drop('orders.lines', 'ref', inner.section), '{{item.ref}}');
      expect(drop('orders', 'id', inner.section), '{{Parent.id}}');
      expect(drop('orders.lines', 'qty', 0), '{{SUM(item.lines.qty)}}');
      expect(drop('orders', 'id', 0), '{{item.id}}');
    });

    test('an empty list inside takes the table of its first column', () {
      final ReportBand inner = c.addDetailInside(0);
      c.insertItem(
        const ReportDragColumn('orders.lines', 'ref'),
        band: ReportBandKind.detail,
        section: inner.section,
      );
      expect(inner.dataSet, 'item.lines');
    });

    test('"Prints inside" shows the lists above and moves the band', () {
      c
        ..addSection()
        ..addSection();
      ReportProperty? level() => c.properties
          .where((ReportProperty p) => p.key == 'level')
          .firstOrNull;
      c.selectBand(ReportBandKind.detail, section: 0);
      expect(level(), isNull);
      c.selectBand(ReportBandKind.detail, section: 1);
      expect(level()!.options, <String>['—', '1. orders']);
      set('level', '1. orders');
      set('dataSet', 'item.lines');
      expect(detail(1).level, 1);
      c.selectBand(ReportBandKind.detail, section: 2);
      expect(level()!.options, <String>['—', '1. orders', '2. orders.lines']);
      set('level', '2. orders.lines');
      expect(detail(2).level, 2);
      c.selectBand(ReportBandKind.detail, section: 1);
      set('level', '—');
      expect(<int>[detail(1).level, detail(2).level], <int>[0, 1]);
    });

    test('a list moves with those inside it, and never splits others', () {
      c.addDetailInside(0, dataSet: 'item.lines');
      c.addSection();
      detail(2).dataSet = 'Data.other';
      expect(c.moveBand(ReportBandKind.detail, 2, 1), isFalse);
      expect(c.moveBand(ReportBandKind.detail, 0, 1), isFalse);
      expect(c.moveBand(ReportBandKind.detail, 0, 3), isTrue);
      expect(lists(), <(String?, int)>[
        ('Data.other', 0),
        ('Data.orders', 0),
        ('item.lines', 1),
      ]);
      c.undo();
      expect(c.moveBand(ReportBandKind.detail, 2, 0), isTrue);
      expect(lists().map(((String?, int) l) => l.$2), <int>[0, 0, 1]);
    });

    test('removing the outer list does not put the inner one in another', () {
      c.addSection();
      detail(1).dataSet = 'Data.b';
      final ReportBand inner = c.addDetailInside(1, dataSet: 'x');
      c.removeBand(ReportBandKind.detail, section: 1);
      expect(inner.level, 0);
    });

    test('a second list inside goes after the first', () {
      c.addSection();
      detail(1).dataSet = 'Data.last';
      c
        ..addDetailInside(0, dataSet: 'item.a')
        ..addDetailInside(0, dataSet: 'item.b');
      expect(lists(), <(String?, int)>[
        ('Data.orders', 0),
        ('item.a', 1),
        ('item.b', 1),
        ('Data.last', 0),
      ]);
    });
  });

  group('subreports', () {
    ReportSubreportElement add() {
      final ReportSubreportElement e =
          c.insertItem(
                const ReportDragTool(ReportDesignTool.subreport),
                band: ReportBandKind.detail,
                section: 0,
                left: 60,
                top: 0,
              )!
              as ReportSubreportElement;
      set('dataSet', 'item.lines');
      return e;
    }

    test('open empty, see their data, and are saved as they change', () {
      final ReportSubreportElement e = add();
      expect(e.templateName, 'subreport1');
      expect(c.openSubreport(e.id), isTrue);
      final ReportDesignerController inner = c.subreport!;
      expect(c.template.subreports, isEmpty, reason: 'nothing changed yet');
      expect(inner.template.pageWidth, closeTo(e.width, 0.1));
      expect(
        inner.dataOutline.map((ReportDataTableView t) => t.name),
        contains('items'),
      );
      // The first order has no lines: the second is the one that shows.
      expect((inner.mockData['Parent']! as Map<String, Object?>)['id'], 2);
      inner.insertItem(
        const ReportDragColumn('items', 'ref'),
        band: ReportBandKind.detail,
        section: 0,
      );
      expect(c.template.subreports['subreport1'], contains('{{item.ref}}'));
      expect(
        ReportPackage.decode(c.toPackage()).subreports.keys,
        <String>['subreport1'],
      );
      c.closeSubreport();
      expect(c.subreport, isNull);
      final List<String> texts = <String>[
        for (final ReportPrimitive p
            in c.previewLayout!.pages.single.primitives)
          if (p is ReportTextPrimitive) p.text,
      ];
      expect(texts, <String>['1', '2', 'A', 'B']);

      // What was done inside is one step here.
      c.undo();
      expect(c.template.subreports, isEmpty);
      c.redo();
      expect(c.template.subreports, hasLength(1));
      expect(add().templateName, 'subreport2');
    });

    test('open again with their content, also one inside another', () {
      final ReportSubreportElement e = add();
      c.openSubreport(e.id);
      final ReportElement deep = c.subreport!.insertItem(
        const ReportDragTool(ReportDesignTool.subreport),
        band: ReportBandKind.detail,
        section: 0,
      )!;
      c.subreport!.openSubreport(deep.id);
      c.subreport!.subreport!.addElement(
        ReportDesignTool.text,
        ReportBandKind.detail,
        const ReportRect(0, 0, 0, 0),
      );
      expect(c.template.subreports.keys, hasLength(2));
      c.closeSubreport();
      c.openSubreport(e.id);
      expect(c.subreport!.template.findElement(deep.id), isNull);
      expect(
        c.subreport!.template.allElements.single.$2,
        isA<ReportSubreportElement>(),
      );
      c.loadXml('<QudsReport><Bands><Detail height="5mm"/></Bands></QudsReport>');
      expect(c.subreport, isNull);
    });

    testWidgets('open with a double click, and close with the way back', (
      WidgetTester tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1500, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ReportSubreportElement e = add();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QudsReportDesigner(
              controller: c,
              strings: ReportDesignerStrings.english,
              templates: const <ReportTemplateInfo>[],
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      final ReportDesignLayout l = ReportDesignLayout.of(c.template);
      final (ReportDesignSlot, ReportElement) f = l.find(e.id)!;
      final Rect canvas = tester.getRect(find.byType(ReportDesignerCanvas));
      final double w = c.template.pageWidth * c.zoom;
      final double room = canvas.width - RenderReportDesigner.ruler;
      final Offset at =
          canvas.topLeft +
          Offset(
            RenderReportDesigner.ruler +
                (w + 2 * RenderReportDesigner.pad < room
                    ? (room - w) / 2
                    : RenderReportDesigner.pad),
            RenderReportDesigner.ruler + RenderReportDesigner.pad,
          ) +
          l.elementRect(f.$1, f.$2).center * c.zoom;
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(c.subreport, isNotNull);
      expect(find.byType(QudsReportDesigner), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.textContaining('Back to the report'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.subreport, isNull);
      expect(find.byType(QudsReportDesigner), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Rich Text', () {
    test('a field with documents gets one, and prints them', () {
      c.dispose();
      c = open(notes: docx('Fragile'));
      final ReportWordElement e =
          c.insertItem(
                const ReportDragColumn('orders', 'notes'),
                band: ReportBandKind.detail,
                section: 0,
                left: 200,
                top: 20,
              )!
              as ReportWordElement;
      expect(e.source, '{{item.notes}}');
      expect(e.name, startsWith('richText'));
      expect(e.canShrink, isTrue);
      expect(
        c.previewLayout!.warnings.where((String w) => !w.startsWith('No font')),
        isEmpty,
      );
      expect(
        c.previewLayout!.pages.single.primitives
            .whereType<ReportTextPrimitive>()
            .where((ReportTextPrimitive p) => p.text == 'Fragile'),
        hasLength(2),
      );
    });

    test('the tool finds that field, or offers the text fields', () {
      ReportWordElement add() =>
          c.insertItem(
                const ReportDragTool(ReportDesignTool.richText),
                band: ReportBandKind.detail,
                section: 0,
              )!
              as ReportWordElement;
      expect(add().source, isEmpty);
      final ReportProperty source = c.properties.firstWhere(
        (ReportProperty p) => p.key == 'source',
      );
      expect(source.group, 'Rich Text');
      expect(source.presets, contains('{{Data.company}}'));
      c.dispose();
      c = open(notes: base64.encode(docx('Fragile')));
      expect(add().source, '{{item.notes}}');
    });

    test('a field dropped on it is what it prints', () {
      final ReportElement e = c.insertItem(
        const ReportDragTool(ReportDesignTool.richText),
        band: ReportBandKind.detail,
        section: 0,
      )!;
      final int elements = c.template.allElements.length;
      final ReportElement? same = c.insertItem(
        const ReportDragField('company'),
        richTextId: e.id,
      );
      expect((same! as ReportWordElement).source, '{{Data.company}}');
      expect(c.template.allElements, hasLength(elements));
      // Plain text prints too.
      expect(
        c.previewLayout!.warnings.where((String w) => !w.startsWith('No font')),
        isEmpty,
      );
      expect(
        c.previewLayout!.pages.single.primitives
            .whereType<ReportTextPrimitive>()
            .where((ReportTextPrimitive p) => p.text == 'ACME'),
        hasLength(2),
      );
    });
  });
}
