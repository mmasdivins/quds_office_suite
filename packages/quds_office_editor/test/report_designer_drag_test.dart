import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

const String _xml = '''
<QudsReport name="t" pageSize="A4">
  <Settings><Margins top="10mm" bottom="10mm" left="10mm" right="10mm"/></Settings>
  <Variables><Variable name="title" value="Hello"/></Variables>
  <DataSchema>
    <Field name="customer.name" type="text"/>
    <Table name="lines">
      <Column name="code" type="text"/>
      <Column name="amount" type="number" format="n2"/>
    </Table>
    <Table name="taxes"><Column name="rate" type="number"/></Table>
  </DataSchema>
  <Bands>
    <PageHeader height="20mm"><Text name="head" x="10mm" y="5mm" width="50mm" height="6mm">Head</Text></PageHeader>
    <Section><Detail dataSource="Data.lines" height="20mm">
      <Text name="code" x="10mm" y="8mm" width="50mm" height="6mm">{{item.code}}</Text></Detail></Section>
    <Section><Detail dataSource="Data.taxes" height="20mm">
      <Text name="rate" x="10mm" y="2mm" width="50mm" height="6mm">{{item.rate}}</Text></Detail></Section>
    <PageFooter height="15mm"/>
  </Bands>
</QudsReport>''';

void main() {
  late ReportDesignerController c;

  setUp(
    () => c = ReportDesignerController.fromXml(_xml)
      ..snapToGrid = false
      ..snapToGuides = false,
  );
  tearDown(() => c.dispose());

  ReportElement named(String name) => c.template.elementNamed(name)!.$2;
  List<String?> sets() => <String?>[
    for (final ReportSection s in c.template.sections) s.detail?.dataSet,
  ];

  group('controller', () {
    test('a column prints its row, a sum, or one value', () {
      const ReportDragColumn amount = ReportDragColumn('lines', 'amount');
      final ReportTextElement row =
          c.insertItem(
                amount,
                band: ReportBandKind.detail,
                section: 0,
                left: 100,
                top: 3,
              )!
              as ReportTextElement;
      expect(row.text, '{{item.amount | n2}}');
      expect(row.align, ReportTextAlign.end);
      expect((row.x, row.y), (100, 3));
      c.undo();
      expect(c.template.findElement(row.id), isNull, reason: 'one step');
      expect(c.canUndo, isFalse);

      String text(ReportDragItem item, ReportBandKind band, [int? section]) =>
          (c.insertItem(item, band: band, section: section)!
                  as ReportTextElement)
              .text;
      expect(
        text(amount, ReportBandKind.pageFooter),
        '{{SUM(Data.lines.amount) | n2}}',
      );
      expect(
        text(const ReportDragColumn('lines', 'code'), ReportBandKind.detail, 1),
        '{{FIRST(Data.lines.code)}}',
      );
      expect(c.notice, contains('does not repeat "lines"'));
      expect(
        text(const ReportDragField('customer.name'), ReportBandKind.pageHeader),
        '{{Data.customer.name}}',
      );
      expect(
        text(const ReportDragVariable('title'), ReportBandKind.pageHeader),
        contains('Variables.title'),
      );
    });

    test('a detail band without data repeats the table of its first column', () {
      c.insertItem(const ReportDragBand(ReportBandKind.detail), position: 0);
      expect(sets(), <String?>[null, 'Data.lines', 'Data.taxes']);
      c.insertItem(
        const ReportDragColumn('taxes', 'rate'),
        band: ReportBandKind.detail,
        section: 0,
      );
      expect(sets().first, 'Data.taxes');
      expect((c.primary! as ReportTextElement).text, '{{item.rate}}');
    });

    test('a table becomes a table element, and takes more columns', () {
      final ReportTableElement e =
          c.insertItem(const ReportDragTable('lines'), position: 2)!
              as ReportTableElement;
      expect(sets(), <String?>['Data.lines', 'Data.taxes', 'Data.lines']);
      List<String?> fields() => <String?>[
        for (final ReportTableCell cell in e.cells) cell.field,
      ];
      expect(fields(), <String>['item.code', 'item.amount']);
      ReportTableElement now() =>
          c.template.findElement(e.id)!.$2 as ReportTableElement;
      c.insertItem(
        const ReportDragColumn('lines', 'code'),
        tableId: e.id,
        column: 1,
        after: true,
      );
      expect(now().columns, hasLength(3));
      expect(now().cells.last.field, 'item.code');
      expect(
        c.insertItem(const ReportDragColumn('taxes', 'rate'), tableId: e.id),
        isNull,
      );
      expect(c.notice, 'This table repeats "lines", not "taxes"');
      expect(now().columns, hasLength(3));
    });

    test('data sections change places; the other bands do not', () {
      expect(c.moveBand(ReportBandKind.detail, 1, 0), isTrue);
      expect(sets(), <String>['Data.taxes', 'Data.lines']);
      expect(c.currentBand!.dataSet, 'Data.taxes');
      expect(
        ReportDesignerController.fromXml(
          c.toXml(),
        ).template.sections.first.detail!.dataSet,
        'Data.taxes',
      );
      expect(c.moveBand(ReportBandKind.pageHeader, 0, 1), isFalse);
      expect(c.notice, contains('always prints'));

      c.addBand(ReportBandKind.groupHeader, section: 0);
      expect(c.moveBand(ReportBandKind.groupHeader, 0, 1), isTrue);
      expect(c.template.sections[0].groupHeader, isNull);
      expect(c.template.sections[1].groupHeader, isNotNull);
      c.undo();
      expect(c.template.sections[0].groupHeader, isNotNull);
    });

    test('the bands of each section are edited on their own', () {
      c.selectBand(ReportBandKind.detail, section: 1);
      c.setProperty('filter', 'item.rate > 0');
      expect(c.template.sections[1].detail!.filter, 'item.rate > 0');
      expect(c.template.sections[0].detail!.filter, isNull);
      c.removeBand(ReportBandKind.detail, section: 1);
      expect(sets(), <String>['Data.lines']);
    });
  });

  group('designer', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            child: QudsReportDesigner(
              controller: c,
              templates: const <ReportTemplateInfo>[],
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
    }

    /// Global position of [doc], in points of the design surface.
    Offset at(WidgetTester tester, Offset doc) {
      final Rect canvas = tester.getRect(find.byType(ReportDesignerCanvas));
      final double w = c.template.pageWidth * c.zoom;
      final double room = canvas.width - RenderReportDesigner.ruler;
      return canvas.topLeft +
          Offset(
            RenderReportDesigner.ruler +
                (w + 2 * RenderReportDesigner.pad < room
                    ? (room - w) / 2
                    : RenderReportDesigner.pad),
            RenderReportDesigner.ruler + RenderReportDesigner.pad,
          ) +
          doc * c.zoom;
    }

    ReportDesignSlot slot(int i) => ReportDesignLayout.of(c.template).slots[i];

    Future<TestGesture> drag(
      WidgetTester tester,
      Offset from,
      Offset to, {
      bool drop = true,
    }) async {
      final TestGesture g = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(12, 0));
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      if (drop) {
        await g.up();
        await tester.pump(const Duration(milliseconds: 500));
      }
      return g;
    }

    testWidgets('fields and bands of the panel go where they are dropped', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      final Offset target = slot(1).body.topLeft + const Offset(300, 20);
      await drag(
        tester,
        tester.getCenter(find.text('amount')),
        at(tester, target),
      );
      final ReportTextElement e = c.primary! as ReportTextElement;
      expect(e.text, '{{item.amount | n2}}');
      expect(e.x, closeTo(300, 1));
      expect(e.y, closeTo(20, 1));

      await drag(
        tester,
        tester.getCenter(find.text('Detail')),
        at(tester, slot(1).caption.topLeft + const Offset(200, 4)),
      );
      expect(sets(), <String?>[null, 'Data.lines', 'Data.taxes']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tools can be dragged, and Escape stops a drag', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      final RenderReportToolbox box = tester.renderObject(
        find.byType(ReportToolbox),
      );
      final Offset tool = box.localToGlobal(box.rectOf('tool.qr')!.center);
      final Offset target = at(
        tester,
        slot(2).body.topLeft + const Offset(250, 10),
      );
      final TestGesture g = await drag(tester, tool, target, drop: false);
      if (Platform.environment['SHOT'] case final String shot) {
        final RenderRepaintBoundary all = tester.renderObject(
          find.byType(RepaintBoundary).first,
        );
        await tester.runAsync(() async {
          final ui.Image image = await all.toImage();
          final ByteData? png = await image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          File(shot).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await g.up();
      await tester.pump();
      expect(c.canUndo, isFalse);

      await drag(tester, tool, target);
      expect(c.primary, isA<ReportBarcodeElement>());
      expect(c.template.findElement(c.primary!.id)!.$1.section, 1);
      expect(c.tool, ReportDesignTool.select);
    });

    testWidgets('elements move to a band above, several at once', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      Offset center(String name) {
        final ReportDesignLayout l = ReportDesignLayout.of(c.template);
        final (ReportDesignSlot, ReportElement) f = l.find(named(name).id)!;
        return l.elementRect(f.$1, f.$2).center;
      }

      await drag(
        tester,
        at(tester, center('rate')),
        at(tester, slot(0).body.topLeft + const Offset(300, 40)),
      );
      expect(
        c.template.elementNamed('rate')!.$1.kind,
        ReportBandKind.pageHeader,
      );
      expect(named('rate').y, closeTo(40 - named('rate').height / 2, 3));
      c.undo();
      expect(c.template.elementNamed('rate')!.$1.section, 1);
      await tester.pump(const Duration(milliseconds: 500));

      c.insertItem(
        const ReportDragColumn('taxes', 'rate'),
        band: ReportBandKind.detail,
        section: 1,
        left: 300,
        top: 30,
      );
      final String other = c.primary!.id;
      c.selectIds(<String>[named('rate').id, other]);
      await tester.pump();
      await drag(
        tester,
        // Away from the first press, which would make it a double click.
        at(tester, center('rate') + const Offset(30, 0)),
        at(tester, slot(0).body.topLeft + const Offset(100, 20)),
      );
      expect(
        c.template.elementNamed('rate')!.$1.kind,
        ReportBandKind.pageHeader,
      );
      expect(
        c.template.findElement(other)!.$1.kind,
        ReportBandKind.pageHeader,
      );
    });

    testWidgets('a child band is dropped below a band, and dragged by its '
        'caption to below another', (WidgetTester tester) async {
      await pump(tester);
      List<String> kinds() => <String>[
        for (final ReportBand b in c.template.bands) b.kind.name,
      ];
      await tester.scrollUntilVisible(
        find.text('Child'),
        60,
        scrollable: find.descendant(
          of: find.byType(ReportFieldPanel),
          matching: find.byType(Scrollable),
        ),
      );
      await drag(
        tester,
        tester.getCenter(find.text('Child')),
        at(tester, slot(1).body.center),
      );
      expect(kinds(), <String>[
        'pageHeader', 'detail', 'child', 'detail', 'pageFooter', //
      ]);
      await drag(
        tester,
        at(tester, slot(2).caption.center),
        at(tester, slot(0).body.center),
      );
      expect(kinds(), <String>[
        'pageHeader', 'child', 'detail', 'detail', 'pageFooter', //
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a band is dragged by its caption', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await drag(
        tester,
        at(tester, slot(2).caption.center),
        at(tester, slot(1).caption.center),
      );
      expect(sets(), <String>['Data.taxes', 'Data.lines']);
    });

    testWidgets('a field of the data explorer opens the canvas', (
      WidgetTester tester,
    ) async {
      c.mode = ReportDesignMode.data;
      await pump(tester);
      final RenderReportDataExplorer explorer = tester.renderObject(
        find.byType(ReportDataExplorer),
      );
      final Offset row = explorer.localToGlobal(
        explorer.sidebarRect('lines')!.center + const Offset(20, 30),
      );
      final TestGesture g = await tester.startGesture(
        row,
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(c.mode, ReportDesignMode.design);
      await g.moveTo(
        at(tester, slot(1).body.topLeft + const Offset(300, 5)),
      );
      await g.up();
      await tester.pump();
      expect((c.primary! as ReportTextElement).text, '{{item.code}}');
      expect(tester.takeException(), isNull);
    });
  });
}
