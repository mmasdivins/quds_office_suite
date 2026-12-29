import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_marker_review.dart' show studioDirectionOf;
import 'studio_strings.dart';

/// Word-style Navigation / Find & Replace pane driven only by [OfficeController].
class StudioFindPane extends StatefulWidget {
  const StudioFindPane({
    super.key,
    required this.controller,
    required this.strings,
    required this.accent,
    required this.replaceMode,
    required this.onReplaceMode,
    required this.onClose,
  });

  final OfficeController controller;
  final StudioStrings strings;
  final Color accent;
  final bool replaceMode;
  final ValueChanged<bool> onReplaceMode;
  final VoidCallback onClose;

  @override
  State<StudioFindPane> createState() => _StudioFindPaneState();
}

class _StudioFindPaneState extends State<StudioFindPane> {
  bool get _arabic => widget.strings.language == StudioLanguage.ar;

  String _t(String en, String de, String ar) =>
      widget.strings.choose(en, de, ar);

  late final TextEditingController _query;
  late final TextEditingController _replace;
  final FocusNode _queryFocus = FocusNode();
  Timer? _debounce;
  var _matchCase = false;
  var _matchMarks = false;
  var _wholeWord = false;
  var _wildcards = false;
  var _inFormulas = false;

  /// How many were replaced, until something else is looked for.
  int? _replaced;
  var _more = false;

  OfficeController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: _c.findSession.options?.query ?? '');
    _replace = TextEditingController(
      text: _c.findSession.options?.replaceWith ?? '',
    );
    _matchCase = _c.findSession.options?.matchCase ?? false;
    _matchMarks = _c.findSession.options?.matchMarks ?? false;
    _wholeWord = _c.findSession.options?.wholeWord ?? false;
    _wildcards = _c.findSession.options?.wildcards ?? false;
    _inFormulas = _c.findSession.options?.inFormulas ?? false;
    _c.addListener(_onController);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _queryFocus.requestFocus();
        _query.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _query.text.length,
        );
        if (_query.text.isNotEmpty) {
          _runFind();
        }
      }
    });
  }

  @override
  void didUpdateWidget(StudioFindPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _query.text = _c.findSession.options?.query ?? _query.text;
      _replace.text = _c.findSession.options?.replaceWith ?? _replace.text;
      if (_query.text.isNotEmpty) {
        _runFind();
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _c.removeListener(_onController);
    _query.dispose();
    _replace.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _onController() {
    if (mounted) {
      setState(() {});
    }
  }

  OfficeFindOptions _options() {
    return OfficeFindOptions(
      query: _query.text,
      replaceWith: _replace.text,
      matchCase: _matchCase,
      matchMarks: _matchMarks,
      wholeWord: _wholeWord,
      wildcards: _wildcards,
      inFormulas: _inFormulas && _c is SheetEditorController,
    );
  }

  void _scheduleFind() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), _runFind);
  }

  void _navigate(VoidCallback operation) {
    try {
      operation();
    } on StateError catch (error) {
      final controller = _c;
      if (controller is! SheetEditorController ||
          controller.lastValidationError != error.message) {
        rethrow;
      }
    }
    if (mounted) setState(() {});
  }

  bool get _hasPendingNavigationError {
    final controller = _c;
    return controller is SheetEditorController &&
        controller.cellEditor.editing &&
        controller.lastValidationError != null;
  }

  void _runFind() {
    if (!mounted) {
      return;
    }
    _replaced = null;
    final String q = _query.text;
    if (q.isEmpty) {
      _c.findSession.clear();
      _c.findSession.active = true;
      _c.refresh();
      setState(() {});
      return;
    }
    _navigate(() => _c.find(_options()));
  }

  void _stepFind({bool forward = true}) {
    if (_query.text.isEmpty) return;
    _debounce?.cancel();
    if (!_isCurrent) {
      // A blocked search keeps the old session. Retry the visible query and
      // options before stepping through results from that older session.
      _runFind();
      return;
    }
    _replaced = null;
    _navigate(forward ? _c.findNext : _c.findPrevious);
  }

  /// Whether the results are those of what the pane shows.
  bool get _isCurrent {
    final current = _c.findSession.options;
    final wanted = _options();
    return current != null &&
        current.query == wanted.query &&
        current.matchCase == wanted.matchCase &&
        current.matchMarks == wanted.matchMarks &&
        current.wholeWord == wanted.wholeWord &&
        current.wildcards == wanted.wildcards &&
        current.inFormulas == wanted.inFormulas &&
        _c.findSession.hits.isNotEmpty;
  }

  void _replaceOne() {
    _debounce?.cancel();
    if (!_isCurrent) return _runFind();
    // The new text is often typed after the search.
    _c.findSession.options = _options();
    _replaced = null;
    _navigate(_c.replaceCurrent);
  }

  void _replaceAll() {
    _debounce?.cancel();
    _navigate(() => _replaced = _c.replaceAll(_options()));
  }

  String get _status {
    final OfficeFindSession session = _c.findSession;
    if (_hasPendingNavigationError) {
      return _t(
        'Correct the current cell before continuing.',
        'Korrigieren Sie zuerst die aktuelle Zelle.',
        'صحّح الخلية الحالية قبل المتابعة.',
      );
    }
    if (_query.text.isEmpty) {
      return _t(
        'Type to search the document',
        'Suchbegriff eingeben',
        'اكتب للبحث في المستند',
      );
    }
    if (_replaced case final count? when count > 0) {
      return _t('$count replaced', '$count ersetzt', 'تم استبدال $count');
    }
    if (session.hits.isEmpty) {
      return _t('No matches', 'Keine Treffer', 'لا نتائج');
    }
    return _t(
      '${session.index + 1} of ${session.hits.length}',
      '${session.index + 1} von ${session.hits.length}',
      '${session.index + 1} من ${session.hits.length}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color surface = dark ? const Color(0xFF2B2B2B) : Colors.white;
    final Color border = dark
        ? const Color(0xFF3D3D3D)
        : const Color(0xFFD0D0D0);
    final Color muted = dark
        ? const Color(0xFFB0B0B0)
        : const Color(0xFF5B5B5B);
    return Material(
      color: surface,
      elevation: 8,
      shadowColor: const Color(0x44000000),
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
          const SingleActivator(LogicalKeyboardKey.enter): () {
            _stepFind();
          },
          const SingleActivator(LogicalKeyboardKey.enter, shift: true): () {
            _stepFind(forward: false);
          },
          const SingleActivator(LogicalKeyboardKey.f3): () {
            _stepFind();
          },
          const SingleActivator(LogicalKeyboardKey.f3, shift: true): () {
            _stepFind(forward: false);
          },
        },
        child: Focus(
          child: SizedBox(
            width: 332,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _header(muted),
                Divider(height: 1, color: border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: Column(
                    children: <Widget>[
                      _field(
                        controller: _query,
                        focusNode: _queryFocus,
                        icon: Icons.search,
                        hint: _t(
                          'Search document',
                          'Dokument durchsuchen',
                          'بحث في المستند',
                        ),
                        onChanged: (_) => _scheduleFind(),
                        suffix: _query.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: _t('Clear', 'Löschen', 'مسح'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  _query.clear();
                                  _runFind();
                                },
                                icon: const Icon(Icons.close, size: 16),
                              ),
                      ),
                      if (widget.replaceMode) ...<Widget>[
                        const SizedBox(height: 8),
                        _field(
                          controller: _replace,
                          icon: Icons.find_replace,
                          hint: _t(
                            'Replace with',
                            'Ersetzen durch',
                            'استبدال بـ',
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      _commandRow(),
                      Align(
                        alignment: _arabic
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() => _more = !_more),
                          child: Text(
                            _more
                                ? (_t('<< Less', '<< Weniger', 'أقل <<'))
                                : (_t('More >>', 'Mehr >>', 'المزيد >>')),
                          ),
                        ),
                      ),
                      if (_more) _optionsBox(border),
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 4),
                        child: Align(
                          alignment: _arabic
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Semantics(
                            liveRegion: _hasPendingNavigationError,
                            child: Text(
                              _status,
                              style: TextStyle(
                                fontSize: 12,
                                color: _hasPendingNavigationError
                                    ? Theme.of(context).colorScheme.error
                                    : muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: border),
                Expanded(child: _results(muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(Color muted) {
    return SizedBox(
      height: 40,
      child: Row(
        children: <Widget>[
          const SizedBox(width: 12),
          Icon(Icons.manage_search, size: 18, color: widget.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.replaceMode
                  ? (_t(
                      'Find and Replace',
                      'Suchen und Ersetzen',
                      'بحث واستبدال',
                    ))
                  : (_t('Navigation', 'Navigation', 'التنقل')),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
          IconButton(
            tooltip: _t('Replace', 'Ersetzen', 'استبدال'),
            visualDensity: VisualDensity.compact,
            onPressed: () => widget.onReplaceMode(!widget.replaceMode),
            icon: Icon(
              Icons.find_replace,
              size: 18,
              color: widget.replaceMode ? widget.accent : muted,
            ),
          ),
          IconButton(
            tooltip: _t('Close', 'Schließen', 'إغلاق'),
            visualDensity: VisualDensity.compact,
            onPressed: widget.onClose,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    FocusNode? focusNode,
    required IconData icon,
    required String hint,
    ValueChanged<String>? onChanged,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) {
        _stepFind();
      },
      decoration: InputDecoration(
        prefixIcon: Icon(icon, size: 18),
        suffixIcon: suffix,
        hintText: hint,
        isDense: true,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      ),
    );
  }

  Widget _commandRow() {
    final bool hasQuery = _query.text.isNotEmpty;
    final bool hasHits = _c.findSession.hits.isNotEmpty;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: <Widget>[
        _cmd(
          Icons.keyboard_arrow_up,
          _t('Previous', 'Zurück', 'السابق'),
          hasHits ? () => _stepFind(forward: false) : null,
        ),
        _cmd(
          Icons.keyboard_arrow_down,
          _t('Next', 'Weiter', 'التالي'),
          hasQuery ? _stepFind : null,
        ),
        if (widget.replaceMode) ...<Widget>[
          _cmd(
            Icons.find_replace,
            _t('Replace', 'Ersetzen', 'استبدال'),
            hasHits && _c.config.allowsMutation ? _replaceOne : null,
          ),
          _cmd(
            Icons.done_all,
            _t('Replace all', 'Alle ersetzen', 'استبدال الكل'),
            hasQuery && _c.config.allowsMutation ? _replaceAll : null,
          ),
        ],
      ],
    );
  }

  Widget _cmd(IconData icon, String label, VoidCallback? onPressed) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    );
  }

  Widget _optionsBox(Color border) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        children: <Widget>[
          _check(
            _t(
              'Match case',
              'Groß-/Kleinschreibung beachten',
              'مطابقة حالة الأحرف',
            ),
            _matchCase,
            (bool v) {
              setState(() => _matchCase = v);
              _runFind();
            },
          ),
          if (_matchMarks || _options().hasOptionalMarks)
            _check(
              _t(
                'Match points and accents exactly',
                'Punkte und Akzente genau beachten',
                'مطابقة التشكيل والنبرات تمامًا',
              ),
              _matchMarks,
              (bool v) {
                setState(() => _matchMarks = v);
                _runFind();
              },
            ),
          _check(
            _t(
              'Find whole words only',
              'Nur ganze Wörter suchen',
              'الكلمة كاملة فقط',
            ),
            _wholeWord,
            (bool v) {
              setState(() => _wholeWord = v);
              _runFind();
            },
          ),
          _check(
            _t(
              'Use wildcards (* ?)',
              'Platzhalter verwenden (* ?)',
              'أحرف البدل (* ?)',
            ),
            _wildcards,
            (bool v) {
              setState(() => _wildcards = v);
              _runFind();
            },
          ),
          if (_c is SheetEditorController)
            _check(
              _t('Look in formulas', 'In Formeln suchen', 'البحث في الصيغ'),
              _inFormulas,
              (bool v) {
                setState(() => _inFormulas = v);
                _runFind();
              },
            ),
        ],
      ),
    );
  }

  Widget _check(String label, bool value, ValueChanged<bool> onChanged) {
    return CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      title: Text(label, style: const TextStyle(fontSize: 12)),
      value: value,
      onChanged: (bool? v) => onChanged(v ?? false),
      controlAffinity: ListTileControlAffinity.leading,
    );
  }

  Widget _results(Color muted) {
    final List<OfficeFindHit> hits = _c.findSession.hits;
    if (hits.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _t(
              'Results appear here and are highlighted in the document.',
              'Treffer erscheinen hier und werden im Dokument hervorgehoben.',
              'ستظهر النتائج هنا مع تمييزها في المستند.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: hits.length,
      itemBuilder: (BuildContext context, int index) {
        final OfficeFindHit hit = hits[index];
        final bool active = index == _c.findSession.index;
        return InkWell(
          onTap: () {
            _navigate(() {
              _c.revealFindHit(hit);
              _c.findSession.index = index;
              _c.refresh();
            });
          },
          child: ColoredBox(
            color: active
                ? widget.accent.withValues(alpha: 0.12)
                : Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    _hitTitle(hit, index),
                    style: TextStyle(
                      fontSize: 11,
                      color: muted,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    _snippet(hit),
                    textDirection: studioDirectionOf(hit.preview),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _hitTitle(OfficeFindHit hit, int index) {
    if (hit.a1 != null) {
      return '${hit.sheetName ?? ''}!${hit.a1}';
    }
    if (hit.slideIndex != null) {
      return _t(
        'Slide ${(hit.slideIndex ?? 0) + 1}',
        'Folie ${(hit.slideIndex ?? 0) + 1}',
        'شريحة ${(hit.slideIndex ?? 0) + 1}',
      );
    }
    return _t(
      'Paragraph ${(hit.paragraphIndex ?? 0) + 1} · ${index + 1}',
      'Absatz ${(hit.paragraphIndex ?? 0) + 1} · ${index + 1}',
      'فقرة ${(hit.paragraphIndex ?? 0) + 1} · ${index + 1}',
    );
  }

  /// The last words of [text] before [start], as the list has two lines only.
  String _before(String text, int start) {
    if (start <= 40) return text.substring(0, start);
    final space = text.indexOf(' ', start - 40);
    return '… ${text.substring(space < 0 || space >= start ? start : space + 1, start)}';
  }

  TextSpan _snippet(OfficeFindHit hit) {
    final String text = hit.preview;
    final int start = hit.start.clamp(0, text.length);
    final int end = hit.end.clamp(start, text.length);
    return TextSpan(
      style: const TextStyle(fontSize: 13, height: 1.35),
      children: <TextSpan>[
        TextSpan(text: _before(text, start)),
        TextSpan(
          text: text.substring(start, end),
          style: TextStyle(
            backgroundColor: const Color(0xFFFFE699),
            fontWeight: FontWeight.w700,
            color: widget.accent,
          ),
        ),
        TextSpan(text: text.substring(end)),
      ],
    );
  }
}
