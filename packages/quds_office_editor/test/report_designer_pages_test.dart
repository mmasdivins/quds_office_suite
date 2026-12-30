import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_reports.dart';

ReportDesignerController open([String extra = '']) => ReportDesignerController(
  template: QudsReportXmlParser()
      .parse(
        '<QudsReport name="offer" pageSize="A4">$extra<Bands>'
        '<Detail height="10mm"><Text x="0" y="0" width="50mm" height="6mm">first {{code}}</Text></Detail>'
        '</Bands></QudsReport>',
      )
      .template,
  sampleData: const <String, Object?>{'code': 'C1'},
);

List<String> texts(ReportDesignerController c) => <String>[
  for (final ReportPageLayout p in c.previewLayout!.pages)
    p.primitives
        .whereType<ReportTextPrimitive>()
        .map((ReportTextPrimitive t) => t.text)
        .join('|'),
];

void write(ReportDesignerController page, String text) =>
    (page.addElement(
                  ReportDesignTool.text,
                  ReportBandKind.detail,
                  const ReportRect(30, 5, 200, 20),
                )!
                as ReportTextElement)
            .text =
        text;

void main() {
  test('a page is added, designed and previewed with the whole report', () {
    final ReportDesignerController c = open(
      '<Settings><Colors primary="#112233"/></Settings>'
      '<Variables><Var name="v" value="x"/></Variables>',
    );
    expect(c.addPage(), 'Page2');
    expect(c.openedPage, 'Page2');
    final ReportDesignerController page = c.subreport!;
    expect(page.isDesignPage, isTrue);
    expect(page.template.colors, containsPair('primary', '#112233'));
    write(page, 'second {{code}} {{Variables.v}}');
    page
      ..setProperty('height', '20')
      ..select(null)
      ..setProperty('pageSize', 'A5')
      ..setProperty('orientation', 'landscape');
    expect(texts(page), <String>['first C1', 'second C1 x']);
    final ReportDocumentLayout out = c.previewLayout!;
    expect(out.heightOf(out.pages[1]), lessThan(out.widthOf(out.pages[1])));

    // What belongs to the report is not in the file of the page.
    final String xml = c.template.subreports['Page2']!;
    expect(xml, isNot(contains('<Var')));
    expect(xml, isNot(contains('112233')));

    final ReportDesignerController again = ReportDesignerController()
      ..loadPackage(c.toPackage());
    expect(again.template.pages, <String>['Page2']);
    expect(again.openPage('Page2'), isTrue);
    expect(again.subreport!.template.allElements, hasLength(1));
    expect(again.openPage('nothing'), isFalse);
  });

  test('variables, colors and scripts of a page are those of the report', () {
    final ReportDesignerController c = open()..addPage();
    c.subreport!
      ..select(null)
      ..setProperty('color+', 'accent=#445566')
      ..setProperty('script', 'var n = 1')
      ..setProperty('resetPageNumbers', 'true')
      ..setProperty('visibleWhen', 'n = 1');
    expect(c.template.colors, containsPair('accent', '#445566'));
    expect(c.template.script, 'var n = 1');
    expect(c.template.resetPageNumbers, isFalse);
    expect(c.previewLayout!.pages, hasLength(2));
    c.subreport!.setProperty('visibleWhen', 'n = 2');
    expect(c.previewLayout!.pages, hasLength(1));
  });

  test('pages are renamed, duplicated, moved, removed and undone', () {
    final ReportDesignerController c = open()..addPage();
    c.subreport!
      ..select(null)
      ..setProperty('name', 'labels');
    expect(c.openedPage, 'labels');
    expect(c.template.pages, <String>['labels']);
    expect(c.template.subreports.keys, <String>['labels']);
    c.subreport!.setProperty('name', 'no spaces');
    expect(c.template.pages, <String>['labels']);
    write(c.subreport!, 'x');
    c.subreport!.setProperty('height', '20');
    expect(c.addPage(duplicate: true), 'Page2');
    expect(c.subreport!.template.allElements, hasLength(1));
    expect(c.template.pages, <String>['labels', 'Page2']);
    c.movePage('Page2', -1);
    expect(c.template.pages, <String>['Page2', 'labels']);
    c.removePage('Page2');
    expect(c.openedPage, isNull);
    expect(c.template.pages, <String>['labels']);
    c.undo();
    expect(c.template.pages, <String>['Page2', 'labels']);
    expect(c.openPage('Page2'), isTrue);
  });

  test('a problem in another page opens it', () {
    final ReportDesignerController c = open()..addPage();
    write(c.subreport!, '{{nothing(1)}}');
    c.subreport!.setProperty('height', '20');
    c.openPage(null);
    final ReportDiagnostic d = c.validate().firstWhere(
      (ReportDiagnostic d) => d.path == 'Pages/Page2',
    );
    expect(c.revealDiagnostic(d), isTrue);
    expect(c.openedPage, 'Page2');
  });

  testWidgets('the tabs change the page, and the preview has every size', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ReportDesignerController c = open();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(1400, 900)),
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => QudsReportDesigner(
                  controller: c,
                  loadBundledFonts: false,
                  templates: const <ReportTemplateInfo>[],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Page 1'), findsNothing);
    c.addPage();
    await tester.pump();
    expect(find.text('Page 1'), findsOneWidget);
    await tester.tap(find.text('Page 1'));
    await tester.pump();
    expect(c.openedPage, isNull);
    await tester.tap(find.byKey(const ValueKey<String>('page Page2')));
    await tester.pump();
    expect(c.openedPage, 'Page2');
    await tester.tap(find.byKey(const ValueKey<String>('Add page')));
    await tester.pump();
    expect(c.template.pages, <String>['Page2', 'Page3']);
    c.subreport!
      ..setProperty('orientation', 'landscape')
      ..mode = ReportDesignMode.preview;
    await tester.pump();
    final RenderReportPreview preview = tester.renderObject(
      find.byType(ReportPreviewSurface),
    );
    preview.showPage(3);
    await tester.pump();
    expect(preview.currentPage, 3);
    expect(tester.takeException(), isNull);
    // The system says late which fonts it has.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  });
}
