import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_pdf_outline_presentation.dart';

void main() {
  test('authored branch expansion survives renaming', () {
    final child = PdfOutlineNode(title: 'Child');
    final group = PdfOutlineNode(
      title: 'Closed',
      isOpen: false,
      sourceDictionary: PdfCosDict({}),
      children: [child],
    );
    final doc = Object();
    final view = StudioPdfOutlinePresentation()
      ..attach(doc, PdfOutlineNode(title: '', children: [group]))
      ..toggle(group);
    final renamed = group.copyWith(title: 'Renamed');
    view.attach(doc, PdfOutlineNode(title: '', children: [renamed]));
    expect(view.isOpen(renamed), isTrue);
    expect(view.rows.map((row) => row.node), [renamed, child]);
  });

  test('search indexes page labels and exposes one actionable match', () {
    final document = PdfDocument();
    for (final label in ['Overview', 'Résumé']) {
      document.addPage(
        PdfPage(
          width: 200,
          height: 300,
          label: label,
          content: PdfCanvas(200, 300).toStream(),
        ),
      );
    }
    final file = PdfFile.open(document.save());
    final child = PdfOutlineNode(title: 'Related document', pageIndex: 1);
    final group = PdfOutlineNode(title: 'Group', children: [child]);
    final root = PdfOutlineNode(title: '', children: [group]);
    final view = StudioPdfOutlinePresentation()
      ..attach(file, root)
      ..setQuery('résumé');
    expect(view.rows.map((row) => row.node), [group, child]);
    expect(view.singleMatchingTarget, same(child));
    file.replacePageLabelRanges([
      const PdfPageLabelRange(
        pageIndex: 1,
        prefix: 'Annex',
        style: PdfPageLabelStyle.prefixOnly,
      ),
    ]);
    view.attach(file, root);
    expect(view.rows, isEmpty);
    view.setQuery('٢');
    expect(view.singleMatchingTarget, same(child));
  });

  test('search finds titles however they are marked', () {
    final nodes = [
      PdfOutlineNode(title: 'בְּרֵאשִׁית'),
      PdfOutlineNode(title: 'Περὶ λόγου'),
      PdfOutlineNode(title: 'كِتَاب'),
    ];
    final view = StudioPdfOutlinePresentation()
      ..attach(Object(), PdfOutlineNode(title: '', children: nodes));
    for (final (i, query) in ['בראשית', 'ΛΟΓΟΥ', 'كتاب'].indexed) {
      view.setQuery(query);
      expect(view.rows.single.node, same(nodes[i]));
    }
  });

  test(
    'search finds a descendant of a closed branch and retains its ancestry',
    () {
      final child = PdfOutlineNode(title: 'Invoice appendix');
      final group = PdfOutlineNode(
        title: 'Supporting material',
        isOpen: false,
        children: [child],
      );
      final other = PdfOutlineNode(title: 'Overview');
      final state = StudioPdfOutlinePresentation()
        ..attach(Object(), PdfOutlineNode(title: '', children: [group, other]));
      expect(state.rows.map((row) => row.node), [group, other]);
      final cached = state.rows;
      expect(state.rows, same(cached));

      state
        ..setSearchOpen(true)
        ..setQuery('  APPENDIX  ');
      expect(state.rows, [(node: group, depth: 0), (node: child, depth: 1)]);
      expect(state.isOpen(group), isFalse);

      state.setSearchOpen(false);
      expect(state.rows.map((row) => row.node), [group, other]);
    },
  );

  test(
    'outline replacement preserves edit-session expansion on surviving nodes',
    () {
      final child = PdfOutlineNode(title: 'Child');
      final group = PdfOutlineNode(
        title: 'Closed',
        isOpen: false,
        children: [child],
      );
      final doc = Object();
      final state = StudioPdfOutlinePresentation()
        ..attach(doc, PdfOutlineNode(title: '', children: [group]))
        ..reveal(child);
      expect(state.isOpen(group), isTrue);
      final addition = PdfOutlineNode(title: 'Addition');
      state.attach(doc, PdfOutlineNode(title: '', children: [group, addition]));
      expect(state.rows.map((row) => row.node), [group, child, addition]);
      state
        ..setSearchOpen(true)
        ..setQuery('addition')
        ..attach(Object(), PdfOutlineNode(title: '', children: [group]));
      expect(state.searchOpen, isFalse);
      expect(state.filtering, isFalse);
      expect(state.rows.map((row) => row.node), [group]);
    },
  );
}
