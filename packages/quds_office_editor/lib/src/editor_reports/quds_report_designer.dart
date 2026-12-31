import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show DragStartBehavior, GestureBinding;
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../editor_sheet/inline_cell_editor.dart';
import '../embed/office_context_menu.dart';
import '../embed/office_host_fonts.dart';
import '../embed/office_theme.dart';
import 'render_report_data_explorer.dart';
import 'render_report_designer.dart';
import 'render_report_inspector.dart';
import 'render_report_preview.dart';
import 'render_report_problems.dart';
import 'render_report_toolbar.dart';
import 'render_report_toolbox.dart';
import 'report_completion_popup.dart';
import 'report_bundled_fonts.dart';
import 'report_designer_controller.dart';
import 'report_designer_strings.dart';
import 'report_dialog_editor.dart';
import 'report_parameters_dialog.dart';
import 'report_drag_item.dart';
import 'report_field_panel.dart';
import 'report_query_editor.dart';
import 'report_script_editor.dart';
import 'report_structure_panel.dart';
import 'report_template_library.dart';

/// Band report designer: toolbar, an insert panel, the design canvas or
/// live preview, and the property inspector, all painted by custom
/// RenderBoxes.
///
/// ```dart
/// final controller = ReportDesignerController.fromXml(qrepXml);
/// QudsReportDesigner(
///   controller: controller,
///   onExport: (format, bytes) => save(format, bytes),
/// );
/// ```
class QudsReportDesigner extends StatefulWidget {
  /// QudsReportDesigner API.
  const QudsReportDesigner({
    super.key,
    required this.controller,
    this.theme = OfficeTheme.light,
    this.inspectorWidth = 300,
    this.initialInspectorWidth,
    this.minInspectorWidth = 240,
    this.maxInspectorWidth = 640,
    this.onInspectorWidthChanged,
    this.problemsHeight = 180,
    this.onProblemsHeightChanged,
    this.focusNode,
    this.autofocus = true,
    this.loadBundledFonts = true,
    this.onExport,
    this.onPrint,
    this.templates,
    this.onPickImage,
    this.onPickDocument,
    this.onPickFont,
    this.deviceFonts,
    this.onPickData,
    this.onPickShape,
    this.onPromptParameters,
    this.parametersTexts = const ReportParametersTexts(),
    this.onQueryHelp,
    this.strings,
  });

  /// controller API.
  final ReportDesignerController controller;

  /// theme API.
  final OfficeTheme theme;

  /// Default width of the property inspector, logical pixels. Drag the
  /// splitter on its edge to resize; double-click it to restore this width.
  final double inspectorWidth;

  /// Starting width (for example one a host saved from
  /// [onInspectorWidthChanged]); [inspectorWidth] when null.
  final double? initialInspectorWidth;

  /// Narrowest the inspector can be dragged.
  final double minInspectorWidth;

  /// Widest the inspector can be dragged (the canvas keeps at least 240 px).
  final double maxInspectorWidth;

  /// Called with the new width when a splitter drag ends or is reset, so a
  /// host can persist it.
  final ValueChanged<double>? onInspectorWidthChanged;

  /// Starting height of the problems panel, which opens under the canvas
  /// when [ReportDesignerController.problemsOpen] is true. Drag its top
  /// edge to resize.
  final double problemsHeight;

  /// Called with the new height when a drag of the problems panel's top
  /// edge ends, so a host can persist it.
  final ValueChanged<double>? onProblemsHeightChanged;

  /// Keyboard focus; created internally when null.
  final FocusNode? focusNode;

  /// autofocus API.
  final bool autofocus;

  /// When the controller has no fonts, load the faces bundled with this
  /// package (Liberation, Noto Naskh Arabic) for the preview and exports.
  final bool loadBundledFonts;

  /// Receives exported bytes; the export button is hidden when null.
  final void Function(ReportExportFormat format, Uint8List bytes)? onExport;

  /// Receives the report as PDF, rendered with the preview data, when the
  /// user clicks **Print** or presses Ctrl+P. The button is hidden when null.
  /// The host shows the print dialog, for example with the `printing`
  /// package.
  final Future<void> Function(Uint8List pdf)? onPrint;

  /// Asked before preview, print, and export when the template has
  /// [ReportVariable.prompt] variables. Return false to stay put. The host
  /// writes the answers with [ReportDesignerController.setRuntimeValues].
  /// Design mode itself does not ask. Null skips the question.
  final Future<bool> Function(List<ReportVariable> prompts)? onPromptParameters;

  /// Texts of the dialog of the report in the language of its users, for the
  /// window that designs it.
  final ReportParametersTexts parametersTexts;

  /// Opens the host's own help about queries, from the window that writes
  /// them, whose context it gets. The button is hidden when null.
  final void Function(BuildContext context)? onQueryHelp;

  /// Ready-made reports offered by the Templates button (hidden when empty).
  /// Picking one replaces the template and uses its sample data. Null offers
  /// the bundled `.qrep` files ([ReportTemplateLibrary.bundled]).
  final List<ReportTemplateInfo>? templates;

  /// Opens a host file picker for "Import image…" (PNG / JPEG); the picked
  /// image is embedded in the report and saved inside the `.qrep` package.
  /// The import buttons are hidden when null.
  final ReportImagePicker? onPickImage;

  /// Opens a host file picker for "Import Word document…" (`.docx`); the
  /// document is embedded in the report and saved inside the `.qrep`
  /// package. The button is hidden when null.
  final ReportDocumentPicker? onPickDocument;

  /// Opens a host file picker for "Import font file…" (TrueType `.ttf`);
  /// the faces are embedded in the report and saved inside the `.qrep`
  /// package. The button is hidden when null.
  final ReportFontPicker? onPickFont;

  /// Installed fonts listed on the inspector's Fonts page, where one click
  /// embeds a family in the report. Typing an installed family into a font
  /// field embeds it too. The list is hidden when null.
  final ReportDeviceFonts? deviceFonts;

  /// Opens a host file picker for the data explorer's "Import…" button
  /// (`.csv` or `.json`); the rows become the report's sample data, saved
  /// inside the `.qrep` package. The button is hidden when null.
  final ReportDataPicker? onPickData;

  /// Opens a host file picker for a shape map's "Import shapes…" button
  /// (`.shp` with its `.dbf`, GeoJSON, or `.qmap`). Hidden when null.
  final ReportShapePicker? onPickShape;

  /// Interface language; follows the app locale
  /// ([Localizations.maybeLocaleOf]) when null, English when the locale has
  /// no translation.
  final ReportDesignerStrings? strings;

  @override
  State<QudsReportDesigner> createState() => _QudsReportDesignerState();
}

class _QudsReportDesignerState extends State<QudsReportDesigner> {
  FocusNode? _ownFocus;
  OverlayEntry? _menu;
  String _message = '';
  final GlobalKey _inspectorKey = GlobalKey();
  final GlobalKey _toolboxKey = GlobalKey();
  final GlobalKey _workKey = GlobalKey();
  final GlobalKey _canvasKey = GlobalKey();
  ReportToolboxHover? _toolHover;

  /// Null until the user opens or closes it: open where there is room.
  bool? _fieldsOpen;
  bool _fieldsShown = false;

  /// As [_fieldsOpen].
  bool? _structureOpen;
  bool _structureShown = false;

  /// Width of the column that both panels share.
  double get _panels => _structureShown
      ? ReportStructurePanel.width
      : _fieldsShown
      ? ReportFieldPanel.width
      : 0;

  ReportDragItem? _dragItem;
  int _dragPointer = 0;
  Offset _dragAt = Offset.zero;
  late double _inspectorWidth =
      widget.initialInspectorWidth ?? widget.inspectorWidth;
  bool _splitterHot = false;
  bool _splitterDrag = false;
  late double _problemsHeight = widget.problemsHeight;
  bool _problemsHot = false;
  bool _problemsDrag = false;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  ReportDesignerController get _c => widget.controller;

  String _t(String english) => _c.strings.t(english);

  void _onToolHover(ReportToolboxHover? next) {
    if (!mounted || _toolHover == next) {
      return;
    }
    setState(() => _toolHover = next);
  }

  Widget _toolCard(BoxConstraints box) {
    final ReportToolboxHover? hover = _toolHover;
    final BuildContext? toolboxContext = _toolboxKey.currentContext;
    final BuildContext? stackContext = _workKey.currentContext;
    if (hover == null || toolboxContext == null || stackContext == null) {
      return const SizedBox.shrink();
    }
    final RenderObject? toolboxObject = toolboxContext.findRenderObject();
    final RenderObject? stackObject = stackContext.findRenderObject();
    if (toolboxObject is! RenderBox ||
        stackObject is! RenderBox ||
        !toolboxObject.hasSize ||
        !stackObject.hasSize) {
      return const SizedBox.shrink();
    }
    const double cardW = 252;
    const double cardH = 172;
    final Offset topRight = stackObject.globalToLocal(
      toolboxObject.localToGlobal(hover.button.topRight),
    );
    final Offset topLeft = stackObject.globalToLocal(
      toolboxObject.localToGlobal(hover.button.topLeft),
    );
    double left = topRight.dx + 8;
    if (left + cardW > box.maxWidth - 8) {
      left = topLeft.dx - cardW - 8;
    }
    if (left < 8) {
      left = 8;
    }
    double top = topRight.dy - 4;
    if (top + cardH > box.maxHeight - 8) {
      top = box.maxHeight - cardH - 8;
    }
    if (top < 8) {
      top = 8;
    }
    return Positioned(
      left: left,
      top: top,
      width: cardW,
      height: cardH,
      child: IgnorePointer(
        child: ReportToolboxCard(
          title: _t(hover.title),
          description: _t(hover.description),
          icon: hover.icon,
          theme: widget.theme,
          direction: _c.strings.direction,
        ),
      ),
    );
  }

  // ------------------------------------------------------- drag and drop

  RenderReportDesigner? get _canvas {
    final RenderObject? object = _canvasKey.currentContext?.findRenderObject();
    return object is RenderReportDesigner ? object : null;
  }

  void _startDrag(ReportDragItem item, PointerEvent event) {
    _endDrag();
    _activate();
    _dragPointer = event.pointer;
    GestureBinding.instance.pointerRouter.addRoute(_dragPointer, _onDrag);
    setState(() {
      _dragItem = item;
      _dragAt = event.position;
      _toolHover = null;
    });
    if (_c.mode != ReportDesignMode.design) {
      _c.mode = ReportDesignMode.design;
    }
  }

  void _onDrag(PointerEvent event) {
    final ReportDragItem? item = _dragItem;
    final RenderReportDesigner? canvas = _canvas;
    if (item == null) {
      return;
    }
    if (event is PointerMoveEvent) {
      setState(() => _dragAt = event.position);
      canvas?.dragOver(item, canvas.globalToLocal(event.position));
    } else if (event is PointerUpEvent) {
      _endDrag();
      canvas?.drop(item, canvas.globalToLocal(event.position));
    } else if (event is PointerCancelEvent) {
      _endDrag();
    }
  }

  void _endDrag() {
    if (_dragItem == null) {
      return;
    }
    GestureBinding.instance.pointerRouter.removeRoute(_dragPointer, _onDrag);
    _canvas?.cancelDrag();
    _dragItem = null;
    if (mounted) {
      setState(() {});
    }
  }

  String _dragLabel(ReportDragItem item) => switch (item) {
    ReportDragTool(:final ReportDesignTool tool) => _t(
      _insertTools.firstWhere((ReportToolboxEntry e) => e.tool == tool).title,
    ),
    ReportDragBand(:final ReportBandKind kind) => _t(
      RenderReportDesigner.bandName(kind),
    ),
    ReportDragTable(:final String table) => table,
    ReportDragColumn(:final String table, :final String column) =>
      '$table.$column',
    ReportDragField(:final String path) => path,
    ReportDragVariable(:final String name) => name,
  };

  Widget _dragChip(ReportDragItem item) {
    final RenderObject? stack = _workKey.currentContext?.findRenderObject();
    if (stack is! RenderBox || !stack.hasSize) {
      return const SizedBox.shrink();
    }
    final Offset at = stack.globalToLocal(_dragAt);
    return Positioned(
      left: at.dx + 14,
      top: at.dy + 14,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: widget.theme.selectionStroke,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            _dragLabel(item),
            textDirection: _c.strings.direction,
            style: TextStyle(
              fontFamily: widget.theme.fontFamily ?? 'Liberation Sans',
              fontFamilyFallback: const <String>['Noto Naskh Arabic'],
              fontSize: 12,
              fontWeight: FontWeight.w400,
              decoration: TextDecoration.none,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
  }

  void _syncStrings() {
    final ReportDesignerStrings s =
        widget.strings ??
        ReportDesignerStrings.forLocale(Localizations.maybeLocaleOf(context));
    if (identical(s, _c.strings)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _c.strings = s;
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncStrings();
  }

  static const double _mm = 72 / 25.4;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onController);
    _bindPicker(null);
    OfficeHostFonts.ensureRegistered().then((_) {
      if (mounted) {
        _c.refresh();
      }
    });
    _loadFonts();
    _loadTemplates();
  }

  List<ReportTemplateInfo> _bundled = const <ReportTemplateInfo>[];

  List<ReportTemplateInfo> get _templates => widget.templates ?? _bundled;

  void _loadTemplates() {
    if (widget.templates != null || _bundled.isNotEmpty) {
      return;
    }
    unawaited(
      ReportTemplateLibrary.bundled().then((List<ReportTemplateInfo> all) {
        if (mounted) {
          setState(() => _bundled = all);
        }
      }),
    );
  }

  @override
  void didUpdateWidget(QudsReportDesigner oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadTemplates();
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _loadFonts();
    }
    if (!identical(oldWidget.controller, widget.controller) ||
        (oldWidget.onPickImage == null) != (widget.onPickImage == null) ||
        oldWidget.onPickFont != widget.onPickFont ||
        oldWidget.onPickDocument != widget.onPickDocument ||
        oldWidget.onPickData != widget.onPickData ||
        oldWidget.onPickShape != widget.onPickShape ||
        !identical(oldWidget.deviceFonts, widget.deviceFonts)) {
      _bindPicker(oldWidget.controller);
    }
    if (oldWidget.initialInspectorWidth != widget.initialInspectorWidth ||
        oldWidget.inspectorWidth != widget.inspectorWidth) {
      _inspectorWidth = widget.initialInspectorWidth ?? widget.inspectorWidth;
    }
    if (!identical(oldWidget.strings, widget.strings) ||
        !identical(oldWidget.controller, widget.controller)) {
      _syncStrings();
    }
    if (oldWidget.focusNode != widget.focusNode && widget.focusNode != null) {
      _ownFocus?.dispose();
      _ownFocus = null;
    }
  }

  @override
  void dispose() {
    if (_dragItem != null) {
      GestureBinding.instance.pointerRouter.removeRoute(_dragPointer, _onDrag);
    }
    _dismissMenu();
    if (_c.imagePicker == _pickImage) {
      _c.imagePicker = null;
    }
    if (_c.scriptEditor == _openScripts) {
      _c.scriptEditor = null;
    }
    if (_c.queryEditor == _openQuery) {
      _c.queryEditor = null;
    }
    if (_c.fontPicker == widget.onPickFont) {
      _c.fontPicker = null;
    }
    if (_c.dataPicker == widget.onPickData) {
      _c.dataPicker = null;
    }
    if (_c.shapePicker == widget.onPickShape) {
      _c.shapePicker = null;
    }
    if (identical(_c.deviceFonts, widget.deviceFonts)) {
      _c.deviceFonts = null;
    }
    _c.removeListener(_onController);
    _ownFocus?.dispose();
    super.dispose();
  }

  static const double _splitterWidth = 6;

  double _clampInspector(double width, double available) {
    final double max = math.min(
      widget.maxInspectorWidth,
      available - _splitterWidth - 240,
    );
    final double lo = math.min(widget.minInspectorWidth, max);
    return width.clamp(math.max(0, lo), math.max(lo, max)).toDouble();
  }

  Widget _splitter(OfficeTheme theme, double available) {
    final bool rtl = Directionality.of(context) == TextDirection.rtl;
    final bool active = _splitterHot || _splitterDrag;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _splitterHot = true),
      onExit: (_) => setState(() => _splitterHot = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => setState(() {
          _splitterDrag = true;
          _inspectorWidth = _clampInspector(_inspectorWidth, available);
        }),
        onHorizontalDragUpdate: (DragUpdateDetails d) => setState(() {
          _inspectorWidth = _clampInspector(
            _inspectorWidth + (rtl ? d.delta.dx : -d.delta.dx),
            available,
          );
        }),
        onHorizontalDragEnd: (_) {
          setState(() => _splitterDrag = false);
          widget.onInspectorWidthChanged?.call(_inspectorWidth);
        },
        onDoubleTap: () {
          setState(() => _inspectorWidth = widget.inspectorWidth);
          widget.onInspectorWidthChanged?.call(_inspectorWidth);
        },
        child: SizedBox(
          width: _splitterWidth,
          child: CustomPaint(
            painter: _SplitterPainter(
              line: theme.pageBorder,
              accent: theme.selectionStroke,
              active: active,
            ),
          ),
        ),
      ),
    );
  }

  Widget _problemsSplitter(OfficeTheme theme, double available) {
    final bool active = _problemsHot || _problemsDrag;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _problemsHot = true),
      onExit: (_) => setState(() => _problemsHot = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (_) => setState(() => _problemsDrag = true),
        onVerticalDragUpdate: (DragUpdateDetails d) => setState(() {
          _problemsHeight = _clampProblems(
            _problemsHeight - d.delta.dy,
            available,
          );
        }),
        onVerticalDragEnd: (_) {
          setState(() => _problemsDrag = false);
          widget.onProblemsHeightChanged?.call(_problemsHeight);
        },
        child: SizedBox(
          height: _splitterWidth,
          child: CustomPaint(
            painter: _SplitterPainter(
              line: theme.pageBorder,
              accent: theme.selectionStroke,
              active: active,
              vertical: false,
            ),
          ),
        ),
      ),
    );
  }

  static double _clampProblems(double height, double available) {
    final double max = math.max(
      RenderReportProblems.headerHeight,
      available - 160,
    );
    return height.clamp(RenderReportProblems.headerHeight + 46, max).toDouble();
  }

  void _bindPicker(ReportDesignerController? previous) {
    if (previous != null && !identical(previous, _c)) {
      if (previous.imagePicker == _pickImage) {
        previous.imagePicker = null;
      }
      previous
        ..fontPicker = null
        ..documentPicker = null
        ..dataPicker = null
        ..shapePicker = null
        ..deviceFonts = null;
      if (previous.scriptEditor == _openScripts) {
        previous.scriptEditor = null;
      }
      if (previous.queryEditor == _openQuery) {
        previous.queryEditor = null;
      }
    }
    _c.scriptEditor = _openScripts;
    _c.queryEditor = _openQuery;
    _c.imagePicker = widget.onPickImage == null ? null : _pickImage;
    _c.fontPicker = widget.onPickFont;
    _c.documentPicker = widget.onPickDocument;
    _c.dataPicker = widget.onPickData;
    _c.shapePicker = widget.onPickShape;
    _c.deviceFonts = widget.deviceFonts;
    _loadCanvasFonts();
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _c.refresh();
        }
      });
    }
  }

  void _openScripts() {
    _dismissMenu();
    _c
      ..commitTextEdit()
      ..commitPropertyEdit();
    unawaited(
      showReportScriptEditor(
        context,
        _c,
        theme: widget.theme,
        strings: _c.strings,
      ).then((_) {
        if (mounted) {
          _focus.requestFocus();
        }
      }),
    );
  }

  void _openDialog() {
    _dismissMenu();
    _c
      ..commitTextEdit()
      ..commitPropertyEdit();
    unawaited(
      showReportDialogEditor(
        context,
        _c,
        theme: widget.theme,
        strings: _c.strings,
        texts: widget.parametersTexts,
      ).then((_) {
        if (mounted) {
          _focus.requestFocus();
        }
      }),
    );
  }

  void _openQuery(String? table) {
    _dismissMenu();
    _c
      ..commitTextEdit()
      ..commitPropertyEdit();
    unawaited(
      showReportQueryEditor(
        context,
        _c,
        theme: widget.theme,
        strings: _c.strings,
        table: table,
        onHelp: widget.onQueryHelp,
      ).then((_) {
        if (mounted) {
          _focus.requestFocus();
        }
      }),
    );
  }

  Future<({String name, Uint8List bytes})?> _pickImage() async {
    final ReportImagePicker? pick = widget.onPickImage;
    final ({String name, Uint8List bytes})? file = await pick?.call();
    if (file == null || !mounted) {
      return null;
    }
    if (ReportImageFormat.sniff(file.bytes) == null) {
      setState(() => _message = '"${file.name}" is not a PNG or JPEG image');
      return null;
    }
    return file;
  }

  void _loadFonts() {
    if (!widget.loadBundledFonts || !_c.fonts.isEmpty) {
      return;
    }
    final ReportDesignerController target = _c;
    ReportBundledFonts.shared().then(
      (ReportFontRegistry fonts) {
        if (mounted && identical(target, _c) && _c.fonts.isEmpty) {
          _c.useFonts(fonts);
        }
      },
      onError: (Object e) {
        if (mounted) {
          setState(
            () => _message = _c.strings.message('Fonts unavailable: $e'),
          );
        }
      },
    );
  }

  void _onController() {
    if (mounted) {
      _loadCanvasFonts();
      setState(() => _message = '');
    }
  }

  static final Map<String, ReportFontFiles> _canvasFonts =
      <String, ReportFontFiles>{};

  /// Registers embedded families with the engine's font collection so the
  /// design canvas (Flutter text) draws them; the canvas repaints when
  /// [PaintingBinding.systemFonts] reports the new faces.
  void _loadCanvasFonts() {
    for (final MapEntry<String, ReportFontFiles> f
        in _c.embeddedFonts.entries) {
      if (identical(_canvasFonts[f.key], f.value)) {
        continue;
      }
      _canvasFonts[f.key] = f.value;
      final FontLoader loader = FontLoader(f.key);
      for (final Uint8List? face in <Uint8List?>[
        f.value.regular,
        f.value.bold,
      ]) {
        if (face != null) {
          loader.addFont(Future<ByteData>.value(ByteData.sublistView(face)));
        }
      }
      unawaited(
        loader.load().catchError((Object e) {
          if (mounted) {
            setState(
              () =>
                  _message = _c.strings.message('Could not load ${f.key}: $e'),
            );
          }
        }),
      );
    }
  }

  void _activate() {
    if (!_focus.hasFocus) {
      _focus.requestFocus();
    }
  }

  // ------------------------------------------------------------ menus

  void _dismissMenu() {
    OfficeContextMenu.dismiss(_menu);
    _menu = null;
  }

  void _showMenu(
    Offset at,
    List<OfficeContextAction> actions,
    ValueChanged<String> onSelect, {
    String? filterHint,
  }) {
    _dismissMenu();
    _menu = OfficeContextMenu.show(
      context: context,
      globalPosition: at,
      actions: <OfficeContextAction>[
        for (final OfficeContextAction a in actions)
          a.isCaption
              ? OfficeContextAction.caption(
                  _t(a.label),
                  separatorBefore: a.separatorBefore,
                )
              : OfficeContextAction(
                  id: a.id,
                  label: _t(a.label),
                  icon: a.icon,
                  shortcut: a.shortcut,
                  enabled: a.enabled,
                  danger: a.danger,
                  separatorBefore: a.separatorBefore,
                ),
      ],
      filterHint: filterHint,
      onSelect: (String id) {
        _menu = null;
        onSelect(id);
      },
    );
  }

  void _canvasMenu(ReportCanvasContextHit hit) {
    _activate();
    final String? id = hit.elementId;
    final ReportElement? element = id == null
        ? null
        : _c.template.findElement(id)?.$2;
    final bool any = _c.selection.isNotEmpty;
    final List<OfficeContextAction> actions = <OfficeContextAction>[
      if (element is ReportSubreportElement)
        const OfficeContextAction(
          id: 'editSubreport',
          label: 'Edit content…',
          icon: Icons.edit,
        ),
      if (element is ReportTextElement)
        const OfficeContextAction(
          id: 'editText',
          label: 'Edit text',
          icon: Icons.edit,
          shortcut: 'F2',
        ),
      OfficeContextAction(
        id: 'cut',
        label: 'Cut',
        icon: Icons.content_cut,
        shortcut: 'Ctrl+X',
        enabled: any,
        separatorBefore:
            element is ReportTextElement || element is ReportSubreportElement,
      ),
      OfficeContextAction(
        id: 'copy',
        label: 'Copy',
        icon: Icons.content_copy,
        shortcut: 'Ctrl+C',
        enabled: any,
      ),
      OfficeContextAction(
        id: 'paste',
        label: 'Paste',
        icon: Icons.content_paste,
        shortcut: 'Ctrl+V',
        enabled: _c.canPaste,
      ),
      OfficeContextAction(
        id: 'duplicate',
        label: 'Duplicate',
        icon: Icons.copy_all,
        shortcut: 'Ctrl+D',
        enabled: any,
      ),
      OfficeContextAction(
        id: 'front',
        label: 'Bring to front',
        icon: Icons.flip_to_front,
        enabled: any,
        separatorBefore: true,
      ),
      OfficeContextAction(
        id: 'back',
        label: 'Send to back',
        icon: Icons.flip_to_back,
        enabled: any,
      ),
      if (element is ReportTableElement)
        const OfficeContextAction(
          id: 'addColumn',
          label: 'Add column',
          icon: Icons.view_column,
          separatorBefore: true,
        ),
      if (element is ReportTableElement && element.columns.length > 1)
        const OfficeContextAction(
          id: 'removeColumn',
          label: 'Remove last column',
          icon: Icons.remove,
        ),
      if (_c.canRepeatAcross && _c.columnTables.isNotEmpty)
        const OfficeContextAction(
          id: 'repeatAcross',
          label: 'Repeat for each column of…',
          icon: Icons.view_week_outlined,
          separatorBefore: true,
        ),
      if (_c.selectedElements.any(
        (ReportElement e) => _c.overridesOf(e).isNotEmpty,
      ))
        const OfficeContextAction(
          id: 'resetToBase',
          label: 'Reset to base',
          icon: Icons.settings_backup_restore,
          separatorBefore: true,
        ),
      OfficeContextAction(
        id: 'delete',
        label: 'Delete',
        icon: Icons.delete_outline,
        shortcut: 'Del',
        enabled: _c.selectedElements.any(
          (ReportElement e) => !_c.isInherited(e),
        ),
        danger: true,
        separatorBefore: true,
      ),
      if (hit.band != null)
        const OfficeContextAction(
          id: 'addChild',
          label: 'Add child band',
          icon: Icons.subdirectory_arrow_right,
          separatorBefore: true,
        ),
      if (const <ReportBandKind?>{
        ReportBandKind.groupHeader,
        ReportBandKind.detail,
        ReportBandKind.groupFooter,
      }.contains(hit.band)) ...<OfficeContextAction>[
        const OfficeContextAction(
          id: 'addGroupInside',
          label: 'Add group inside',
          icon: Icons.playlist_add,
        ),
        const OfficeContextAction(
          id: 'addGroupAround',
          label: 'Add titles or group above',
          icon: Icons.vertical_align_top,
        ),
      ],
      if (hit.band case final ReportBandKind band)
        OfficeContextAction(
          id: 'removeBand',
          label: '${_t('Remove band')}: ${_t(band.xmlName)}',
          icon: Icons.remove_circle_outline,
          enabled: !_c.isInheritedBand(
            band,
            section: hit.section,
            level: hit.level,
          ),
          danger: true,
        ),
    ];
    _showMenu(hit.globalPosition, actions, (String action) {
      switch (action) {
        case 'editText':
          if (id != null) {
            _c.beginTextEdit(id);
          }
        case 'editSubreport':
          if (id != null) {
            _c.openSubreport(id);
          }
        case 'cut':
          _c.cutSelection();
        case 'copy':
          _c.copySelection();
        case 'paste':
          _c.paste();
        case 'duplicate':
          _c.duplicateSelection();
        case 'front':
          _c.bringToFront();
        case 'back':
          _c.sendToBack();
        case 'addColumn':
          if (id != null) {
            _c.addTableColumn(id);
          }
        case 'removeColumn':
          if (id != null && element is ReportTableElement) {
            _c.removeTableColumn(id, element.columns.length - 1);
          }
        case 'repeatAcross':
          _showMenu(hit.globalPosition, <OfficeContextAction>[
            const OfficeContextAction.caption('One column for each row of'),
            for (final String table in _c.columnTables)
              OfficeContextAction(
                id: table,
                label: table,
                icon: Icons.table_rows_outlined,
              ),
          ], _c.repeatAcross);
        case 'resetToBase':
          _c.resetToBase();
        case 'delete':
          _c.deleteSelection();
        case 'addChild':
          final ReportBand? below = hit.band == null
              ? null
              : _c.template.bandIn(
                  hit.band!,
                  hit.section,
                  level: hit.level,
                );
          if (below != null) {
            _c.addChildBand(below);
          }
        case 'addGroupInside':
          _c.addGroup(section: hit.section);
        case 'addGroupAround':
          _c.addGroup(section: hit.section, around: true);
        case 'removeBand':
          final ReportBandKind? band = hit.band;
          if (band != null) {
            _c.removeBand(band, section: hit.section, level: hit.level);
          }
      }
    });
  }

  void _bandMenu(Offset at) {
    final List<OfficeContextAction> actions = <OfficeContextAction>[
      const OfficeContextAction.caption('Add band'),
      for (final ReportBandKind kind in ReportBandKind.values)
        OfficeContextAction(
          id: kind.name,
          label: _t(kind.xmlName),
          icon: kind == ReportBandKind.child
              ? Icons.subdirectory_arrow_right
              : _c.template.band(kind) != null
              ? Icons.check
              : null,
        ),
      if (_c.template.band(ReportBandKind.groupHeader) != null)
        const OfficeContextAction(
          id: 'addGroupInside',
          label: 'Add group inside',
          icon: Icons.playlist_add,
          separatorBefore: true,
        ),
      if (!_c.isDesignPage)
        const OfficeContextAction(
          id: 'addPage',
          label: 'Add page',
          icon: Icons.note_add_outlined,
          separatorBefore: true,
        ),
    ];
    _showMenu(at, actions, (String id) {
      if (id == 'addPage') {
        _c.addPage();
      } else if (id == 'addGroupInside') {
        _c.addGroup();
      }
      for (final ReportBandKind kind in ReportBandKind.values) {
        if (kind.name == id) {
          _c.addBand(kind);
        }
      }
    });
  }

  void _exportMenu(Offset at) {
    _showMenu(
      at,
      const <OfficeContextAction>[
        OfficeContextAction(
          id: 'pdf',
          label: 'PDF document',
          icon: Icons.picture_as_pdf,
        ),
        OfficeContextAction(
          id: 'xlsx',
          label: 'Excel workbook',
          icon: Icons.grid_on,
        ),
        OfficeContextAction(
          id: 'docx',
          label: 'Word document',
          icon: Icons.description,
        ),
      ],
      (String id) {
        for (final ReportExportFormat f in ReportExportFormat.values) {
          if (f.name == id) {
            _export(f);
          }
        }
      },
    );
  }

  static IconData _variableIcon(ReportVariableType t) => switch (t) {
    ReportVariableType.text => Icons.text_fields,
    ReportVariableType.number => Icons.pin_outlined,
    ReportVariableType.boolean => Icons.toggle_on_outlined,
    ReportVariableType.date => Icons.event,
    ReportVariableType.list => Icons.format_list_bulleted,
    ReportVariableType.expression => Icons.functions,
  };

  void _variablesMenu(Offset at) {
    final List<ReportVariable> vars = _c.template.variables;
    final bool editing = _c.editingId != null || _c.editingProperty != null;
    _showMenu(
      at,
      <OfficeContextAction>[
        OfficeContextAction.caption(
          vars.isEmpty
              ? 'No template variables yet'
              : (editing ? 'Insert at the caret' : 'Insert as a text box'),
        ),
        for (int i = 0; i < vars.length; i++)
          OfficeContextAction(
            id: 'insert.$i',
            label: vars[i].description.isEmpty
                ? '${vars[i].name}   ·  ${vars[i].type.name}'
                : '${vars[i].name}   ·  ${vars[i].description}',
            icon: _variableIcon(vars[i].type),
          ),
        const OfficeContextAction(
          id: 'new',
          label: 'New variable…',
          icon: Icons.add,
          separatorBefore: true,
        ),
        const OfficeContextAction(
          id: 'edit',
          label: 'Edit variables',
          icon: Icons.tune,
        ),
      ],
      (String id) {
        if (id.startsWith('insert.')) {
          final int i = int.parse(id.substring(7));
          if (i < vars.length) {
            _c.insertVariable(vars[i].name);
          }
          return;
        }
        if (id == 'new') {
          _c.select(null);
          _c.addVariable();
          _c.beginPropertyEdit('var.${_c.template.variables.length - 1}.name');
          return;
        }
        if (id == 'edit') {
          _c.select(null);
        }
      },
    );
  }

  static IconData _categoryIcon(ReportTemplateCategory c) => switch (c) {
    ReportTemplateCategory.sales => Icons.point_of_sale,
    ReportTemplateCategory.finance => Icons.account_balance,
    ReportTemplateCategory.inventory => Icons.inventory_2,
    ReportTemplateCategory.analytics => Icons.insights,
    ReportTemplateCategory.hr => Icons.badge_outlined,
  };

  /// Families grouped under category captions; a family with several
  /// languages asks for one ([_languageMenu]).
  void _templatesMenu(Offset at) {
    final List<ReportTemplateInfo> list = _templates;
    final List<ReportTemplateInfo> heads = <ReportTemplateInfo>[];
    final Set<String> seen = <String>{};
    for (final ReportTemplateInfo info in list) {
      if (seen.add(info.family)) {
        heads.add(info);
      }
    }
    List<ReportTemplateInfo> variants(String family) => <ReportTemplateInfo>[
      for (final ReportTemplateInfo info in list)
        if (info.family == family) info,
    ];
    _showMenu(
      at,
      <OfficeContextAction>[
        for (final ReportTemplateCategory c in ReportTemplateCategory.values)
          if (heads.any(
            (ReportTemplateInfo t) => t.category == c,
          )) ...<OfficeContextAction>[
            OfficeContextAction.caption(
              _c.strings.isRtl ? c.titleAr : '${_t(c.title)}  ·  ${c.titleAr}',
            ),
            for (final ReportTemplateInfo t in heads)
              if (t.category == c)
                OfficeContextAction(
                  id: 'fam.${t.family}',
                  label: _c.strings.isRtl ? t.familyTitle : _t(t.familyTitle),
                  icon: _categoryIcon(c),
                  shortcut: t.familyTitleAr,
                ),
          ],
        const OfficeContextAction(
          id: 'blank',
          label: 'Blank report',
          icon: Icons.note_add_outlined,
          separatorBefore: true,
        ),
      ],
      (String id) {
        if (id == 'blank') {
          _c.mockData = null;
          _c.replaceTemplate(ReportTemplate());
          return;
        }
        for (final ReportTemplateInfo t in heads) {
          if (id == 'fam.${t.family}') {
            final List<ReportTemplateInfo> v = variants(t.family);
            if (v.length == 1) {
              _loadTemplate(v.single);
            } else {
              _languageMenu(at, v);
            }
          }
        }
      },
    );
  }

  void _languageMenu(Offset at, List<ReportTemplateInfo> variants) {
    final ReportTemplateInfo first = variants.first;
    _showMenu(
      at,
      <OfficeContextAction>[
        OfficeContextAction.caption(
          '${first.familyTitle}  ·  ${first.familyTitleAr}',
        ),
        for (final ReportTemplateInfo info in variants)
          OfficeContextAction(
            id: 'tpl.${info.id}',
            label: info.language.label,
            icon: Icons.translate,
            shortcut: info.language.code.toUpperCase(),
          ),
      ],
      (String id) {
        for (final ReportTemplateInfo info in variants) {
          if (id == 'tpl.${info.id}') {
            _loadTemplate(info);
          }
        }
      },
    );
  }

  void _loadTemplate(ReportTemplateInfo info) {
    _c.loadTemplate(info);
    _c.fitWidth();
    setState(() => _message = _c.strings.message('Loaded "${info.title}"'));
  }

  Future<void> _goPreview() async {
    if (_c.mode == ReportDesignMode.preview) {
      _c.togglePreview();
      return;
    }
    if (!await _promptParameters()) {
      return;
    }
    _c.mode = ReportDesignMode.preview;
  }

  Future<bool> _promptParameters() async {
    final Future<bool> Function(List<ReportVariable>)? ask =
        widget.onPromptParameters;
    final List<ReportVariable> prompts = _c.promptVariables;
    if (ask != null && prompts.isNotEmpty && !await ask(prompts)) {
      return false;
    }
    return _loadQueries();
  }

  /// Reads the data of the queries again, with the answers of the user.
  Future<bool> _loadQueries() async {
    if (mounted) {
      _c.commitPropertyEdit();
    }
    if (!mounted || !_c.hasQueries) {
      return mounted;
    }
    setState(() => _message = '${_t('Reading data')}…');
    try {
      await _c.loadQueries();
      if (mounted) {
        setState(() => _message = '');
      }
      return mounted;
    } on Object catch (e) {
      if (mounted) {
        setState(() => _message = '${_t('The query failed')}: $e');
      }
      return false;
    }
  }

  Future<void> _export(ReportExportFormat format) async {
    final void Function(ReportExportFormat, Uint8List)? sink = widget.onExport;
    if (sink == null || !await _promptParameters()) {
      return;
    }
    setState(
      () => _message = _c.strings.message(
        'Exporting ${format.name.toUpperCase()}…',
      ),
    );
    try {
      final Uint8List bytes = await _c.export(format);
      sink(format, bytes);
      if (mounted) {
        setState(
          () => _message = _c.strings.message(
            'Exported ${format.name.toUpperCase()} '
            '(${_size(bytes.length)})',
          ),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _message = '${_t('Export failed')}: $e');
      }
    }
  }

  Future<void> _print() async {
    final Future<void> Function(Uint8List)? sink = widget.onPrint;
    if (sink == null || !await _promptParameters()) {
      return;
    }
    setState(() => _message = '${_t('Preparing to print')}…');
    try {
      final Uint8List pdf = await _c.export(ReportExportFormat.pdf);
      await sink(pdf);
      if (mounted) {
        setState(() => _message = '');
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _message = '${_t('Print failed')}: $e');
      }
    }
  }

  static String _size(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _inspectorChoice(ReportInspectorChoice choice) {
    _activate();
    final ReportProperty p = choice.property;
    _showMenu(
      choice.globalPosition,
      <OfficeContextAction>[
        OfficeContextAction.caption(p.label),
        for (final String option in choice.choices)
          OfficeContextAction(
            id: option,
            label: choice.options == null
                ? _c.strings.option(option)
                : (option.isEmpty ? _t('None') : option),
            icon: option == p.value ? Icons.check : null,
            shortcut: choice.details[option],
          ),
      ],
      (String value) => _c.setProperty(p.key, value),
      filterHint: choice.choices.length > 8 ? _t('Type to search') : null,
    );
  }

  // ------------------------------------------------------------ toolbar

  static const List<ReportToolboxEntry> _insertTools = <ReportToolboxEntry>[
    ReportToolboxEntry(
      tool: ReportDesignTool.select,
      icon: ReportToolbarIcon.select,
      title: 'Select (Esc)',
      description: 'Pick, move, and resize what is already on the page.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.text,
      icon: ReportToolbarIcon.text,
      title: 'Text box',
      description: 'Fixed words, or a field such as {{Data.customer}}.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.pageNumber,
      icon: ReportToolbarIcon.pageNumber,
      title: 'Page number',
      description: 'Prints the number of this page.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.pages,
      icon: ReportToolbarIcon.pages,
      title: 'Page count',
      description: 'This page and the page count, such as 2 / 5.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.date,
      icon: ReportToolbarIcon.date,
      title: 'Print date',
      description: 'The date the report is printed.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.reportName,
      icon: ReportToolbarIcon.reportName,
      title: 'Report name',
      description: 'The name stored on the report.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.rowNumber,
      icon: ReportToolbarIcon.rowNumber,
      title: 'Row number',
      description:
          '1, 2, 3… for the current record. Place it in the detail band.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.total,
      icon: ReportToolbarIcon.total,
      title: 'Column total',
      description: 'The sum of a column. Change Row.total to your own field.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.signature,
      icon: ReportToolbarIcon.signature,
      title: 'Signature',
      description: 'A line to sign on, with a caption underneath.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.field,
      icon: ReportToolbarIcon.field,
      title: 'Editable field',
      description: 'A box that the reader of the PDF can fill in.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.checkBox,
      icon: ReportToolbarIcon.checkBox,
      title: 'Check box',
      description: 'A box that the reader of the PDF can tick.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.image,
      icon: ReportToolbarIcon.image,
      title: 'Image',
      description:
          'A picture. Import a PNG or JPEG and it is stored inside the report.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.word,
      icon: ReportToolbarIcon.word,
      title: 'Word document',
      description:
          'A .docx or .rtf printed with its own formatting, over the pages it needs.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.richText,
      icon: ReportToolbarIcon.richText,
      title: 'Rich Text',
      description:
          'Formatted text from a field of the data that holds a .docx or RTF, such '
          'as the notes of a line.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.table,
      icon: ReportToolbarIcon.table,
      title: 'Repeating table',
      description: 'One row for every record. Bind each column to a field.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.barcode,
      icon: ReportToolbarIcon.barcode,
      title: 'Barcode',
      description: 'A Code 128, GS1-128, Code 39 or EAN-13 barcode from a number or a field.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.qr,
      icon: ReportToolbarIcon.qr,
      title: 'QR code',
      description:
          'A QR code or Data Matrix for a link, a reference, or a field.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.line,
      icon: ReportToolbarIcon.line,
      title: 'Line',
      description: 'A straight rule for separators and underlines.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.rectangle,
      icon: ReportToolbarIcon.rectangle,
      title: 'Rectangle',
      description: 'A box. Fill it, or leave it as an outline.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.rounded,
      icon: ReportToolbarIcon.rounded,
      title: 'Rounded box',
      description: 'A box with rounded corners, for a card or a frame.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.ellipse,
      icon: ReportToolbarIcon.ellipse,
      title: 'Ellipse',
      description: 'A circle or an oval.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.chart,
      icon: ReportToolbarIcon.chart,
      title: 'Chart',
      description:
          'Columns, lines, pies, and the other charts, bound to a table.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.map,
      icon: ReportToolbarIcon.map,
      title: 'Map',
      description:
          'Regions from a shape file. Color each one from a column, joined by a key.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.section,
      icon: ReportToolbarIcon.table,
      title: 'Section',
      description: 'Another detail table, with its own data set.',
      gapBefore: true,
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.crosstab,
      icon: ReportToolbarIcon.chart,
      title: 'Crosstab',
      description: 'Rows by one field, columns by another, with a total.',
    ),
    ReportToolboxEntry(
      tool: ReportDesignTool.subreport,
      icon: ReportToolbarIcon.text,
      title: 'Subreport',
      description:
          'A small report inside this one. Double-click it to edit what it '
          'prints.',
    ),
  ];

  static const Map<ReportAlignAction, (ReportToolbarIcon, String)>
  _aligns = <ReportAlignAction, (ReportToolbarIcon, String)>{
    ReportAlignAction.left: (ReportToolbarIcon.alignLeft, 'Align left'),
    ReportAlignAction.centerX: (ReportToolbarIcon.alignCenter, 'Align centers'),
    ReportAlignAction.right: (ReportToolbarIcon.alignRight, 'Align right'),
    ReportAlignAction.top: (ReportToolbarIcon.alignTop, 'Align top'),
    ReportAlignAction.middle: (ReportToolbarIcon.alignMiddle, 'Align middles'),
    ReportAlignAction.bottom: (ReportToolbarIcon.alignBottom, 'Align bottom'),
    ReportAlignAction.distributeX: (
      ReportToolbarIcon.distributeX,
      'Distribute horizontally',
    ),
    ReportAlignAction.distributeY: (
      ReportToolbarIcon.distributeY,
      'Distribute vertically',
    ),
    ReportAlignAction.sameWidth: (ReportToolbarIcon.sameWidth, 'Same width'),
    ReportAlignAction.sameHeight: (ReportToolbarIcon.sameHeight, 'Same height'),
  };

  List<ReportToolbarItem> _toolbarItems() {
    final bool design = _c.mode == ReportDesignMode.design;
    final bool preview = _c.mode == ReportDesignMode.preview;
    final bool data = _c.mode == ReportDesignMode.data;
    final int n = _c.selectedElements.length;
    return <ReportToolbarItem>[
      if (_templates.isNotEmpty)
        const ReportToolbarItem(
          id: 'templates',
          icon: ReportToolbarIcon.templates,
          tooltip: 'Start from a ready-made report',
          label: 'Templates',
        ),
      ReportToolbarItem(
        id: 'structure',
        icon: ReportToolbarIcon.structure,
        tooltip: 'The bands and elements of the report, as a tree',
        label: 'Structure',
        enabled: design,
        active: design && _structureShown,
      ),
      ReportToolbarItem(
        id: 'fields',
        icon: ReportToolbarIcon.fields,
        tooltip: 'Data, variables, and bands to drag onto the report',
        label: 'Fields',
        enabled: design,
        active: design && _fieldsShown,
      ),
      if (_c.sqlConnectors.isNotEmpty)
        ReportToolbarItem(
          id: 'query',
          icon: ReportToolbarIcon.table,
          tooltip: 'Write a SELECT and put its rows on the page',
          label: 'Table from SQL',
          enabled: !preview,
        ),
      ReportToolbarItem(
        id: 'variables',
        icon: ReportToolbarIcon.variables,
        tooltip: 'Insert or edit template variables',
        label: 'Variables',
        enabled: design,
      ),
      ReportToolbarItem(
        id: 'dialog',
        icon: ReportToolbarIcon.dialog,
        tooltip: 'What the report asks before it prints',
        label: 'Dialog',
        enabled: design,
      ),
      ReportToolbarItem(
        id: 'scripts',
        icon: ReportToolbarIcon.scripts,
        tooltip: 'See, write, and check the scripts of the report',
        label: 'Scripts',
        enabled: design,
      ),
      ReportToolbarItem(
        id: 'undo',
        icon: ReportToolbarIcon.undo,
        tooltip: 'Undo (Ctrl+Z)',
        enabled: _c.canUndo,
        separatorBefore: true,
      ),
      ReportToolbarItem(
        id: 'redo',
        icon: ReportToolbarIcon.redo,
        tooltip: 'Redo (Ctrl+Y)',
        enabled: _c.canRedo,
      ),
      ReportToolbarItem(
        id: 'duplicate',
        icon: ReportToolbarIcon.duplicate,
        tooltip: 'Duplicate (Ctrl+D)',
        enabled: design && n > 0,
      ),
      ReportToolbarItem(
        id: 'delete',
        icon: ReportToolbarIcon.delete,
        tooltip: 'Delete (Del)',
        enabled: design && n > 0,
      ),
      for (final MapEntry<ReportAlignAction, (ReportToolbarIcon, String)> a
          in _aligns.entries)
        ReportToolbarItem(
          id: 'align.${a.key.name}',
          icon: a.value.$1,
          tooltip: a.value.$2,
          enabled: design && n >= _minSelection(a.key),
          separatorBefore:
              a.key == ReportAlignAction.left ||
              a.key == ReportAlignAction.distributeX,
        ),
      ReportToolbarItem(
        id: 'front',
        icon: ReportToolbarIcon.front,
        tooltip: 'Bring to front',
        enabled: design && n > 0,
        separatorBefore: true,
      ),
      ReportToolbarItem(
        id: 'back',
        icon: ReportToolbarIcon.back,
        tooltip: 'Send to back',
        enabled: design && n > 0,
      ),
      ReportToolbarItem(
        id: 'band',
        icon: ReportToolbarIcon.band,
        tooltip: 'Add band',
        enabled: design,
        separatorBefore: true,
      ),
      ReportToolbarItem(
        id: 'grid',
        icon: ReportToolbarIcon.grid,
        tooltip: 'Grid and snapping',
        enabled: design,
        active: design && _c.showGrid,
      ),
      const ReportToolbarItem(
        id: 'zoomOut',
        icon: ReportToolbarIcon.zoomOut,
        tooltip: 'Zoom out (Ctrl+-)',
        separatorBefore: true,
      ),
      const ReportToolbarItem(
        id: 'zoomIn',
        icon: ReportToolbarIcon.zoomIn,
        tooltip: 'Zoom in (Ctrl+=)',
      ),
      ReportToolbarItem(
        id: 'fit',
        icon: ReportToolbarIcon.fitWidth,
        tooltip: 'Fit page width',
        enabled: design,
      ),
      ReportToolbarItem(
        id: 'data',
        icon: data ? ReportToolbarIcon.design : ReportToolbarIcon.data,
        tooltip: data
            ? 'Back to design (F6)'
            : 'Explore and edit the report data (F6)',
        label: data ? 'Design' : 'Data',
        active: data,
        separatorBefore: true,
      ),
      ReportToolbarItem(
        id: 'mode',
        icon: preview ? ReportToolbarIcon.design : ReportToolbarIcon.preview,
        tooltip: preview ? 'Back to design (F5)' : 'Live preview (F5)',
        label: preview ? 'Design' : 'Preview',
        active: preview,
      ),
      if (widget.onExport != null)
        const ReportToolbarItem(
          id: 'export',
          icon: ReportToolbarIcon.export,
          tooltip: 'Export with preview data',
          label: 'Export',
        ),
      if (widget.onPrint != null)
        const ReportToolbarItem(
          id: 'print',
          icon: ReportToolbarIcon.print,
          tooltip: 'Print with preview data (Ctrl+P)',
          label: 'Print',
        ),
    ];
  }

  static int _minSelection(ReportAlignAction a) => switch (a) {
    ReportAlignAction.distributeX || ReportAlignAction.distributeY => 3,
    ReportAlignAction.sameWidth || ReportAlignAction.sameHeight => 2,
    _ => 1,
  };

  void _onToolbar(String id, Offset at) {
    _activate();
    if (id.startsWith('tool.')) {
      for (final ReportDesignTool t in ReportDesignTool.values) {
        if (id == 'tool.${t.name}') {
          _c.tool = t;
        }
      }
      return;
    }
    if (id.startsWith('align.')) {
      for (final ReportAlignAction a in ReportAlignAction.values) {
        if (id == 'align.${a.name}') {
          _c.align(a);
        }
      }
      return;
    }
    switch (id) {
      case 'undo':
        _c.undo();
      case 'redo':
        _c.redo();
      case 'duplicate':
        _c.duplicateSelection();
      case 'delete':
        _c.deleteSelection();
      case 'front':
        _c.bringToFront();
      case 'back':
        _c.sendToBack();
      case 'band':
        _bandMenu(at);
      case 'grid':
        _c.toggleGrid();
      case 'zoomOut':
        _c.zoom = _c.zoom / 1.2;
      case 'zoomIn':
        _c.zoom = _c.zoom * 1.2;
      case 'fit':
        _c.fitWidth();
      case 'mode':
        _goPreview();
      case 'data':
        _c.toggleData();
      case 'export':
        _exportMenu(at);
      case 'print':
        _print();
      case 'templates':
        _templatesMenu(at);
      case 'structure':
        setState(() => _structureOpen = !_structureShown);
      case 'fields':
        setState(() => _fieldsOpen = !_fieldsShown);
      case 'variables':
        _variablesMenu(at);
      case 'dialog':
        _openDialog();
      case 'scripts':
        _openScripts();
      case 'query':
        _c.editQuery();
    }
  }

  String _status() {
    if (_message.isNotEmpty) {
      return _message;
    }
    final String? notice = _c.notice;
    if (notice != null && notice.isNotEmpty) {
      return _c.strings.message(notice);
    }
    if (_c.mode == ReportDesignMode.data) {
      final ReportDataTableView t = _c.dataTable;
      final StringBuffer d = StringBuffer('${_t('Data')}  ·  ${t.title}');
      final int row = _c.dataRow;
      final int col = _c.dataColumn;
      if (row >= 0 && col >= 0) {
        d.write('  ·  ${_t('Row')} ${row + 1}, ${t.columns[col].name}');
        if (!_c.canEditDataCell(row, col) && !_c.hasHostData) {
          d.write(
            '  ·  ${_t(t.columns[col].isCalculated ? 'calculated' : 'read-only')}',
          );
        }
      } else if (col >= 0) {
        d.write('  ·  ${_t('Column')} ${t.columns[col].name}');
      } else if (row >= 0) {
        d.write('  ·  ${_t('Row')} ${row + 1}');
      }
      if (_c.hasHostData) {
        d.write('  ·  ${_t('host data (read-only)')}');
      }
      return d.toString();
    }
    final StringBuffer s = StringBuffer('${(_c.zoom * 100).round()}%');
    final List<ReportElement> sel = _c.selectedElements;
    if (sel.length == 1) {
      final ReportRect r = _c.physicalRect(sel.first);
      s.write(
        '  ·  ${_c.strings.element(ReportDesignerController.nameOf(sel.first))}  '
        '${ReportUnits.trimNumber(r.left / _mm, decimals: 1)}, '
        '${ReportUnits.trimNumber(r.top / _mm, decimals: 1)} mm  '
        '${ReportUnits.trimNumber(r.width / _mm, decimals: 1)} × '
        '${ReportUnits.trimNumber(r.height / _mm, decimals: 1)} mm',
      );
    } else if (sel.length > 1) {
      s.write('  ·  ${sel.length} selected');
    }
    if (_c.hasHostData) {
      s.write('  ·  host data');
    }
    return s.toString();
  }

  // ------------------------------------------------------------ keyboard

  static bool get _ctrl =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  static bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_focus.hasPrimaryFocus) {
      // Typing in the search of a panel.
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_dragItem != null) {
        _endDrag();
        return KeyEventResult.handled;
      }
      if (_canvas?.cancelDrag() ?? false) {
        return KeyEventResult.handled;
      }
    }
    if (_c.editingId != null) {
      if (_ctrl && key == LogicalKeyboardKey.keyB) {
        _c.toggleRunBold();
        return KeyEventResult.handled;
      }
      return _editKey(
        _c.textEditor,
        event,
        multiline: true,
        commit: _c.commitTextEdit,
        cancel: _c.cancelTextEdit,
        tab: _c.commitTextEdit,
      );
    }
    final ({int row, int column})? cell = _c.editingDataCell;
    if (cell != null) {
      return _cellEditKey(event, cell);
    }
    if (_c.editingProperty != null) {
      final ReportProperty? p = _editingProperty();
      if (p != null &&
          p.isSteppable &&
          _c.completion == null &&
          (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown)) {
        final InlineCellEditor ed = _c.propertyEditor;
        final String text = ed.formulaBar;
        final String next = _c.steppedValue(
          p,
          key == LogicalKeyboardKey.arrowUp ? 1 : -1,
          large: _shift,
          from: text,
        );
        ed.replaceRange(0, text.length, next);
        return KeyEventResult.handled;
      }
      return _editKey(
        _c.propertyEditor,
        event,
        multiline: p?.kind == ReportPropertyKind.multiline,
        commit: _c.commitPropertyEdit,
        cancel: _c.cancelPropertyEdit,
        tab: () {
          final RenderObject? ro = _inspectorKey.currentContext
              ?.findRenderObject();
          if (ro is RenderReportInspector) {
            ro.editNext(backwards: _shift);
          } else {
            _c.commitPropertyEdit();
          }
        },
      );
    }
    if (key == LogicalKeyboardKey.f5) {
      _goPreview();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f6) {
      _c.toggleData();
      return KeyEventResult.handled;
    }
    if (_ctrl && key == LogicalKeyboardKey.keyP && widget.onPrint != null) {
      _print();
      return KeyEventResult.handled;
    }
    if (_ctrl &&
        (key == LogicalKeyboardKey.equal ||
            key == LogicalKeyboardKey.add ||
            key == LogicalKeyboardKey.numpadAdd)) {
      _c.zoom = _c.zoom * 1.2;
      return KeyEventResult.handled;
    }
    if (_ctrl &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract)) {
      _c.zoom = _c.zoom / 1.2;
      return KeyEventResult.handled;
    }
    if (_ctrl && key == LogicalKeyboardKey.digit0) {
      _c.fitWidth();
      return KeyEventResult.handled;
    }
    if (_ctrl && key == LogicalKeyboardKey.keyZ) {
      _shift ? _c.redo() : _c.undo();
      return KeyEventResult.handled;
    }
    if (_ctrl && key == LogicalKeyboardKey.keyY) {
      _c.redo();
      return KeyEventResult.handled;
    }
    if (_c.mode == ReportDesignMode.data) {
      return _dataKey(event);
    }
    if (_c.mode != ReportDesignMode.design) {
      if (key == LogicalKeyboardKey.escape) {
        _c.togglePreview();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_ctrl) {
      if (key == LogicalKeyboardKey.keyC) {
        _c.copySelection();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyX) {
        _c.cutSelection();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        _c.paste();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        _c.duplicateSelection();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyA) {
        _c.selectAll();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      _c.deleteSelection();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_c.tool != ReportDesignTool.select) {
        _c.tool = ReportDesignTool.select;
      } else {
        _c.select(null);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f2 ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final ReportElement? e = _c.primary;
      if (e is ReportTextElement) {
        _c.beginTextEdit(e.id);
      }
      return KeyEventResult.handled;
    }
    final double step = _shift
        ? 0.1 * _mm
        : (_c.snapToGrid ? _c.gridSize : _mm);
    final (double, double)? delta = switch (key) {
      LogicalKeyboardKey.arrowLeft => (-step, 0),
      LogicalKeyboardKey.arrowRight => (step, 0),
      LogicalKeyboardKey.arrowUp => (0, -step),
      LogicalKeyboardKey.arrowDown => (0, step),
      _ => null,
    };
    if (delta != null) {
      if (_c.selection.isNotEmpty) {
        _c.nudge(delta.$1, delta.$2);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      final List<ReportElement> all = <ReportElement>[
        for (final (ReportBand, ReportElement) be in _c.template.allElements)
          be.$2,
      ];
      if (all.isNotEmpty) {
        final ReportElement? p = _c.primary;
        var i = p == null ? -1 : all.indexOf(p);
        i = _shift ? i - 1 : i + 1;
        _c.select(all[(i + all.length) % all.length].id);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Moves the explorer selection by ([dr], [dc]), starting at the first
  /// cell when nothing is selected.
  void _moveCell(int dr, int dc) {
    final ReportDataTableView t = _c.dataTable;
    if (t.rows.isEmpty && dr != 0) {
      return;
    }
    final int row = _c.dataRow;
    final int col = _c.dataColumn;
    if (row < 0 && col < 0) {
      _c.selectDataCell(t.rows.isEmpty ? -1 : 0, t.columns.isEmpty ? -1 : 0);
      return;
    }
    _c.selectDataCell(
      row < 0 ? (dr > 0 ? 0 : -1) : (row + dr).clamp(0, t.rows.length - 1),
      col < 0 ? 0 : (col + dc).clamp(0, t.columns.length - 1),
    );
  }

  KeyEventResult _dataKey(KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;
    final int row = _c.dataRow;
    final int col = _c.dataColumn;
    final (int, int)? move = switch (key) {
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.arrowLeft => (0, -1),
      LogicalKeyboardKey.arrowRight => (0, 1),
      LogicalKeyboardKey.tab => (0, _shift ? -1 : 1),
      LogicalKeyboardKey.pageUp => (-20, 0),
      LogicalKeyboardKey.pageDown => (20, 0),
      _ => null,
    };
    if (move != null) {
      _moveCell(move.$1, move.$2);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (row >= 0 || col >= 0) {
        _c.selectDataCell(-1, -1);
      } else {
        _c.toggleData();
      }
      return KeyEventResult.handled;
    }
    if (_ctrl) {
      if (key == LogicalKeyboardKey.keyC && row >= 0 && col >= 0) {
        Clipboard.setData(
          ClipboardData(
            text: ReportDesignerController.dataCellText(
              _c.dataTable.rows[row][col],
            ),
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV && row >= 0 && col >= 0) {
        Clipboard.getData(Clipboard.kTextPlain).then((ClipboardData? data) {
          final String? text = data?.text;
          if (text != null && mounted) {
            _c.setDataCell(row, col, text.trim());
          }
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.f2 ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (!_c.beginCellEdit(row, col) && row >= 0) {
        _moveCell(1, 0);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (row >= 0 && col >= 0) {
        _c.setDataCell(row, col, '');
      } else if (row >= 0 && col < 0 && !_c.dataTable.isFields) {
        _c.removeDataRows(<int>[row]);
      }
      return KeyEventResult.handled;
    }
    final String? ch = event.character;
    if (ch != null &&
        ch.isNotEmpty &&
        ch.codeUnitAt(0) >= 0x20 &&
        ch.codeUnitAt(0) != 0x7F &&
        row >= 0 &&
        col >= 0) {
      _c.beginCellEdit(row, col, initial: ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _cellEditKey(KeyEvent event, ({int row, int column}) cell) {
    final LogicalKeyboardKey key = event.logicalKey;
    final (int, int)? move = switch (key) {
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter => (_shift ? -1 : 1, 0),
      LogicalKeyboardKey.tab => (0, _shift ? -1 : 1),
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowDown => (1, 0),
      _ => null,
    };
    if (move != null) {
      _c.commitPropertyEdit();
      _c.selectDataCell(cell.row, cell.column);
      _moveCell(move.$1, move.$2);
      return KeyEventResult.handled;
    }
    return _editKey(
      _c.propertyEditor,
      event,
      multiline: false,
      commit: _c.commitPropertyEdit,
      cancel: _c.cancelPropertyEdit,
      tab: _c.commitPropertyEdit,
    );
  }

  void _dataMenu(ReportDataContextHit hit) {
    _activate();
    final ReportDataTableView t = _c.dataTable;
    final bool editable = _c.dataEditable;
    final bool fields = t.isFields;
    final bool shape = _c.shapeKeyForTable(t.name) != null;
    final List<OfficeContextAction> actions = <OfficeContextAction>[
      if (hit.area == ReportDataArea.cell &&
          _c.canEditDataCell(hit.row, hit.column))
        const OfficeContextAction(
          id: 'edit',
          label: 'Edit cell',
          icon: Icons.edit,
          shortcut: 'F2',
        ),
      if (hit.area == ReportDataArea.cell &&
          _c.canEditDataCell(hit.row, hit.column))
        const OfficeContextAction(
          id: 'clear',
          label: 'Clear cell',
          icon: Icons.backspace_outlined,
          shortcut: 'Del',
        ),
      if (!fields &&
          editable &&
          !shape &&
          hit.row >= 0) ...<OfficeContextAction>[
        const OfficeContextAction(
          id: 'rowAbove',
          label: 'Insert row above',
          icon: Icons.north,
          separatorBefore: true,
        ),
        const OfficeContextAction(
          id: 'rowBelow',
          label: 'Insert row below',
          icon: Icons.south,
        ),
        const OfficeContextAction(
          id: 'rowDelete',
          label: 'Delete row',
          icon: Icons.delete_outline,
          danger: true,
        ),
      ],
      if (!fields &&
          editable &&
          !shape &&
          hit.row < 0 &&
          hit.area != ReportDataArea.table)
        const OfficeContextAction(
          id: 'rowAdd',
          label: 'Add row',
          icon: Icons.add,
        ),
      if (!fields && hit.area != ReportDataArea.table) ...<OfficeContextAction>[
        const OfficeContextAction(
          id: 'colAdd',
          label: 'Add column',
          icon: Icons.view_column_outlined,
          separatorBefore: true,
        ),
        const OfficeContextAction(
          id: 'calcAdd',
          label: 'Add calculated column',
          icon: Icons.functions,
        ),
        if (editable)
          const OfficeContextAction(
            id: 'constAdd',
            label: 'Add constant column',
            icon: Icons.push_pin_outlined,
          ),
      ],
      if (!fields && hit.column >= 0) ...<OfficeContextAction>[
        OfficeContextAction(
          id: 'colRename',
          label: _c.strings.message(
            'Rename column "${t.columns[hit.column].name}"',
          ),
          icon: Icons.drive_file_rename_outline,
          enabled: editable,
        ),
        const OfficeContextAction(
          id: 'colDelete',
          label: 'Delete column',
          icon: Icons.delete_outline,
          danger: true,
        ),
      ],
      if (fields && editable)
        const OfficeContextAction(
          id: 'fieldAdd',
          label: 'Add field',
          icon: Icons.add,
        ),
      if (fields && editable && hit.row >= 0)
        const OfficeContextAction(
          id: 'fieldDelete',
          label: 'Delete field',
          icon: Icons.delete_outline,
          danger: true,
        ),
      if (hit.area == ReportDataArea.table && !fields && !shape)
        const OfficeContextAction(
          id: 'tableDelete',
          label: 'Delete table',
          icon: Icons.delete_outline,
          danger: true,
        ),
      if (_c.dataPicker != null && editable)
        const OfficeContextAction(
          id: 'import',
          label: 'Import CSV / JSON…',
          icon: Icons.upload_file,
          separatorBefore: true,
        ),
    ];
    if (actions.isEmpty) {
      return;
    }
    _showMenu(hit.globalPosition, actions, (String id) {
      _c.inspectorPage = ReportInspectorPage.properties;
      switch (id) {
        case 'edit':
          _c.beginCellEdit(hit.row, hit.column);
        case 'clear':
          _c.setDataCell(hit.row, hit.column, '');
        case 'rowAbove':
          _c.addDataRow(at: hit.row);
        case 'rowBelow':
          _c.addDataRow(at: hit.row + 1);
        case 'rowDelete':
          _c.removeDataRows(<int>[hit.row]);
        case 'rowAdd':
          _c.addDataRow();
        case 'colAdd':
          _c.setProperty('data.col+', '');
        case 'calcAdd':
          _c.setProperty('data.calc+', '');
        case 'constAdd':
          _c.setProperty('data.const+', '');
        case 'colRename':
          _c.selectDataCell(-1, hit.column);
          _c.beginPropertyEdit('data.col.name');
        case 'colDelete':
          _c.removeDataColumn(t.columns[hit.column].name);
        case 'fieldAdd':
          _c.beginPropertyEdit('data.field+');
        case 'fieldDelete':
          _c.setProperty('data.field.remove', '');
        case 'tableDelete':
          _c.removeDataTable(hit.table);
        case 'import':
          _c.setProperty('data.import', '');
      }
    });
  }

  ReportProperty? _editingProperty() {
    final String? key = _c.editingProperty;
    for (final ReportProperty p in _c.properties) {
      if (p.key == key) {
        return p;
      }
    }
    return null;
  }

  /// Keys the IME does not deliver as text, plus keys the app-level
  /// [Shortcuts] would otherwise steal (arrows, Tab).
  KeyEventResult _editKey(
    InlineCellEditor ed,
    KeyEvent event, {
    required bool multiline,
    required VoidCallback commit,
    required VoidCallback cancel,
    required VoidCallback tab,
  }) {
    final LogicalKeyboardKey key = event.logicalKey;
    final bool shift = _shift;
    final String text = ed.formulaBar;
    if (_ctrl && key == LogicalKeyboardKey.space) {
      _c.triggerCompletion();
      return KeyEventResult.handled;
    }
    if (_c.completion != null) {
      final int? move = switch (key) {
        LogicalKeyboardKey.arrowDown => 1,
        LogicalKeyboardKey.arrowUp => -1,
        LogicalKeyboardKey.pageDown => ReportCompletionPopup.maxRows,
        LogicalKeyboardKey.pageUp => -ReportCompletionPopup.maxRows,
        _ => null,
      };
      if (move != null) {
        _c.moveCompletion(move);
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.tab) &&
          !_ctrl &&
          _c.acceptCompletion()) {
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        _c.dismissCompletion();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      cancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      tab();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_ctrl || !multiline) {
        commit();
      } else {
        ed.replaceRange(ed.selectionStart, ed.selectionEnd, '\n');
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      ed.deleteBackward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete) {
      ed.deleteForward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final int dir = key == LogicalKeyboardKey.arrowLeft ? -1 : 1;
      if (!shift && ed.hasSelection) {
        ed.setCaret(dir < 0 ? ed.selectionStart : ed.selectionEnd);
      } else if (_ctrl) {
        ed.setCaret(_wordEdge(text, ed.caretIndex, dir), extend: shift);
      } else {
        ed.moveCaret(dir, extend: shift);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      ed.setCaret(
        _ctrl ? 0 : text.lastIndexOf('\n', ed.caretIndex - 1) + 1,
        extend: shift,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      final int nl = text.indexOf('\n', ed.caretIndex);
      ed.setCaret(_ctrl || nl < 0 ? text.length : nl, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final bool up = key == LogicalKeyboardKey.arrowUp;
      final int caret = ed.caretIndex;
      final int start = caret == 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
      final int column = caret - start;
      int target;
      if (up) {
        if (start == 0) {
          target = 0;
        } else {
          final int prevStart = text.lastIndexOf('\n', start - 2) + 1;
          target = (prevStart + column).clamp(prevStart, start - 1);
        }
      } else {
        final int nl = text.indexOf('\n', caret);
        if (nl < 0) {
          target = text.length;
        } else {
          final int nextEnd = text.indexOf('\n', nl + 1);
          final int end = nextEnd < 0 ? text.length : nextEnd;
          target = (nl + 1 + column).clamp(nl + 1, end);
        }
      }
      ed.setCaret(target, extend: shift);
      return KeyEventResult.handled;
    }
    if (_ctrl) {
      if (key == LogicalKeyboardKey.keyA) {
        ed.selectAll();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX) {
        if (ed.hasSelection) {
          Clipboard.setData(
            ClipboardData(
              text: text.substring(ed.selectionStart, ed.selectionEnd),
            ),
          );
          if (key == LogicalKeyboardKey.keyX) {
            ed.deleteBackward();
          }
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        Clipboard.getData(Clipboard.kTextPlain).then((ClipboardData? data) {
          final String? paste = data?.text;
          if (paste != null && ed.editing) {
            ed.replaceRange(
              ed.selectionStart,
              ed.selectionEnd,
              multiline ? paste : paste.replaceAll(RegExp(r'[\r\n]+'), ' '),
            );
          }
        });
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  static int _wordEdge(String text, int from, int dir) {
    var i = from;
    bool word(int at) {
      final int c = text.codeUnitAt(at);
      return c != 0x20 && c != 0x0A && c != 0x09;
    }

    if (dir < 0) {
      while (i > 0 && !word(i - 1)) {
        i--;
      }
      while (i > 0 && word(i - 1)) {
        i--;
      }
    } else {
      while (i < text.length && !word(i)) {
        i++;
      }
      while (i < text.length && word(i)) {
        i++;
      }
    }
    return i;
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final OfficeTheme theme = widget.theme;
    if (_c.subreport case final ReportDesignerController inner) {
      return _subreportEditor(inner, theme);
    }
    final Widget surface = switch (_c.mode) {
      ReportDesignMode.design => ReportDesignerCanvas(
        key: _canvasKey,
        controller: _c,
        theme: theme,
        onContextMenu: _canvasMenu,
        onActivate: _activate,
      ),
      ReportDesignMode.data => ReportDataExplorer(
        controller: _c,
        theme: theme,
        onContextMenu: _dataMenu,
        onActivate: _activate,
        onDragStart: _startDrag,
      ),
      ReportDesignMode.preview => ReportPreviewSurface(
        document: _c.previewLayout,
        error: _c.previewError?.toString(),
        strings: _c.strings,
        zoom: _c.zoom,
        theme: theme,
        onZoom: (double z) => _c.zoom = z,
        onPickElement: (String id) {
          _c.mode = ReportDesignMode.design;
          _c.select(id);
        },
      ),
    };
    final Widget body = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        _fieldsShown = _fieldsOpen ?? box.maxWidth >= 1200;
        _structureShown = _structureOpen ?? box.maxWidth >= 1200;
        return _body(theme, surface);
      },
    );
    if (_c.template.pages.isEmpty) {
      return body;
    }
    return Directionality(
      textDirection: _c.strings.direction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _pageTabs(theme),
          Expanded(child: body),
        ],
      ),
    );
  }

  TextStyle _barStyle(OfficeTheme theme) => TextStyle(
    fontFamily: theme.fontFamily ?? 'Liberation Sans',
    fontFamilyFallback: const <String>['Noto Naskh Arabic'],
    fontSize: 12,
    color: theme.chromeText,
    decoration: TextDecoration.none,
  );

  /// The design pages of the report: the report itself and its others.
  Widget _pageTabs(OfficeTheme theme) {
    final String? open = _c.openedPage;
    final TextStyle style = _barStyle(theme);
    Widget tab(String? name) {
      final bool active = name == open;
      final bool conditional = name == null
          ? _c.template.visibleWhen != null
          : _pageHasCondition(name);
      return Semantics(
        button: true,
        selected: active,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey<String>('page ${name ?? ''}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _c.openPage(name),
            onSecondaryTapUp: (TapUpDetails d) {
              _c.openPage(name);
              _pageMenu(d.globalPosition, name);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? theme.pageBackground : null,
                border: Border(
                  bottom: BorderSide(
                    width: 2,
                    color: active
                        ? theme.selectionStroke
                        : const Color(0x00000000),
                  ),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    name ?? '${_t('Page')} 1',
                    style: style.copyWith(
                      color: active
                          ? theme.documentText
                          : theme.chromeText,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (conditional) ...<Widget>[
                    const SizedBox(width: 5),
                    Icon(
                      Icons.visibility_outlined,
                      size: 12,
                      color: active
                          ? theme.documentText
                          : theme.chromeText,
                      semanticLabel: _t('Visible when'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget button(String key, IconData icon, void Function(Offset) onTap) =>
        Semantics(
          button: true,
          label: _t(key),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey<String>(key),
              behavior: HitTestBehavior.opaque,
              onTapUp: (TapUpDetails d) => onTap(d.globalPosition),
              child: SizedBox(
                width: 30,
                child: Icon(icon, size: 15, color: theme.chromeText),
              ),
            ),
          ),
        );
    return Container(
      height: 30,
      color: theme.chromeFill,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  tab(null),
                  for (final String name in _c.template.pages) tab(name),
                ],
              ),
            ),
          ),
          button('Add page', Icons.add, (_) => _c.addPage()),
          button(
            'Page options',
            Icons.more_horiz,
            (Offset at) => _pageMenu(at, open),
          ),
        ],
      ),
    );
  }

  final Map<String, (String, bool)> _conditions = <String, (String, bool)>{};

  bool _pageHasCondition(String name) {
    final String xml = _c.template.subreports[name] ?? '';
    final (String, bool)? known = _conditions[name];
    if (known != null && known.$1 == xml) {
      return known.$2;
    }
    final bool out = _c.template.pageTemplate(name)?.visibleWhen != null;
    _conditions[name] = (xml, out);
    return out;
  }

  void _pageMenu(Offset at, String? name) {
    final List<String> pages = _c.template.pages;
    final int i = name == null ? -1 : pages.indexOf(name);
    _showMenu(
      at,
      <OfficeContextAction>[
        const OfficeContextAction(
          id: 'settings',
          label: 'Name, size and when it prints',
          icon: Icons.tune,
        ),
        const OfficeContextAction(
          id: 'add',
          label: 'Add page',
          icon: Icons.add,
        ),
        const OfficeContextAction(
          id: 'duplicate',
          label: 'Duplicate page',
          icon: Icons.copy_all,
        ),
        if (name != null) ...<OfficeContextAction>[
          OfficeContextAction(
            id: 'before',
            label: 'Move page before',
            icon: Icons.arrow_upward,
            enabled: i > 0,
            separatorBefore: true,
          ),
          OfficeContextAction(
            id: 'after',
            label: 'Move page after',
            icon: Icons.arrow_downward,
            enabled: i >= 0 && i < pages.length - 1,
          ),
          const OfficeContextAction(
            id: 'delete',
            label: 'Delete page',
            icon: Icons.delete_outline,
            danger: true,
            separatorBefore: true,
          ),
        ],
      ],
      (String action) {
        switch (action) {
          case 'settings':
            (_c.subreport ?? _c)
              ..mode = ReportDesignMode.design
              ..select(null)
              ..inspectorPage = ReportInspectorPage.properties;
          case 'add':
            _c.addPage();
          case 'duplicate':
            _c.addPage(duplicate: true);
          case 'before':
            _c.movePage(name!, -1);
          case 'after':
            _c.movePage(name!, 1);
          case 'delete':
            _c.removePage(name!);
        }
      },
    );
  }

  /// The open subreport in a designer of its own, with the way back.
  Widget _subreportEditor(ReportDesignerController inner, OfficeTheme theme) {
    final TextStyle style = _barStyle(theme);
    final bool page = inner.isDesignPage;
    return Directionality(
      textDirection: _c.strings.direction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (page) _pageTabs(theme) else Container(
            height: 32,
            color: theme.chromeFill,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: <Widget>[
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _c.closeSubreport,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.pageBorder),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${_c.strings.isRtl ? '→' : '←'} '
                        '${_t('Back to the report')}',
                        style: style.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '${_c.template.name}  ›  ${_t('Subreport')} '
                    '${_c.subreportName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: QudsReportDesigner(
              key: ObjectKey(inner),
              controller: inner,
              theme: theme,
              inspectorWidth: widget.inspectorWidth,
              initialInspectorWidth: _inspectorWidth,
              minInspectorWidth: widget.minInspectorWidth,
              maxInspectorWidth: widget.maxInspectorWidth,
              problemsHeight: widget.problemsHeight,
              autofocus: true,
              loadBundledFonts: widget.loadBundledFonts,
              templates: const <ReportTemplateInfo>[],
              onPickImage: widget.onPickImage,
              onPickDocument: widget.onPickDocument,
              onPickFont: widget.onPickFont,
              deviceFonts: widget.deviceFonts,
              onPickData: widget.onPickData,
              onPickShape: widget.onPickShape,
              // The preview and the files are those of the whole report.
              onExport: page ? widget.onExport : null,
              onPrint: page ? widget.onPrint : null,
              onPromptParameters: page ? widget.onPromptParameters : null,
              strings: _c.strings,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(OfficeTheme theme, Widget surface) {
    return Focus(
      focusNode: _focus,
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ReportToolbar(
            items: <ReportToolbarItem>[
              for (final ReportToolbarItem i in _toolbarItems())
                ReportToolbarItem(
                  id: i.id,
                  icon: i.icon,
                  tooltip: _t(i.tooltip),
                  label: i.label == null ? null : _t(i.label!),
                  enabled: i.enabled,
                  active: i.active,
                  separatorBefore: i.separatorBefore,
                ),
            ],
            status: _status(),
            theme: theme,
            onPressedAt: _onToolbar,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints box) {
                final double toolbox = _c.mode == ReportDesignMode.design
                    ? ReportToolbox.width + _panels
                    : 0;
                final double width = _clampInspector(
                  _inspectorWidth,
                  box.maxWidth - toolbox,
                );
                final Widget work = _c.problemsOpen
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Expanded(child: surface),
                          _problemsSplitter(theme, box.maxHeight),
                          SizedBox(
                            height: _clampProblems(
                              _problemsHeight,
                              box.maxHeight,
                            ),
                            child: ReportProblemsPanel(
                              controller: _c,
                              theme: theme,
                            ),
                          ),
                        ],
                      )
                    : surface;
                final bool design = _c.mode == ReportDesignMode.design;
                return Stack(
                  key: _workKey,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (design)
                          SizedBox(
                            width: ReportToolbox.width,
                            child: ReportToolbox(
                              key: _toolboxKey,
                              entries: _insertTools,
                              heading: _t('Insert'),
                              active: _c.tool,
                              theme: theme,
                              onPressed: (ReportDesignTool tool) {
                                _activate();
                                _c.tool = tool;
                              },
                              onHover: _onToolHover,
                              onDragStart: _startDrag,
                            ),
                          ),
                        if (design && _panels > 0)
                          SizedBox(
                            width: _panels,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (_structureShown)
                                  Expanded(
                                    child: ReportStructurePanel(
                                      controller: _c,
                                      theme: theme,
                                      onActivate: _activate,
                                      onContextMenu: _canvasMenu,
                                    ),
                                  ),
                                if (_structureShown && _fieldsShown)
                                  Container(height: 1, color: theme.pageBorder),
                                if (_fieldsShown)
                                  Expanded(
                                    child: ReportFieldPanel(
                                      controller: _c,
                                      theme: theme,
                                      onDragStart: _startDrag,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        Expanded(child: work),
                        _splitter(theme, box.maxWidth),
                        SizedBox(
                          width: width,
                          child: ReportInspector(
                            key: _inspectorKey,
                            controller: _c,
                            theme: theme,
                            onChoose: _inspectorChoice,
                            onActivate: _activate,
                          ),
                        ),
                      ],
                    ),
                    if (design) _toolCard(box),
                    if (_dragItem case final ReportDragItem item)
                      _dragChip(item),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SplitterPainter extends CustomPainter {
  const _SplitterPainter({
    required this.line,
    required this.accent,
    required this.active,
    this.vertical = true,
  });

  final Color line;
  final Color accent;
  final bool active;

  /// A vertical line between side-by-side panes; false for a horizontal
  /// line between stacked panes.
  final bool vertical;

  @override
  void paint(Canvas canvas, Size size) {
    if (active) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = accent.withValues(alpha: 0.12),
      );
    }
    final Offset mid = size.center(Offset.zero);
    canvas.drawLine(
      vertical ? Offset(mid.dx, 0) : Offset(0, mid.dy),
      vertical ? Offset(mid.dx, size.height) : Offset(size.width, mid.dy),
      Paint()
        ..color = active ? accent : line
        ..strokeWidth = active ? 2 : 1,
    );
    if (active) {
      final Paint dot = Paint()..color = accent;
      for (int i = -1; i <= 1; i++) {
        canvas.drawCircle(
          vertical ? mid + Offset(0, i * 6.0) : mid + Offset(i * 6.0, 0),
          1.6,
          dot,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SplitterPainter old) =>
      old.line != line ||
      old.accent != accent ||
      old.active != active ||
      old.vertical != vertical;
}
