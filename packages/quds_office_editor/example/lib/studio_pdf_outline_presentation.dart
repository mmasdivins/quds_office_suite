import 'package:quds_office_editor/quds_office_editor.dart';

typedef StudioPdfOutlineRow = ({PdfOutlineNode node, int depth});

/// View-only outline expansion and filtering. Edits can replace the outline
/// root without resetting the search or the expansion of surviving nodes.
class StudioPdfOutlinePresentation {
  Object? _document;
  PdfOutlineNode? _root;
  final _expansion = Map<Object, bool>.identity();
  List<PdfPageLabelRange>? _pageLabels;
  bool? _allOpen;
  List<StudioPdfOutlineRow>? _rows;
  String _query = '';
  bool _searchOpen = false;

  bool get searchOpen => _searchOpen;
  String get query => _query;
  bool get filtering => _query.trim().isNotEmpty;

  void attach(Object? document, PdfOutlineNode? root) {
    if (!identical(_document, document)) {
      _document = document;
      _expansion.clear();
      _allOpen = null;
      _query = '';
      _searchOpen = false;
      _rows = null;
    }
    final labels = document is PdfFile ? document.pageLabelRanges : null;
    if (!identical(_pageLabels, labels)) {
      _pageLabels = labels;
      _rows = null;
    }
    if (!identical(_root, root)) {
      _root = root;
      _rows = null;
      if (_expansion.isNotEmpty) {
        final surviving = Set<Object>.identity();
        void retain(PdfOutlineNode node) {
          surviving.add(_key(node));
          for (final child in node.children) {
            retain(child);
          }
        }

        if (root != null) retain(root);
        _expansion.removeWhere((key, _) => !surviving.contains(key));
      }
    }
  }

  Object _key(PdfOutlineNode node) => node.sourceDictionary ?? node;

  void setSearchOpen(bool value) {
    _searchOpen = value;
    if (!value) setQuery('');
  }

  void setQuery(String value) {
    if (_query == value) return;
    _query = value;
    _rows = null;
  }

  bool isOpen(PdfOutlineNode node) =>
      _expansion[_key(node)] ?? _allOpen ?? node.isOpen;

  void toggle(PdfOutlineNode node) {
    final next = !isOpen(node);
    final key = _key(node);
    if (next == (_allOpen ?? node.isOpen)) {
      _expansion.remove(key);
    } else {
      _expansion[key] = next;
    }
    _rows = null;
  }

  void setAllOpen(bool value) {
    _allOpen = value;
    _expansion.clear();
    _rows = null;
  }

  bool _matches(PdfOutlineNode node, String needle) {
    if (OfficeFind.contains(node.title, needle)) return true;
    final page = node.destination?.pageIndex ?? node.pageIndex;
    if (page == null) return false;
    final file = _document;
    return file is PdfFile &&
        page >= 0 &&
        page < file.pageCount &&
        (file.pageAt(page).label.toLowerCase().contains(needle) ||
            file.resolvePageLabel(needle, physical: true) == page);
  }

  /// The single actionable search hit, for keyboard activation.
  PdfOutlineNode? get singleMatchingTarget {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return null;
    PdfOutlineNode? target;
    for (final row in rows) {
      final node = row.node;
      if (node.pageIndex == null &&
          node.destination == null &&
          node.uri == null) {
        continue;
      }
      if (!_matches(node, needle)) continue;
      if (target != null) return null;
      target = node;
    }
    return target;
  }

  void reveal(PdfOutlineNode target) {
    bool visit(PdfOutlineNode node) {
      if (identical(node, target)) return true;
      if (!node.children.any(visit)) return false;
      if (!identical(node, _root) && !isOpen(node)) toggle(node);
      return true;
    }

    if (_root case final root?) visit(root);
  }

  List<StudioPdfOutlineRow> get rows {
    if (_rows case final cached?) return cached;
    final rows = <StudioPdfOutlineRow>[];
    final needle = _query.trim().toLowerCase();
    bool collect(PdfOutlineNode node, int depth) {
      rows.add((node: node, depth: depth));
      if (needle.isEmpty) {
        if (isOpen(node)) {
          for (final child in node.children) {
            collect(child, depth + 1);
          }
        }
        return true;
      }

      var show = _matches(node, needle);
      for (final child in node.children) {
        if (collect(child, depth + 1)) show = true;
      }
      if (!show) rows.removeLast();
      return show;
    }

    for (final child in _root?.children ?? const <PdfOutlineNode>[]) {
      collect(child, 0);
    }
    return _rows = rows;
  }
}
