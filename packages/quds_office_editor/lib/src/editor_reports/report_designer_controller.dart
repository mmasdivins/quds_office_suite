import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import '../editor_sheet/inline_cell_editor.dart';
import 'report_designer_strings.dart';
import 'report_drag_item.dart';

/// Pointer tool of the report designer canvas.
enum ReportDesignTool {
  /// Select, move, and resize.
  select,

  /// Draw a text box.
  text,

  /// Draw an image frame.
  image,

  /// Draw the space of a Word document.
  word,

  /// Draw the space of a formatted text (`.docx`) that comes from the data.
  richText,

  /// Draw a repeating table.
  table,

  /// Draw a Code 128 barcode.
  barcode,

  /// Draw a QR code.
  qr,

  /// Draw a line.
  line,

  /// Draw a rectangle.
  rectangle,

  /// Draw an ellipse.
  ellipse,

  /// Draw a chart.
  chart,

  /// Draw a shape map.
  map,

  /// A text box that prints the page number.
  pageNumber,

  /// A text box that prints the page number and the page count.
  pages,

  /// A text box that prints the date.
  date,

  /// A text box that prints the report name.
  reportName,

  /// A text box that prints the current row number.
  rowNumber,

  /// A text box that prints the sum of a column.
  total,

  /// Draw a rounded rectangle.
  rounded,

  /// A signature line with a caption.
  signature,

  /// Adds another detail section.
  section,

  /// Draw a crosstab.
  crosstab,

  /// Draw a subreport frame.
  subreport,

  /// Draw a text box that the reader of the PDF can fill in.
  field,

  /// Draw a box that the reader of the PDF can tick.
  checkBox,
}

/// A place of a report that can have a script: the report itself, or a band
/// or an element before or after it prints.
class ReportScriptSlot {
  const ReportScriptSlot._({
    required this.path,
    required this.ownerPath,
    required this.owner,
    required this.property,
    this.band,
    this.section = 0,
    this.level = 0,
    this.elementId,
  });

  /// Every place of [t], in the order of the report.
  static List<ReportScriptSlot> of(ReportTemplate t) {
    const List<String> events = <String>['beforePrint', 'afterPrint'];
    return <ReportScriptSlot>[
      const ReportScriptSlot._(
        path: 'Script',
        ownerPath: '',
        owner: '',
        property: 'script',
      ),
      for (final ReportBand b in t.bands) ...<ReportScriptSlot>[
        for (final String event in events)
          ReportScriptSlot._(
            path: 'Bands/${b.kind.xmlName}@$event',
            ownerPath: 'Bands/${b.kind.xmlName}',
            owner: b.kind.xmlName,
            property: event,
            band: b.kind,
            section: b.section,
            level: groupLevelOf(b),
          ),
        for (final (int i, ReportElement e) in b.elements.indexed)
          for (final String event in events)
            ReportScriptSlot._(
              path: 'Bands/${b.kind.xmlName}/${e.displayName}[$i]@$event',
              ownerPath: 'Bands/${b.kind.xmlName}/${e.displayName}[$i]',
              owner: e.displayName,
              property: event,
              band: b.kind,
              section: b.section,
              level: groupLevelOf(b),
              elementId: e.id,
            ),
      ],
    ];
  }

  /// Path of the script in [ReportScriptProblem.path].
  final String path;

  /// [path], made different for each of several bands of a kind.
  String get key =>
      '$path${section == 0 ? '' : '#$section'}${level == 0 ? '' : '.$level'}';

  /// Which group of its list [band] is of; 0 for the other bands.
  static int groupLevelOf(ReportBand band) =>
      band.kind == ReportBandKind.groupHeader ||
          band.kind == ReportBandKind.groupFooter
      ? band.level
      : 0;

  /// [path] without the event.
  final String ownerPath;

  /// Name of the band or element; empty for the report.
  final String owner;

  /// `script`, `beforePrint`, or `afterPrint`.
  final String property;

  /// Band that has the script, or its element. Null for the report.
  final ReportBandKind? band;

  /// Data section of [band].
  final int section;

  /// Group of [band], see [ReportBand.level].
  final int level;

  /// Element that has the script. Null for the report and for bands.
  final String? elementId;

  /// Band of the script in [t].
  ReportBand? bandIn(ReportTemplate t) =>
      band == null ? null : t.bandIn(band!, section, level: level);

  /// What `this` is in the script: an element or a band of [t], or null.
  Object? objectIn(ReportTemplate t) =>
      elementId == null ? bandIn(t) : t.findElement(elementId!)?.$2;

  /// The script that the base report of [t] has here; empty when it has none
  /// or this is not inherited.
  String readBase(ReportTemplate t) {
    final Object? owner = objectIn(t);
    return band != null && owner == null
        ? ''
        : t.base?.scriptOf(t, owner, property) ?? '';
  }

  /// The script in [t]; empty when there is none.
  String read(ReportTemplate t) => switch (objectIn(t)) {
    final ReportElement e =>
      (property == 'beforePrint' ? e.beforePrint : e.afterPrint) ?? '',
    final ReportBand b =>
      (property == 'beforePrint' ? b.beforePrint : b.afterPrint) ?? '',
    _ => band == null ? t.script : '',
  };

  /// Changes the script in [t].
  void write(ReportTemplate t, String source) {
    final String? value = source.trim().isEmpty ? null : source;
    switch (objectIn(t)) {
      case final ReportElement e:
        property == 'beforePrint'
            ? e.beforePrint = value
            : e.afterPrint = value;
      case final ReportBand b:
        property == 'beforePrint'
            ? b.beforePrint = value
            : b.afterPrint = value;
      default:
        if (band == null) {
          t.script = value ?? '';
        }
    }
  }
}

/// Alignment and sizing commands for the selection.
enum ReportAlignAction {
  /// Align left edges.
  left,

  /// Align horizontal centers.
  centerX,

  /// Align right edges.
  right,

  /// Align top edges.
  top,

  /// Align vertical centers.
  middle,

  /// Align bottom edges.
  bottom,

  /// Equal horizontal gaps (three or more elements).
  distributeX,

  /// Equal vertical gaps (three or more elements).
  distributeY,

  /// Match the primary element's width.
  sameWidth,

  /// Match the primary element's height.
  sameHeight,
}

/// Designer surface: the band canvas or the paginated live preview.
enum ReportDesignMode {
  /// Band canvas.
  design,

  /// Paginated preview generated by the engine from mock data.
  preview,

  /// Data explorer: the tables and fields the report is generated from.
  data,
}

/// How the inspector edits a property value.
enum ReportPropertyKind {
  /// Single-line text.
  text,

  /// Multi-line text (template text with placeholders).
  multiline,

  /// Length in the template unit (`12.5mm`).
  length,

  /// Plain number.
  number,

  /// On / off.
  toggle,

  /// One of [ReportProperty.options].
  choice,

  /// Palette name, `#RRGGBB`, or CSS color name.
  color,

  /// Expression without `{{ }}` (`item.qty > 0`).
  expression,

  /// Button; clicking calls [ReportDesignerController.setProperty] with
  /// [ReportProperty.value] as the value.
  action,

  /// Read-only text ([ReportProperty.value]).
  note,
}

/// One inspector row. Values are strings so every kind shares one editor;
/// [ReportDesignerController.setProperty] parses them back with type checks.
@immutable
class ReportProperty {
  /// ReportProperty API.
  const ReportProperty({
    required this.key,
    required this.label,
    required this.kind,
    required this.value,
    required this.group,
    this.options = const <String>[],
    this.hint = '',
    this.presets = const <String>[],
    this.step,
    this.min,
    this.pair = false,
    this.glyph,
    this.nest,
  });

  /// Stable key passed to [ReportDesignerController.setProperty].
  final String key;

  /// Display label.
  final String label;

  /// Editor kind.
  final ReportPropertyKind kind;

  /// Current value as text (`true`/`false` for toggles).
  final String value;

  /// Section heading.
  final String group;

  /// Allowed values for [ReportPropertyKind.choice].
  final List<String> options;

  /// Shown dimmed when [value] is empty (`auto`, `inherit`, `none`).
  final String hint;

  /// Suggested values for textual kinds (font sizes, format specs); the
  /// user can still type anything.
  final List<String> presets;

  /// Increment of the stepper buttons for numeric kinds (null: no stepper).
  final double? step;

  /// Lowest value the stepper produces.
  final double? min;

  /// Shares a row with the next paired property (X/Y, Width/Height).
  final bool pair;

  /// Toggle drawn as an icon button (`bold`, `italic`, `underline`);
  /// adjacent glyph toggles share one row.
  final String? glyph;

  /// Shown inside the format box of this target (`title`, `labels`, `legend`)
  /// instead of as its own row.
  final String? nest;

  /// Whether a click opens the inline text editor.
  bool get isTextual =>
      kind != ReportPropertyKind.toggle &&
      kind != ReportPropertyKind.choice &&
      kind != ReportPropertyKind.action &&
      kind != ReportPropertyKind.note;

  /// Whether the value is numeric with a stepper.
  bool get isSteppable =>
      step != null &&
      (kind == ReportPropertyKind.number || kind == ReportPropertyKind.length);

  /// Copy with presentation metadata replaced.
  ReportProperty decorate({
    String? label,
    String? hint,
    List<String>? presets,
    double? step,
    double? min,
    bool? pair,
    String? glyph,
  }) => ReportProperty(
    key: key,
    label: label ?? this.label,
    kind: kind,
    value: value,
    group: group,
    options: options,
    hint: hint ?? this.hint,
    presets: presets ?? this.presets,
    step: step ?? this.step,
    min: min ?? this.min,
    pair: pair ?? this.pair,
    glyph: glyph ?? this.glyph,
    nest: nest,
  );
}

class _Snapshot {
  _Snapshot(
    this.template,
    this.selection,
    this.band,
    this.section,
    this.level,
    this.images,
    this.shapes,
    this.documents,
    this.fonts,
    this.sample,
  );

  final ReportTemplate template;
  final List<String> selection;
  final ReportBandKind? band;
  final int section;
  final int level;
  final Map<String, Uint8List> images;
  final Map<String, Uint8List> shapes;
  final Map<String, Uint8List> documents;
  final Map<String, ReportFontFiles> fonts;
  final Map<String, Object?>? sample;
}

/// Pages of the report inspector.
enum ReportInspectorPage {
  /// The selection's properties, else the band's, else report settings.
  properties,

  /// Template variables (`Variables.*`).
  variables,

  /// Images embedded in the `.qrep` package.
  images,

  /// Fonts embedded in the `.qrep` package, and device fonts to embed.
  fonts,
}

/// Asks the host for a PNG / JPEG file; completes with null when cancelled.
typedef ReportImagePicker =
    Future<({String name, Uint8List bytes})?> Function();

/// Asks the host for a Word document (`.docx`); completes with null when
/// cancelled.
typedef ReportDocumentPicker =
    Future<({String name, Uint8List bytes})?> Function();

/// Asks the host for TrueType files (`.ttf`); completes with null or an empty
/// list when cancelled.
typedef ReportFontPicker =
    Future<List<({String name, Uint8List bytes})>?> Function();

/// Asks the host for a data file (`.json` or `.csv`); completes with null
/// when cancelled.
typedef ReportDataPicker = Future<({String name, String text})?> Function();

/// Asks the host for a shapefile (`.shp`, with [attributes] the `.dbf`),
/// GeoJSON, or a `.qmap` layer. Completes with null when cancelled.
typedef ReportShapePicker =
    Future<({String name, Uint8List bytes, Uint8List? attributes})?> Function();

/// A column of the data explorer: declared in the template's
/// [ReportDataSchema] ([inSchema]) or found in the data.
class ReportDataColumnView {
  /// ReportDataColumnView API.
  const ReportDataColumnView({
    required this.name,
    required this.type,
    this.expression,
    this.format,
    this.description = '',
    this.inSchema = false,
    this.error,
  });

  /// Field name in each row.
  final String name;

  /// Declared type, else the type inferred from the values.
  final ReportDataType type;

  /// Row expression of a calculated column.
  final String? expression;

  /// Display format (`n2`).
  final String? format;

  /// description API.
  final String description;

  /// Whether the template's data schema declares the column.
  final bool inSchema;

  /// Why [expression] does not parse, if it does not.
  final String? error;

  /// Whether the values come from [expression].
  bool get isCalculated {
    final String? e = expression;
    return e != null && e.trim().isNotEmpty;
  }
}

/// A table of the data explorer: a data set (`items`), or with an empty
/// [name] the report's single-value fields (one row per field).
class ReportDataTableView {
  /// ReportDataTableView API.
  const ReportDataTableView({
    required this.name,
    required this.columns,
    required this.rows,
    this.description = '',
    this.inSchema = false,
  });

  /// Data path; empty for the fields table.
  final String name;

  /// columns API.
  final List<ReportDataColumnView> columns;

  /// Cell values, row-major (types applied, calculated columns evaluated).
  final List<List<ReportValue>> rows;

  /// description API.
  final String description;

  /// Whether the template's data schema declares the table.
  final bool inSchema;

  /// Whether this lists the single-value fields.
  bool get isFields => name.isEmpty;

  /// Name shown in the explorer.
  String get title => isFields ? 'Fields' : name;
}

/// Fonts installed on the device, listed on the inspector's Fonts page so
/// they can be embedded in the report.
abstract interface class ReportDeviceFonts {
  /// Families with at least one embeddable TrueType face, sorted.
  Future<List<String>> families();

  /// Regular and bold faces of [family]; null when it has neither.
  Future<ReportFontFiles?> load(String family);
}

/// A [ReportDeviceFonts] that also reports which writing systems each
/// family covers, so font pickers preview it in its own script.
abstract interface class ReportDeviceFontScripts {
  /// Scripts per family (keys as in [ReportDeviceFonts.families]).
  Future<Map<String, Set<ReportScript>>> scripts();
}

/// State of a report designer: template, selection, undo history, tools,
/// inline editors, and the cached live preview.
///
/// Geometry passed in and out of the "physical" helpers is in page points
/// with x measured from the left page edge, so mirrored RTL templates
/// (`ReportTemplate.mirrored`) edit naturally; the template keeps its
/// authored coordinates.
class ReportDesignerController extends ChangeNotifier {
  /// ReportDesignerController API.
  ReportDesignerController({
    ReportTemplate? template,
    ReportFontRegistry? fonts,
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    Map<String, ReportFontFiles>? embeddedFonts,
    Map<String, Object?>? mockData,
    Map<String, Object?>? sampleData,
    this.clock,
    this.userName = 'Designer',
    this.mockRows = 12,
    this.undoLimit = 100,
    this.imagePicker,
    this.imageLoader,
    this.fontPicker,
    this.dataPicker,
    this._deviceFonts,
  }) : _template = template ?? ReportTemplate(),
       fonts = fonts ?? ReportFontRegistry(),
       images = images ?? <String, Uint8List>{},
       shapes = shapes ?? <String, Uint8List>{},
       documents = documents ?? <String, Uint8List>{},
       embeddedFonts = embeddedFonts ?? <String, ReportFontFiles>{},
       _mockOverride = mockData,
       _sample = sampleData == null ? null : _revive(sampleData) {
    _template.assignElementNames();
  }

  /// Parses [xml]. A template with errors still opens, and the errors are
  /// in [loadDiagnostics]; throws [ReportTemplateException] only when the
  /// XML cannot be read at all.
  factory ReportDesignerController.fromXml(
    String xml, {
    ReportFontRegistry? fonts,
    Map<String, Uint8List>? images,
    Map<String, ReportFontFiles>? embeddedFonts,
    Map<String, Object?>? mockData,
    Map<String, Object?>? sampleData,
    DateTime Function()? clock,
  }) {
    final ReportParseResult parsed = _parseReadable(xml);
    return ReportDesignerController(
      template: parsed.template,
      fonts: fonts,
      images: images,
      embeddedFonts: embeddedFonts,
      mockData: mockData,
      sampleData: sampleData,
      clock: clock,
    ).._loadDiagnostics = parsed.diagnostics;
  }

  static ReportParseResult _parseReadable(String xml) {
    final ReportParseResult parsed = QudsReportXmlParser().parse(xml);
    if (!parsed.readable) {
      throw ReportTemplateException(parsed.diagnostics);
    }
    return parsed;
  }

  List<ReportDiagnostic> _loadDiagnostics = const <ReportDiagnostic>[];

  /// What the parser reported when the current file was opened (errors and
  /// warnings). A file with errors still opens, so a host can tell the user
  /// what to fix; [validate] reports the template as it is now.
  List<ReportDiagnostic> get loadDiagnostics => _loadDiagnostics;

  /// Opens `.qrep` bytes (package ZIP or legacy plain XML) with their
  /// embedded images and fonts.
  ///
  /// A report that inherits from another is brought up to date with the one
  /// that [baseResolver] finds.
  ///
  /// Throws [ReportPackageException] or [ReportTemplateException].
  factory ReportDesignerController.fromPackage(
    Uint8List bytes, {
    ReportFontRegistry? fonts,
    Map<String, Object?>? mockData,
    DateTime Function()? clock,
    ReportBaseResolver? baseResolver,
  }) => ReportDesignerController(fonts: fonts, clock: clock)
    ..baseResolver = baseResolver
    ..loadPackage(bytes)
    .._mockOverride = mockData;

  ReportTemplate _template;

  /// Finds the base of a report that inherits from another when it is opened
  /// ([loadPackage]). Without it, or when it returns null, the copy of the
  /// base saved in the report is used.
  ReportBaseResolver? baseResolver;

  /// Host fonts (the bundled faces by default). The preview and exports use
  /// [effectiveFonts]: these plus [embeddedFonts].
  ReportFontRegistry fonts;

  /// TrueType families embedded in the report and saved inside the `.qrep`
  /// package by [toPackage], so it renders the same on machines without
  /// them. A host family of the same name wins.
  ///
  /// Edit them through [addFont], [embedFont] and [removeFont] so the
  /// changes are undoable; loading another template replaces them.
  final Map<String, ReportFontFiles> embeddedFonts;

  /// Host file picker behind the Fonts page's "Import font file…" button;
  /// hidden while null.
  ReportFontPicker? fontPicker;

  /// Images embedded in the report (`<Image source="logo"/>`), saved inside
  /// the `.qrep` package by [toPackage].
  ///
  /// Edit them through [addImage], [renameImage] and [removeImage] so the
  /// changes are undoable; loading another template replaces them.
  final Map<String, Uint8List> images;

  /// Embedded shape layers (`shape="districts"`), saved as `shapes/*.qmap`.
  final Map<String, Uint8List> shapes;

  /// Embedded Word documents (`src="terms"` on a Word document), saved as
  /// `documents/*.docx`. Edit them through [addDocument] and
  /// [replaceDocument] so the changes are undoable.
  final Map<String, Uint8List> documents;

  /// Host file picker behind "Import Word document…"; the button is hidden
  /// while it is null.
  ReportDocumentPicker? documentPicker;

  /// Host file picker for "Import shapes…" (`.shp` plus optional `.dbf`,
  /// GeoJSON, or a `.qmap` layer). Hidden while null.
  ReportShapePicker? shapePicker;

  /// Host file picker behind the inspector's "Import image…" buttons; the
  /// buttons are hidden while it is null.
  ReportImagePicker? imagePicker;

  /// Reads the pictures that a report names by their path, for the preview
  /// and the files it exports; see [QudsReportEngine.imageLoader].
  final Uint8List? Function(String path)? imageLoader;

  /// Opens the script editor; behind the inspector's "Edit scripts" button,
  /// which is hidden while it is null.
  VoidCallback? scriptEditor;

  /// Opens the window that writes a query: that of a table, or null for a new
  /// one. While it is null, queries are written in the inspector.
  void Function(String? table)? queryEditor;

  /// Clock for `System.CurrentDate` in the preview.
  final DateTime Function()? clock;

  /// `System.UserName` in the preview.
  final String userName;

  /// Rows generated by [ReportMockData.infer] when no data is set.
  int mockRows;

  /// Maximum undo depth.
  final int undoLimit;

  Map<String, Object?>? _mockOverride;
  Map<String, Object?>? _mockInferred;
  Map<String, Object?>? _shapeOverlay;
  Map<String, Object?>? _shapeOverlayBase;
  String _shapeOverlayStamp = '';
  Map<String, String>? _shapeTableNames;
  String _shapeTableNamesStamp = '';
  final Map<String, _ShapeRows> _shapeRows = <String, _ShapeRows>{};
  int _mockRevision = -1;

  /// Host file picker behind the data explorer's "Import CSV / JSON…"
  /// button; hidden while null.
  ReportDataPicker? dataPicker;

  Map<String, Object?>? _sample;
  var _dataRevision = 0;
  String? _dataTable;
  var _dataRow = -1;
  var _dataColumn = -1;
  List<ReportDataTableView>? _dataViews;
  String _dataViewsKey = '';
  Map<String, Object?>? _completionData;
  String _completionDataKey = '';
  List<String> _fieldPaths = const <String>[];

  ReportDeviceFonts? _deviceFonts;
  List<String>? _deviceFamilies;
  Object? _deviceError;
  var _deviceLoading = false;
  var _fontSearch = '';
  final Set<String> _embedding = <String>{};
  String? _notice;
  ReportFontRegistry? _merged;
  ReportFontRegistry? _mergedBase;
  int _mergedRevision = -1;
  var _fontsRevision = 0;

  bool _disposed = false;
  ReportInspectorPage _inspectorPage = ReportInspectorPage.properties;

  /// Open map format box: `title`, `labels`, or `legend`.
  String? _formatBox;

  /// Which map text's format box is open.
  String? get formatBox => _formatBox;

  /// Opens the format box of [target], or closes it when it is already open.
  void toggleFormatBox(String target) {
    _formatBox = _formatBox == target ? null : target;
    notifyListeners();
  }

  String _selectionKey = '|null';

  final List<_Snapshot> _undo = <_Snapshot>[];
  final List<_Snapshot> _redo = <_Snapshot>[];
  _Snapshot? _gestureBase;
  var _gestureChanged = false;

  final List<String> _selection = <String>[];
  ReportBandKind? _selectedBand;
  int _selectedSection = 0;

  /// Group of the selected group header or footer.
  int _selectedLevel = 0;
  List<ReportElement> _clipboard = <ReportElement>[];
  ReportBandKind? _clipboardBand;

  var _revision = 0;
  ReportDocumentLayout? _preview;
  Object? _previewError;
  int _previewRevision = -1;

  ReportDesignTool _tool = ReportDesignTool.select;
  ReportDesignMode _mode = ReportDesignMode.design;
  double _zoom = 1;

  /// Draw the snap grid.
  var showGrid = true;

  /// Snap moves and resizes to the grid.
  var snapToGrid = true;

  /// Snap to other elements, band edges, and margins.
  var snapToGuides = true;

  /// Grid pitch in points (default 1 mm).
  var gridSize = 72 / 25.4;

  /// Element whose text is being edited on the canvas.
  String? editingId;

  /// IME session for on-canvas text editing.
  late final InlineCellEditor textEditor = InlineCellEditor(
    onCommit: _commitCanvasText,
    onChanged: notifyListeners,
    commitOnNewline: false,
  );

  /// Inspector property being edited, if any.
  String? editingProperty;

  /// IME session for inspector values.
  late final InlineCellEditor propertyEditor = InlineCellEditor(
    onCommit: _commitPropertyText,
    onChanged: notifyListeners,
  );

  ReportCompletionResult? _completion;
  String _completionKey = '';
  String _completionText = '';
  var _completionIndex = 0;
  var _completionForced = false;
  int? _completionDismissedAt;

  static const Set<String> _formatKeys = <String>{'format', 'valueFormat'};

  // ------------------------------------------------------------ completion

  /// Editor the suggestions apply to: the canvas text editor or the
  /// inspector value editor.
  InlineCellEditor? get completionEditor {
    if (editingId != null && textEditor.editing) {
      return textEditor;
    }
    if (editingProperty != null && propertyEditor.editing) {
      return propertyEditor;
    }
    return null;
  }

  /// Suggestions at the caret of [completionEditor], or null.
  ReportCompletionResult? get completion {
    final InlineCellEditor? ed = completionEditor;
    final bool font =
        ed != null &&
        identical(ed, propertyEditor) &&
        isFontKey(editingProperty ?? '');
    if (ed == null || (ed.hasSelection && !font)) {
      return null;
    }
    final String text = ed.formulaBar;
    final String key =
        '${editingId ?? ''}|${editingProperty ?? ''}|${ed.caretIndex}|'
        '$_completionForced|${_completionDismissedAt ?? -1}|'
        '${_deviceFamilies?.length ?? -1}|$_fontsRevision|${ed.hasSelection}|'
        '$text';
    if (key == _completionKey) {
      return _completion;
    }
    if (text != _completionText) {
      _completionIndex = 0;
      _completionText = text;
    }
    _completionKey = key;
    ReportCompletionResult? r = _computeCompletion(ed, text);
    if (r != null && r.start == _completionDismissedAt) {
      r = null;
    } else if (r == null || r.start != _completionDismissedAt) {
      _completionDismissedAt = null;
    }
    if (r == null) {
      _completionForced = false;
    } else if (_completionIndex >= r.items.length) {
      _completionIndex = 0;
    }
    _completion = r;
    return r;
  }

  /// Highlighted suggestion.
  int get completionIndex => _completionIndex;

  /// [mockData] as the report sees it: schema types applied and calculated
  /// columns filled in, so suggestions offer them.
  Map<String, Object?> get _preparedData {
    final String key = '$_revision|$_dataRevision|$mockRows';
    final Map<String, Object?>? cached = _completionData;
    if (cached != null && key == _completionDataKey) {
      return cached;
    }
    final Map<String, Object?> raw = mockData;
    Map<String, Object?> prepared = raw;
    if (!_template.dataSchema.isEmpty) {
      try {
        final Object plain = engine.prepare(raw).toDart();
        if (plain is Map<String, Object?>) {
          prepared = plain;
        }
      } on Object {
        prepared = raw;
      }
    }
    _completionData = prepared;
    _completionDataKey = key;
    return prepared;
  }

  static const Set<String> _scriptKeys = <String>{
    'script',
    'beforePrint',
    'afterPrint',
  };

  // ------------------------------------------------------------- scripts

  /// Mistakes in the scripts of [template], a copy of the report.
  List<ReportScriptProblem> checkScripts(ReportTemplate template) =>
      ReportScriptRuntime.check(
        template,
        knowsFunction: engine.expressions.knowsFunction,
      );

  /// Lays out [template], a copy of the report, with the preview data.
  /// Returns the warnings that it has because of its scripts.
  List<String> runScripts(ReportTemplate template) {
    final ReportTemplate plain = template.copy();
    for (final ReportScriptSlot s in ReportScriptSlot.of(plain)) {
      s.write(plain, '');
    }
    try {
      final List<String> all = _engineOf(template).layout(mockData).warnings;
      if (all.isEmpty) {
        return all;
      }
      final Set<String> others = _engineOf(
        plain,
      ).layout(mockData).warnings.toSet();
      return <String>[
        for (final String w in all)
          if (!others.contains(w)) w,
      ];
    } on Object catch (e) {
      return <String>['$e'];
    }
  }

  /// Suggestions at [caret] in [text], the script of [slot] in [template].
  ReportCompletionResult? completeScript(
    ReportTemplate template,
    ReportScriptSlot slot,
    String text,
    int caret, {
    bool force = false,
  }) => ReportCompleter(
    template: template,
    band: slot.bandIn(template),
    data: _preparedData,
  ).completeScript(text, caret, self: slot.objectIn(template), force: force);

  /// Changes several scripts in one undo step.
  void setScripts(Map<ReportScriptSlot, String> scripts) => _mutate(() {
    var any = false;
    scripts.forEach((ReportScriptSlot slot, String source) {
      if (slot.read(_template) != source) {
        slot.write(_template, source);
        any = true;
      }
    });
    return any;
  });

  ReportProperty _editScripts() => ReportProperty(
    key: 'script.edit',
    label: 'Edit scripts',
    kind: ReportPropertyKind.action,
    value: '',
    group: 'Script',
  );

  List<ReportProperty> _scriptProps(String? before, String? after) =>
      <ReportProperty>[
        if (scriptEditor != null) _editScripts(),
        ReportProperty(
          key: 'beforePrint',
          label: 'Before print',
          kind: ReportPropertyKind.multiline,
          value: before ?? '',
          group: 'Script',
        ),
        ReportProperty(
          key: 'afterPrint',
          label: 'After print',
          kind: ReportPropertyKind.multiline,
          value: after ?? '',
          group: 'Script',
        ),
      ];

  ReportCompletionResult? _computeCompletion(InlineCellEditor ed, String text) {
    final ReportBand? band;
    final ReportElement? e = editingId != null
        ? _template.findElement(editingId!)?.$2
        : primary;
    if (e != null) {
      band = _template.findElement(e.id)?.$1;
    } else {
      band = currentBand;
    }
    final bool formulaColumn =
        (editingProperty ?? '') == 'data.col.expression' && !dataTable.isFields;
    final ReportChartElement? map =
        (editingProperty ?? '') == 'labelField' &&
            e is ReportChartElement &&
            e.chartType.isShapeMap &&
            !ReportShapes.isWorld(e.shape)
        ? e
        : null;
    final String? mapTable = map == null ? null : shapeTableName(map.shape);
    final ReportCompleter completer = ReportCompleter(
      template: _template,
      band: band,
      data: _preparedData,
      rowTable: formulaColumn ? dataTable.name : mapTable,
      rowSource: mapTable,
      rowFieldsOnly: map != null,
    );
    final int caret = ed.caretIndex;
    if (identical(ed, textEditor)) {
      return completer.complete(text, caret, force: _completionForced);
    }
    final String key = editingProperty ?? '';
    ReportPropertyKind? kind;
    for (final ReportProperty p in properties) {
      if (p.key == key) {
        kind = p.kind;
      }
    }
    if (_scriptKeys.contains(key)) {
      return completer.completeScript(
        text,
        caret,
        self: key == 'script' ? null : e ?? band,
        force: _completionForced,
      );
    }
    if (key == 'data.sql') {
      return null;
    }
    final String leaf = key.split('.').last;
    if (_formatKeys.contains(leaf)) {
      return completer.completeFormat(text, caret);
    }
    if (isFontKey(key)) {
      return _fontCompletion(
        text,
        query: ed.hasSelection ? '' : text,
        installedOnly: key == 'font.add',
      );
    }
    return switch (kind) {
      ReportPropertyKind.expression => completer.complete(
        text,
        caret,
        expression: true,
        force: _completionForced,
      ),
      ReportPropertyKind.text || ReportPropertyKind.multiline =>
        completer.complete(text, caret, force: _completionForced),
      _ => null,
    };
  }

  /// Moves the highlight by [delta] (wraps).
  void moveCompletion(int delta) {
    final ReportCompletionResult? r = completion;
    if (r == null) {
      return;
    }
    final int n = r.items.length;
    _completionIndex = ((_completionIndex + delta) % n + n) % n;
    notifyListeners();
  }

  /// Inserts suggestion [index] (default: the highlighted one).
  bool acceptCompletion([int? index]) {
    final InlineCellEditor? ed = completionEditor;
    final ReportCompletionResult? r = completion;
    if (ed == null || r == null) {
      return false;
    }
    final int i = index ?? _completionIndex;
    if (i < 0 || i >= r.items.length) {
      return false;
    }
    final ReportCompletionItem item = r.items[i];
    _completionForced = false;
    _completionDismissedAt = r.start;
    ed.replaceRange(r.start, r.end, item.insert);
    if (item.caretBack > 0) {
      ed.setCaret(r.start + item.insert.length - item.caretBack);
    }
    if (identical(ed, propertyEditor) && isFontKey(editingProperty ?? '')) {
      commitPropertyEdit();
    }
    return true;
  }

  /// Hides the suggestions until the caret moves to another word.
  void dismissCompletion() {
    final ReportCompletionResult? r = completion;
    if (r == null) {
      return;
    }
    _completionForced = false;
    _completionDismissedAt = r.start;
    notifyListeners();
  }

  /// Shows suggestions even without a typed prefix (Ctrl+Space).
  void triggerCompletion() {
    if (completionEditor == null) {
      return;
    }
    _completionForced = true;
    _completionDismissedAt = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ template

  /// Template being designed (mutated in place by the designer).
  ReportTemplate get template => _template;

  /// Increments on every template change (not on selection changes).
  int get revision => _revision;

  /// Serializes the template.
  String toXml() => const QudsReportXmlWriter().write(_template);

  /// `.qrep` package bytes: the layout XML plus the embedded [images],
  /// [embeddedFonts], and [sampleData].
  Uint8List toPackage() => ReportPackage(
    xml: toXml(),
    images: images,
    shapes: shapes,
    documents: documents,
    fonts: embeddedFonts,
    sampleData: _sample,
    subreports: _template.subreports,
    base: _template.base,
  ).encode();

  /// Replaces the template, [images], [embeddedFonts] and [sampleData] from
  /// `.qrep` bytes (package ZIP or legacy plain XML); clears history and
  /// selection.
  ///
  /// Throws [ReportPackageException], or [ReportTemplateException] when the
  /// layout cannot be read at all. Template errors are in [loadDiagnostics],
  /// with those of finding its base ([baseResolver]).
  void loadPackage(Uint8List bytes) {
    final ReportPackage saved = ReportPackage.decode(bytes);
    final ReportBaseResolver? resolver = baseResolver;
    if (resolver == null) {
      _loadPackage(saved);
      return;
    }
    final ReportResolution resolution = ReportInheritance.resolve(
      saved,
      resolver,
    );
    _loadPackage(resolution.package, resolution.diagnostics);
  }

  /// Starts a new report that inherits from the report [base], which the
  /// host finds again under [report] ([baseResolver]); clears history and
  /// selection.
  ///
  /// Throws [ReportPackageException] or [ReportTemplateException] when
  /// [base] cannot be used.
  void loadDerived(Uint8List base, {required String report, String? name}) {
    ReportPackage package = ReportPackage.decode(base);
    if (baseResolver case final ReportBaseResolver resolver) {
      package = ReportInheritance.resolve(package, resolver).package;
    }
    _loadPackage(ReportInheritance.derive(package, report: report, name: name));
  }

  void _loadPackage(
    ReportPackage package, [
    List<ReportDiagnostic> diagnostics = const <ReportDiagnostic>[],
  ]) {
    loadXml(
      package.xml,
      images: package.images,
      shapes: package.shapes,
      documents: package.documents,
      fonts: package.fonts,
      sampleData: package.sampleData,
      subreports: package.subreports,
      base: package.base,
    );
    if (diagnostics.isNotEmpty) {
      _loadDiagnostics = <ReportDiagnostic>[
        ...diagnostics,
        ..._loadDiagnostics,
      ];
      _problemsRevision = -1;
      notifyListeners();
    }
  }

  /// Replaces the template from [xml], the embedded images with [images],
  /// the embedded fonts with [fonts] and the sample data with [sampleData]
  /// (none by default); clears history and selection.
  ///
  /// A template with errors still opens, with the errors in
  /// [loadDiagnostics]. Throws [ReportTemplateException] only when [xml]
  /// cannot be read at all.
  void loadXml(
    String xml, {
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    Map<String, ReportFontFiles>? fonts,
    Map<String, Object?>? sampleData,
    Map<String, String>? subreports,
    ReportBase? base,
  }) {
    final ReportParseResult parsed = _parseReadable(xml);
    parsed.template.base = base;
    if (subreports != null) {
      parsed.template.subreports.addAll(subreports);
    }
    replaceTemplate(
      parsed.template,
      images: images,
      shapes: shapes,
      documents: documents,
      fonts: fonts,
      sampleData: sampleData,
    );
    _loadDiagnostics = parsed.diagnostics;
    _problemsRevision = -1;
  }

  /// Loads a ready-made template with its pre-saved images, fonts, and
  /// sample data.
  void loadTemplate(ReportTemplateInfo info) => _loadPackage(info.package());

  /// Replaces the template, the embedded images with [images], the
  /// embedded fonts with [fonts] and the sample data with [sampleData]
  /// (none by default); clears history and selection. Unnamed elements get
  /// unique names ([ReportTemplate.assignElementNames]).
  void replaceTemplate(
    ReportTemplate template, {
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    Map<String, ReportFontFiles>? fonts,
    Map<String, Object?>? sampleData,
  }) {
    _dropSubreport();
    _endEdits();
    _template = template;
    runtimeVariables.clear();
    _template.assignElementNames();
    _loadDiagnostics = const <ReportDiagnostic>[];
    _problemsRevision = -1;
    _activeProblem = null;
    _highlightProperty = null;
    _sample = sampleData == null ? null : _revive(sampleData);
    _dataTable = null;
    _dataRow = -1;
    _dataColumn = -1;
    _queryRows.clear();
    _childRows.clear();
    _queryProblems.clear();
    _previewRevision = -1;
    final Map<String, Uint8List> next = <String, Uint8List>{...?images};
    this.images
      ..clear()
      ..addAll(next);
    final Map<String, Uint8List> nextShapes = <String, Uint8List>{...?shapes};
    this.shapes
      ..clear()
      ..addAll(nextShapes);
    final Map<String, Uint8List> nextDocuments = <String, Uint8List>{
      ...?documents,
    };
    this.documents
      ..clear()
      ..addAll(nextDocuments);
    final Map<String, ReportFontFiles> nextFonts = <String, ReportFontFiles>{
      ...?fonts,
    };
    embeddedFonts
      ..clear()
      ..addAll(nextFonts);
    _fontsRevision++;
    _undo.clear();
    _redo.clear();
    _selection.clear();
    _selectedBand = null;
    _changed();
  }

  /// Data the preview, exports and data explorer use: host data set
  /// through this setter, else the report's [sampleData], else data inferred
  /// from the layout ([ReportMockData.infer]). Setting null drops the host
  /// data.
  Map<String, Object?> get mockData {
    final Map<String, Object?>? set = _mockOverride ?? _sample;
    final Map<String, Object?> base;
    if (set != null) {
      base = set;
    } else {
      if (_mockInferred == null || _mockRevision != _revision) {
        _mockInferred = ReportMockData.infer(
          _template,
          rows: mockRows,
          now: clock?.call(),
        );
        _mockRevision = _revision;
      }
      base = _mockInferred!;
    }
    return _withQueryRows(_withShapeTables(base, overwrite: set == null));
  }

  Map<String, Object?> _withQueryRows(Map<String, Object?> base) {
    if (_queryRows.isEmpty && _childRows.isEmpty) {
      return base;
    }
    final List<ReportDataTable> tables = <ReportDataTable>[
      for (final ReportDataTable t in _template.dataSchema.tables)
        if (t.isQuery) t,
    ];
    ReportData? out;
    ReportData copy() => out ??= ReportData(ReportData.copyMap(base));
    for (final ReportDataTable t in tables) {
      final String key = _queryKey(t.name);
      final List<Map<String, Object?>>? rows = _queryRows[key];
      if (rows != null && !_childRows.containsKey(key)) {
        copy().setTable(t.name, rows);
      }
    }
    // Lists inside rows, the outer ones first.
    int depth(ReportDataTable t) => t.name.split('.').length;
    for (final ReportDataTable t in <ReportDataTable>[
      ...tables,
    ]..sort((ReportDataTable a, ReportDataTable b) => depth(a) - depth(b))) {
      final List<List<Map<String, Object?>>>? lists =
          _childRows[_queryKey(t.name)];
      if (lists == null) {
        continue;
      }
      final String name = t.name.split('.').last;
      final List<Map<String, Object?>> rows = _rowsAround(
        copy().values,
        t.name,
      );
      for (int i = 0; i < rows.length; i++) {
        rows[i][_fieldIn(rows[i], name)] = <Map<String, Object?>>[
          // The query only ran for the first rows while designing.
          if (i < lists.length)
            for (final Map<String, Object?> r in lists[i])
              Map<String, Object?>.of(r),
        ];
      }
    }
    return out?.values ?? base;
  }

  static String _fieldIn(Map<String, Object?> row, String name) =>
      row.keys.firstWhere(
        (String k) => k.toLowerCase() == name.toLowerCase(),
        orElse: () => name,
      );

  /// The rows that have the list [table] in them, in order.
  static List<Map<String, Object?>> _rowsAround(
    Map<String, Object?> data,
    String table,
  ) {
    final List<String> path = ReportData.normalizePath(table).split('.');
    final List<Map<String, Object?>> out = <Map<String, Object?>>[];
    void walk(Object? at, int depth) {
      if (at is List<Object?>) {
        for (final Object? row in at) {
          walk(row, depth);
        }
      } else if (at is Map<String, Object?>) {
        if (depth == path.length - 1) {
          out.add(at);
        } else {
          walk(at[_fieldIn(at, path[depth])], depth + 1);
        }
      }
    }

    walk(data, 0);
    return out;
  }

  /// Data-explorer name of the attribute table for an embedded shape file.
  String shapeTableName(String shapeKey) {
    _ensureShapeTableNames();
    return _shapeTableNames![shapeKey] ?? _shapeTableBase(shapeKey);
  }

  /// Shape file whose attributes are the data table [name], if any.
  String? shapeKeyForTable(String name) {
    final String key = ReportData.normalizePath(name).toLowerCase();
    if (key.isEmpty) {
      return null;
    }
    _ensureShapeTableNames();
    for (final MapEntry<String, String> e in _shapeTableNames!.entries) {
      if (e.value.toLowerCase() == key) {
        return e.key;
      }
    }
    return null;
  }

  void _ensureShapeTableNames() {
    final String stamp = shapes.keys.join('\u0001');
    if (_shapeTableNames != null && _shapeTableNamesStamp == stamp) {
      return;
    }
    final Map<String, String> out = <String, String>{};
    final Set<String> used = <String>{};
    for (final String key in shapes.keys) {
      if (ReportShapes.isWorld(key)) {
        continue;
      }
      final String base = _shapeTableBase(key);
      var name = base;
      var n = 2;
      while (!used.add(name.toLowerCase())) {
        name = '$base$n';
        n++;
      }
      out[key] = name;
    }
    _shapeTableNames = out;
    _shapeTableNamesStamp = stamp;
  }

  static String _shapeTableBase(String shapeKey) {
    final String raw = shapeKey.trim();
    if (ReportData.isValidPath(raw)) {
      return ReportData.normalizePath(raw);
    }
    final String cleaned = raw
        .replaceAll(RegExp(r'[^A-Za-z0-9_\u00C0-\uFFFF]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (cleaned.isNotEmpty && ReportData.isValidPath(cleaned)) {
      return cleaned;
    }
    return 'shapes';
  }

  Map<String, Object?> _withShapeTables(
    Map<String, Object?> base, {
    required bool overwrite,
  }) {
    _ensureShapeTableNames();
    final Map<String, String> names = _shapeTableNames!;
    if (names.isEmpty) {
      return base;
    }
    final String stamp = <String>[
      for (final String key in names.keys)
        '$key:${identityHashCode(shapes[key])}',
    ].join('\u0001');
    if (identical(_shapeOverlayBase, base) && _shapeOverlayStamp == stamp) {
      return _shapeOverlay!;
    }
    Map<String, Object?>? copy;
    for (final MapEntry<String, String> e in names.entries) {
      if (!overwrite && ReportData.valueAt(copy ?? base, e.value) != null) {
        continue;
      }
      final _ShapeRows rows = _rowsForShape(e.key);
      if (rows.columns.isEmpty) {
        continue;
      }
      copy ??= ReportData.copyMap(base);
      ReportData(copy).set(e.value, rows.asList());
    }
    if (copy == null) {
      _shapeOverlay = null;
      _shapeOverlayBase = null;
      _shapeOverlayStamp = '';
      return base;
    }
    _shapeOverlay = copy;
    _shapeOverlayBase = base;
    _shapeOverlayStamp = stamp;
    return copy;
  }

  _ShapeRows _rowsForShape(String shapeKey) {
    final Uint8List? bytes = shapes[shapeKey];
    final _ShapeRows? hit = _shapeRows[shapeKey];
    if (bytes == null) {
      return const _ShapeRows.empty();
    }
    if (hit != null && identical(hit.bytes, bytes)) {
      return hit;
    }
    final ReportShapeLayer layer;
    try {
      layer = ReportShapeLayer.decode(bytes);
    } on ReportShapeException {
      return const _ShapeRows.empty();
    }
    final List<String> sources = <String>[];
    final List<String> columns = <String>[];
    void take(String source) {
      final String raw = source.trim();
      if (raw.isEmpty ||
          sources.any((String s) => s.toLowerCase() == raw.toLowerCase())) {
        return;
      }
      sources.add(raw);
      columns.add(_dataColumnName(raw, columns));
    }

    if (layer.fields.isEmpty) {
      take('key');
      take('label');
    } else {
      for (final String field in layer.fields) {
        take(field);
      }
    }
    final List<Map<String, Object?>> rows = <Map<String, Object?>>[
      for (final ReportShapeFeature feature in layer.features)
        <String, Object?>{
          for (int c = 0; c < columns.length; c++)
            columns[c]: _shapeCell(feature, sources[c]),
        },
    ];
    for (int c = 0; c < columns.length; c++) {
      if (sources[c] == 'key') {
        continue;
      }
      final List<num?> nums = <num?>[];
      var numeric = true;
      for (final Map<String, Object?> row in rows) {
        final Object? value = row[columns[c]];
        if (value == null || '$value'.trim().isEmpty) {
          nums.add(null);
          continue;
        }
        final num? n = ReportDataType.parseNumber('$value');
        if (n == null) {
          numeric = false;
          break;
        }
        nums.add(n);
      }
      if (numeric && nums.any((num? n) => n != null)) {
        for (int r = 0; r < rows.length; r++) {
          rows[r][columns[c]] = nums[r];
        }
      }
    }
    final _ShapeRows built = _ShapeRows(
      bytes: bytes,
      columns: columns,
      sources: sources,
      rows: rows,
    );
    _shapeRows[shapeKey] = built;
    return built;
  }

  static String _dataColumnName(String source, List<String> taken) {
    var base = source.trim();
    if (!ReportData.isValidName(base)) {
      base = base
          .replaceAll(RegExp(r'[^A-Za-z0-9_\u00C0-\uFFFF]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      if (base.isEmpty || !ReportData.isValidName(base)) {
        base = 'field';
      }
    }
    var name = base;
    var n = 2;
    while (taken.any((String t) => t.toLowerCase() == name.toLowerCase())) {
      name = '$base$n';
      n++;
    }
    return name;
  }

  static String? _shapeCell(ReportShapeFeature feature, String source) {
    final String text = switch (source) {
      'key' => feature.key,
      'label' => feature.label,
      _ => feature.valueOf(source),
    };
    final String trimmed = text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _writeShapeCell(String table, int row, String column, Object? value) {
    final String? shapeKey = shapeKeyForTable(table);
    if (shapeKey == null) {
      return;
    }
    final _ShapeRows info = _rowsForShape(shapeKey);
    final int col = info.indexOf(column);
    if (col < 0 || row < 0) {
      return;
    }
    final Uint8List? bytes = shapes[shapeKey];
    if (bytes == null) {
      return;
    }
    final ReportShapeLayer layer;
    try {
      layer = ReportShapeLayer.decode(bytes);
    } on ReportShapeException {
      return;
    }
    if (row >= layer.features.length) {
      return;
    }
    final String source = info.sources[col];
    final String text = _shapeText(value);
    shapes[shapeKey] = ReportShapeLayer(<ReportShapeFeature>[
      for (int i = 0; i < layer.features.length; i++)
        i == row
            ? _featureValue(layer.features[i], source, text)
            : layer.features[i],
    ], fields: layer.fields).encode();
  }

  void _writeShapeColumn(String table, String column, Object? value) {
    final String? shapeKey = shapeKeyForTable(table);
    if (shapeKey == null) {
      return;
    }
    final _ShapeRows info = _rowsForShape(shapeKey);
    final int col = info.indexOf(column);
    if (col < 0) {
      return;
    }
    final Uint8List? bytes = shapes[shapeKey];
    if (bytes == null) {
      return;
    }
    final ReportShapeLayer layer;
    try {
      layer = ReportShapeLayer.decode(bytes);
    } on ReportShapeException {
      return;
    }
    final String source = info.sources[col];
    final String text = _shapeText(value);
    shapes[shapeKey] = ReportShapeLayer(<ReportShapeFeature>[
      for (final ReportShapeFeature feature in layer.features)
        _featureValue(feature, source, text),
    ], fields: layer.fields).encode();
  }

  static String _shapeText(Object? value) => switch (value) {
    null => '',
    final num n => ReportNumber.formatPlainNumber(n),
    _ => '$value',
  };

  static ReportShapeFeature _featureValue(
    ReportShapeFeature feature,
    String source,
    String text,
  ) {
    if (source == 'key') {
      return ReportShapeFeature(
        key: text,
        label: feature.label,
        aliases: feature.aliases,
        rings: feature.rings,
        values: feature.values,
      );
    }
    if (source == 'label') {
      return ReportShapeFeature(
        key: feature.key,
        label: text.isEmpty ? feature.key : text,
        aliases: feature.aliases,
        rings: feature.rings,
        values: feature.values,
      );
    }
    final Map<String, String> values = Map<String, String>.of(feature.values);
    String? found;
    for (final String key in values.keys) {
      if (key.toLowerCase() == source.toLowerCase()) {
        found = key;
        break;
      }
    }
    values[found ?? source] = text;
    return ReportShapeFeature(
      key: feature.key,
      label: feature.label,
      aliases: feature.aliases,
      rings: feature.rings,
      values: values,
    );
  }

  set mockData(Map<String, Object?>? data) {
    _mockOverride = data;
    _previewRevision = -1;
    _dataRevision++;
    notifyListeners();
  }

  /// Databases that the queries of the report can run on, by the name the
  /// report knows them by. Without any, the designer does not offer SQL.
  Map<String, ReportSqlConnector> get sqlConnectors => _sqlConnectors;
  Map<String, ReportSqlConnector> _sqlConnectors =
      const <String, ReportSqlConnector>{};

  set sqlConnectors(Map<String, ReportSqlConnector> value) {
    _sqlConnectors = value;
    notifyListeners();
  }

  /// Rows that [runQuery] shows while designing.
  static const int queryPreviewRows = 200;

  /// Rows of the queries, by table. They are never saved with the report.
  final Map<String, List<Map<String, Object?>>> _queryRows =
      <String, List<Map<String, Object?>>>{};

  /// Rows of the queries that run for each row of a list, by table: those of
  /// each row, in order.
  final Map<String, List<List<Map<String, Object?>>>> _childRows =
      <String, List<List<Map<String, Object?>>>>{};

  /// The query that [tryQuery] ran for each row.
  ReportRowQueryResult? _tried;

  /// Rows of the outer list that a query runs for while designing.
  static const int queryPreviewParents = 20;

  final Map<String, String> _queryProblems = <String, String>{};
  final Set<String> _queryRunning = <String>{};

  /// What to say in place of the rows of the query [table]: that it runs, why
  /// it failed, or that it did not run yet. Null when it has rows to show.
  String? queryMessage(String table) {
    final String key = _queryKey(table);
    if (_queryRunning.contains(key)) {
      return 'Reading data…';
    }
    if (_queryProblems[key] case final String problem) {
      return problem;
    }
    final List<Map<String, Object?>>? rows = _queryRows[key];
    if (rows == null) {
      return 'Press "Run query" to see the rows and columns of the query.';
    }
    return rows.isEmpty ? 'The query gives no rows.' : null;
  }

  static String _queryKey(String table) =>
      ReportData.normalizePath(table).toLowerCase();

  /// Whether the rows of [table] come from a query.
  bool isQueryTable(String table) {
    final ReportDataTable? t = _template.dataSchema.table(table);
    return t != null && (t.isQuery || t.connection.isNotEmpty);
  }

  /// Whether the report has queries that [loadQueries] can run.
  bool get hasQueries =>
      _sqlConnectors.isNotEmpty &&
      _template.dataSchema.tables.any((ReportDataTable t) => t.isQuery);

  /// Runs every query with [runtimeVariables], for the preview, print and
  /// export. Throws a [ReportSqlException] when one fails.
  Future<void> loadQueries() async {
    if (!hasQueries) {
      return;
    }
    final ReportTemplate asked = _template;
    final Map<String, Object?> data = await engine.loadQueries(
      _sqlConnectors,
      data: mockData,
    );
    if (_disposed || !identical(asked, _template)) {
      return;
    }
    for (final ReportDataTable t in _template.dataSchema.tables) {
      if (t.isQuery) {
        final String key = _queryKey(t.name);
        if (engine.isRowQuery(t, data: data)) {
          final String name = t.name.split('.').last;
          _keepChildren(t.name, <List<Map<String, Object?>>>[
            for (final Map<String, Object?> row in _rowsAround(data, t.name))
              ReportData.rowsAt(row, _fieldIn(row, name)),
          ]);
        } else {
          _childRows.remove(key);
          _queryRows[key] = ReportData(data).rows(t.name);
        }
      }
    }
    _queryRowsChanged();
  }

  void _keepChildren(String table, List<List<Map<String, Object?>>> byRow) {
    final String key = _queryKey(table);
    _childRows[key] = byRow;
    _queryRows[key] = <Map<String, Object?>>[
      for (final List<Map<String, Object?>> rows in byRow) ...rows,
    ];
  }

  void _dropRows(String table) {
    final String key = _queryKey(table);
    bool gone(String k) => k == key || k.startsWith('$key.');
    // What is inside belongs to the rows that go away.
    _queryRows.removeWhere((String k, _) => gone(k));
    _childRows.removeWhere((String k, _) => gone(k));
  }

  /// Runs the queries around the list [table] that did not run yet, whose
  /// rows it needs.
  Future<void> _loadAround(String table) async {
    final ReportDataTable? outer = _template.dataSchema.parentOf(table);
    if (outer == null) {
      return;
    }
    if (outer.isQuery && !_queryRows.containsKey(_queryKey(outer.name))) {
      if (!await runQuery(outer.name)) {
        throw ReportSqlException('${outer.name}: ${_notice ?? ''}');
      }
    } else {
      await _loadAround(outer.name);
    }
  }

  void _queryRowsChanged() {
    _previewRevision = -1;
    _dataRevision++;
    notifyListeners();
  }

  /// Runs the query of [table], shows its first [queryPreviewRows] rows and
  /// makes the columns of the table those of the query. Calculated columns,
  /// formats and descriptions are kept. [notice] explains a failure.
  Future<bool> runQuery(String table) async {
    commitPropertyEdit();
    final ReportTemplate asked = _template;
    final ReportDataTable? t = asked.dataSchema.table(table);
    if (t == null) {
      return false;
    }
    final String key = _queryKey(table);
    _queryRunning.add(key);
    _queryProblems.remove(key);
    notifyListeners();
    final ReportSqlResult result;
    ReportRowQueryResult? inner;
    try {
      await _loadAround(table);
      if (engine.isRowQuery(t, data: mockData)) {
        inner = await engine.runRowQuery(
          t,
          _sqlConnectors,
          data: mockData,
          maxRows: queryPreviewRows,
          maxParents: queryPreviewParents,
        );
        result = inner.all;
      } else {
        result = await engine.runQuery(
          t,
          _sqlConnectors,
          data: mockData,
          maxRows: queryPreviewRows,
        );
      }
    } on Object catch (e) {
      _queryRunning.remove(key);
      if (!_disposed) {
        final String problem = e is ReportSqlException ? e.message : '$e';
        // Rows of an earlier query would hide that this one failed.
        _dropRows(table);
        _queryProblems[key] = problem;
        _notice = problem;
        _queryRowsChanged();
      }
      return false;
    }
    _queryRunning.remove(key);
    // Undo and other edits replace the tables while the query runs.
    final ReportDataTable? now = _disposed
        ? null
        : _template.dataSchema.table(table);
    if (now == null || now.sql != t.sql) {
      return false;
    }
    final List<ReportDataColumn> columns = <ReportDataColumn>[
      for (final ({String name, ReportDataType type}) c in result.columns)
        if (!(now.column(c.name)?.isCalculated ?? false))
          ReportDataColumn(
            name: now.column(c.name)?.name ?? c.name,
            type: c.type,
            format: now.column(c.name)?.format,
            description: now.column(c.name)?.description ?? '',
          ),
      for (final ReportDataColumn c in now.columns)
        if (c.isCalculated) c.copy(),
    ];
    String shape(Iterable<ReportDataColumn> l) =>
        l.map((ReportDataColumn c) => '${c.name}:${c.type.name}').join('|');
    if (shape(columns) != shape(now.columns)) {
      _mutate(() {
        now.columns
          ..clear()
          ..addAll(columns);
        return true;
      });
    }
    _dropRows(table);
    if (inner != null) {
      _keepChildren(table, inner.byRow);
    } else {
      _queryRows[key] = result.rows;
    }
    _notice = result.truncated
        ? 'Showing the first ${result.rows.length} rows'
        : null;
    _queryRowsChanged();
    return true;
  }

  /// Adds the table [name], filled by a query on [connection] (the first one
  /// by default), and shows it. A table that exists takes its rows from the
  /// query from then on. Undoable.
  bool addQueryTable(String name, {String? connection, String sql = ''}) {
    final String n = ReportData.normalizePath(name);
    if (_sqlConnectors.isEmpty) {
      return false;
    }
    final ReportDataTable? old = _template.dataSchema.table(n);
    // Bands that name the table are enough for the sample data to have it.
    final bool rows = ReportData.valueAt(mockData, n) is List<Object?>;
    if (shapeKeyForTable(n) != null ||
        (old == null && !rows && _rejectPath(n, 'table'))) {
      return false;
    }
    final String c = connection ?? _sqlConnectors.keys.first;
    _mutate(() {
      if (old == null) {
        _template.dataSchema.tables.add(
          ReportDataTable(name: n, connection: c, sql: sql),
        );
      } else {
        old
          ..connection = c
          ..sql = sql.isEmpty ? old.sql : sql;
      }
      return true;
    });
    selectDataTable(n);
    return true;
  }

  /// Opens [queryEditor] for the query of [table], or for a new one.
  void editQuery([String? table]) {
    if (_sqlConnectors.isNotEmpty && queryEditor != null) {
      queryEditor!(table);
      return;
    }
    mode = ReportDesignMode.data;
    if (table != null) {
      selectDataTable(table);
    }
    beginPropertyEdit(table == null ? 'data.query+' : 'data.sql');
  }

  /// A free name for the table of [sql], after the one it reads from.
  String queryTableName(String sql) {
    String plain = sql
        .replaceAll(RegExp(r"--[^\n]*|/\*[\s\S]*?\*/|'(?:[^']|'')*'"), ' ')
        .replaceAll('"', '');
    // What is in parentheses is not the main table, unless there is no other.
    final RegExp from = RegExp(r'\bfrom\s+([\w$#.]+)', caseSensitive: false);
    RegExpMatch? found = from.firstMatch(plain);
    for (final RegExp group = RegExp(r'\([^()]*\)'); group.hasMatch(plain);) {
      plain = plain.replaceAll(group, ' ');
    }
    found = from.firstMatch(plain) ?? found;
    final String table = (found?[1] ?? '').split('.').last.toLowerCase();
    final String base = ReportData.isValidName(table) ? table : 'query';
    bool taken(String name) =>
        _view(name) != null ||
        _template.dataSchema.table(name) != null ||
        mockData.keys.any((String k) => k.toLowerCase() == name);
    var name = base;
    for (int n = 2; taken(name); n++) {
      name = '$base$n';
    }
    return name;
  }

  /// The tables that a query can run for each row of.
  List<String> get rowTables => <String>[
    for (final ReportDataTableView t in dataOutline)
      if (!t.isFields && shapeKeyForTable(t.name) == null) t.name,
  ];

  /// The columns that the query of a list inside [table] can use as
  /// `:parameters`: those of its row, and of the rows around it.
  List<String> rowParameters(String table) {
    final Map<String, String> out = <String, String>{};
    String path = ReportData.normalizePath(table);
    while (path.isNotEmpty) {
      for (final ReportDataTableView t in dataOutline) {
        if (t.isFields || !_sameTable(t.name, path)) {
          continue;
        }
        for (final ReportDataColumnView c in t.columns) {
          // A list inside the row is no value.
          if (RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(c.name) &&
              !dataOutline.any(
                (ReportDataTableView l) =>
                    !l.isFields && _sameTable(l.name, '$path.${c.name}'),
              )) {
            out.putIfAbsent(c.name.toLowerCase(), () => c.name);
          }
        }
      }
      final int dot = path.lastIndexOf('.');
      path = dot < 0 ? '' : path.substring(0, dot);
    }
    return out.values.toList();
  }

  /// The `:parameters` of [sql] that are neither variables of the report nor
  /// values of its data, nor columns of [forEach], the table that the query
  /// runs for each row of.
  List<String> unknownParameters(String sql, {String? forEach}) {
    final Set<String> known = <String>{
      if (forEach != null)
        for (final String c in rowParameters(forEach)) c.toLowerCase(),
      for (final ReportVariable v in _template.variables) v.name.toLowerCase(),
      for (final MapEntry<String, Object?> e in mockData.entries)
        if (e.value is! Map) e.key.toLowerCase(),
    };
    return <String>[
      for (final String p in ReportSql.parameters(sql))
        if (!known.contains(p.toLowerCase())) p,
    ];
  }

  /// First rows of [sql], without changing the report. [values] are those of
  /// [unknownParameters], and [parameters] the expressions of others. With
  /// [forEach], it runs for the first rows of that table. Throws a
  /// [ReportSqlException] when it fails.
  Future<ReportSqlResult> tryQuery(
    String sql, {
    String? connection,
    Map<String, Object?> values = const <String, Object?>{},
    Map<String, String> parameters = const <String, String>{},
    String? forEach,
  }) async {
    final ReportDataTable table = ReportDataTable(
      name: forEach == null ? 'query' : '$forEach.query',
      connection: connection ?? _sqlConnectors.keys.first,
      sql: sql,
      parameters: parameters,
    );
    _tried = null;
    if (forEach == null) {
      return engine.runQuery(
        table,
        _sqlConnectors,
        data: <String, Object?>{...mockData, ...values},
        maxRows: queryPreviewRows,
      );
    }
    await _loadAround(table.name);
    final ReportRowQueryResult result = await engine.runRowQuery(
      table,
      _sqlConnectors,
      data: <String, Object?>{...mockData, ...values},
      maxRows: queryPreviewRows,
      maxParents: queryPreviewParents,
    );
    _tried = result;
    return result.all;
  }

  /// Saves the query [sql] in the table [name] with the [columns] and rows it
  /// gave, in one undo step. A table that is not there yet is created.
  /// [variables] are added to the report, and [parameters] are the
  /// expressions of the query. The name of a list inside the rows of another
  /// table has both: `orders.lines`. With [print], a table with those
  /// columns goes on the page and is selected. Returns whether it did;
  /// [notice] says why not.
  bool saveQuery(
    String name, {
    required String sql,
    required ReportSqlResult result,
    required List<ReportDataColumn> columns,
    String? connection,
    List<ReportVariable> variables = const <ReportVariable>[],
    Map<String, String> parameters = const <String, String>{},
    Set<String>? print,
  }) {
    final String n = ReportData.normalizePath(name);
    if (_template.dataSchema.table(n) == null &&
        _rejectPath(n, 'table', inRows: true)) {
      return false;
    }
    _oneStep(() {
      _mutate(() {
        _template.variables.addAll(variables);
        ReportDataTable? t = _template.dataSchema.table(n);
        if (t == null) {
          t = ReportDataTable(name: n);
          _template.dataSchema.tables.add(t);
        }
        final List<ReportDataColumn> calculated = <ReportDataColumn>[
          for (final ReportDataColumn c in t.columns)
            if (c.isCalculated) c,
        ];
        t
          ..connection = connection ?? _sqlConnectors.keys.first
          ..sql = sql.trim()
          ..parameters.clear()
          ..parameters.addAll(parameters)
          ..columns.clear()
          ..columns.addAll(columns)
          ..columns.addAll(calculated);
        return true;
      });
      _queryProblems.remove(_queryKey(n));
      _dropRows(n);
      if (_tried case final ReportRowQueryResult tried
          when identical(tried.all, result)) {
        _keepChildren(n, tried.byRow);
      } else {
        _queryRows[_queryKey(n)] = result.rows;
      }
      if (print != null && print.isNotEmpty) {
        _printQuery(n, print);
      }
    });
    _queryRowsChanged();
    return true;
  }

  void _printQuery(String table, Set<String> columns) {
    final int dot = table.lastIndexOf('.');
    final String outer = dot < 0 ? '' : table.substring(0, dot);
    if (outer.isNotEmpty && rowTables.any((String t) => _sameTable(t, outer))) {
      _printInside(outer, table, columns);
      return;
    }
    // A band that is still empty is where a new report waits for its rows.
    final ReportBand? now = currentBand;
    bool blank(ReportBand b) =>
        b.kind == ReportBandKind.detail &&
        b.elements.isEmpty &&
        (b.dataSet ?? '').trim().isEmpty;
    final ReportBand? band = now != null && blank(now)
        ? now
        : _template.bands.where(blank).firstOrNull;
    mode = ReportDesignMode.design;
    if (band != null) {
      selectBand(band.kind, section: band.section);
    }
    final ReportElement? e = insertItem(
      ReportDragTable(table),
      printed: columns,
    );
    if (e != null) {
      select(e.id);
    }
  }

  /// Prints [table] inside the band that prints the rows of [outer].
  void _printInside(String outer, String table, Set<String> columns) {
    bool rowsOf(ReportBand b) =>
        b.kind == ReportBandKind.detail &&
        _sameTable(_template.rowPath(b), outer);
    bool texts(ReportBand b) =>
        !b.elements.any((ReportElement e) => e is ReportTableElement);
    mode = ReportDesignMode.design;
    if (!_template.bands.any((ReportBand b) => rowsOf(b) && texts(b))) {
      _notice = _template.bands.any(rowsOf)
          ? 'A list cannot print inside the rows of a table. Print those rows '
                'with texts, and then drag the list from Fields'
          : 'Print the rows of "$outer" first, and then drag the list from '
                'Fields';
      return;
    }
    // An empty band that waits for its rows would take the list.
    _selectedBand = null;
    final ReportElement? e = insertItem(
      ReportDragTable(table),
      printed: columns,
    );
    if (e != null) {
      select(e.id);
    }
  }

  /// Changes the query of [table]. Undoable.
  bool setQuery(String table, {String? connection, String? sql}) {
    final ReportDataTable? t = _template.dataSchema.table(table);
    if (t == null) {
      return false;
    }
    final String c = connection?.trim() ?? t.connection;
    final String q = sql?.trim() ?? t.sql;
    if (c == t.connection && q == t.sql) {
      return false;
    }
    _mutate(() {
      t
        ..connection = c
        ..sql = q;
      return true;
    });
    final String? problem = q.isEmpty ? null : ReportSql.check(q);
    if (problem != null) {
      _notice = problem;
      notifyListeners();
    }
    return true;
  }

  /// Whether [mockData] comes from the host (read-only in the explorer).
  bool get hasHostData => _mockOverride != null;

  /// Replaces [fonts] and regenerates the preview.
  void useFonts(ReportFontRegistry registry) {
    fonts = registry;
    _previewRevision = -1;
    notifyListeners();
  }

  /// [fonts] plus the [embeddedFonts] it lacks: what the preview, charts
  /// and exports draw with.
  ReportFontRegistry get effectiveFonts {
    if (embeddedFonts.isEmpty) {
      return fonts;
    }
    if (_merged == null ||
        !identical(_mergedBase, fonts) ||
        _mergedRevision != _fontsRevision) {
      _merged = ReportPackage.mergeFonts(fonts, embeddedFonts);
      _mergedBase = fonts;
      _mergedRevision = _fontsRevision;
    }
    return _merged!;
  }

  /// Answers collected for [ReportVariable.prompt] variables. They override
  /// the saved defaults for preview and export, and are not written to the
  /// template.
  final Map<String, Object?> runtimeVariables = <String, Object?>{};

  /// Variables the host should ask for before preview, print, and export.
  List<ReportVariable> get promptVariables => <ReportVariable>[
    for (final ReportVariable v in _template.variables)
      if (v.prompt) v,
  ];

  /// Replaces [runtimeVariables] and refreshes the preview.
  void setRuntimeValues(Map<String, Object?> values) {
    runtimeVariables
      ..clear()
      ..addAll(values);
    _previewRevision = -1;
    _report?.setRuntimeValues(values);
    notifyListeners();
  }

  /// Engine bound to the current template.
  QudsReportEngine get engine => _engineOf(_template);

  QudsReportEngine _engineOf(ReportTemplate template) => QudsReportEngine(
    template,
    fonts: effectiveFonts,
    images: images,
    shapes: shapes,
    documents: documents,
    embeddedFonts: embeddedFonts,
    clock: clock,
    userName: userName,
    variables: runtimeVariables,
    imageLoader: imageLoader,
  );

  /// Static template checks (unknown functions, bad expressions).
  List<ReportDiagnostic> validate() => engine.validate();

  // ------------------------------------------------------------ problems

  int _problemsRevision = -1;
  List<ReportDiagnostic> _problems = const <ReportDiagnostic>[];
  Set<ReportDiagnostic> _fromFile = const <ReportDiagnostic>{};
  bool _problemsOpen = false;
  ReportDiagnostic? _activeProblem;
  int _revealSerial = 0;
  String? _revealElement;
  ReportBandKind? _revealBand;
  int? _revealSection;
  String? _highlightProperty;

  /// Every problem with the template as it is now: the parser's checks
  /// (layout, structure, values) and [validate] (expressions, functions),
  /// errors first. Findings from opening the file that no longer show up
  /// in those checks (ignored markup, corrected values) stay listed until
  /// [clearLoadDiagnostics] or the next load; [isFromFile] tells them
  /// apart. Cached per [revision].
  List<ReportDiagnostic> get problems {
    if (_problemsRevision == _revision) {
      return _problems;
    }
    _problemsRevision = _revision;
    final List<ReportDiagnostic> live = <ReportDiagnostic>[];
    try {
      live.addAll(QudsReportXmlParser().parse(engine.toXml()).diagnostics);
      live.addAll(validate());
    } on Object catch (e) {
      live.add(
        ReportDiagnostic(ReportDiagnosticSeverity.error, 'template', '$e'),
      );
    }
    final List<ReportDiagnostic> out = <ReportDiagnostic>[];
    final Set<String> seen = <String>{};
    final Set<String> expressions = <String>{};
    bool add(ReportDiagnostic d) {
      final String spot = '${d.target.key}|${d.severity.name}';
      final String exact = '$spot|${d.summary}';
      final bool expression = d.kind == ReportDiagnosticKind.expression;
      if (seen.contains(exact) || (expression && expressions.contains(spot))) {
        return false;
      }
      seen.add(exact);
      if (expression) {
        expressions.add(spot);
      }
      out.add(d);
      return true;
    }

    for (final ReportDiagnostic d in live) {
      add(d);
    }
    final Set<ReportDiagnostic> fromFile = <ReportDiagnostic>{};
    for (final ReportDiagnostic d in _loadDiagnostics) {
      final bool rechecked =
          d.target.place == ReportDiagnosticPlace.variable ||
          switch (d.kind) {
            ReportDiagnosticKind.expression ||
            ReportDiagnosticKind.unknownFunction ||
            ReportDiagnosticKind.layout ||
            ReportDiagnosticKind.structure => true,
            _ => false,
          };
      if (!rechecked && add(d)) {
        fromFile.add(d);
      }
    }
    final List<ReportDiagnostic> errors = <ReportDiagnostic>[
      for (final ReportDiagnostic d in out)
        if (d.isError) d,
    ];
    _problems = List<ReportDiagnostic>.unmodifiable(<ReportDiagnostic>[
      ...errors,
      for (final ReportDiagnostic d in out)
        if (!d.isError) d,
    ]);
    _fromFile = fromFile;
    return _problems;
  }

  /// Whether [d] was found when the file was opened and is not in the
  /// current checks (the parser ignored or corrected it).
  bool isFromFile(ReportDiagnostic d) {
    problems;
    return _fromFile.contains(d);
  }

  /// Forgets [loadDiagnostics], for example after the file was saved and
  /// no longer has the problems it was opened with.
  void clearLoadDiagnostics() {
    if (_loadDiagnostics.isEmpty) {
      return;
    }
    _loadDiagnostics = const <ReportDiagnostic>[];
    _problemsRevision = -1;
    notifyListeners();
  }

  /// Whether the designer shows the problems panel under the canvas.
  bool get problemsOpen => _problemsOpen;

  set problemsOpen(bool value) {
    if (value == _problemsOpen) {
      return;
    }
    _problemsOpen = value;
    notifyListeners();
  }

  /// Problem last picked with [revealDiagnostic].
  ReportDiagnostic? get activeProblem => _activeProblem;

  /// Bumped by [revealDiagnostic] and [revealSelection]; the canvas scrolls [revealElement] or
  /// [revealBand] into view when it changes.
  int get revealSerial => _revealSerial;

  /// Element id to scroll into view (see [revealSerial]).
  String? get revealElement => _revealElement;

  /// Band to scroll into view when there is no [revealElement].
  ReportBandKind? get revealBand => _revealBand;

  /// Data section of [revealBand]; null for the first band of its kind.
  int? get revealSection => _revealSection;

  /// Group of [revealBand], or null for the first one.
  int? get revealLevel => _revealLevel;
  int? _revealLevel;

  /// Scrolls the canvas to the selected element or band.
  void revealSelection() {
    final ReportBand? band = currentBand;
    if (band == null && _selection.isEmpty) {
      return;
    }
    _revealElement = _selection.lastOrNull;
    _revealBand = band?.kind;
    _revealSection = band?.section;
    _revealLevel = band == null ? null : ReportScriptSlot.groupLevelOf(band);
    _revealSerial++;
    notifyListeners();
  }

  /// Inspector property a problem points at; the inspector scrolls to it
  /// and marks it until the selection changes or the property is set.
  String? get highlightProperty => _highlightProperty;

  /// Takes the user to the spot [d] points at: selects the element or band
  /// and scrolls it into view, opens a variable, or shows a data table
  /// column, and marks the inspector property to fix. Returns false when
  /// the spot no longer exists (the report settings are shown instead).
  bool revealDiagnostic(ReportDiagnostic d) {
    _endEdits();
    _activeProblem = d;
    if (d.path.startsWith('Pages/')) {
      return openPage(d.path.substring('Pages/'.length));
    }
    final ReportDiagnosticTarget t = d.target;
    String? property;
    bool found = true;
    void selectNothing() {
      _selection.clear();
      _selectedBand = null;
    }

    switch (t.place) {
      case ReportDiagnosticPlace.element || ReportDiagnosticPlace.band:
        final ReportBandKind? kind = t.band;
        final ReportBand? band = kind == null ? null : _template.band(kind);
        final int? index = t.element;
        _mode = ReportDesignMode.design;
        if (band == null) {
          selectNothing();
          found = false;
          break;
        }
        _setBand(band);
        _selection.clear();
        _revealBand = band.kind;
        _revealSection = null;
        _revealElement = null;
        if (index != null && index < band.elements.length) {
          final ReportElement e = band.elements[index];
          _selection.add(e.id);
          _revealElement = e.id;
          property = _problemProperty(e, t);
        } else if (index != null) {
          found = false;
        } else {
          property = switch (t.attribute) {
            'dataSet' ||
            'groupBy' ||
            'filter' ||
            'copies' ||
            'crossDataSet' ||
            'crossBy' ||
            'crossSortBy' ||
            'crossWidth' ||
            'visibleWhen' ||
            'beforePrint' ||
            'afterPrint' ||
            'sortBy' => t.attribute,
            _ => null,
          };
        }
        _revealSerial++;
        _inspectorPage = ReportInspectorPage.properties;
      case ReportDiagnosticPlace.variable:
        _mode = ReportDesignMode.design;
        selectNothing();
        final String? name = t.name;
        final int i = name == null
            ? -1
            : _template.variables.indexWhere(
                (ReportVariable v) => v.name == name,
              );
        found = name == null || i >= 0;
        if (i >= 0) {
          _variablePath = name;
          property = 'var.$i.value';
        }
        _inspectorPage = ReportInspectorPage.variables;
      case ReportDiagnosticPlace.dataTable || ReportDiagnosticPlace.dataColumn:
        selectNothing();
        _mode = ReportDesignMode.data;
        _dataTable = ReportData.normalizePath(t.name ?? '');
        _dataRow = -1;
        _dataColumn = -1;
        final String? column = t.column;
        if (column != null) {
          final ReportDataTableView view = dataTable;
          final int c = view.columns.indexWhere(
            (ReportDataColumnView v) => v.name == column,
          );
          found = c >= 0;
          _dataColumn = c;
          property = c >= 0 ? 'data.col.expression' : null;
        }
        _inspectorPage = ReportInspectorPage.properties;
      case ReportDiagnosticPlace.script:
        _mode = ReportDesignMode.design;
        selectNothing();
        property = 'script';
        _inspectorPage = ReportInspectorPage.properties;
      case ReportDiagnosticPlace.settings ||
          ReportDiagnosticPlace.bands ||
          ReportDiagnosticPlace.file:
        _mode = ReportDesignMode.design;
        selectNothing();
        _inspectorPage = ReportInspectorPage.properties;
    }
    notifyListeners();
    _highlightProperty =
        property != null &&
            properties.any((ReportProperty p) => p.key == property)
        ? property
        : null;
    super.notifyListeners();
    return found;
  }

  static String? _problemProperty(ReportElement e, ReportDiagnosticTarget t) {
    final int? i = t.partIndex;
    final String? attribute = t.attribute;
    switch (t.part) {
      case 'Column' when i != null:
        return 'col.$i.header';
      case 'Cell' when i != null:
        final bool field =
            e is ReportTableElement &&
            i < e.cells.length &&
            e.cells[i].field != null;
        return field ? 'cell.$i.field' : 'cell.$i.text';
      case 'FooterCell' when i != null:
        return 'foot.$i.text';
      case 'Series' when i != null:
        return attribute == 'value' ? 'series.$i.value' : 'series.$i.name';
      case 'Point' when i != null:
        return attribute == 'value' ? 'point.$i.value' : 'point.$i.label';
    }
    if (attribute != null) {
      return switch (attribute) {
        'visibleWhen' || 'dataSet' || 'title' || 'category' => attribute,
        'beforePrint' || 'afterPrint' => attribute,
        'source' || 'data' || 'text' => attribute,
        _ => null,
      };
    }
    return switch (e) {
      ReportTextElement() => 'text',
      ReportImageElement() || ReportWordElement() => 'source',
      ReportBarcodeElement() => 'data',
      _ => null,
    };
  }

  /// Live preview of the current template with [mockData], cached per
  /// [revision]. Null when generation failed ([previewError]).
  ///
  /// Another design page previews the whole report.
  ReportDocumentLayout? get previewLayout {
    if (_report case final ReportDesignerController report) {
      return report.previewLayout;
    }
    if (_previewRevision != _revision) {
      _previewRevision = _revision;
      try {
        _preview = engine.layout(mockData);
        _previewError = null;
      } on Object catch (e) {
        _preview = null;
        _previewError = e;
      }
    }
    return _preview;
  }

  /// Error raised by the last preview generation.
  Object? get previewError {
    if (_report case final ReportDesignerController report) {
      return report.previewError;
    }
    previewLayout;
    return _previewError;
  }

  /// Exports the current template with [mockData].
  Future<Uint8List> export(ReportExportFormat format) {
    if (_report case final ReportDesignerController report) {
      return report.export(format);
    }
    final QudsReportEngine e = engine;
    final Map<String, Object?> data = mockData;
    return switch (format) {
      ReportExportFormat.pdf => e.exportToPdf(data),
      ReportExportFormat.xlsx => e.exportToExcel(data),
      ReportExportFormat.docx => e.exportToWord(data),
    };
  }

  // ------------------------------------------------------------ view state

  /// Active pointer tool.
  ReportDesignTool get tool => _tool;

  set tool(ReportDesignTool value) {
    if (_tool == value) {
      return;
    }
    _tool = value;
    notifyListeners();
  }

  /// Canvas or preview.
  ReportDesignMode get mode => _mode;

  set mode(ReportDesignMode value) {
    if (_mode == value) {
      return;
    }
    _endEdits();
    _mode = value;
    notifyListeners();
  }

  /// Switches to the preview, or from it back to the canvas.
  void togglePreview() {
    mode = _mode == ReportDesignMode.preview
        ? ReportDesignMode.design
        : ReportDesignMode.preview;
  }

  /// Switches between the data explorer and the canvas.
  void toggleData() {
    mode = _mode == ReportDesignMode.data
        ? ReportDesignMode.design
        : ReportDesignMode.data;
  }

  /// Zoom factor (1 = one logical pixel per point).
  double get zoom => _zoom;

  set zoom(double value) {
    final double z = value.clamp(0.25, 4).toDouble();
    if ((z - _zoom).abs() < 1e-6) {
      return;
    }
    _zoom = z;
    notifyListeners();
  }

  /// Width of the canvas viewport in logical pixels (set by the canvas).
  var viewportWidth = 0.0;

  /// Zooms so the page width fills the canvas viewport.
  void fitWidth() {
    if (viewportWidth <= 0) {
      return;
    }
    zoom = (viewportWidth - 48) / _template.pageWidth;
  }

  /// Toggles the grid overlay and grid snapping together.
  void toggleGrid() {
    showGrid = !showGrid;
    snapToGrid = showGrid;
    notifyListeners();
  }

  /// Requests a repaint without changing state (e.g. after an image loads).
  void refresh() => notifyListeners();

  // ------------------------------------------------------------ selection

  /// Selected element ids, primary first.
  List<String> get selection => List<String>.unmodifiable(_selection);

  /// Band selected through its caption (when no element is selected).
  ReportBandKind? get selectedBand => _selectedBand;

  /// The band of [selectedBand]. A report has a detail band, with its group
  /// bands, for each data section.
  ReportBand? get currentBand {
    final ReportBandKind? kind = _selectedBand;
    return kind == null
        ? null
        : _template.bandIn(kind, _selectedSection, level: _selectedLevel) ??
              _template.bandIn(kind, _selectedSection) ??
              _template.band(kind);
  }

  void _setBand(ReportBand? band) {
    _selectedBand = band?.kind;
    _selectedSection = band?.section ?? 0;
    _selectedLevel = band == null ? 0 : ReportScriptSlot.groupLevelOf(band);
  }

  /// The band of [kind] in [section], of its group [level] or the first one;
  /// without a section, the selected band or the first of its kind.
  ReportBand? _bandFor(ReportBandKind kind, [int? section, int? level]) {
    if (section != null) {
      return _template.bandIn(kind, section, level: level);
    }
    final ReportBand? current = currentBand;
    return current?.kind == kind ? current : _template.band(kind);
  }

  /// Selected elements that still exist, primary first.
  List<ReportElement> get selectedElements => <ReportElement>[
    for (final String id in _selection)
      if (_template.findElement(id) case (_, final ReportElement e)) e,
  ];

  /// First selected element.
  ReportElement? get primary {
    final List<ReportElement> s = selectedElements;
    return s.isEmpty ? null : s.first;
  }

  /// Whether [id] is selected.
  bool isSelected(String id) => _selection.contains(id);

  /// Selects [id] (null clears). [additive] toggles it in the selection.
  void select(String? id, {bool additive = false}) {
    _endEdits();
    if (id == null) {
      if (!additive) {
        _selection.clear();
        _selectedBand = null;
      }
      notifyListeners();
      return;
    }
    if (additive) {
      if (!_selection.remove(id)) {
        _selection.add(id);
      }
    } else if (!(_selection.length > 1 && _selection.contains(id))) {
      _selection
        ..clear()
        ..add(id);
    }
    if (_template.findElement(id) case (final ReportBand band, _)) {
      _setBand(band);
    }
    notifyListeners();
  }

  /// Replaces the selection with [ids].
  void selectIds(Iterable<String> ids, {bool additive = false}) {
    _endEdits();
    if (!additive) {
      _selection.clear();
    }
    for (final String id in ids) {
      if (!_selection.contains(id)) {
        _selection.add(id);
      }
    }
    notifyListeners();
  }

  /// Selects a band (clears element selection).
  /// [level] tells apart the headers and footers of several groups.
  void selectBand(ReportBandKind? kind, {int? section, int? level}) {
    _endEdits();
    _selection.clear();
    _setBand(kind == null ? null : _bandFor(kind, section, level));
    _selectedBand = kind;
    notifyListeners();
  }

  /// Selects every element of the selected band, or of the whole report.
  void selectAll() {
    _endEdits();
    _selection.clear();
    final ReportBand? band = currentBand;
    for (final (ReportBand b, ReportElement e) in _template.allElements) {
      if (band == null || identical(b, band)) {
        _selection.add(e.id);
      }
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ geometry

  /// Element box in physical page points; y is relative to its band.
  ReportRect physicalRect(ReportElement e) =>
      ReportRect(_template.elementLeft(e.x, e.width), e.y, e.width, e.height);

  void _setPhysical(ReportElement e, ReportRect r) {
    final double w = r.width < 0 ? 0 : r.width;
    final double h = r.height < 0 ? 0 : r.height;
    e
      ..width = _round(w)
      ..height = _round(h)
      ..x = _round(_template.elementX(r.left, w))
      ..y = _round(r.top < 0 ? 0 : r.top);
  }

  static double _round(double v) => (v * 100).roundToDouble() / 100;

  /// Starts a pointer gesture; edits until [endGesture] form one undo step.
  void beginGesture() {
    _endEdits();
    _gestureBase = _snapshot();
    _gestureChanged = false;
  }

  /// Moves or resizes elements during a gesture (physical, band-relative).
  void gestureSetRects(Map<String, ReportRect> rects) {
    for (final MapEntry<String, ReportRect> entry in rects.entries) {
      final ReportElement? e = _template.findElement(entry.key)?.$2;
      if (e != null) {
        _setPhysical(e, entry.value);
      }
    }
    _gestureChanged = true;
    _changed();
  }

  /// Resizes a band during a gesture.
  void gestureSetBandHeight(
    ReportBandKind kind,
    double height, {
    int? section,
    int? level,
  }) {
    final ReportBand? band = _bandFor(kind, section, level);
    if (band == null) {
      return;
    }
    band.height = _round(height < 0 ? 0 : height);
    _gestureChanged = true;
    _changed();
  }

  /// Moves element [id] into band [target] at band-relative [top].
  void gestureMoveToBand(
    String id,
    ReportBandKind target,
    double top, {
    int? section,
    int? level,
  }) {
    final (ReportBand, ReportElement)? found = _template.findElement(id);
    final ReportBand? to = section == null
        ? _template.band(target)
        : _template.bandIn(target, section, level: level);
    if (found == null || to == null || identical(found.$1, to)) {
      return;
    }
    found.$1.elements.remove(found.$2);
    to.elements.add(found.$2);
    found.$2.y = _round(top < 0 ? 0 : top);
    if (!found.$2.overhang && to.height < found.$2.y + found.$2.height) {
      to.height = _round(found.$2.y + found.$2.height);
    }
    _setBand(to);
    _gestureChanged = true;
    _changed();
  }

  /// Ends the gesture started by [beginGesture].
  void endGesture() {
    final _Snapshot? base = _gestureBase;
    _gestureBase = null;
    if (base != null && _gestureChanged) {
      _push(base);
    }
    _gestureChanged = false;
    notifyListeners();
  }

  /// Undoes what changed since [beginGesture] and ends the gesture.
  void cancelGesture() {
    final _Snapshot? base = _gestureBase;
    _gestureBase = null;
    if (base != null && _gestureChanged) {
      _restore(base);
    }
    _gestureChanged = false;
  }

  /// Moves the selection by ([dx], [dy]) physical points.
  void nudge(double dx, double dy) {
    final List<ReportElement> sel = selectedElements;
    if (sel.isEmpty) {
      return;
    }
    _mutate(() {
      for (final ReportElement e in sel) {
        final ReportRect r = physicalRect(e);
        _setPhysical(e, ReportRect(r.left + dx, r.top + dy, r.width, r.height));
      }
      return true;
    });
  }

  /// Applies [action] to the selection. With one element, aligns to the
  /// band (vertical) and the printable area (horizontal).
  void align(ReportAlignAction action) {
    final List<ReportElement> sel = selectedElements;
    if (sel.isEmpty) {
      return;
    }
    final List<ReportRect> rects = <ReportRect>[
      for (final ReportElement e in sel) physicalRect(e),
    ];
    double left;
    double top;
    double right;
    double bottom;
    if (sel.length == 1) {
      final ReportBand band = _template.findElement(sel.first.id)!.$1;
      left = _template.margins.left;
      right = _template.pageWidth - _template.margins.right;
      top = 0;
      bottom = band.designHeight;
    } else {
      left = rects.map((ReportRect r) => r.left).reduce(_min);
      top = rects.map((ReportRect r) => r.top).reduce(_min);
      right = rects.map((ReportRect r) => r.right).reduce(_max);
      bottom = rects.map((ReportRect r) => r.bottom).reduce(_max);
    }
    final ReportRect lead = rects.first;
    _mutate(() {
      switch (action) {
        case ReportAlignAction.distributeX:
        case ReportAlignAction.distributeY:
          return _distribute(
            sel,
            rects,
            action == ReportAlignAction.distributeX,
          );
        default:
          break;
      }
      for (int i = 0; i < sel.length; i++) {
        final ReportRect r = rects[i];
        final ReportRect next = switch (action) {
          ReportAlignAction.left => ReportRect(left, r.top, r.width, r.height),
          ReportAlignAction.right => ReportRect(
            right - r.width,
            r.top,
            r.width,
            r.height,
          ),
          ReportAlignAction.centerX => ReportRect(
            (left + right - r.width) / 2,
            r.top,
            r.width,
            r.height,
          ),
          ReportAlignAction.top => ReportRect(r.left, top, r.width, r.height),
          ReportAlignAction.bottom => ReportRect(
            r.left,
            bottom - r.height,
            r.width,
            r.height,
          ),
          ReportAlignAction.middle => ReportRect(
            r.left,
            (top + bottom - r.height) / 2,
            r.width,
            r.height,
          ),
          ReportAlignAction.sameWidth => ReportRect(
            r.left,
            r.top,
            lead.width,
            r.height,
          ),
          ReportAlignAction.sameHeight => ReportRect(
            r.left,
            r.top,
            r.width,
            lead.height,
          ),
          ReportAlignAction.distributeX || ReportAlignAction.distributeY => r,
        };
        _setPhysical(sel[i], next);
      }
      return true;
    });
  }

  bool _distribute(
    List<ReportElement> sel,
    List<ReportRect> rects,
    bool horizontal,
  ) {
    if (sel.length < 3) {
      return false;
    }
    final List<int> order = List<int>.generate(sel.length, (int i) => i)
      ..sort(
        (int a, int b) => horizontal
            ? rects[a].left.compareTo(rects[b].left)
            : rects[a].top.compareTo(rects[b].top),
      );
    final ReportRect first = rects[order.first];
    final ReportRect last = rects[order.last];
    var occupied = 0.0;
    for (final ReportRect r in rects) {
      occupied += horizontal ? r.width : r.height;
    }
    final double span = horizontal
        ? last.right - first.left
        : last.bottom - first.top;
    final double gap = (span - occupied) / (sel.length - 1);
    var cursor = horizontal ? first.left : first.top;
    for (final int i in order) {
      final ReportRect r = rects[i];
      _setPhysical(
        sel[i],
        horizontal
            ? ReportRect(cursor, r.top, r.width, r.height)
            : ReportRect(r.left, cursor, r.width, r.height),
      );
      cursor += (horizontal ? r.width : r.height) + gap;
    }
    return true;
  }

  static double _min(double a, double b) => a < b ? a : b;

  static double _max(double a, double b) => a > b ? a : b;

  // ------------------------------------------------------------ editing

  /// Appends a detail band in a new section and selects it.
  void addSection() {
    _mutate(() {
      var next = 0;
      for (final ReportBand b in _template.bands) {
        if (b.kind != ReportBandKind.child && b.section >= next) {
          next = b.section + 1;
        }
      }
      final ReportBand detail = ReportBand(
        kind: ReportBandKind.detail,
        section: next,
        height: 20 * 72 / 25.4,
        dataSet: 'Data.items$next',
      );
      _template.bands.add(detail);
      _template.sortBands();
      _setBand(detail);
      return true;
    });
  }

  /// Creates an element for [tool] in [band] at physical, band-relative
  /// [rect]. A tiny rect gets the tool's default size. Selects it.
  ReportElement? addElement(
    ReportDesignTool tool,
    ReportBandKind band,
    ReportRect rect, {
    int? section,
    int? level,
  }) {
    if (tool == ReportDesignTool.select) {
      return null;
    }
    if (tool == ReportDesignTool.section) {
      addSection();
      return null;
    }
    final ReportBand? target = _bandFor(band, section, level);
    if (target == null) {
      return null;
    }
    final ReportElement e = _newElement(tool, target);
    final bool tiny = rect.width < 4 && rect.height < 4;
    final double w = tiny ? e.width : rect.width;
    final bool flat =
        tool == ReportDesignTool.line || tool == ReportDesignTool.signature;
    final double h = tiny
        ? e.height
        : (flat && rect.height < 3 ? 0 : rect.height);
    final double left = tiny && _template.mirrored ? rect.left - w : rect.left;
    _mutate(() {
      e.name = _template.uniqueElementName(switch (tool) {
        ReportDesignTool.field => 'field',
        ReportDesignTool.checkBox => 'check',
        ReportDesignTool.richText => 'richText',
        _ => e.namePrefix,
      });
      target.elements.add(e);
      _setPhysical(e, ReportRect(left, rect.top, w, h));
      if (target.height < e.y + e.height) {
        target.height = _round(e.y + e.height);
      }
      if (tool == ReportDesignTool.signature) {
        const double mm = 72 / 25.4;
        final double lineHeight = e.height < 0 ? 0 : e.height;
        final ReportTextElement caption = ReportTextElement(
          x: e.x,
          y: e.y + lineHeight + 2,
          width: e.width < 40 * mm ? 40 * mm : e.width,
          height: 5 * mm,
          text: _template.isRtl ? 'التوقيع' : 'Signature',
          align: ReportTextAlign.center,
          style: ReportTextStyle(fontSize: 8),
        );
        caption.name = _template.uniqueElementName(caption.namePrefix);
        target.elements.add(caption);
        if (target.height < caption.y + caption.height) {
          target.height = _round(caption.y + caption.height);
        }
      }
      return true;
    });
    _selection
      ..clear()
      ..add(e.id);
    _setBand(target);
    notifyListeners();
    return e;
  }

  ReportElement _newElement(ReportDesignTool tool, ReportBand band) {
    const double mm = 72 / 25.4;
    final bool rtl = _template.isRtl;
    switch (tool) {
      case ReportDesignTool.select:
      case ReportDesignTool.text:
        return ReportTextElement(
          width: 40 * mm,
          height: 7 * mm,
          text: rtl ? 'نص' : 'Text',
        );
      case ReportDesignTool.image:
        return ReportImageElement(width: 25 * mm, height: 25 * mm);
      case ReportDesignTool.word:
        return ReportWordElement(
          width: _template.contentWidth,
          height: 40 * mm,
        );
      case ReportDesignTool.richText:
        return ReportWordElement(
          width: _template.contentWidth,
          height: 15 * mm,
          canShrink: true,
          source: _richTextFields(band, onlyDocx: true).firstOrNull ?? '',
        );
      case ReportDesignTool.table:
        final String row = band.kind == ReportBandKind.detail ? 'item' : 'row';
        return ReportTableElement(
          width: _template.contentWidth,
          height: 14 * mm,
          columns: <ReportTableColumn>[
            for (int i = 1; i <= 3; i++)
              ReportTableColumn(header: rtl ? 'عمود $i' : 'Column $i'),
          ],
          cells: <ReportTableCell>[
            for (int i = 1; i <= 3; i++) ReportTableCell(field: '$row.field$i'),
          ],
        );
      case ReportDesignTool.barcode:
        return ReportBarcodeElement(
          width: 45 * mm,
          height: 15 * mm,
          data: '123456789012',
        );
      case ReportDesignTool.qr:
        return ReportBarcodeElement(
          width: 25 * mm,
          height: 25 * mm,
          data: 'https://example.com',
          symbology: ReportBarcodeType.qr,
          showText: false,
        );
      case ReportDesignTool.line:
        return ReportShapeElement(
          width: 50 * mm,
          kind: ReportShapeKind.line,
          strokeColor: 'primary',
        );
      case ReportDesignTool.rectangle:
        return ReportShapeElement(width: 40 * mm, height: 20 * mm);
      case ReportDesignTool.ellipse:
        return ReportShapeElement(
          width: 25 * mm,
          height: 25 * mm,
          kind: ReportShapeKind.ellipse,
        );
      case ReportDesignTool.chart:
        final String row = band.kind == ReportBandKind.detail ? 'item' : 'Row';
        final String set = band.kind == ReportBandKind.detail
            ? (band.dataSet ?? 'Data.items')
            : 'Data.items';
        return ReportChartElement(
          width: 90 * mm,
          height: 55 * mm,
          title: rtl ? 'عنوان المخطط' : 'Chart title',
          dataSet: set,
          category: '$row.category',
          series: <ReportChartSeries>[
            ReportChartSeries(
              name: rtl ? 'القيمة' : 'Value',
              value: '$row.total',
            ),
          ],
        );
      case ReportDesignTool.map:
        final String row = band.kind == ReportBandKind.detail ? 'item' : 'Row';
        final String set = band.kind == ReportBandKind.detail
            ? (band.dataSet ?? 'Data.items')
            : 'Data.items';
        return ReportChartElement(
          chartType: ReportChartType.shapeMap,
          width: 90 * mm,
          height: 70 * mm,
          title: rtl ? 'خريطة' : 'Map',
          dataSet: set,
          category: '$row.code',
          series: <ReportChartSeries>[
            ReportChartSeries(
              name: rtl ? 'القيمة' : 'Value',
              value: '$row.total',
            ),
          ],
        );
      case ReportDesignTool.pageNumber:
        return ReportTextElement(
          width: 18 * mm,
          height: 6 * mm,
          text: '{{System.PageNumber}}',
          align: ReportTextAlign.end,
        );
      case ReportDesignTool.pages:
        return ReportTextElement(
          width: 28 * mm,
          height: 6 * mm,
          text: rtl
              ? '{{System.PageNumber}} من {{System.TotalPages}}'
              : '{{System.PageNumber}} / {{System.TotalPages}}',
          align: ReportTextAlign.end,
        );
      case ReportDesignTool.date:
        return ReportTextElement(
          width: 28 * mm,
          height: 6 * mm,
          text: '{{System.CurrentDate}}',
        );
      case ReportDesignTool.reportName:
        return ReportTextElement(
          width: 50 * mm,
          height: 7 * mm,
          text: '{{System.ReportName}}',
          style: ReportTextStyle(fontSize: 14, bold: true),
        );
      case ReportDesignTool.rowNumber:
        return ReportTextElement(
          width: 12 * mm,
          height: 6 * mm,
          text: '{{System.RowNumber}}',
          align: ReportTextAlign.center,
        );
      case ReportDesignTool.total:
        return ReportTextElement(
          width: 28 * mm,
          height: 6 * mm,
          text: '{{SUM(Row.total)}}',
          align: ReportTextAlign.end,
        );
      case ReportDesignTool.rounded:
        return ReportShapeElement(
          width: 40 * mm,
          height: 18 * mm,
          kind: ReportShapeKind.roundedRectangle,
          cornerRadius: 6,
        );
      case ReportDesignTool.signature:
        return ReportShapeElement(
          width: 50 * mm,
          kind: ReportShapeKind.line,
          strokeColor: 'primary',
        );
      case ReportDesignTool.section:
        return ReportTextElement(width: 40 * mm, height: 8 * mm, text: '');
      case ReportDesignTool.crosstab:
        final String crossRow = band.kind == ReportBandKind.detail
            ? 'item'
            : 'row';
        return ReportCrosstabElement(
          width: 120 * mm,
          height: 40 * mm,
          dataSet: band.dataSet ?? 'Data.items',
          rowField: '$crossRow.branch',
          columnField: '$crossRow.month',
          valueField: '$crossRow.amount',
        );
      case ReportDesignTool.subreport:
        var n = 1;
        while (_template.subreports.containsKey('subreport$n') ||
            _template.allElements.any(
              ((ReportBand, ReportElement) p) =>
                  p.$2 is ReportSubreportElement &&
                  (p.$2 as ReportSubreportElement).templateName ==
                      'subreport$n',
            )) {
          n++;
        }
        return ReportSubreportElement(
          width: 120 * mm,
          height: 20 * mm,
          templateName: 'subreport$n',
        );
      case ReportDesignTool.field:
        return ReportTextElement(
          width: 50 * mm,
          height: 7 * mm,
          text: '',
          editable: true,
          borderWidth: 0.5,
          borderColor: '#9E9E9E',
        );
      case ReportDesignTool.checkBox:
        return ReportShapeElement(
          width: 4 * mm,
          height: 4 * mm,
          editable: true,
        );
    }
  }

  // --------------------------------------------------------- inheritance

  /// Whether [element] comes from the base report. It can be changed and
  /// hidden, but not deleted or renamed.
  bool isInherited(ReportElement element) =>
      _template.base?.inherits(element) ?? false;

  /// Whether the band of [kind] comes from the base report.
  bool isInheritedBand(ReportBandKind kind, {int? section, int? level}) {
    final ReportBand? band = _bandFor(kind, section, level);
    return band != null && _inheritsBand(band);
  }

  bool _inheritsBand(ReportBand band) =>
      _template.base?.inheritsBand(band, derived: _template) ?? false;

  /// The band here that is [from] of the base report.
  ReportBand? _bandLike(ReportTemplate base, ReportBand from) {
    final ReportBand host = base.hostOf(from);
    final ReportBand? here = _template.bandIn(
      host.kind,
      host.section,
      level: host.level,
    );
    return here == null || identical(host, from)
        ? here
        : _template
              .childrenOf(here)
              .elementAtOrNull(base.childrenOf(host).indexOf(from));
  }

  /// What was changed in [element] since it was inherited
  /// ([ReportBase.overridesOf]).
  Set<String> overridesOf(ReportElement element) =>
      _template.base?.overridesOf(_template, element) ?? const <String>{};

  /// Undoes the changes of the selected inherited elements, so that they
  /// follow the base report again.
  void resetToBase() {
    final ReportBase? base = _template.base;
    if (base == null) {
      return;
    }
    final Map<String, String> ids = <String, String>{};
    _mutate(() {
      for (final ReportElement e in selectedElements) {
        final ReportElement? original = base.original(_template, e);
        if (original == null || overridesOf(e).isEmpty) {
          continue;
        }
        final ReportBand here = _template.findElement(e.id)!.$1;
        final ReportBand from = base.bandOf(e)!;
        final int at = here.elements.indexOf(e);
        here.elements.removeAt(at);
        final ReportBand? band = _bandLike(base.template, from);
        if (band == null || identical(band, here)) {
          here.elements.insert(at, original);
        } else {
          band.elements.add(original);
        }
        ids[e.id] = original.id;
      }
      if (ids.isEmpty) {
        return false;
      }
      _selection.setAll(0, <String>[
        for (final String id in _selection) ids[id] ?? id,
      ]);
      return true;
    });
  }

  /// Makes the report independent: it keeps everything it inherited, and no
  /// longer follows its base. Can be undone.
  void detachBase() {
    _mutate(() {
      final bool any = _template.base != null;
      _template.base = null;
      return any;
    });
  }

  List<ReportProperty> _baseProps(ReportElement? e) {
    final ReportBase? base = _template.base;
    if (base == null || (e != null && !base.inherits(e))) {
      return const <ReportProperty>[];
    }
    const String g = 'Base report';
    final Set<String> changed = e == null ? const <String>{} : overridesOf(e);
    return <ReportProperty>[
      ReportProperty(
        key: 'base.report',
        label: 'Inherits from',
        kind: ReportPropertyKind.note,
        value: base.report,
        group: g,
      ),
      if (changed.isNotEmpty) ...<ReportProperty>[
        ReportProperty(
          key: 'base.changes',
          label: 'Changed here',
          kind: ReportPropertyKind.note,
          value: changed.join(', '),
          group: g,
        ),
        const ReportProperty(
          key: 'base.reset',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Reset to base',
          group: g,
        ),
      ],
      if (e == null)
        const ReportProperty(
          key: 'base.detach',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Detach from base',
          group: g,
        ),
    ];
  }

  /// Deletes the selected elements, except those of the base report.
  void deleteSelection() {
    final List<ReportElement> selected = selectedElements;
    final List<String> ids = <String>[
      for (final ReportElement e in selected)
        if (!isInherited(e)) e.id,
    ];
    if (selected.isEmpty) {
      return;
    }
    _mutate(() {
      var any = false;
      for (final String id in ids) {
        final (ReportBand, ReportElement)? found = _template.findElement(id);
        if (found != null) {
          found.$1.elements.remove(found.$2);
          any = true;
        }
      }
      return any;
    });
    _selection.removeWhere((String id) => _template.findElement(id) == null);
    if (ids.length < selected.length) {
      _notice =
          'Elements of the base report cannot be deleted; hide them with '
          'Visible when: false';
    }
    notifyListeners();
  }

  /// Copies the selection to the designer clipboard.
  void copySelection() {
    final List<ReportElement> sel = selectedElements;
    if (sel.isEmpty) {
      return;
    }
    _clipboard = <ReportElement>[for (final ReportElement e in sel) e.clone()];
    _clipboardBand = _template.findElement(sel.first.id)?.$1.kind;
    notifyListeners();
  }

  /// Copies then deletes the selection ([deleteSelection]).
  void cutSelection() {
    copySelection();
    deleteSelection();
  }

  /// Whether [paste] has something to insert.
  bool get canPaste => _clipboard.isNotEmpty;

  /// Pastes clipboard elements into the selected band (or their source
  /// band), offset so they do not hide the originals.
  void paste() {
    if (_clipboard.isEmpty) {
      return;
    }
    final ReportBand? target =
        currentBand ??
        (_clipboardBand == null ? null : _template.band(_clipboardBand!)) ??
        (_template.bands.isEmpty ? null : _template.bands.first);
    if (target == null) {
      return;
    }
    final List<ReportElement> pasted = <ReportElement>[
      for (final ReportElement e in _clipboard) e.clone(),
    ];
    _mutate(() {
      final bool sameBand = target.kind == _clipboardBand;
      for (final ReportElement e in pasted) {
        if (sameBand) {
          e
            ..x = e.x + 4
            ..y = e.y + 4;
        }
        e.name = _template.uniqueElementName(e.name ?? e.namePrefix);
        target.elements.add(e);
      }
      return true;
    });
    _clipboard = <ReportElement>[
      for (final ReportElement e in pasted) e.clone(),
    ];
    _clipboardBand = target.kind;
    _selection
      ..clear()
      ..addAll(pasted.map((ReportElement e) => e.id));
    _setBand(target);
    notifyListeners();
  }

  /// Duplicates the selection in place (offset by 4 pt).
  void duplicateSelection() {
    final List<ReportElement> keep = List<ReportElement>.of(_clipboard);
    final ReportBandKind? keepBand = _clipboardBand;
    copySelection();
    paste();
    _clipboard = keep;
    _clipboardBand = keepBand;
  }

  /// Moves the selection to the end of its band (painted last).
  void bringToFront() => _reorder(front: true);

  /// Moves the selection to the start of its band (painted first).
  void sendToBack() => _reorder(front: false);

  void _reorder({required bool front}) {
    final List<ReportElement> sel = selectedElements;
    if (sel.isEmpty) {
      return;
    }
    _mutate(() {
      for (final ReportElement e in sel) {
        final ReportBand band = _template.findElement(e.id)!.$1;
        band.elements.remove(e);
        if (front) {
          band.elements.add(e);
        } else {
          band.elements.insert(0, e);
        }
      }
      return true;
    });
  }

  static bool _isDataBand(ReportBandKind kind) =>
      kind == ReportBandKind.groupHeader ||
      kind == ReportBandKind.detail ||
      kind == ReportBandKind.groupFooter;

  /// Adds a band of [kind] and selects it. Selects the band that is there
  /// when the report, or the data section of a group band, has one.
  /// [section] is the selected section by default.
  ///
  /// A child band goes below the selected band; see [addChildBand].
  void addBand(ReportBandKind kind, {int? section}) {
    if (kind == ReportBandKind.child) {
      final ReportBand? below =
          currentBand ??
          (primary == null
              ? null
              : _template.findElement(primary!.id)?.$1) ??
          _template.detail ??
          _template.bands.lastOrNull;
      if (below == null) {
        _notice = 'A child band goes below another band: add that one first';
        notifyListeners();
      } else {
        addChildBand(below);
      }
      return;
    }
    final List<ReportSection> sections = _template.sections;
    final ReportBand? current = currentBand;
    final int at = !_isDataBand(kind)
        ? 0
        : section ??
              (current != null && _isDataBand(current.kind)
                  ? current.section
                  : sections.firstOrNull?.index ?? 0);
    int? level = 0;
    if (kind == ReportBandKind.groupHeader ||
        kind == ReportBandKind.groupFooter) {
      level = _groupWithout(kind, at, current);
      if (level == null) {
        selectBand(
          kind,
          section: at,
          level: current != null && current.section == at
              ? ReportScriptSlot.groupLevelOf(current)
              : null,
        );
        return;
      }
    } else if (_template.bandIn(kind, at) != null) {
      selectBand(kind, section: at);
      return;
    }
    _mutate(() {
      _template.bands.add(
        ReportBand(
          kind: kind,
          section: at,
          level: level!,
          height: 20 * 72 / 25.4,
          groupBy: kind == ReportBandKind.groupHeader ? 'item.category' : null,
        ),
      );
      _template.sortBands();
      return true;
    });
    selectBand(kind, section: at, level: level);
  }

  /// The group of [section] that has no band of [kind] yet: the one that is
  /// selected, or the innermost. Null when all of them have it.
  int? _groupWithout(ReportBandKind kind, int section, ReportBand? current) {
    final List<ReportGroupBands> groups = _template.groupsIn(section);
    if (groups.isEmpty) {
      return 0;
    }
    final List<int> free = <int>[
      for (final ReportGroupBands g in groups)
        if ((kind == ReportBandKind.groupHeader ? g.header : g.footer) == null)
          g.level,
    ];
    if (current != null &&
        current.section == section &&
        current.kind != kind &&
        _isDataBand(current.kind) &&
        current.kind != ReportBandKind.detail &&
        free.contains(current.level)) {
      return current.level;
    }
    return free.lastOrNull;
  }

  /// Adds the header of one more group to the list of [section], the
  /// selected one by default, and selects it: inside the groups that it has,
  /// or [around] them. Returns null, with [notice], when it cannot be there.
  ReportBand? addGroup({int? section, bool around = false}) {
    final ReportBand? current = currentBand;
    final int at =
        section ??
        (current != null && _isDataBand(current.kind)
            ? current.section
            : _template.sections.firstOrNull?.index ?? 0);
    final List<ReportGroupBands> groups = _template.groupsIn(at);
    ReportBand? refuse(String why) {
      _notice = why;
      notifyListeners();
      return null;
    }

    if (groups.length > ReportTemplate.maxGroups) {
      return refuse('This list has too many groups');
    }
    final int last = groups.lastOrNull?.level ?? -1;
    // The levels start at 0 and have no holes, unless the base has them.
    final bool shift = around && (groups.firstOrNull?.level ?? 1) == 0;
    if (shift || last >= ReportTemplate.maxGroups) {
      if (_template.bands.any(
        (ReportBand b) =>
            b.section == at &&
            b.kind != ReportBandKind.detail &&
            _isDataBand(b.kind) &&
            _inheritsBand(b),
      )) {
        return refuse('The groups of the base report cannot be changed');
      }
    }
    final ReportBand band = ReportBand(
      kind: ReportBandKind.groupHeader,
      section: at,
      level: around ? 0 : last + 1,
      height: 10 * 72 / 25.4,
      groupBy: around && groups.isNotEmpty ? null : 'item.category',
    );
    _mutate(() {
      if (shift || last >= ReportTemplate.maxGroups) {
        for (int i = 0; i < groups.length; i++) {
          final int level = i + (around ? 1 : 0);
          groups[i].header?.level = level;
          groups[i].footer?.level = level;
        }
        if (!around) {
          band.level = groups.length;
        }
      }
      _template.bands.add(band);
      _template.sortBands();
      return true;
    });
    selectBand(band.kind, section: at, level: band.level);
    return band;
  }

  /// Adds a child band that prints right below [below], which can be one
  /// too, and selects it.
  ReportBand addChildBand(ReportBand below) {
    final ReportBand band = ReportBand(
      kind: ReportBandKind.child,
      height: 10 * 72 / 25.4,
    );
    _mutate(() {
      _template.bands.insert(_childIndex(below), band);
      _template.sortBands();
      return true;
    });
    _selection.clear();
    _setBand(band);
    notifyListeners();
    return band;
  }

  /// Place in the bands of a child band that goes below [below]: after those
  /// of the base report, which are known by their number.
  int _childIndex(ReportBand below) {
    var at = _template.bands.indexOf(below) + 1;
    final ReportBand owner = _template.hostOf(below);
    final int host = _template.bands.indexOf(owner);
    final List<ReportBand> children = _template.childrenOf(owner);
    for (int i = 0; i < children.length; i++) {
      if (_inheritsBand(children[i])) {
        at = _max(at.toDouble(), host + i + 2.0).toInt();
      }
    }
    return at;
  }

  /// Sections that print inside the detail band of [section], at any depth.
  List<int> _inside(int section) => <int>[
    for (final int child in _template.childSections(section)) ...<int>[
      child,
      ..._inside(child),
    ],
  ];

  /// Writes the levels that the bands really have.
  void _fixLevels() {
    final Map<ReportBand, int> depths = <ReportBand, int>{
      for (final ReportBand b in _template.bands)
        if (b.kind == ReportBandKind.detail) b: _template.depthOf(b.section),
    };
    depths.forEach((ReportBand b, int depth) => b.level = depth);
  }

  /// Adds a detail band for the rows of [dataSet] inside the one of
  /// [section], after those that are already there, and selects it.
  ReportBand addDetailInside(int section, {String? dataSet, double? height}) =>
      _oneStep(() {
        final int level = _template.depthOf(section) + 1;
        final List<int> ids = <int>[
          for (final ReportSection s in _template.sections) s.index,
        ];
        final int at = ids.indexOf(section) + _inside(section).length + 1;
        addSection();
        final ReportBand band = currentBand!
          ..dataSet = dataSet
          ..height = height ?? 7 * 72 / 25.4;
        // Moved while it has no level, it would leave the others alone.
        band.level = level;
        if (at < ids.length) {
          moveBand(band.kind, band.section, at);
        }
        band.level = level;
        _fixLevels();
        _changed();
        return band;
      });

  /// Moves a data band. A detail band goes, with its group bands and the
  /// lists inside it, before the section that is now at [position] of [ReportTemplate.sections], or after
  /// the last one. A group band goes to the section at [position], and a
  /// child band below the band at [position] of [ReportTemplate.bands]. The
  /// other bands print at a fixed place. Returns whether it moved; [notice] says
  /// why not.
  bool moveBand(ReportBandKind kind, int section, int position, {int? level}) {
    final ReportBand? band = _template.bandIn(kind, section, level: level);
    if (band == null) {
      return false;
    }
    bool refuse(String why) {
      _notice = why;
      notifyListeners();
      return false;
    }

    if (kind == ReportBandKind.child) {
      final ReportBand below =
          _template.bands[position.clamp(0, _template.bands.length - 1)];
      final int at = _childIndex(below);
      final int from = _template.bands.indexOf(band);
      if (identical(below, band) || at == from || at == from + 1) {
        return false;
      }
      if (_inheritsBand(band)) {
        return refuse('Bands of the base report cannot be moved');
      }
      _mutate(() {
        _template.bands
          ..removeAt(from)
          ..insert(at > from ? at - 1 : at, band);
        _template.sortBands();
        _setBand(band);
        return true;
      });
      return true;
    }
    if (!_isDataBand(kind)) {
      return refuse('This band always prints at the same place');
    }
    final List<int> ids = <int>[
      for (final ReportSection s in _template.sections) s.index,
    ];
    bool inherited(int id) => _template.bands.any(
      (ReportBand b) =>
          _isDataBand(b.kind) &&
          b.section == id &&
          _inheritsBand(b),
    );
    if (kind != ReportBandKind.detail) {
      final int target = ids[position.clamp(0, ids.length - 1)];
      if (target == section) {
        return false;
      }
      if (_template.bandIn(kind, target, level: band.level) != null) {
        return refuse('That section already has a band of this kind');
      }
      if (_inheritsBand(band)) {
        return refuse('Bands of the base report cannot be moved');
      }
      _mutate(() {
        band.section = target;
        _template.sortBands();
        _setBand(band);
        return true;
      });
      return true;
    }
    final int from = ids.indexOf(section);
    final List<int> block = <int>[section, ..._inside(section)];
    var to = position.clamp(0, ids.length);
    if (to >= from && to <= from + block.length) {
      return false;
    }
    // Not between a list and those inside it.
    while (to < ids.length &&
        _template.depthOf(ids[to]) > _template.depthOf(section)) {
      to++;
    }
    if (to >= from && to <= from + block.length) {
      return false;
    }
    if (to > from) {
      to -= block.length;
    }
    final List<int> order = List<int>.of(ids)
      ..removeRange(from, from + block.length)
      ..insertAll(to, block);
    final Map<int, int> renumber = <int, int>{
      for (int i = 0; i < ids.length; i++)
        if (order[i] != ids[i]) order[i]: ids[i],
    };
    if (renumber.keys.any(inherited)) {
      return refuse('Bands of the base report cannot be moved');
    }
    _mutate(() {
      for (final ReportBand b in _template.bands) {
        if (_isDataBand(b.kind)) {
          b.section = renumber[b.section] ?? b.section;
        }
      }
      _template.sortBands();
      _fixLevels();
      _setBand(band);
      return true;
    });
    return true;
  }

  // ------------------------------------------------------------ subreports

  ReportDesignerController? _subreport;
  String _subreportName = '';
  int _subreportRevision = 0;
  bool _subreportChanged = false;

  /// Editor of the subreport that is open ([openSubreport]), or null. What
  /// changes in it changes in this report too, so there is nothing to save.
  ReportDesignerController? get subreport => _subreport;

  /// Name of the [subreport] that is open.
  String get subreportName => _subreportName;

  bool _editSubreport(String key) {
    if (key != 'subreport.edit') {
      return false;
    }
    if (primary case final ReportSubreportElement e) {
      openSubreport(e.id);
    }
    return true;
  }

  /// Opens the content of subreport element [id] for editing; empty, and as
  /// wide as the element, when it does not have any yet. Returns whether it
  /// opened; [notice] says why not.
  bool openSubreport(String id) {
    final (ReportBand, ReportElement)? found = _template.findElement(id);
    if (found == null || found.$2 is! ReportSubreportElement) {
      return false;
    }
    closeSubreport();
    _endEdits();
    final ReportSubreportElement e = found.$2 as ReportSubreportElement;
    final String name = e.templateName.trim();
    if (name.isEmpty) {
      _notice = 'Subreport needs a template name';
      notifyListeners();
      return false;
    }
    final String? xml = _template.subreports[name];
    final ReportTemplate child;
    if (xml == null || xml.trim().isEmpty) {
      child = _newSubreport(e, name);
    } else {
      final ReportParseResult parsed = QudsReportXmlParser().parse(xml);
      if (!parsed.readable) {
        _notice = 'This subreport cannot be read';
        notifyListeners();
        return false;
      }
      child = parsed.template;
    }
    _openInner(child, name, sample: _subreportSample(found.$1, e));
    return true;
  }

  /// Opens [child], the subreport or design [page] called [name].
  void _openInner(
    ReportTemplate child,
    String name, {
    Map<String, Object?>? sample,
    bool page = false,
  }) {
    child.subreports
      ..addAll(_template.subreports)
      // Takes the name, for the subreports inside of it.
      ..putIfAbsent(name, () => '');
    final ReportDesignerController inner =
        ReportDesignerController(
            template: child,
            fonts: fonts,
            images: Map<String, Uint8List>.of(images),
            shapes: Map<String, Uint8List>.of(shapes),
            documents: Map<String, Uint8List>.of(documents),
            embeddedFonts: Map<String, ReportFontFiles>.of(embeddedFonts),
            sampleData: sample,
            mockData: page ? _mockOverride : null,
            clock: clock,
            userName: userName,
            mockRows: mockRows,
            undoLimit: undoLimit,
            imageLoader: imageLoader,
          )
          ..strings = strings
          ..snapToGrid = snapToGrid
          ..snapToGuides = snapToGuides;
    inner.runtimeVariables.addAll(<String, Object?>{
      for (final ReportVariable v in _template.variables)
        if (!child.variables.any((ReportVariable c) => c.name == v.name))
          v.name: v.literal(now: clock?.call())?.toDart() ?? v.value,
      ...runtimeVariables,
    });
    if (page) {
      inner
        .._report = this
        .._sqlConnectors = _sqlConnectors
        .._queryRows.addAll(_queryRows)
        .._childRows.addAll(_childRows)
        .._zoom = _zoom;
    }
    _subreport = inner;
    _subreportName = name;
    _subreportRevision = inner.revision;
    _subreportChanged = false;
    inner.addListener(_syncSubreport);
    notifyListeners();
  }

  // ---------------------------------------------------------- design pages

  /// Of the editor of another design page: that of the report.
  ReportDesignerController? _report;

  /// Whether this edits another design page of a report ([openPage]). Its
  /// data, variables, colors and report script are those of the report, and
  /// so are the preview and the exported files.
  bool get isDesignPage => _report != null;

  /// Name of the other design page that is open, or null while the first one
  /// is, which is the report itself.
  String? get openedPage =>
      _subreport?._report == null ? null : _subreportName;

  /// Opens design page [name] of [ReportTemplate.pages] in [subreport]; with
  /// null, goes back to the first one. Returns whether it opened.
  bool openPage(String? name) {
    if (name == null) {
      closeSubreport();
      return true;
    }
    if (openedPage == name) {
      return true;
    }
    closeSubreport();
    _endEdits();
    final ReportTemplate? page = _template.pages.contains(name)
        ? _template.pageTemplate(name)
        : null;
    if (page == null) {
      _notice = 'This page cannot be read';
      notifyListeners();
      return false;
    }
    page
      ..dataSchema = _template.dataSchema.copy()
      ..script = _template.script;
    page.variables
      ..clear()
      ..addAll(_template.variables.map((ReportVariable v) => v.copy()));
    page.colors
      ..clear()
      ..addAll(_template.colors);
    _openInner(page, name, sample: _sample, page: true);
    return true;
  }

  /// Adds a design page after the one that is open, with its size and
  /// margins, and opens it. With [duplicate] it has its bands too.
  String addPage({bool duplicate = false}) {
    final String? after = openedPage;
    final ReportTemplate from = after == null
        ? _template
        : _subreport!.template;
    closeSubreport();
    _endEdits();
    final String name = _freePageName();
    final ReportTemplate page = from.copy(keepIds: false);
    if (!duplicate) {
      page
        ..visibleWhen = null
        ..resetPageNumbers = false
        ..endless = false
        ..bands.clear()
        ..bands.add(
          ReportBand(kind: ReportBandKind.detail, height: 40 * 72 / 25.4),
        );
    }
    _mutate(() {
      _template.subreports[name] = _pageXml(page..name = name);
      _template.pages.insert(
        after == null ? 0 : _template.pages.indexOf(after) + 1,
        name,
      );
      return true;
    });
    openPage(name);
    return name;
  }

  String _freePageName() {
    final Set<String> taken = <String>{
      for (final String s in _template.subreports.keys) s.toLowerCase(),
      for (final String s in _template.pages) s.toLowerCase(),
    };
    for (int i = 2; ; i++) {
      if (!taken.contains('page$i')) {
        return 'Page$i';
      }
    }
  }

  /// Removes design page [name] with what it has.
  void removePage(String name) {
    if (!_template.pages.contains(name)) {
      return;
    }
    if (openedPage == name) {
      closeSubreport();
    }
    _mutate(() {
      _template.pages.remove(name);
      _template.subreports.remove(name);
      return true;
    });
  }

  /// Moves design page [name] [by] places. The report itself always is the
  /// first one.
  void movePage(String name, int by) {
    final int from = _template.pages.indexOf(name);
    final int to = from + by;
    if (from < 0 || to < 0 || to >= _template.pages.length || by == 0) {
      return;
    }
    _mutate(() {
      _template.pages
        ..removeAt(from)
        ..insert(to, name);
      return true;
    });
  }

  /// XML of design page [page], without what it has from the report.
  String _pageXml(ReportTemplate page) {
    final ReportTemplate own = page.copy()
      ..script = ''
      ..formats = const ReportFormatDefaults()
      ..dataSchema = ReportDataSchema();
    own.variables.clear();
    own.colors.clear();
    own.pages.clear();
    return const QudsReportXmlWriter().write(own);
  }

  /// Takes over what [inner], the editor of a design page, changed in the
  /// report, and its name.
  void _syncPage(ReportDesignerController inner) {
    final ReportTemplate page = inner.template;
    _template
      ..script = page.script
      ..formats = page.formats
      ..dataSchema = page.dataSchema.copy();
    _template.variables
      ..clear()
      ..addAll(page.variables.map((ReportVariable v) => v.copy()));
    _template.colors
      ..clear()
      ..addAll(page.colors);
    _sample = inner._sample;
    _dataRevision++;
    _queryRows
      ..clear()
      ..addAll(inner._queryRows);
    _childRows
      ..clear()
      ..addAll(inner._childRows);
    final String name = page.name.trim();
    final int at = _template.pages.indexOf(_subreportName);
    if (name != _subreportName && at >= 0) {
      _template.pages[at] = name;
      _template.subreports.remove(_subreportName);
      page.subreports.remove(_subreportName);
      _subreportName = name;
    }
  }

  /// Goes back from the [subreport] to this report.
  void closeSubreport() {
    final ReportDesignerController? inner = _subreport;
    if (inner == null) {
      return;
    }
    inner
      ..closeSubreport()
      .._endEdits();
    _dropSubreport();
    notifyListeners();
  }

  void _dropSubreport() {
    final ReportDesignerController? inner = _subreport;
    if (inner == null) {
      return;
    }
    _subreport = null;
    // Not disposed: its editor is still on the screen until the next frame.
    inner.removeListener(_syncSubreport);
  }

  ReportTemplate _newSubreport(ReportSubreportElement e, String name) {
    final ReportTemplate t = _template.copy()
      ..name = name
      ..base = null
      ..script = ''
      ..orientation = ReportOrientation.portrait;
    final double height = _max(_template.pageHeight, e.width + 1);
    t.margins
      ..top = 0
      ..right = 0
      ..bottom = 0
      ..left = 0;
    t
      ..pageSize = ReportPageSize('Custom', e.width, height)
      ..bands.clear()
      ..variables.clear()
      ..dataSchema.tables.clear()
      ..dataSchema.fields.clear();
    t.bands.add(
      ReportBand(
        kind: ReportBandKind.detail,
        height: 7 * 72 / 25.4,
        dataSet: (e.dataSet ?? '').trim().isEmpty ? null : 'items',
      ),
    );
    return t;
  }

  /// What subreport [e] in [band] sees for the first row that has something
  /// to print, with the row itself as `Parent`.
  Map<String, Object?> _subreportSample(
    ReportBand band,
    ReportSubreportElement e,
  ) {
    final Map<String, Object?> data = _preparedData;
    // Every row at the end of [path], entering the lists on the way.
    Iterable<Object?> walk(Object? from, List<String> path) sync* {
      if (from is List<Object?> && from is! Uint8List) {
        for (final Object? x in from) {
          yield* walk(x, path);
        }
      } else if (path.isEmpty) {
        yield from;
      } else if (from is Map<String, Object?>) {
        for (final MapEntry<String, Object?> m in from.entries) {
          if (m.key.toLowerCase() == path.first.toLowerCase()) {
            yield* walk(m.value, path.sublist(1));
          }
        }
      }
    }

    List<String> parts(String path) =>
        ReportData.normalizePath(path).split('.');
    final String? rowPath =
        _template.hostOf(band).kind == ReportBandKind.detail
        ? _template.rowPath(band)
        : null;
    final List<Map<String, Object?>> rows = <Map<String, Object?>>[
      if (rowPath != null)
        ...walk(data, parts(rowPath)).whereType<Map<String, Object?>>(),
    ];
    Map<String, Object?>? row = rows.firstOrNull;
    final String set = (e.dataSet ?? '').trim();
    final Match? inRow = RegExp(
      r'^(?:item|row|record)\.',
      caseSensitive: false,
    ).firstMatch(set);
    final Map<String, Object?> out;
    if (set.isEmpty) {
      out = row ?? data;
    } else {
      Object? found;
      if (inRow == null || row == null) {
        found = _direct(data, parts(set));
      } else {
        final List<String> path = parts(set.substring(inRow.end));
        for (final Map<String, Object?> r in rows) {
          final Object? v = _direct(r, path);
          if (v is Map || v is List<Object?> && v.isNotEmpty) {
            row = r;
            found = v;
            break;
          }
        }
      }
      out = found is Map<String, Object?>
          ? found
          : <String, Object?>{'items': found ?? const <Object?>[]};
    }
    return <String, Object?>{...out, 'Parent': row ?? data};
  }

  /// The value at [path] when no list is on the way.
  static Object? _direct(Object? from, List<String> path) {
    Object? at = from;
    for (final String p in path) {
      if (at is! Map<String, Object?>) {
        return null;
      }
      at = at.entries
          .where(
            (MapEntry<String, Object?> m) =>
                m.key.toLowerCase() == p.toLowerCase(),
          )
          .firstOrNull
          ?.value;
    }
    return at;
  }

  /// Takes over what changed in the open subreport. All of it is one undo
  /// step here; the subreport has its own steps while it is open.
  void _syncSubreport() {
    final ReportDesignerController? inner = _subreport;
    if (inner == null || inner.revision == _subreportRevision) {
      return;
    }
    _subreportRevision = inner.revision;
    if (!_subreportChanged) {
      _subreportChanged = true;
      _push(_snapshot());
    }
    final bool page = inner._report != null;
    if (page) {
      _syncPage(inner);
    }
    _template.subreports
      ..addAll(<String, String>{
        for (final MapEntry<String, String> s
            in inner.template.subreports.entries)
          if (s.key != _subreportName) s.key: s.value,
      })
      ..[_subreportName] = page ? _pageXml(inner.template) : inner.toXml();
    void take<T>(Map<String, T> own, Map<String, T> other) => own
      ..clear()
      ..addAll(other);
    take(images, inner.images);
    take(shapes, inner.shapes);
    take(documents, inner.documents);
    if (embeddedFonts.length != inner.embeddedFonts.length ||
        inner.embeddedFonts.entries.any(
          (MapEntry<String, ReportFontFiles> f) =>
              !identical(embeddedFonts[f.key], f.value),
        )) {
      take(embeddedFonts, inner.embeddedFonts);
      _fontsRevision++;
    }
    _changed();
  }

  // ---------------------------------------------------------- drag and drop

  /// Runs [edits] as one undo step.
  T _oneStep<T>(T Function() edits) {
    final _Snapshot before = _snapshot();
    final List<_Snapshot> steps = List<_Snapshot>.of(_undo);
    final int revision = _revision;
    final T out = edits();
    if (_revision != revision) {
      _undo
        ..clear()
        ..addAll(steps);
      _push(before);
    }
    return out;
  }

  static final RegExp _rowName = RegExp(
    r'\b(item|row|record)\b',
    caseSensitive: false,
  );

  static final RegExp _placeholderCell = RegExp(
    r'^(item|row)\.field\d+$',
    caseSensitive: false,
  );

  static bool _sameTable(String? a, String b) =>
      a != null &&
      ReportData.normalizePath(a).toLowerCase() ==
          ReportData.normalizePath(b).toLowerCase();

  /// Makes [detail] repeat [table] when nothing in it depends on other rows.
  /// Returns whether it repeats it.
  bool _bindDetail(ReportBand detail, String table, {ReportElement? except}) {
    if (_sameTable(_template.rowPath(detail), table)) {
      return true;
    }
    if (_template.childSections(detail.section).isNotEmpty) {
      return false;
    }
    final bool free = (detail.dataSet ?? '').trim().isEmpty
        // Its fixed contents would start to repeat.
        ? detail.elements.every((ReportElement e) => identical(e, except))
        : !_template.bands
              .where((ReportBand b) {
                final ReportBand host = _template.hostOf(b);
                return _isDataBand(host.kind) &&
                    host.section == detail.section;
              })
              .expand((ReportBand b) => b.elements)
              .any(
                (ReportElement e) =>
                    !identical(e, except) &&
                    switch (e) {
                      ReportTextElement() => _rowName.hasMatch(e.plainText),
                      ReportShapeElement() => false,
                      _ => true,
                    },
              );
    if (free) {
      final int? parent = _template.parentSection(detail.section);
      detail.dataSet =
          (parent == null
              ? null
              : _rowSet(
                  _template.bandIn(ReportBandKind.detail, parent)!,
                  table,
                )) ??
          'Data.$table';
    }
    return free;
  }

  /// `item.lines` for the table `orders.lines` in a [band] that prints the
  /// rows of `orders`; null when the table is not inside its rows.
  String? _rowSet(ReportBand band, String table) {
    final String? path = _template.rowPath(band);
    if (path == null) {
      return null;
    }
    final String own = '${ReportData.normalizePath(path)}.';
    final String t = ReportData.normalizePath(table);
    return t.toLowerCase().startsWith(own.toLowerCase())
        ? 'item.${t.substring(own.length)}'
        : null;
  }

  /// `Parent`, or `Parent.Parent`, …, when the list of [band] prints inside
  /// one over [table].
  String? _parentName(ReportBand band, String table) {
    var name = 'Parent';
    for (
      int? p = _template.parentSection(band.section);
      p != null;
      p = _template.parentSection(p)
    ) {
      if (_sameTable(
        _template.rowPath(_template.bandIn(ReportBandKind.detail, p)!),
        table,
      )) {
        return name;
      }
      name = '$name.Parent';
    }
    return null;
  }

  /// List that gives the columns of [band], see [ReportBand.crossDataSet].
  String? _columnsTable(ReportBand band) {
    final ReportBand? cross = _template.crossOf(band);
    final String? set = cross?.crossDataSet;
    return cross == null || set == null
        ? null
        : _template.rowPath(cross, dataSet: set);
  }

  /// Tables whose rows can give the columns of a list. See [repeatAcross].
  List<String> get columnTables {
    final List<String> names = <String>[
      for (final ReportDataTableView t in dataOutline.skip(1)) t.name,
    ];
    return <String>[
      for (final String n in names)
        // Not the lists inside the rows of another.
        if (!names.any((String o) => n.startsWith('$o.'))) n,
    ];
  }

  /// Whether [repeatAcross] can be used: the selection is in a band that
  /// repeats with the data.
  bool get canRepeatAcross {
    final ReportElement? e = selectedElements.firstOrNull;
    final ReportBand? band = e == null ? null : _template.findElement(e.id)?.$1;
    return band != null && _isDataBand(_template.hostOf(band).kind);
  }

  /// Prints the selected elements once for each row of [table], side by
  /// side: the zone that they take is that of [ReportBand.crossDataSet].
  bool repeatAcross(String table) {
    if (!canRepeatAcross) {
      return false;
    }
    final List<ReportElement> selected = selectedElements;
    final ReportBand band = _template.findElement(selected.first.id)!.$1;
    final ReportBand? detail = _template.bandIn(
      ReportBandKind.detail,
      _template.hostOf(band).section,
    );
    if (detail == null ||
        detail.elements.any((ReportElement e) => e is ReportTableElement)) {
      _notice = detail == null
          ? 'Add a detail band first'
          : 'The columns of the data are not used with a table. Use texts '
                'instead';
      notifyListeners();
      return false;
    }
    double left = double.infinity;
    double right = 0;
    for (final ReportElement e in selected) {
      left = left < e.x ? left : e.x;
      right = _max(right, e.x + e.width);
    }
    if (right <= left) {
      return false;
    }
    _mutate(() {
      detail
        ..crossDataSet = 'Data.$table'
        ..crossBy = null
        ..crossSortBy = null
        ..crossLeft = _round(left)
        ..crossWidth = _round(right - left);
      return true;
    });
    _selection.clear();
    _setBand(detail);
    _inspectorPage = ReportInspectorPage.properties;
    notifyListeners();
    return true;
  }

  static String _pathOf(String root, String name) => ReportData.isValidName(name)
      ? '$root.$name'
      : '$root["${name.replaceAll('"', '')}"]';

  ReportDataColumnView? _outlineColumn(String table, String column) {
    for (final ReportDataTableView t in dataOutline) {
      if (!t.isFields && _sameTable(t.name, table)) {
        for (final ReportDataColumnView c in t.columns) {
          if (c.name.toLowerCase() == column.toLowerCase()) {
            return c;
          }
        }
      }
    }
    return null;
  }

  /// Adds [item] to the report as one undo step and selects it.
  ///
  /// It goes into the band of [band] and [section] with its left top corner
  /// at the physical, band-relative [left] and [top], or below the contents
  /// of the selected band. [position] is that of a new data section
  /// ([moveBand]). A column dropped on the table element [tableId] becomes
  /// one of its columns, before or [after] the one at [column]. A value
  /// dropped on the Word document [richTextId] is what it prints; one that
  /// has Word documents gets a Rich Text of its own. A table has the columns
  /// in [printed], or else the first ones.
  ReportElement? insertItem(
    ReportDragItem item, {
    ReportBandKind? band,
    int? section,
    int? level,
    double? left,
    double? top,
    int? position,
    String? tableId,
    int column = 0,
    bool after = false,
    String? richTextId,
    Set<String>? printed,
  }) {
    _endEdits();
    String? say;
    final ReportElement? out = _oneStep(() {
      switch (item) {
        case ReportDragBand(:final ReportBandKind kind):
          if (kind == ReportBandKind.detail) {
            _addDetail(position);
          } else if (kind == ReportBandKind.child &&
              position != null &&
              position < _template.bands.length) {
            addChildBand(_template.bands[position]);
          } else {
            final bool dropped = position != null && section != null;
            if (kind == ReportBandKind.groupHeader &&
                dropped &&
                _groupWithout(kind, section, null) == null) {
              addGroup(section: section);
            } else {
              addBand(kind, section: _isDataBand(kind) ? section : null);
            }
          }
          return null;
        case ReportDragTool(tool: ReportDesignTool.section):
          addSection();
          _moveLastSection(position);
          return null;
        case ReportDragTool(tool: ReportDesignTool.select):
          return null;
        case ReportDragTable(:final String table):
          return _insertTable(
            table,
            band == null ? currentBand : _bandFor(band, section, level),
            position,
            printed,
          );
        case ReportDragColumn(:final String table, column: final String name)
            when tableId != null:
          final (ReportElement? e, String? why) = _insertColumn(
            tableId,
            table,
            name,
            column,
            after,
          );
          say = why;
          return e;
        case ReportDragColumn() || ReportDragField() || ReportDragVariable()
            when richTextId != null:
          final (ReportBand, ReportElement)? hit = _template.findElement(
            richTextId,
          );
          if (hit case (final ReportBand at, final ReportWordElement word)) {
            final (String text, _, String? why) = _placeholderFor(item, at);
            say = why;
            _mutate(() {
              word.source = _withoutFormat(text);
              return true;
            });
            select(word.id);
            return word;
          }
          return null;
        case _:
          break;
      }
      final bool data = item is ReportDragColumn;
      if (_template.bands.isEmpty && data) {
        _addDetail(null, height: 7 * 72 / 25.4);
      }
      final ReportBandKind kind = _template.bands.isEmpty || band == null
          ? _insertionBand()
          : band;
      final ReportBand? to = _bandFor(
        kind,
        _template.bands.length == 1 ? null : section,
        level,
      );
      if (to == null) {
        return null;
      }
      final ReportRect at = ReportRect(
        left ??
            (_template.mirrored
                ? _template.pageWidth - _template.margins.right
                : _template.margins.left),
        top ?? _bandBottom(kind),
        0,
        0,
      );
      final ReportElement? e;
      if (item case ReportDragTool(:final ReportDesignTool tool)) {
        e = addElement(
          tool,
          kind,
          at,
          section: to.section,
          level: to.level,
        );
      } else {
        final (
          String text,
          ReportDataType type,
          String? why,
        ) = _placeholderFor(item, to);
        say = why;
        const double mm = 72 / 25.4;
        final bool docx = _holdsDocx(item);
        e = addElement(
          docx ? ReportDesignTool.richText : ReportDesignTool.text,
          kind,
          docx && left != null
              ? ReportRect(_template.margins.left, at.top, 0, 0)
              : at,
          section: to.section,
          level: to.level,
        );
        if (e is ReportWordElement) {
          e.source = _withoutFormat(text);
        }
        if (e is ReportTextElement) {
          final double end = e.x + e.width;
          e
            ..text = text
            ..height = 6 * mm
            ..width = switch (type) {
              ReportDataType.text => 45 * mm,
              ReportDataType.boolean => 15 * mm,
              _ => 25 * mm,
            };
          if (type == ReportDataType.number) {
            e.align = ReportTextAlign.end;
          }
          if (_template.mirrored && left != null) {
            e.x = end - e.width;
          }
        }
      }
      if (e != null) {
        _fitPage(e);
        if (to.height < e.y + e.height) {
          to.height = _round(e.y + e.height);
        }
        _changed();
      }
      return e;
    });
    if (say != null) {
      _notice = say;
      notifyListeners();
    }
    return out;
  }

  static String _withoutFormat(String placeholder) =>
      placeholder.replaceFirst(RegExp(r'\s*\|[^|}]*\}\}$'), '}}');

  static bool _isDocx(ReportValue v) => switch (v) {
    ReportBinary(:final Uint8List bytes) => ReportWordContent.isDocument(bytes),
    // RTF, or how a ZIP file and RTF start in base64.
    ReportText(:final String value) => <String>[
      r'{\rtf',
      'UEsD',
      'e1xydG',
    ].any(value.trimLeft().startsWith),
    _ => false,
  };

  /// Whether the values of [item] are Word documents or RTF.
  bool _holdsDocx(ReportDragItem item) {
    switch (item) {
      case ReportDragColumn(:final String table, :final String column):
        for (final ReportDataTableView t in dataOutline) {
          if (!t.isFields && _sameTable(t.name, table)) {
            return _columnHoldsDocx(t, column);
          }
        }
        return false;
      case ReportDragField(:final String path):
        final ReportValue? v = _valueAt(engine.prepare(mockData), path);
        return v != null && _isDocx(v);
      case _:
        return false;
    }
  }

  static bool _columnHoldsDocx(ReportDataTableView t, String column) {
    final int i = t.columns.indexWhere(
      (ReportDataColumnView c) => c.name.toLowerCase() == column.toLowerCase(),
    );
    return i >= 0 &&
        t.rows.any((List<ReportValue> r) => i < r.length && _isDocx(r[i]));
  }

  /// What a Rich Text in [band] can print: the text fields of its rows, of
  /// the rows it is inside of, and of the report. Those that hold Word
  /// documents go first.
  List<String> _richTextFields(ReportBand own, {bool onlyDocx = false}) {
    final ReportBand band = _template.hostOf(own);
    final List<String> docx = <String>[];
    final List<String> others = <String>[];
    final List<ReportDataTableView> tables = dataOutline;
    void rows(String? path, String root) {
      for (final ReportDataTableView t in tables) {
        if (t.isFields || path == null || !_sameTable(t.name, path)) {
          continue;
        }
        for (final ReportDataColumnView c in t.columns) {
          if (_columnHoldsDocx(t, c.name)) {
            docx.add('{{${_pathOf(root, c.name)}}}');
          } else if (c.type == ReportDataType.text) {
            others.add('{{${_pathOf(root, c.name)}}}');
          }
        }
      }
    }

    if (band.kind == ReportBandKind.detail) {
      rows(_template.rowPath(band), 'item');
    }
    if (_isDataBand(band.kind)) {
      var root = 'Parent';
      for (
        int? p = _template.parentSection(band.section);
        p != null;
        p = _template.parentSection(p)
      ) {
        rows(
          _template.rowPath(_template.bandIn(ReportBandKind.detail, p)!),
          root,
        );
        root = '$root.Parent';
      }
    }
    if (tables.isNotEmpty) {
      for (final List<ReportValue> row in tables.first.rows) {
        final String path = row[0].displayText;
        if (_holdsDocx(ReportDragField(path))) {
          docx.add('{{Data.$path}}');
        } else if (row[2].displayText == ReportDataType.text.name) {
          others.add('{{Data.$path}}');
        }
      }
    }
    return onlyDocx ? docx : <String>[...docx, ...others];
  }

  /// [ReportElement.displayName], with `Rich Text` for one.
  static String nameOf(ReportElement e) =>
      e is ReportWordElement && isRichText(e)
      ? e.displayName.replaceFirst('Word document', 'Rich Text')
      : e.displayName;

  /// Whether [e] prints a document that comes from the data.
  static bool isRichText(ReportWordElement e) =>
      e.source.contains('{{') ||
      e.source.isEmpty && (e.name ?? '').startsWith('richText');

  /// Keeps [e] on the page, and between the margins when it is as wide.
  void _fitPage(ReportElement e) {
    final ReportRect r = physicalRect(e);
    final bool full = r.width >= _template.contentWidth - 1;
    final double min = full ? _template.margins.left : 0;
    final double max = _max(min, full ? min : _template.pageWidth - r.width);
    _setPhysical(
      e,
      ReportRect(r.left.clamp(min, max).toDouble(), r.top, r.width, r.height),
    );
  }

  (String, ReportDataType, String?) _placeholderFor(
    ReportDragItem item,
    ReportBand band,
  ) {
    switch (item) {
      case ReportDragVariable(:final String name):
        for (final ReportVariable v in _template.variables) {
          if (v.name.toLowerCase() == name.toLowerCase()) {
            return (
              v.placeholder,
              v.type == ReportVariableType.number
                  ? ReportDataType.number
                  : ReportDataType.text,
              null,
            );
          }
        }
        return ('{{Variables.$name}}', ReportDataType.text, null);
      case ReportDragField(:final String path):
        var out = 'Data';
        for (final String part in path.split('.')) {
          out = _pathOf(out, part);
        }
        ReportDataType type = ReportDataType.text;
        for (final List<ReportValue> row in dataOutline.first.rows) {
          if (row[0].displayText.toLowerCase() == path.toLowerCase()) {
            type = ReportDataType.fromName(row[2].displayText) ?? type;
          }
        }
        return ('{{$out}}', type, null);
      case ReportDragColumn(:final String table, :final String column):
        final ReportDataColumnView? c = _outlineColumn(table, column);
        final ReportDataType type = c?.type ?? ReportDataType.text;
        final String format = (c?.format ?? '').isEmpty ? '' : ' | ${c!.format}';
        final ReportBand host = _template.hostOf(band);
        if (_columnsTable(band) case final String columns
            when _sameTable(columns, table) &&
                !_sameTable(_template.rowPath(band), table)) {
          return ('{{${_pathOf('Column', column)}$format}}', type, null);
        }
        final ReportBand? detail = _isDataBand(host.kind)
            ? _template.bandIn(ReportBandKind.detail, host.section)
            : null;
        final String? outer = detail == null
            ? null
            : _parentName(detail, table);
        if (outer != null) {
          return ('{{${_pathOf(outer, column)}$format}}', type, null);
        }
        final bool rows = detail != null && _bindDetail(detail, table);
        if (rows && host.kind == ReportBandKind.detail) {
          return ('{{${_pathOf('item', column)}$format}}', type, null);
        }
        // Outside of its rows, a column is a list of values.
        final String? inRow = host.kind == ReportBandKind.detail
            ? _rowSet(host, table)
            : null;
        final String list = _pathOf(
          rows ? 'item' : inRow ?? 'Data.$table',
          column,
        );
        final String one = type == ReportDataType.number ? 'SUM' : 'FIRST';
        return (
          '{{$one($list)$format}}',
          type,
          host.kind == ReportBandKind.detail && inRow == null
              ? 'This band does not repeat "$table", so only one value prints'
              : null,
        );
      case ReportDragTool() || ReportDragBand() || ReportDragTable():
        return ('', ReportDataType.text, null);
    }
  }

  ReportBand _addDetail(int? position, {double? height}) {
    addSection();
    final ReportBand detail = currentBand!..dataSet = null;
    if (height != null) {
      detail.height = height;
    }
    _moveLastSection(position);
    return detail;
  }

  /// Takes the section that [addSection] added to [position]. It stays the
  /// last one where that would move sections of the base report.
  void _moveLastSection(int? position) {
    final ReportBand? band = currentBand;
    if (position != null && band != null) {
      moveBand(band.kind, band.section, position);
      _notice = null;
    }
  }

  /// Most columns of a table made from a data set.
  static const int _tableColumns = 12;

  ReportElement _insertTable(
    String table,
    ReportBand? band,
    int? position, [
    Set<String>? printed,
  ]) {
    final bool empty =
        band != null &&
        band.kind == ReportBandKind.detail &&
        band.elements.isEmpty;
    // The list of each row prints inside the band that prints those rows.
    final ReportBand? outer = empty
        ? null
        : _template.bands
              .where(
                (ReportBand b) =>
                    b.kind == ReportBandKind.detail &&
                    _rowSet(b, table)?.contains('.') == true &&
                    !b.elements.any(
                      (ReportElement e) => e is ReportTableElement,
                    ),
              )
              // The innermost one.
              .fold<ReportBand?>(
                null,
                (ReportBand? a, ReportBand b) =>
                    a == null ||
                        _rowSet(b, table)!.length <= _rowSet(a, table)!.length
                    ? b
                    : a,
              );
    final ReportBand detail = empty
        ? band
        : outer != null
        ? addDetailInside(
            outer.section,
            dataSet: _rowSet(outer, table),
            height: 14 * 72 / 25.4,
          )
        : _addDetail(position, height: 14 * 72 / 25.4);
    _bindDetail(detail, table);
    final ReportDataTableView? view = dataOutline
        .where((ReportDataTableView t) => _sameTable(t.name, table))
        .firstOrNull;
    final List<ReportDataColumnView> columns = <ReportDataColumnView>[
      ...?(printed == null
          ? view?.columns.take(_tableColumns)
          : view?.columns.where(
              (ReportDataColumnView c) => printed.contains(c.name),
            )),
    ];
    final ReportElement e = addElement(
      ReportDesignTool.table,
      ReportBandKind.detail,
      ReportRect(_template.margins.left, 0, _template.contentWidth, 14 * 72 / 25.4),
      section: detail.section,
    )!;
    if (e is ReportTableElement && columns.isNotEmpty) {
      e.columns.clear();
      e.cells.clear();
      for (final ReportDataColumnView c in columns) {
        final (ReportTableColumn column, ReportTableCell cell) = _tableColumn(c);
        e.columns.add(column);
        e.cells.add(cell);
      }
      _changed();
    }
    return e;
  }

  static (ReportTableColumn, ReportTableCell) _tableColumn(
    ReportDataColumnView c,
  ) => (
    ReportTableColumn(
      header: c.description.isEmpty ? c.name : c.description,
      align: c.type == ReportDataType.number
          ? ReportTextAlign.end
          : ReportTextAlign.start,
    ),
    ReportTableCell(field: _pathOf('item', c.name), format: c.format),
  );

  (ReportElement?, String?) _insertColumn(
    String id,
    String table,
    String name,
    int index,
    bool after,
  ) {
    final (ReportBand, ReportElement)? found = _template.findElement(id);
    if (found == null || found.$2 is! ReportTableElement) {
      return (null, null);
    }
    final ReportBand band = found.$1;
    final ReportTableElement e = found.$2 as ReportTableElement;
    final bool detail = band.kind == ReportBandKind.detail;
    final bool own = (e.dataSet ?? '').trim().isNotEmpty;
    final String? set = own ? e.dataSet : (detail ? band.dataSet : null);
    bool isPlaceholder(int i) =>
        i >= 0 &&
        i < e.cells.length &&
        _placeholderCell.hasMatch(e.cells[i].field ?? '');
    final bool blank = <int>[
      for (int i = 0; i < e.cells.length; i++) i,
    ].every(isPlaceholder);
    final bool same =
        set != null &&
        _sameTable(
          own ? _template.rowPath(band, dataSet: set) : _template.rowPath(band),
          table,
        );
    if (!same && !blank) {
      return (
        null,
        'This table repeats "${ReportData.normalizePath(set ?? '')}", not "$table"',
      );
    }
    final ReportDataColumnView view =
        _outlineColumn(table, name) ??
        ReportDataColumnView(name: name, type: ReportDataType.text);
    _mutate(() {
      if (!_sameTable(set, table) &&
          !(!own && detail && _sameTable(_template.rowPath(band), table)) &&
          (own || !detail || !_bindDetail(band, table, except: e))) {
        e.dataSet = 'Data.$table';
      }
      while (e.cells.length < e.columns.length) {
        e.cells.add(ReportTableCell(text: ''));
      }
      final (ReportTableColumn column, ReportTableCell cell) = _tableColumn(view);
      if (isPlaceholder(index)) {
        e.columns[index]
          ..header = column.header
          ..align = column.align;
        e.cells[index] = cell;
        return true;
      }
      final int at = (after ? index + 1 : index).clamp(0, e.columns.length);
      final List<double> widths = e.resolvedColumnWidths();
      if (widths.isNotEmpty &&
          e.columns.every((ReportTableColumn c) => (c.width ?? 0) > 0)) {
        // Every column has a width: make room for one more.
        final double total = widths.reduce((double a, double b) => a + b);
        final int n = widths.length;
        for (int i = 0; i < n; i++) {
          e.columns[i].width = _round(widths[i] * n / (n + 1));
        }
        column.width = _round(total / (n + 1));
      }
      e.columns.insert(at, column);
      e.cells.insert(at, cell);
      if (e.footerCells.isNotEmpty) {
        while (e.footerCells.length < at) {
          e.footerCells.add(ReportTableCell(text: ''));
        }
        e.footerCells.insert(at, ReportTableCell(text: ''));
      }
      return true;
    });
    select(e.id);
    return (e, null);
  }

  /// Removes the band of [kind] with its elements and its child bands,
  /// unless it, or one of them, comes from the base report.
  void removeBand(ReportBandKind kind, {int? section, int? level}) {
    final ReportBand? band = _bandFor(kind, section, level);
    if (band == null) {
      return;
    }
    final List<ReportBand> gone = <ReportBand>[
      band,
      ..._template.childrenOf(band),
    ];
    if (gone.any(
      (ReportBand b) => _inheritsBand(b) || b.elements.any(isInherited),
    )) {
      _notice = 'Bands of the base report cannot be removed';
      notifyListeners();
      return;
    }
    final bool selected = gone.contains(currentBand);
    _mutate(() {
      if (kind == ReportBandKind.detail) {
        // The lists inside it move up, instead of going into another one.
        for (final int id in _inside(band.section)) {
          _template.bandIn(ReportBandKind.detail, id)!.level--;
        }
      }
      _template.bands.removeWhere(gone.contains);
      _template.sortBands();
      return true;
    });
    _selection.removeWhere((String id) => _template.findElement(id) == null);
    if (selected) {
      _setBand(null);
    }
    notifyListeners();
  }

  /// Appends a column to table [id].
  void addTableColumn(String id) {
    final ReportElement? e = _template.findElement(id)?.$2;
    if (e is! ReportTableElement) {
      return;
    }
    _mutate(() {
      _resizeColumns(e, e.columns.length + 1);
      return true;
    });
  }

  /// Removes column [index] of table [id].
  void removeTableColumn(String id, int index) {
    final ReportElement? e = _template.findElement(id)?.$2;
    if (e is! ReportTableElement ||
        index < 0 ||
        index >= e.columns.length ||
        e.columns.length <= 1) {
      return;
    }
    _mutate(() {
      e.columns.removeAt(index);
      if (index < e.cells.length) {
        e.cells.removeAt(index);
      }
      if (index < e.footerCells.length) {
        e.footerCells.removeAt(index);
      }
      return true;
    });
  }

  void _resizeColumns(ReportTableElement e, int count) {
    final int n = count < 1 ? 1 : count;
    while (e.columns.length < n) {
      final int i = e.columns.length + 1;
      e.columns.add(
        ReportTableColumn(header: _template.isRtl ? 'عمود $i' : 'Column $i'),
      );
    }
    while (e.cells.length < n) {
      e.cells.add(ReportTableCell(field: 'item.field${e.cells.length + 1}'));
    }
    while (e.columns.length > n) {
      e.columns.removeLast();
    }
    while (e.cells.length > n) {
      e.cells.removeLast();
    }
    if (e.footerCells.isNotEmpty) {
      while (e.footerCells.length < n) {
        e.footerCells.add(ReportTableCell(text: ''));
      }
      while (e.footerCells.length > n) {
        e.footerCells.removeLast();
      }
    }
  }

  // ------------------------------------------------------------ history

  /// Whether [undo] has a step.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has a step.
  bool get canRedo => _redo.isNotEmpty;

  /// Reverts the last change.
  void undo() {
    _endEdits();
    if (_undo.isEmpty) {
      return;
    }
    _redo.add(_snapshot());
    _restore(_undo.removeLast());
  }

  /// Re-applies the last undone change.
  void redo() {
    _endEdits();
    if (_redo.isEmpty) {
      return;
    }
    _undo.add(_snapshot());
    _restore(_redo.removeLast());
  }

  _Snapshot _snapshot() => _Snapshot(
    _template.copy(),
    List<String>.of(_selection),
    _selectedBand,
    _selectedSection,
    _selectedLevel,
    Map<String, Uint8List>.of(images),
    Map<String, Uint8List>.of(shapes),
    Map<String, Uint8List>.of(documents),
    Map<String, ReportFontFiles>.of(embeddedFonts),
    _sample,
  );

  void _restore(_Snapshot s) {
    _dropSubreport();
    _template = s.template.copy();
    _sample = s.sample;
    images
      ..clear()
      ..addAll(s.images);
    shapes
      ..clear()
      ..addAll(s.shapes);
    documents
      ..clear()
      ..addAll(s.documents);
    embeddedFonts
      ..clear()
      ..addAll(s.fonts);
    _fontsRevision++;
    _selection
      ..clear()
      ..addAll(
        s.selection.where((String id) => _template.findElement(id) != null),
      );
    _selectedBand = s.band;
    _selectedSection = s.section;
    _selectedLevel = s.level;
    _changed();
  }

  void _push(_Snapshot s) {
    _undo.add(s);
    if (_undo.length > undoLimit) {
      _undo.removeAt(0);
    }
    _redo.clear();
  }

  /// Runs [edit] as one undo step; [edit] returns whether it changed
  /// anything (no step is recorded otherwise).
  void _mutate(bool Function() edit) {
    final _Snapshot before = _snapshot();
    if (edit()) {
      _push(before);
      _changed();
    }
  }

  void _changed() {
    _revision++;
    _notice = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ inline text

  /// Starts editing the text of element [id] on the canvas.
  void beginTextEdit(String id) {
    final ReportElement? e = _template.findElement(id)?.$2;
    if (e is! ReportTextElement) {
      return;
    }
    _endEdits();
    if (!_selection.contains(id)) {
      _selection
        ..clear()
        ..add(id);
    }
    editingId = id;
    textEditor.begin(e.plainText, multiline: true);
    notifyListeners();
  }

  /// Bolds or unbolds the edited selection and keeps it as runs.
  void toggleRunBold() {
    final String? id = editingId;
    final ReportElement? element = id == null
        ? null
        : _template.findElement(id)?.$2;
    if (element is! ReportTextElement || !textEditor.hasSelection) {
      return;
    }
    final String all = textEditor.formulaBar;
    final int start = textEditor.selectionStart;
    final int end = textEditor.selectionEnd;
    final List<ReportTextRun> source =
        element.runs.isEmpty || element.plainText != all
        ? <ReportTextRun>[ReportTextRun(text: all, bold: element.style.bold)]
        : <ReportTextRun>[for (final ReportTextRun r in element.runs) r.copy()];
    final bool on = !_rangeBold(source, start, end);
    element.runs
      ..clear()
      ..addAll(_restyle(source, start, end, bold: on));
    element.text = all;
    _changed();
  }

  bool _rangeBold(List<ReportTextRun> runs, int start, int end) {
    var at = 0;
    for (final ReportTextRun run in runs) {
      final int next = at + run.text.length;
      if (next > start && at < end && run.bold != true) {
        return false;
      }
      at = next;
    }
    return true;
  }

  List<ReportTextRun> _restyle(
    List<ReportTextRun> runs,
    int start,
    int end, {
    required bool bold,
  }) {
    final List<ReportTextRun> out = <ReportTextRun>[];
    var at = 0;
    for (final ReportTextRun run in runs) {
      final int next = at + run.text.length;
      final int left = start > at ? start : at;
      final int right = end < next ? end : next;
      if (right <= left) {
        out.add(run);
      } else {
        if (left > at) {
          final ReportTextRun head = run.copy()
            ..text = run.text.substring(0, left - at);
          out.add(head);
        }
        final ReportTextRun mid = run.copy()
          ..text = run.text.substring(left - at, right - at)
          ..bold = bold;
        out.add(mid);
        if (right < next) {
          final ReportTextRun tail = run.copy()
            ..text = run.text.substring(right - at);
          out.add(tail);
        }
      }
      at = next;
    }
    return out;
  }

  /// Commits on-canvas text editing.
  void commitTextEdit() {
    if (editingId != null) {
      textEditor.end();
    }
  }

  /// Abandons on-canvas text editing.
  void cancelTextEdit() {
    if (editingId == null) {
      return;
    }
    editingId = null;
    textEditor.editing = false;
    textEditor.bridge.detach();
    notifyListeners();
  }

  void _commitCanvasText(String text) {
    final String? id = editingId;
    editingId = null;
    final ReportElement? e = id == null ? null : _template.findElement(id)?.$2;
    if (e is ReportTextElement && e.text != text) {
      _mutate(() {
        e.text = text;
        return true;
      });
    } else {
      notifyListeners();
    }
  }

  /// Starts editing inspector property [key].
  void beginPropertyEdit(String key) {
    ReportProperty? prop;
    for (final ReportProperty p in properties) {
      if (p.key == key) {
        prop = p;
      }
    }
    if (prop == null || !prop.isTextual) {
      return;
    }
    _endEdits();
    editingProperty = key;
    propertyEditor.begin(
      prop.value,
      multiline: prop.kind == ReportPropertyKind.multiline,
    );
    if (!_scriptKeys.contains(key)) {
      propertyEditor.selectAll();
    }
    notifyListeners();
  }

  /// Commits the inspector edit.
  void commitPropertyEdit() {
    if (editingProperty != null) {
      propertyEditor.end();
    }
  }

  /// Abandons the inspector edit.
  void cancelPropertyEdit() {
    if (editingProperty == null) {
      return;
    }
    editingProperty = null;
    propertyEditor.editing = false;
    propertyEditor.bridge.detach();
    notifyListeners();
  }

  void _commitPropertyText(String text) {
    final String? key = editingProperty;
    editingProperty = null;
    if (key != null) {
      setProperty(key, text);
    } else {
      notifyListeners();
    }
  }

  void _endEdits() {
    commitTextEdit();
    commitPropertyEdit();
  }

  // ------------------------------------------------------------ properties

  /// Page shown by the inspector. Selecting an element or a band switches
  /// back to [ReportInspectorPage.properties].
  ReportInspectorPage get inspectorPage => _inspectorPage;

  set inspectorPage(ReportInspectorPage page) {
    if (page == _inspectorPage) {
      return;
    }
    commitPropertyEdit();
    _inspectorPage = page;
    _highlightProperty = null;
    if (page == ReportInspectorPage.fonts) {
      _loadDeviceFamilies();
    }
    notifyListeners();
  }

  @override
  void notifyListeners() {
    final String key =
        '${_selection.join(',')}|${_selectedBand?.name}|$_selectedSection.$_selectedLevel|'
        '${_mode == ReportDesignMode.data ? '$_dataTable|$_dataRow|$_dataColumn' : ''}';
    if (key != _selectionKey) {
      _selectionKey = key;
      _highlightProperty = null;
      _formatBox = null;
      if (_selection.isNotEmpty ||
          _selectedBand != null ||
          _mode == ReportDesignMode.data) {
        _inspectorPage = ReportInspectorPage.properties;
      }
    }
    super.notifyListeners();
  }

  ReportDesignerStrings _strings = ReportDesignerStrings.english;

  /// Interface language of the inspector, toolbar, and menus.
  ReportDesignerStrings get strings => _strings;

  set strings(ReportDesignerStrings value) {
    if (identical(value, _strings)) {
      return;
    }
    _strings = value;
    notifyListeners();
  }

  /// Heading for the inspector.
  String get inspectorTitle {
    switch (_inspectorPage) {
      case ReportInspectorPage.variables:
        return 'Variables';
      case ReportInspectorPage.images:
        return 'Images';
      case ReportInspectorPage.fonts:
        return 'Fonts';
      case ReportInspectorPage.properties:
        break;
    }
    if (_mode == ReportDesignMode.data) {
      final ReportDataTableView t = dataTable;
      final int c = _dataColumn;
      return !t.isFields && c >= 0 && c < t.columns.length
          ? 'Column: ${t.columns[c].name}'
          : 'Data: ${t.title}';
    }
    final List<ReportElement> sel = selectedElements;
    if (sel.length > 1) {
      return '${sel.length} elements';
    }
    if (sel.length == 1) {
      return nameOf(sel.first);
    }
    if (currentBand case final ReportBand band) {
      return 'Band: ${band.kind.xmlName}';
    }
    return 'Report: ${_template.name}';
  }

  /// Rows for the inspector page: on [ReportInspectorPage.properties] the
  /// primary element, else the selected band, else report settings; the
  /// other pages list template variables, embedded images, or fonts.
  List<ReportProperty> get properties {
    if (_mode == ReportDesignMode.data &&
        _inspectorPage == ReportInspectorPage.properties) {
      return _decorate(_dataProps(), element: false);
    }
    switch (_inspectorPage) {
      case ReportInspectorPage.variables:
        return _decorate(_variableProps(_template), element: false);
      case ReportInspectorPage.images:
        return _decorate(_imageProps(), element: false);
      case ReportInspectorPage.fonts:
        return _fontProps();
      case ReportInspectorPage.properties:
        break;
    }
    final ReportElement? e = primary;
    if (e != null) {
      return _decorate(<ReportProperty>[
        ..._baseProps(e),
        ..._elementProps(e),
        ..._scriptProps(e.beforePrint, e.afterPrint),
      ], element: true);
    }
    final ReportBand? band = currentBand;
    if (band != null) {
      return _decorate(<ReportProperty>[
        ..._bandProps(band),
        ..._scriptProps(band.beforePrint, band.afterPrint),
      ], element: false);
    }
    return _decorate(<ReportProperty>[
      ..._baseProps(null),
      ..._reportProps(),
      if (scriptEditor != null) _editScripts(),
      ReportProperty(
        key: 'script',
        label: 'Report script',
        kind: ReportPropertyKind.multiline,
        value: _template.script,
        group: 'Script',
      ),
    ], element: false);
  }

  /// Font families offered by the inspector: the bundled faces, the host
  /// and embedded families, and every family the template already uses.
  List<String> get fontFamilies {
    final Set<String> out = <String>{
      'Liberation Sans',
      'Liberation Serif',
      'Liberation Mono',
      'Noto Naskh Arabic',
      for (final ReportFontFamily f in fonts.families) f.name,
      ...embeddedFamilies,
      if (_template.defaultFont.isNotEmpty) _template.defaultFont,
    };
    for (final (ReportBand _, ReportElement e) in _template.allElements) {
      final String? family = switch (e) {
        ReportTextElement(:final ReportTextStyle style) => style.fontFamily,
        ReportChartElement(:final String? fontFamily) => fontFamily,
        _ => null,
      };
      if (family != null && family.trim().isNotEmpty) {
        out.add(family.trim());
      }
    }
    return out.toList();
  }

  double get _lengthStep => switch (_template.unit) {
    ReportUnit.mm || ReportUnit.pt || ReportUnit.px => 1,
    ReportUnit.cm => 0.1,
    ReportUnit.inch => 0.05,
  };

  static const List<String> _fontSizes = <String>[
    '8', '9', '10', '11', '12', '14', '16', '18', '20', '24', '28', '32', //
    '36', '48', '72',
  ];

  static const List<String> _strokeWidths = <String>[
    '0', '0.5', '0.75', '1', '1.5', '2', '3', '4', //
  ];

  List<ReportProperty> _decorate(
    List<ReportProperty> props, {
    required bool element,
  }) {
    final List<String> formats = <String>[
      for (final (String spec, String _) in ReportCompleter.formats) spec,
    ];
    return <ReportProperty>[
      for (final ReportProperty p in props)
        _decorateOne(p, element: element, formats: formats),
    ];
  }

  ReportProperty _decorateOne(
    ReportProperty p, {
    required bool element,
    required List<String> formats,
  }) {
    final String leaf = p.key.split('.').last;
    final bool variable = p.key.startsWith('var.');
    if (element && (p.key == 'x' || p.key == 'y')) {
      return p.decorate(pair: true, step: _lengthStep);
    }
    if (element && (p.key == 'width' || p.key == 'height')) {
      return p.decorate(pair: true, step: _lengthStep, min: 0);
    }
    if (p.group == 'Font' &&
        p.kind == ReportPropertyKind.toggle &&
        (leaf == 'bold' || leaf == 'italic' || leaf == 'underline')) {
      return p.decorate(glyph: leaf);
    }
    if (variable && (leaf == 'insert' || leaf == 'remove')) {
      return p.decorate(pair: true);
    }
    if (variable && leaf == 'value') {
      return switch (p.kind) {
        ReportPropertyKind.number => p.decorate(step: 1),
        ReportPropertyKind.text when p.label == 'Date' => p.decorate(
          hint: 'yyyy-MM-dd',
          presets: const <String>['today', 'now'],
        ),
        ReportPropertyKind.text when p.label == 'Items' => p.decorate(
          hint: 'a; b; c',
        ),
        ReportPropertyKind.text => p.decorate(hint: 'text, {{ }} allowed'),
        _ => p,
      };
    }
    if (leaf == 'format' || leaf == 'valueFormat') {
      return p.decorate(hint: 'none', presets: formats);
    }
    if (leaf == 'fontFamily' || leaf == 'defaultFont') {
      return p.decorate(
        hint: leaf == 'defaultFont' ? '' : 'inherit',
        presets: fontFamilies,
      );
    }
    if (leaf == 'fontSize' ||
        leaf == 'headerFontSize' ||
        leaf == 'defaultFontSize') {
      return p.decorate(hint: 'inherit', presets: _fontSizes, step: 1, min: 1);
    }
    if (leaf == 'borderWidth' || leaf == 'strokeWidth') {
      return p.decorate(presets: _strokeWidths, step: 0.25, min: 0);
    }
    if (leaf == 'lineSpacing') {
      return p.decorate(
        presets: const <String>['1', '1.15', '1.5', '2'],
        step: 0.05,
        min: 0.5,
      );
    }
    if (leaf == 'cornerRadius' || leaf == 'padding') {
      return p.decorate(
        step: p.kind == ReportPropertyKind.length ? _lengthStep : 0.5,
        min: 0,
      );
    }
    if (leaf == 'columns') {
      return p.decorate(step: 1, min: 1);
    }
    if (leaf == 'limit' || leaf == 'seriesCount' || leaf == 'pointCount') {
      return p.decorate(step: 1, min: 0);
    }
    if (p.kind == ReportPropertyKind.length) {
      return p.decorate(
        step: _lengthStep,
        min: 0,
        hint: p.value.isEmpty ? 'auto' : null,
      );
    }
    if (p.kind == ReportPropertyKind.color) {
      return p.decorate(hint: 'none');
    }
    return switch (leaf) {
      'visibleWhen' => p.decorate(hint: 'always'),
      'checkedWhen' => p.decorate(hint: 'never'),
      'filter' => p.decorate(hint: 'all rows'),
      'copies' => p.decorate(hint: 'once'),
      'sortBy' || 'groupBy' => p.decorate(hint: 'none'),
      'dataSet' => p.decorate(
        hint: primary is ReportChartElement ? 'band rows' : 'none',
      ),
      'name' when element => p.decorate(hint: 'unnamed'),
      'palette' => p.decorate(hint: 'comma separated colors'),
      'description' => p.decorate(hint: 'shown in autocomplete'),
      'color+' => p.decorate(hint: 'name=#RRGGBB'),
      _ => p,
    };
  }

  /// Adds [direction] × the property's step to numeric property [key]
  /// (×10 with [large]), clamped to its minimum. Returns whether it changed.
  bool stepProperty(String key, int direction, {bool large = false}) {
    ReportProperty? p;
    for (final ReportProperty q in properties) {
      if (q.key == key) {
        p = q;
        break;
      }
    }
    final double? step = p?.step;
    if (p == null || step == null || !p.isSteppable) {
      return false;
    }
    final String next = steppedValue(p, direction, large: large);
    if (next == p.value) {
      return false;
    }
    final int before = _revision;
    setProperty(key, next);
    return _revision != before;
  }

  /// [p]'s value moved by one step; keeps the unit suffix of lengths.
  /// [from] replaces the current value (text typed in the inline editor).
  String steppedValue(
    ReportProperty p,
    int direction, {
    bool large = false,
    String? from,
  }) {
    final double base = p.step ?? 1;
    final double step = base * (large ? 10 : 1);
    final RegExpMatch? m = RegExp(
      r'^\s*(-?\d+(?:\.\d+)?)\s*([a-zA-Z"]*)\s*$',
    ).firstMatch(from ?? p.value);
    final String leaf = p.key.split('.').last;
    final double current = m != null
        ? double.parse(m.group(1)!)
        : leaf == 'fontSize' || leaf == 'headerFontSize'
        ? _template.defaultFontSize
        : (double.tryParse(p.hint) ?? p.min ?? 0);
    final String suffix = m?.group(2) ?? '';
    double next = ((current + direction * step) / base).roundToDouble() * base;
    final double? lo = p.min;
    if (lo != null && next < lo) {
      next = lo;
    }
    final String unit = p.kind == ReportPropertyKind.length
        ? (suffix.isEmpty ? _template.unit.suffix : suffix)
        : '';
    return '${ReportUnits.trimNumber(double.parse(next.toStringAsFixed(4)))}$unit';
  }

  /// Sets [key] to [value] on every selected element that has it (else the
  /// selected band, else the report). Invalid values are ignored.
  void setProperty(String key, String value) {
    if (key == _highlightProperty) {
      _highlightProperty = null;
    }
    if (key == 'script.edit') {
      scriptEditor?.call();
      return;
    }
    if (key == 'base.reset') {
      resetToBase();
      return;
    }
    if (key == 'base.detach') {
      detachBase();
      return;
    }
    if (_setDataProperty(key, value) ||
        _setImageProperty(key, value) ||
        _setDocumentProperty(key) ||
        _editSubreport(key) ||
        _setFontProperty(key, value)) {
      return;
    }
    final RegExpMatch? insert = RegExp(r'^var\.(\d+)\.insert$').firstMatch(key);
    if (insert != null) {
      final int i = int.parse(insert.group(1)!);
      if (i < _template.variables.length) {
        insertVariable(_template.variables[i].name);
      }
      return;
    }
    if (key == 'var+' || key.startsWith('var.') || key.startsWith('vfolder')) {
      _mutate(() => _applyReport(key, value));
      notifyListeners();
      return;
    }
    final List<ReportElement> sel = selectedElements;
    final ReportBand? band = currentBand;
    _mutate(() {
      if (sel.isNotEmpty) {
        var any = false;
        for (final ReportElement e in sel) {
          any = _applyElement(e, key, value) || any;
        }
        return any;
      }
      if (band != null) {
        return _applyBand(band, key, value);
      }
      return _applyReport(key, value);
    });
    notifyListeners();
    if (key == 'fontFamily' || key == 'defaultFont') {
      unawaited(_embedIfInstalled(value.trim()));
    }
  }

  String _len(double v) => ReportUnits.format(v, unit: _template.unit);

  String _optLen(double? v) => v == null ? '' : _len(v);

  static String _num(double v) => ReportUnits.trimNumber(v);

  static String _optNum(double? v) => v == null ? '' : _num(v);

  static String _bool(bool v) => v ? 'true' : 'false';

  double? _parseLen(String v) =>
      ReportUnits.tryParse(v, defaultUnit: _template.unit);

  static double? _parseNum(String v) => double.tryParse(v.trim());

  static bool _parseBool(String v) {
    final String s = v.trim().toLowerCase();
    return s == 'true' || s == '1' || s == 'yes' || s == 'on';
  }

  static String? _opt(String v) => v.trim().isEmpty ? null : v.trim();

  static List<String> _names(List<Enum> values) => <String>[
    for (final Enum v in values) v.name,
  ];

  List<ReportProperty> _elementProps(ReportElement e) {
    const String layout = 'Layout';
    final List<ReportProperty> out = <ReportProperty>[
      ReportProperty(
        key: 'name',
        label: 'Name',
        kind: ReportPropertyKind.text,
        value: e.name ?? '',
        group: layout,
      ),
      ReportProperty(
        key: 'x',
        label: _template.mirrored ? 'X (RTL)' : 'X',
        kind: ReportPropertyKind.length,
        value: _len(e.x),
        group: layout,
      ),
      ReportProperty(
        key: 'y',
        label: 'Y',
        kind: ReportPropertyKind.length,
        value: _len(e.y),
        group: layout,
      ),
      ReportProperty(
        key: 'width',
        label: 'Width',
        kind: ReportPropertyKind.length,
        value: _len(e.width),
        group: layout,
      ),
      ReportProperty(
        key: 'height',
        label: 'Height',
        kind: ReportPropertyKind.length,
        value: _len(e.height),
        group: layout,
      ),
      ReportProperty(
        key: 'visibleWhen',
        label: 'Visible when',
        kind: ReportPropertyKind.expression,
        value: e.visibleWhen ?? '',
        group: layout,
      ),
    ];
    switch (e) {
      case ReportTextElement():
        out.addAll(_textProps(e));
      case ReportImageElement():
        const String g = 'Image';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'source',
            label: 'Source',
            kind: ReportPropertyKind.text,
            value: e.source.length > 200
                ? '${e.source.substring(0, 200)}…'
                : e.source,
            presets: imageNames,
            hint: 'Embedded image name, data URI, or {{expression}}',
            group: g,
          ),
          if (imagePicker != null)
            ReportProperty(
              key: 'source.import',
              label: '',
              kind: ReportPropertyKind.action,
              value: 'Import image…',
              group: g,
            ),
          if (imagePicker != null && images.containsKey(e.source.trim()))
            ReportProperty(
              key: 'source.replace',
              label: '',
              kind: ReportPropertyKind.action,
              value: 'Replace image…',
              group: g,
            ),
          ReportProperty(
            key: 'fit',
            label: 'Fit',
            kind: ReportPropertyKind.choice,
            value: e.fit.name,
            options: _names(ReportImageFit.values),
            group: g,
          ),
          ReportProperty(
            key: 'overhang',
            label: 'Can leave the band',
            kind: ReportPropertyKind.toggle,
            value: _bool(e.overhang),
            group: g,
          ),
          ..._boxProps(
        e.background,
        e.borderColor,
        e.borderWidth,
        g,
        e.borderSides,
      ),
        ]);
      case ReportBarcodeElement():
        const String g = 'Barcode';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'data',
            label: 'Data',
            kind: ReportPropertyKind.text,
            value: e.data,
            group: g,
          ),
          ReportProperty(
            key: 'symbology',
            label: 'Symbology',
            kind: ReportPropertyKind.choice,
            value: e.symbology.name,
            options: _names(ReportBarcodeType.values),
            group: g,
          ),
          ReportProperty(
            key: 'rotation',
            label: 'Rotation',
            kind: ReportPropertyKind.choice,
            value: '${e.rotation}',
            options: const <String>['0', '90', '180', '270'],
            group: g,
          ),
          ReportProperty(
            key: 'showText',
            label: 'Show text',
            kind: ReportPropertyKind.toggle,
            value: _bool(e.showText),
            group: g,
          ),
          ReportProperty(
            key: 'fontSize',
            label: 'Font size',
            kind: ReportPropertyKind.number,
            value: _num(e.fontSize),
            group: g,
          ),
          ReportProperty(
            key: 'color',
            label: 'Color',
            kind: ReportPropertyKind.color,
            value: e.color ?? '',
            group: g,
          ),
          ReportProperty(
            key: 'background',
            label: 'Background',
            kind: ReportPropertyKind.color,
            value: e.background ?? '',
            group: g,
          ),
        ]);
      case ReportShapeElement():
        const String g = 'Shape';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'kind',
            label: 'Kind',
            kind: ReportPropertyKind.choice,
            value: e.kind.name,
            options: _names(ReportShapeKind.values),
            group: g,
          ),
          ReportProperty(
            key: 'strokeColor',
            label: 'Stroke',
            kind: ReportPropertyKind.color,
            value: e.strokeColor ?? '',
            group: g,
          ),
          ReportProperty(
            key: 'strokeWidth',
            label: 'Stroke width',
            kind: ReportPropertyKind.number,
            value: _num(e.strokeWidth),
            group: g,
          ),
          ReportProperty(
            key: 'lineStyle',
            label: 'Line style',
            kind: ReportPropertyKind.choice,
            value: e.lineStyle.name,
            options: _names(ReportLineStyle.values),
            group: g,
          ),
          if (!e.isCheckBox &&
              (e.kind != ReportShapeKind.line || e.width <= 0.5))
            ReportProperty(
              key: 'stretch',
              label: 'Stretch to band',
              kind: ReportPropertyKind.toggle,
              value: _bool(e.stretch),
              group: g,
            ),
          ReportProperty(
            key: 'overhang',
            label: 'Can leave the band',
            kind: ReportPropertyKind.toggle,
            value: _bool(e.overhang),
            group: g,
          ),
          if (e.kind == ReportShapeKind.line)
            ReportProperty(
              key: 'rising',
              label: 'Rising',
              kind: ReportPropertyKind.toggle,
              value: _bool(e.rising),
              group: g,
            )
          else ...<ReportProperty>[
            ReportProperty(
              key: 'fill',
              label: 'Fill',
              kind: ReportPropertyKind.color,
              value: e.fill ?? '',
              group: g,
            ),
            ReportProperty(
              key: 'editable',
              label: 'Check box in PDF',
              kind: ReportPropertyKind.toggle,
              value: _bool(e.editable),
              group: g,
            ),
            if (e.editable)
              ReportProperty(
                key: 'checkedWhen',
                label: 'Ticked when',
                kind: ReportPropertyKind.expression,
                value: e.checkedWhen ?? '',
                group: g,
              ),
            if (e.kind == ReportShapeKind.roundedRectangle)
              ReportProperty(
                key: 'cornerRadius',
                label: 'Corner radius',
                kind: ReportPropertyKind.number,
                value: _num(e.cornerRadius),
                group: g,
              ),
          ],
        ]);
      case ReportTableElement():
        out.addAll(_tableProps(e));
      case ReportChartElement():
        out.addAll(_chartProps(e));
      case ReportCrosstabElement():
        out.addAll(_crosstabProps(e));
      case ReportSubreportElement():
        out.addAll(_subreportProps(e));
      case ReportWordElement():
        out.addAll(_wordProps(e));
    }
    return out;
  }

  List<ReportProperty> _chartProps(ReportChartElement e) {
    if (e.chartType.isShapeMap) {
      return _mapProps(e);
    }
    const String g = 'Chart';
    const String d = 'Data';
    const String s = 'Style';
    final List<ReportProperty> out = <ReportProperty>[
      ReportProperty(
        key: 'chartType',
        label: 'Chart type',
        kind: ReportPropertyKind.choice,
        value: e.chartType.name,
        options: _names(<Enum>[
          for (final ReportChartType type in ReportChartType.values)
            if (!type.isShapeMap) type,
        ]),
        group: g,
      ),
      ReportProperty(
        key: 'title',
        label: 'Title',
        kind: ReportPropertyKind.text,
        value: e.title,
        group: g,
      ),
      ReportProperty(
        key: 'showLegend',
        label: 'Legend',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showLegend),
        group: g,
      ),
      ReportProperty(
        key: 'showValues',
        label: 'Value labels',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showValues),
        group: g,
      ),
      if (e.showsCartesianAxes) ...<ReportProperty>[
        ReportProperty(
          key: 'showGrid',
          label: 'Grid lines',
          kind: ReportPropertyKind.toggle,
          value: _bool(e.showGrid),
          group: g,
        ),
        ReportProperty(
          key: 'showAxes',
          label: 'Axes',
          kind: ReportPropertyKind.toggle,
          value: _bool(e.showAxes),
          group: g,
        ),
      ],
      ..._chartPlot(e),
      ReportProperty(
        key: 'valueFormat',
        label: 'Value format',
        kind: ReportPropertyKind.text,
        value: e.valueFormat ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'dataSet',
        label: 'Data set',
        kind: ReportPropertyKind.expression,
        value: e.dataSet ?? '',
        group: d,
      ),
      ReportProperty(
        key: 'category',
        label: e.chartType.isShapeMap ? 'Region key' : 'Category',
        kind: ReportPropertyKind.expression,
        value: e.category ?? '',
        hint: e.chartType.isShapeMap
            ? 'Row.code — the column that matches the shape key'
            : '',
        group: d,
      ),
      ReportProperty(
        key: 'aggregate',
        label: 'Aggregate',
        kind: ReportPropertyKind.choice,
        value: e.aggregate.name,
        options: _names(ReportChartAggregate.values),
        group: d,
      ),
      ReportProperty(
        key: 'sortBy',
        label: 'Sort by',
        kind: ReportPropertyKind.choice,
        value: e.sortBy.name,
        options: _names(ReportChartSort.values),
        group: d,
      ),
      ReportProperty(
        key: 'descending',
        label: 'Descending',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.descending),
        group: d,
      ),
      ReportProperty(
        key: 'limit',
        label: 'Top N (0 = all)',
        kind: ReportPropertyKind.number,
        value: '${e.limit}',
        group: d,
      ),
      ReportProperty(
        key: 'seriesCount',
        label: e.series.isEmpty ? 'Series (0 = static points)' : 'Series',
        kind: ReportPropertyKind.number,
        value: '${e.series.length}',
        group: d,
      ),
      if (e.series.isEmpty)
        ReportProperty(
          key: 'pointCount',
          label: 'Static points',
          kind: ReportPropertyKind.number,
          value: '${e.points.length}',
          group: d,
        ),
      ReportProperty(
        key: 'fontSize',
        label: 'Font size',
        kind: ReportPropertyKind.number,
        value: _num(e.fontSize),
        group: s,
      ),
      ReportProperty(
        key: 'fontFamily',
        label: 'Font family',
        kind: ReportPropertyKind.text,
        value: e.fontFamily ?? '',
        group: s,
      ),
      ReportProperty(
        key: 'textColor',
        label: 'Text color',
        kind: ReportPropertyKind.color,
        value: e.textColor ?? '',
        group: s,
      ),
      ReportProperty(
        key: 'palette',
        label: 'Palette',
        kind: ReportPropertyKind.text,
        value: e.palette.join(', '),
        group: s,
      ),
      ..._boxProps(e.background, e.borderColor, e.borderWidth, s),
    ];
    for (int i = 0; i < e.series.length; i++) {
      final ReportChartSeries ser = e.series[i];
      final String group = 'Series ${i + 1}';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'series.$i.name',
          label: 'Name',
          kind: ReportPropertyKind.text,
          value: ser.name,
          group: group,
        ),
        ReportProperty(
          key: 'series.$i.value',
          label: 'Value',
          kind: ReportPropertyKind.expression,
          value: ser.value,
          hint: e.chartType.isShapeMap
              ? 'Row.amount — the number colored on each region'
              : '',
          group: group,
        ),
        ReportProperty(
          key: 'series.$i.color',
          label: 'Color',
          kind: ReportPropertyKind.color,
          value: ser.color ?? '',
          group: group,
        ),
        if (e.chartType == ReportChartType.combo) ...<ReportProperty>[
          ReportProperty(
            key: 'series.$i.style',
            label: 'Series style',
            kind: ReportPropertyKind.choice,
            value: ser.style.name,
            options: _names(ReportSeriesStyle.values),
            group: group,
          ),
          ReportProperty(
            key: 'series.$i.secondary',
            label: 'Secondary axis',
            kind: ReportPropertyKind.toggle,
            value: _bool(ser.secondary),
            group: group,
          ),
        ],
        if (e.chartType.plotsPoints) ...<ReportProperty>[
          ReportProperty(
            key: 'series.$i.x',
            label: 'X value',
            kind: ReportPropertyKind.expression,
            value: ser.x ?? '',
            group: group,
          ),
          if (e.chartType == ReportChartType.bubble)
            ReportProperty(
              key: 'series.$i.size',
              label: 'Size value',
              kind: ReportPropertyKind.expression,
              value: ser.size ?? '',
              group: group,
            ),
        ],
      ]);
    }
    if (e.series.isEmpty) {
      for (int i = 0; i < e.points.length; i++) {
        final ReportChartPoint pt = e.points[i];
        final String group = 'Point ${i + 1}';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'point.$i.label',
            label: 'Label',
            kind: ReportPropertyKind.text,
            value: pt.label,
            group: group,
          ),
          ReportProperty(
            key: 'point.$i.value',
            label: 'Value',
            kind: ReportPropertyKind.expression,
            value: pt.value,
            group: group,
          ),
          ReportProperty(
            key: 'point.$i.color',
            label: 'Color',
            kind: ReportPropertyKind.color,
            value: pt.color ?? '',
            group: group,
          ),
          if (e.chartType.plotsPoints) ...<ReportProperty>[
            ReportProperty(
              key: 'point.$i.x',
              label: 'X value',
              kind: ReportPropertyKind.expression,
              value: pt.x ?? '',
              group: group,
            ),
            if (e.chartType == ReportChartType.bubble)
              ReportProperty(
                key: 'point.$i.size',
                label: 'Size value',
                kind: ReportPropertyKind.expression,
                value: pt.size ?? '',
                group: group,
              ),
          ],
          if (e.chartType == ReportChartType.waterfall)
            ReportProperty(
              key: 'point.$i.total',
              label: 'Point total',
              kind: ReportPropertyKind.toggle,
              value: _bool(pt.total),
              group: group,
            ),
        ]);
      }
    }
    return out;
  }

  List<ReportProperty> _chartPlot(ReportChartElement e) {
    const String p = 'Plot';
    final bool lineLike =
        e.chartType == ReportChartType.line ||
        e.chartType == ReportChartType.area ||
        e.chartType == ReportChartType.stackedArea ||
        e.chartType == ReportChartType.combo ||
        e.chartType == ReportChartType.radar ||
        e.chartType == ReportChartType.sparkline ||
        e.chartType.plotsPoints;
    final bool pieLike = e.isRadial || e.chartType == ReportChartType.gauge;
    return <ReportProperty>[
      if (lineLike) ...<ReportProperty>[
        ReportProperty(
          key: 'smooth',
          label: 'Smooth',
          kind: ReportPropertyKind.toggle,
          value: _bool(e.smooth),
          group: p,
        ),
        ReportProperty(
          key: 'showMarkers',
          label: 'Markers',
          kind: ReportPropertyKind.choice,
          value: e.showMarkers == null
              ? 'auto'
              : (e.showMarkers! ? 'on' : 'off'),
          options: const <String>['auto', 'on', 'off'],
          group: p,
        ),
        ReportProperty(
          key: 'markerSize',
          label: 'Marker size',
          kind: ReportPropertyKind.number,
          value: _num(e.markerSize),
          group: p,
        ),
        ReportProperty(
          key: 'lineWidth',
          label: 'Line width',
          kind: ReportPropertyKind.number,
          value: _num(e.lineWidth),
          group: p,
        ),
      ],
      if (e.chartType.isExtruded) ...<ReportProperty>[
        ReportProperty(
          key: 'depth',
          label: 'Depth',
          kind: ReportPropertyKind.number,
          value: _num(e.depth),
          group: p,
        ),
        ReportProperty(
          key: 'skew',
          label: 'Skew',
          kind: ReportPropertyKind.number,
          value: _num(e.skew),
          group: p,
        ),
      ],
      if (pieLike) ...<ReportProperty>[
        ReportProperty(
          key: 'hole',
          label: 'Hole',
          kind: ReportPropertyKind.number,
          value: _num(e.hole),
          group: p,
        ),
        ReportProperty(
          key: 'startAngle',
          label: 'Start angle',
          kind: ReportPropertyKind.number,
          value: _num(e.startAngle),
          group: p,
        ),
      ],
      if (e.chartType == ReportChartType.gauge ||
          e.chartType == ReportChartType.bullet) ...<ReportProperty>[
        ReportProperty(
          key: 'target',
          label: 'Target',
          kind: ReportPropertyKind.expression,
          value: e.target ?? '',
          group: p,
        ),
        ReportProperty(
          key: 'bands',
          label: 'Range bands',
          kind: ReportPropertyKind.number,
          value: '${e.bands}',
          group: p,
        ),
      ],
      if (e.showsCartesianAxes ||
          e.chartType == ReportChartType.gauge ||
          e.chartType == ReportChartType.bullet ||
          e.chartType.plotsPoints) ...<ReportProperty>[
        ReportProperty(
          key: 'axisMin',
          label: 'Axis minimum',
          kind: ReportPropertyKind.number,
          value: e.axisMin == null ? '' : _num(e.axisMin!),
          group: p,
        ),
        ReportProperty(
          key: 'axisMax',
          label: 'Axis maximum',
          kind: ReportPropertyKind.number,
          value: e.axisMax == null ? '' : _num(e.axisMax!),
          group: p,
        ),
      ],
      if (e.chartType == ReportChartType.combo ||
          e.chartType.plotsPoints) ...<ReportProperty>[
        ReportProperty(
          key: 'axisMin2',
          label: 'Secondary minimum',
          kind: ReportPropertyKind.number,
          value: e.axisMin2 == null ? '' : _num(e.axisMin2!),
          group: p,
        ),
        ReportProperty(
          key: 'axisMax2',
          label: 'Secondary maximum',
          kind: ReportPropertyKind.number,
          value: e.axisMax2 == null ? '' : _num(e.axisMax2!),
          group: p,
        ),
      ],
      ReportProperty(
        key: 'showPercent',
        label: 'Percent labels',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showPercent),
        group: p,
      ),
      if (e.chartType == ReportChartType.waterfall) ...<ReportProperty>[
        ReportProperty(
          key: 'lastIsTotal',
          label: 'Last is total',
          kind: ReportPropertyKind.toggle,
          value: _bool(e.lastIsTotal),
          group: p,
        ),
        ReportProperty(
          key: 'increaseColor',
          label: 'Increase color',
          kind: ReportPropertyKind.color,
          value: e.increaseColor ?? '',
          group: p,
        ),
        ReportProperty(
          key: 'decreaseColor',
          label: 'Decrease color',
          kind: ReportPropertyKind.color,
          value: e.decreaseColor ?? '',
          group: p,
        ),
        ReportProperty(
          key: 'totalColor',
          label: 'Total color',
          kind: ReportPropertyKind.color,
          value: e.totalColor ?? '',
          group: p,
        ),
      ],
    ];
  }

  List<String> _shapeFields(ReportChartElement e) {
    final ReportShapeLayer? layer = ReportShapes.resolve(e.shape, shapes);
    if (layer == null || layer.fields.isEmpty) {
      return const <String>[];
    }
    return layer.fields;
  }

  /// Columns a map label may name: the file's attributes, then any constant
  /// or calculated column added on that map's data table.
  List<String> _mapLabelColumns(ReportChartElement e) {
    final List<String> out = <String>[];
    final Set<String> seen = <String>{};
    void add(String name) {
      final String n = name.trim();
      if (n.isEmpty || !seen.add(n.toLowerCase())) {
        return;
      }
      out.add(n);
    }

    for (final String name in _shapeFields(e)) {
      add(name);
    }
    if (e.shape.isEmpty || ReportShapes.isWorld(e.shape)) {
      return out;
    }
    final String table = shapeTableName(e.shape).toLowerCase();
    for (final ReportDataTableView t in dataTables) {
      if (t.isFields || t.name.toLowerCase() != table) {
        continue;
      }
      for (final ReportDataColumnView c in t.columns) {
        add(c.name);
      }
    }
    return out;
  }

  List<String> _keepChoice(List<String> options, String current) {
    final String value = current.trim();
    if (value.isEmpty) {
      return options;
    }
    if (options.any((String o) => o.toLowerCase() == value.toLowerCase())) {
      return options;
    }
    return <String>[...options, value];
  }

  List<String> _dataSetChoices() => <String>[
    for (final ReportDataTableView table in dataTables)
      if (!table.isFields) 'Data.${table.name}',
  ];

  List<String> _columnChoices(ReportChartElement e, {bool allowNone = false}) {
    final ReportDataTableView? table = _chartTable(e);
    if (table == null || table.columns.isEmpty) {
      return const <String>[];
    }
    final String row = _rowToken(e);
    return <String>[
      if (allowNone) '',
      for (final ReportDataColumnView column in table.columns)
        '$row.${column.name}',
    ];
  }

  ReportProperty _boundField(
    String key,
    String label,
    String value,
    List<String> options,
    String group, {
    String hint = '',
  }) {
    if (options.isEmpty) {
      return ReportProperty(
        key: key,
        label: label,
        kind: ReportPropertyKind.expression,
        value: value,
        hint: hint,
        group: group,
      );
    }
    return ReportProperty(
      key: key,
      label: label,
      kind: ReportPropertyKind.choice,
      value: value,
      options: _keepChoice(options, value),
      hint: hint,
      group: group,
    );
  }

  List<ReportProperty> _fontBox(String nest, ReportTextStyle style) =>
      <ReportProperty>[
        ReportProperty(
          key: '$nest.fontFamily',
          label: 'Family',
          kind: ReportPropertyKind.text,
          value: style.fontFamily ?? '',
          group: 'Map',
          nest: nest,
        ),
        ReportProperty(
          key: '$nest.fontSize',
          label: 'Size',
          kind: ReportPropertyKind.number,
          value: style.fontSize == null ? '' : _num(style.fontSize!),
          group: 'Map',
          nest: nest,
        ),
        ReportProperty(
          key: '$nest.bold',
          label: 'Bold',
          kind: ReportPropertyKind.toggle,
          value: _bool(style.bold ?? false),
          group: 'Map',
          nest: nest,
        ),
        ReportProperty(
          key: '$nest.italic',
          label: 'Italic',
          kind: ReportPropertyKind.toggle,
          value: _bool(style.italic ?? false),
          group: 'Map',
          nest: nest,
        ),
        ReportProperty(
          key: '$nest.color',
          label: 'Color',
          kind: ReportPropertyKind.color,
          value: style.color ?? '',
          group: 'Map',
          nest: nest,
        ),
      ];

  List<ReportProperty> _mapProps(ReportChartElement e) {
    const String g = 'Map';
    const String d = 'Data';
    final List<String> shapeNames = <String>[
      'world',
      for (final String name in shapes.keys)
        if (name != 'world') name,
    ];
    if (e.shape.isNotEmpty && !shapeNames.contains(e.shape)) {
      shapeNames.add(e.shape);
    }
    final bool embedded = e.shape != 'world' && shapes.containsKey(e.shape);
    final List<String> fields = _shapeFields(e);
    final List<String> sets = _dataSetChoices();
    return <ReportProperty>[
      ReportProperty(
        key: 'title',
        label: 'Title',
        kind: ReportPropertyKind.text,
        value: e.title,
        group: g,
      ),
      ReportProperty(
        key: 'shape',
        label: 'Shapes',
        kind: ReportPropertyKind.choice,
        value: e.shape.isEmpty ? 'world' : e.shape,
        options: shapeNames,
        group: g,
      ),
      if (fields.isEmpty)
        ReportProperty(
          key: 'shapeKey',
          label: 'Shape key field',
          kind: ReportPropertyKind.text,
          value: e.shapeKey ?? '',
          hint: 'Attribute that matches the table, such as a district code',
          group: g,
        )
      else
        ReportProperty(
          key: 'shapeKey',
          label: 'Shape key field',
          kind: ReportPropertyKind.choice,
          value: e.shapeKey ?? '',
          options: _keepChoice(fields, e.shapeKey ?? ''),
          hint: 'Attribute that matches the table, such as a district code',
          group: g,
        ),
      if (shapePicker != null)
        ReportProperty(
          key: 'shape.import',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Import shapes…',
          group: g,
        ),
      if (embedded)
        ReportProperty(
          key: 'shape.remove',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Remove map file',
          group: g,
        ),
      ReportProperty(
        key: 'showLabels',
        label: 'Region labels',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showLabels),
        group: g,
      ),
      if (e.showLabels)
        ReportProperty(
          key: 'labelField',
          label: 'Label field',
          kind: ReportPropertyKind.expression,
          value: e.labelField ?? '',
          presets: _keepChoice(_mapLabelColumns(e), e.labelField ?? ''),
          hint:
              'A map column, or a formula such as CONCAT(name, "\\n", code) or CONCAT(Row.name, "\\n", Row.code)',
          group: g,
        ),
      ReportProperty(
        key: 'showLegend',
        label: 'Legend',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showLegend),
        group: g,
      ),
      ReportProperty(
        key: 'lowColor',
        label: 'Low color',
        kind: ReportPropertyKind.color,
        value: e.lowColor ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'highColor',
        label: 'High color',
        kind: ReportPropertyKind.color,
        value: e.highColor ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'emptyColor',
        label: 'Empty color',
        kind: ReportPropertyKind.color,
        value: e.emptyColor ?? '',
        group: g,
      ),
      _boundField('dataSet', 'Data set', e.dataSet ?? '', sets, d),
      _boundField(
        'category',
        'Region key',
        e.category ?? '',
        _columnChoices(e),
        d,
        hint: 'Row.code — the column that matches the shape key',
      ),
      _boundField(
        'regionColor',
        'Region color',
        e.regionColor ?? '',
        _columnChoices(e, allowNone: true),
        d,
        hint: 'Row.color — #hex or a palette name for each region',
      ),
      if (e.series.isNotEmpty)
        _boundField(
          'series.0.value',
          'Value',
          e.series.first.value,
          _columnChoices(e),
          d,
          hint: 'Row.amount — the number colored on each region',
        ),
      ..._fontBox('title', e.titleStyle),
      ..._fontBox('labels', e.labelStyle),
      ..._fontBox('legend', e.legendStyle),
    ];
  }

  List<ReportProperty> _boxProps(
    String? background,
    String? borderColor,
    double borderWidth,
    String group, [
    Set<ReportBorderSide>? sides,
  ]) => <ReportProperty>[
    ReportProperty(
      key: 'background',
      label: 'Background',
      kind: ReportPropertyKind.color,
      value: background ?? '',
      group: group,
    ),
    ReportProperty(
      key: 'borderColor',
      label: 'Border color',
      kind: ReportPropertyKind.color,
      value: borderColor ?? '',
      group: group,
    ),
    ReportProperty(
      key: 'borderWidth',
      label: 'Border width',
      kind: ReportPropertyKind.number,
      value: _num(borderWidth),
      group: group,
    ),
    if (sides != null)
      for (final (ReportBorderSide side, String label)
          in const <(ReportBorderSide, String)>[
            (ReportBorderSide.left, 'Border left'),
            (ReportBorderSide.top, 'Border top'),
            (ReportBorderSide.right, 'Border right'),
            (ReportBorderSide.bottom, 'Border bottom'),
          ])
        ReportProperty(
          key: 'borderSide.${side.name}',
          label: label,
          kind: ReportPropertyKind.toggle,
          value: _bool(sides.contains(side)),
          group: group,
        ),
  ];

  /// Applies `borderSide.left` and the like. Returns the width of the border:
  /// choosing its sides gives one to an element that has none.
  static double? _applySide(
    Set<ReportBorderSide> sides,
    double width,
    String key,
    String v,
  ) {
    final ReportBorderSide? side = key.startsWith('borderSide.')
        ? reportEnumByName(ReportBorderSide.values, key.substring(11))
        : null;
    if (side == null) {
      return null;
    }
    if (_parseBool(v)) {
      sides.add(side);
    } else {
      sides.remove(side);
    }
    return width > 0 ? width : 0.5;
  }

  List<ReportProperty> _textProps(ReportTextElement e) {
    const String g = 'Text';
    const String f = 'Font';
    return <ReportProperty>[
      ReportProperty(
        key: 'text',
        label: 'Text',
        kind: ReportPropertyKind.multiline,
        value: e.text,
        group: g,
      ),
      ReportProperty(
        key: 'format',
        label: 'Format',
        kind: ReportPropertyKind.text,
        value: e.format ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'hideZeros',
        label: 'Hide zeros',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.hideZeros),
        group: g,
      ),
      ReportProperty(
        key: 'markup',
        label: 'Format tags',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.markup),
        group: g,
      ),
      if (_template.bands.any(
        (ReportBand b) =>
            _template.hostOf(b).kind == ReportBandKind.detail &&
            b.elements.any((ReportElement x) => identical(x, e)),
      ))
        ReportProperty(
          key: 'hideRepeated',
          label: 'Hide repeated',
          kind: ReportPropertyKind.toggle,
          value: _bool(e.hideRepeated),
          group: g,
        ),
      ReportProperty(
        key: 'align',
        label: 'Align',
        kind: ReportPropertyKind.choice,
        value: e.align.name,
        options: _names(ReportTextAlign.values),
        group: g,
      ),
      ReportProperty(
        key: 'verticalAlign',
        label: 'Vertical align',
        kind: ReportPropertyKind.choice,
        value: e.verticalAlign.name,
        options: _names(ReportVerticalAlign.values),
        group: g,
      ),
      ReportProperty(
        key: 'direction',
        label: 'Direction',
        kind: ReportPropertyKind.choice,
        value: e.direction.name,
        options: _names(ReportTextDirection.values),
        group: g,
      ),
      ReportProperty(
        key: 'rotation',
        label: 'Rotation',
        kind: ReportPropertyKind.choice,
        value: '${e.rotation}',
        options: const <String>['0', '90', '180', '270'],
        group: g,
      ),
      ReportProperty(
        key: 'editable',
        label: 'Editable in PDF',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.editable),
        group: g,
      ),
      ReportProperty(
        key: 'canGrow',
        label: 'Can grow',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.canGrow),
        group: g,
      ),
      ReportProperty(
        key: 'canShrink',
        label: 'Can shrink',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.canShrink),
        group: g,
      ),
      ReportProperty(
        key: 'stretch',
        label: 'Stretch to band',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.stretch),
        group: g,
      ),
      ReportProperty(
        key: 'overhang',
        label: 'Can leave the band',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.overhang),
        group: g,
      ),
      ReportProperty(
        key: 'wordWrap',
        label: 'Word wrap',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.wordWrap),
        group: g,
      ),
      ReportProperty(
        key: 'padding',
        label: 'Padding',
        kind: ReportPropertyKind.length,
        value: _len(e.padding),
        group: g,
      ),
      ReportProperty(
        key: 'lineSpacing',
        label: 'Line spacing',
        kind: ReportPropertyKind.number,
        value: _num(e.lineSpacing),
        group: g,
      ),
      ReportProperty(
        key: 'fontFamily',
        label: 'Family',
        kind: ReportPropertyKind.text,
        value: e.style.fontFamily ?? '',
        group: f,
      ),
      ReportProperty(
        key: 'fontSize',
        label: 'Size',
        kind: ReportPropertyKind.number,
        value: _optNum(e.style.fontSize),
        group: f,
      ),
      ReportProperty(
        key: 'bold',
        label: 'Bold',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.style.bold ?? false),
        group: f,
      ),
      ReportProperty(
        key: 'italic',
        label: 'Italic',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.style.italic ?? false),
        group: f,
      ),
      ReportProperty(
        key: 'underline',
        label: 'Underline',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.style.underline ?? false),
        group: f,
      ),
      ReportProperty(
        key: 'color',
        label: 'Color',
        kind: ReportPropertyKind.color,
        value: e.style.color ?? '',
        group: f,
      ),
      ..._boxProps(
        e.background,
        e.borderColor,
        e.borderWidth,
        'Box',
        e.borderSides,
      ),
    ];
  }

  List<ReportProperty> _tableProps(ReportTableElement e) {
    const String g = 'Table';
    final List<ReportProperty> out = <ReportProperty>[
      ReportProperty(
        key: 'dataSet',
        label: 'Data set',
        kind: ReportPropertyKind.expression,
        value: e.dataSet ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'columns',
        label: 'Columns',
        kind: ReportPropertyKind.number,
        value: '${e.columns.length}',
        group: g,
      ),
      ReportProperty(
        key: 'showHeader',
        label: 'Show header',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showHeader),
        group: g,
      ),
      ReportProperty(
        key: 'repeatHeader',
        label: 'Repeat header',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.repeatHeader),
        group: g,
      ),
      ReportProperty(
        key: 'showGrid',
        label: 'Show grid',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.showGrid),
        group: g,
      ),
      ReportProperty(
        key: 'footer',
        label: 'Totals row',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.footerCells.isNotEmpty),
        group: g,
      ),
      ReportProperty(
        key: 'rowHeight',
        label: 'Row height',
        kind: ReportPropertyKind.length,
        value: _optLen(e.rowHeight),
        group: g,
      ),
      ReportProperty(
        key: 'headerHeight',
        label: 'Header height',
        kind: ReportPropertyKind.length,
        value: _optLen(e.headerHeight),
        group: g,
      ),
      ReportProperty(
        key: 'padding',
        label: 'Cell padding',
        kind: ReportPropertyKind.number,
        value: _num(e.padding),
        group: g,
      ),
      ReportProperty(
        key: 'fontSize',
        label: 'Font size',
        kind: ReportPropertyKind.number,
        value: _optNum(e.fontSize),
        group: g,
      ),
      ReportProperty(
        key: 'headerFontSize',
        label: 'Header font size',
        kind: ReportPropertyKind.number,
        value: _optNum(e.headerFontSize),
        group: g,
      ),
      ReportProperty(
        key: 'headerBold',
        label: 'Bold header',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.headerBold),
        group: g,
      ),
      ReportProperty(
        key: 'headerBackground',
        label: 'Header fill',
        kind: ReportPropertyKind.color,
        value: e.headerBackground ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'headerColor',
        label: 'Header text',
        kind: ReportPropertyKind.color,
        value: e.headerColor ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'color',
        label: 'Text color',
        kind: ReportPropertyKind.color,
        value: e.color ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'stripeColor',
        label: 'Stripe fill',
        kind: ReportPropertyKind.color,
        value: e.stripeColor ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'borderColor',
        label: 'Grid color',
        kind: ReportPropertyKind.color,
        value: e.borderColor ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'borderWidth',
        label: 'Grid width',
        kind: ReportPropertyKind.number,
        value: _num(e.borderWidth),
        group: g,
      ),
    ];
    for (int i = 0; i < e.columns.length; i++) {
      final ReportTableColumn c = e.columns[i];
      final ReportTableCell? cell = i < e.cells.length ? e.cells[i] : null;
      final String group = 'Column ${i + 1}';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'col.$i.header',
          label: 'Header',
          kind: ReportPropertyKind.text,
          value: c.header,
          group: group,
        ),
        ReportProperty(
          key: 'col.$i.width',
          label: 'Width',
          kind: ReportPropertyKind.length,
          value: _optLen(c.width),
          group: group,
        ),
        ReportProperty(
          key: 'col.$i.align',
          label: 'Align',
          kind: ReportPropertyKind.choice,
          value: c.align.name,
          options: _names(ReportTextAlign.values),
          group: group,
        ),
        ReportProperty(
          key: 'cell.$i.field',
          label: 'Field',
          kind: ReportPropertyKind.expression,
          value: cell?.field ?? '',
          group: group,
        ),
        ReportProperty(
          key: 'cell.$i.text',
          label: 'Text',
          kind: ReportPropertyKind.text,
          value: cell?.text ?? '',
          group: group,
        ),
        ReportProperty(
          key: 'cell.$i.format',
          label: 'Format',
          kind: ReportPropertyKind.text,
          value: cell?.format ?? '',
          group: group,
        ),
        ReportProperty(
          key: 'cell.$i.hideZeros',
          label: 'Hide zeros',
          kind: ReportPropertyKind.toggle,
          value: _bool(cell?.hideZeros ?? false),
          group: group,
        ),
        ReportProperty(
          key: 'cell.$i.bold',
          label: 'Bold',
          kind: ReportPropertyKind.toggle,
          value: _bool(cell?.bold ?? false),
          group: group,
        ),
        if (e.footerCells.isNotEmpty)
          ReportProperty(
            key: 'foot.$i.text',
            label: 'Totals',
            kind: ReportPropertyKind.text,
            value: i < e.footerCells.length ? e.footerCells[i].template : '',
            group: group,
          ),
      ]);
    }
    return out;
  }

  /// What the detail band [b] can print inside of, by level: `—`, the list
  /// above it, the one inside that, and so on.
  List<String> _hosts(ReportBand b) {
    final List<String> out = <String>['—'];
    int? above;
    for (final ReportSection s in _template.sections) {
      if (s.index < b.section && s.detail != null) {
        above = s.index;
      }
    }
    final List<String> names = <String>[];
    for (int? p = above; p != null; p = _template.parentSection(p)) {
      final ReportBand host = _template.bandIn(ReportBandKind.detail, p)!;
      names.add(_template.rowPath(host) ?? 'Detail');
    }
    for (final String name in names.reversed) {
      out.add('${out.length}. $name');
    }
    return out;
  }

  List<ReportProperty> _bandProps(ReportBand b) {
    const String g = 'Band';
    const String d = 'Data';
    const String p = 'Paging';
    const String c = 'Columns';
    const String a = 'Columns from data';
    final bool detailish =
        b.kind == ReportBandKind.detail || b.kind == ReportBandKind.groupHeader;
    final List<ReportGroupBands> groups =
        b.kind == ReportBandKind.groupHeader ||
            b.kind == ReportBandKind.groupFooter
        ? _template.groupsIn(b.section)
        : const <ReportGroupBands>[];
    return <ReportProperty>[
      ReportProperty(
        key: 'height',
        label: 'Height',
        kind: ReportPropertyKind.length,
        value: _len(b.height),
        group: g,
      ),
      ReportProperty(
        key: 'background',
        label: 'Background',
        kind: ReportPropertyKind.color,
        value: b.background ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'visibleWhen',
        label: 'Visible when',
        kind: ReportPropertyKind.expression,
        value: b.visibleWhen ?? '',
        group: g,
      ),
      if (_template.childrenOf(b).isNotEmpty)
        ReportProperty(
          key: 'printChildWhenHidden',
          label: 'Child if hidden',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.printChildWhenHidden),
          group: g,
        ),
      if (b.kind == ReportBandKind.detail) ...<ReportProperty>[
        ReportProperty(
          key: 'dataSet',
          label: 'Data set',
          kind: ReportPropertyKind.expression,
          value: b.dataSet ?? '',
          group: d,
        ),
        if (_hosts(b) case final List<String> hosts when hosts.length > 1)
          ReportProperty(
            key: 'level',
            label: 'Prints inside',
            kind: ReportPropertyKind.choice,
            value: hosts[_template.depthOf(b.section)],
            options: hosts,
            group: d,
          ),
        ReportProperty(
          key: 'rowHeight',
          label: 'Row height',
          kind: ReportPropertyKind.length,
          value: _optLen(b.rowHeight),
          group: d,
        ),
        ReportProperty(
          key: 'sortBy',
          label: 'Sort by',
          kind: ReportPropertyKind.expression,
          value: b.sortBy ?? '',
          group: d,
        ),
        ReportProperty(
          key: 'sortDescending',
          label: 'Descending',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.sortDescending),
          group: d,
        ),
        ReportProperty(
          key: 'filter',
          label: 'Filter',
          kind: ReportPropertyKind.expression,
          value: b.filter ?? '',
          group: d,
        ),
      ],
      if (groups.length > 1)
        ReportProperty(
          key: 'groupLevel',
          label: 'Group number',
          kind: ReportPropertyKind.choice,
          value:
              '${groups.indexWhere((ReportGroupBands g) => g.level == b.level) + 1}',
          options: <String>[
            for (int i = 1; i <= groups.length; i++) '$i',
          ],
          group: d,
        ),
      if (detailish ||
          b.kind == ReportBandKind.groupFooter &&
              _template.bandIn(
                    ReportBandKind.groupHeader,
                    b.section,
                    level: b.level,
                  ) ==
                  null)
        ReportProperty(
          key: 'groupBy',
          label: 'Group by',
          kind: ReportPropertyKind.expression,
          value: b.groupBy ?? '',
          group: d,
        ),
      if (b.kind == ReportBandKind.detail) ...<ReportProperty>[
        if (!b.elements.any((ReportElement e) => e is ReportTableElement))
          ReportProperty(
            key: 'copies',
            label: 'Print times',
            kind: ReportPropertyKind.expression,
            value: b.copies ?? '',
            group: d,
          ),
        ReportProperty(
          key: 'columns',
          label: 'Columns',
          kind: ReportPropertyKind.number,
          value: '${b.columns}',
          group: c,
        ),
        if (b.columns > 1) ...<ReportProperty>[
          ReportProperty(
            key: 'columnWidth',
            label: 'Column width',
            kind: ReportPropertyKind.length,
            value: _optLen(b.columnWidth),
            group: c,
          ),
          ReportProperty(
            key: 'columnGap',
            label: 'Column gap',
            kind: ReportPropertyKind.length,
            value: _len(b.columnGap),
            group: c,
          ),
          ReportProperty(
            key: 'columnOrder',
            label: 'Fill first',
            kind: ReportPropertyKind.choice,
            value: b.columnOrder.name,
            options: _names(ReportColumnOrder.values),
            group: c,
          ),
        ],
        if (!b.elements.any((ReportElement e) => e is ReportTableElement) ||
            b.crossDataSet != null)
          ReportProperty(
            key: 'crossDataSet',
            label: 'Columns from',
            kind: ReportPropertyKind.expression,
            value: b.crossDataSet ?? '',
            group: a,
          ),
        if (b.crossDataSet != null) ...<ReportProperty>[
          ReportProperty(
            key: 'crossLeft',
            label: 'Zone start',
            kind: ReportPropertyKind.length,
            value: _len(b.crossLeft),
            group: a,
          ),
          ReportProperty(
            key: 'crossWidth',
            label: 'Zone width',
            kind: ReportPropertyKind.length,
            value: _optLen(b.crossWidth),
            group: a,
          ),
          ReportProperty(
            key: 'crossBy',
            label: 'One for each',
            kind: ReportPropertyKind.expression,
            value: b.crossBy ?? '',
            group: a,
          ),
          ReportProperty(
            key: 'crossSortBy',
            label: 'Sort columns by',
            kind: ReportPropertyKind.expression,
            value: b.crossSortBy ?? '',
            group: a,
          ),
          ReportProperty(
            key: 'crossRepeat',
            label: 'Repeat left part',
            kind: ReportPropertyKind.toggle,
            value: _bool(b.crossRepeat),
            group: a,
          ),
        ],
      ],
      if (b.kind == ReportBandKind.pageHeader ||
          b.kind == ReportBandKind.pageFooter)
        ReportProperty(
          key: 'printOnFirstPage',
          label: 'Print on first page',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.printOnFirstPage),
          group: p,
        ),
      if (b.kind == ReportBandKind.pageFooter)
        ReportProperty(
          key: 'printOnLastPage',
          label: 'Print on last page',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.printOnLastPage),
          group: p,
        ),
      // A child band goes where its host goes.
      if (b.kind != ReportBandKind.child) ...<ReportProperty>[
        ReportProperty(
          key: 'newPageBefore',
          label: 'New page before',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.newPageBefore),
          group: p,
        ),
        ReportProperty(
          key: 'newPageAfter',
          label: 'New page after',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.newPageAfter),
          group: p,
        ),
        ReportProperty(
          key: 'keepTogether',
          label: 'Keep together',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.keepTogether),
          group: p,
        ),
      ],
      if (b.kind == ReportBandKind.detail ||
          b.kind == ReportBandKind.groupFooter ||
          b.kind == ReportBandKind.reportSummary)
        ReportProperty(
          key: 'printAtBottom',
          label: 'Print at bottom',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.printAtBottom),
          group: p,
        ),
      if (b.kind == ReportBandKind.groupHeader)
        ReportProperty(
          key: 'repeatOnEveryPage',
          label: 'Repeat on every page',
          kind: ReportPropertyKind.toggle,
          value: _bool(b.repeatOnEveryPage),
          group: p,
        ),
    ];
  }

  List<ReportProperty> _reportProps() {
    const String g = 'Report';
    const String pg = 'Page';
    const String pal = 'Palette';
    final ReportTemplate t = _template;
    return <ReportProperty>[
      ReportProperty(
        key: 'name',
        label: 'Name',
        kind: ReportPropertyKind.text,
        value: t.name,
        group: g,
      ),
      ReportProperty(
        key: 'isRtl',
        label: 'Right to left',
        kind: ReportPropertyKind.toggle,
        value: _bool(t.isRtl),
        group: g,
      ),
      ReportProperty(
        key: 'mirrorRtl',
        label: 'Mirror layout in RTL',
        kind: ReportPropertyKind.toggle,
        value: _bool(t.mirrorRtl),
        group: g,
      ),
      ReportProperty(
        key: 'defaultFont',
        label: 'Default font',
        kind: ReportPropertyKind.text,
        value: t.defaultFont,
        group: g,
      ),
      ReportProperty(
        key: 'defaultFontSize',
        label: 'Default font size',
        kind: ReportPropertyKind.number,
        value: _num(t.defaultFontSize),
        group: g,
      ),
      ReportProperty(
        key: 'unit',
        label: 'Unit',
        kind: ReportPropertyKind.choice,
        value: t.unit.name,
        options: _names(ReportUnit.values),
        group: g,
      ),
      ReportProperty(
        key: 'language',
        label: 'Language of dates',
        kind: ReportPropertyKind.choice,
        value: t.formats.language,
        options: ReportFormatter.languages.keys.toList(),
        group: g,
      ),
      ReportProperty(
        key: 'pageSize',
        label: 'Page size',
        kind: ReportPropertyKind.choice,
        value: t.pageSize.name,
        options: <String>[
          for (final ReportPageSize s in ReportPageSize.named) s.name,
        ],
        group: pg,
      ),
      ReportProperty(
        key: 'orientation',
        label: 'Orientation',
        kind: ReportPropertyKind.choice,
        value: t.orientation.name,
        options: _names(ReportOrientation.values),
        group: pg,
      ),
      ReportProperty(
        key: 'endless',
        label: 'Endless paper',
        kind: ReportPropertyKind.toggle,
        value: _bool(t.endless),
        group: pg,
      ),
      if (t.pages.isNotEmpty || isDesignPage) ...<ReportProperty>[
        ReportProperty(
          key: 'visibleWhen',
          label: 'Visible when',
          kind: ReportPropertyKind.expression,
          value: t.visibleWhen ?? '',
          group: pg,
        ),
        ReportProperty(
          key: 'resetPageNumbers',
          label: 'Restart page numbers',
          kind: ReportPropertyKind.toggle,
          value: _bool(t.resetPageNumbers),
          group: pg,
        ),
      ],
      ReportProperty(
        key: 'coordinateOrigin',
        label: 'X measured from',
        kind: ReportPropertyKind.choice,
        value: t.coordinateOrigin.name,
        options: _names(ReportCoordinateOrigin.values),
        group: pg,
      ),
      for (final (String key, String label, double v)
          in <(String, String, double)>[
            ('margin.top', 'Top margin', t.margins.top),
            ('margin.bottom', 'Bottom margin', t.margins.bottom),
            ('margin.left', 'Left margin', t.margins.left),
            ('margin.right', 'Right margin', t.margins.right),
          ])
        ReportProperty(
          key: key,
          label: label,
          kind: ReportPropertyKind.length,
          value: _len(v),
          group: pg,
        ),
      ReportProperty(
        key: 'watermark',
        label: 'Text',
        kind: ReportPropertyKind.text,
        value: t.watermark?.text ?? '',
        group: 'Watermark',
      ),
      if (t.watermark case final ReportWatermark w) ...<ReportProperty>[
        ReportProperty(
          key: 'watermark.color',
          label: 'Color',
          kind: ReportPropertyKind.color,
          value: w.color ?? '',
          group: 'Watermark',
        ),
        ReportProperty(
          key: 'watermark.fontSize',
          label: 'Font size',
          kind: ReportPropertyKind.number,
          value: _optNum(w.fontSize),
          group: 'Watermark',
        ),
        ReportProperty(
          key: 'watermark.angle',
          label: 'Rotation',
          kind: ReportPropertyKind.number,
          value: w.angle == null ? '' : '${w.angle}',
          group: 'Watermark',
        ),
        ReportProperty(
          key: 'watermark.bold',
          label: 'Bold',
          kind: ReportPropertyKind.toggle,
          value: _bool(w.bold),
          group: 'Watermark',
        ),
        ReportProperty(
          key: 'watermark.visibleWhen',
          label: 'Visible when',
          kind: ReportPropertyKind.expression,
          value: w.visibleWhen ?? '',
          group: 'Watermark',
        ),
      ],
      for (final MapEntry<String, String> c in t.colors.entries)
        ReportProperty(
          key: 'color.${c.key}',
          label: c.key,
          kind: ReportPropertyKind.color,
          value: c.value,
          group: pal,
        ),
      const ReportProperty(
        key: 'color+',
        label: 'Add color',
        kind: ReportPropertyKind.text,
        value: '',
        group: pal,
      ),
    ];
  }

  static ReportPropertyKind _variableKind(ReportVariableType t) => switch (t) {
    ReportVariableType.text => ReportPropertyKind.text,
    ReportVariableType.number => ReportPropertyKind.number,
    ReportVariableType.boolean => ReportPropertyKind.toggle,
    ReportVariableType.date => ReportPropertyKind.text,
    ReportVariableType.list => ReportPropertyKind.text,
    ReportVariableType.expression => ReportPropertyKind.expression,
  };

  static String _variableLabel(ReportVariableType t) => switch (t) {
    ReportVariableType.text => 'Value',
    ReportVariableType.number => 'Value',
    ReportVariableType.boolean => 'Value',
    ReportVariableType.date => 'Date',
    ReportVariableType.list => 'Items',
    ReportVariableType.expression => 'Expression',
  };

  static String _variableDefault(ReportVariableType t) => switch (t) {
    ReportVariableType.text => '',
    ReportVariableType.number => '0',
    ReportVariableType.boolean => 'false',
    ReportVariableType.date => 'today',
    ReportVariableType.list => '',
    ReportVariableType.expression => '0',
  };

  String? _variablePath;

  /// Variable name or folder path selected on the Variables page; the first
  /// variable when nothing valid is selected.
  String? get selectedVariablePath {
    final String? path = _variablePath;
    if (path != null && _variablePathExists(path)) {
      return path;
    }
    final List<ReportVariable> vars = _template.variables;
    return vars.isEmpty ? null : vars.first.name;
  }

  set selectedVariablePath(String? path) {
    if (path == _variablePath) {
      return;
    }
    _variablePath = path;
    _highlightProperty = null;
    notifyListeners();
  }

  bool _variablePathExists(String path) {
    final String lower = path.toLowerCase();
    return _template.variables.any((ReportVariable v) {
      final String n = v.name.toLowerCase();
      return n == lower || n.startsWith('$lower.');
    });
  }

  /// Variable named by [selectedVariablePath], or null for a folder.
  ReportVariable? get selectedVariable {
    final String? path = selectedVariablePath;
    for (final ReportVariable v in _template.variables) {
      if (v.name == path) {
        return v;
      }
    }
    return null;
  }

  /// Folder that new variables go to: the selected folder, else the folder
  /// of the selected variable; empty at the top level.
  String get currentVariableFolder {
    final String? path = selectedVariablePath;
    if (path == null) {
      return '';
    }
    return selectedVariable?.folder ?? path;
  }

  /// Every folder path of the template's variables, parents first
  /// (`stats`, `stats.label`).
  List<String> get variableFolders {
    final Set<String> out = <String>{};
    for (final ReportVariable v in _template.variables) {
      final List<String> parts = v.segments;
      for (int i = 1; i < parts.length; i++) {
        out.add(parts.sublist(0, i).join('.'));
      }
    }
    return out.toList();
  }

  String _uniqueVariableName(ReportTemplate t, String base) {
    var n = 1;
    while (variableNameProblem(t, '$base$n') != null) {
      n++;
    }
    return '$base$n';
  }

  List<ReportProperty> _variableProps(ReportTemplate t) {
    const String vars = 'Template variables';
    final List<ReportProperty> out = <ReportProperty>[
      const ReportProperty(
        key: 'var+',
        label: 'Template variables',
        kind: ReportPropertyKind.action,
        value: 'Add variable',
        group: vars,
      ),
      const ReportProperty(
        key: 'vfolder+',
        label: 'Template variables',
        kind: ReportPropertyKind.action,
        value: 'New folder',
        group: vars,
      ),
    ];
    final ReportVariable? v = selectedVariable;
    final String? path = selectedVariablePath;
    if (v != null) {
      final int i = t.variables.indexOf(v);
      const String g = 'Variable';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'var.$i.name',
          label: 'Name',
          kind: ReportPropertyKind.text,
          value: v.name,
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.type',
          label: 'Type',
          kind: ReportPropertyKind.choice,
          value: v.type.name,
          options: _names(ReportVariableType.values),
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.value',
          label: _variableLabel(v.type),
          kind: _variableKind(v.type),
          value: v.type == ReportVariableType.boolean
              ? _bool(switch (v.literal()) {
                  ReportBool(:final bool value) => value,
                  _ => false,
                })
              : v.value,
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.format',
          label: 'Insert format',
          kind: ReportPropertyKind.text,
          value: v.format ?? '',
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.description',
          label: 'Description',
          kind: ReportPropertyKind.text,
          value: v.description,
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.prompt',
          label: 'Ask before preview',
          kind: ReportPropertyKind.toggle,
          value: _bool(v.prompt),
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.required',
          label: 'Required',
          kind: ReportPropertyKind.toggle,
          value: _bool(v.required),
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.ref',
          label: 'Reference',
          kind: ReportPropertyKind.note,
          value: v.placeholder,
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.insert',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Insert into report',
          group: g,
        ),
        ReportProperty(
          key: 'var.$i.remove',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Remove variable',
          group: g,
        ),
      ]);
    } else if (path != null) {
      const String g = 'Folder';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'vfolder.name',
          label: 'Folder name',
          kind: ReportPropertyKind.text,
          value: path,
          group: g,
        ),
        const ReportProperty(
          key: 'vfolder.add',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Add variable here',
          group: g,
        ),
        const ReportProperty(
          key: 'vfolder.remove',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Delete folder',
          group: g,
        ),
      ]);
    }
    return out;
  }

  /// Applies the folder keys of the Variables page; returns whether the
  /// template changed.
  bool _applyVariableFolder(ReportTemplate t, String key, String v) {
    switch (key) {
      case 'var+' || 'vfolder.add':
        final String folder = key == 'vfolder.add'
            ? (selectedVariablePath ?? '')
            : currentVariableFolder;
        final String name = _uniqueVariableName(
          t,
          folder.isEmpty ? 'variable' : '$folder.variable',
        );
        _newVariable(t, name: name);
        _variablePath = name;
        return true;
      case 'vfolder+':
        final String parent = currentVariableFolder;
        var n = 1;
        String folder() => parent.isEmpty ? 'folder$n' : '$parent.folder$n';
        while (_variablePathExists(folder()) ||
            variableNameProblem(t, '${folder()}.variable1') != null) {
          n++;
        }
        final String name = '${folder()}.variable1';
        _newVariable(t, name: name);
        _variablePath = name;
        return true;
      case 'vfolder.name':
        final String? old = selectedVariablePath;
        final String now = v.trim();
        if (old == null || selectedVariable != null || now == old) {
          return false;
        }
        return renameVariableFolder(old, now, mutate: false);
      case 'vfolder.remove':
        final String? folder = selectedVariablePath;
        if (folder == null || selectedVariable != null) {
          return false;
        }
        final String prefix = '${folder.toLowerCase()}.';
        t.variables.removeWhere(
          (ReportVariable x) => x.name.toLowerCase().startsWith(prefix),
        );
        _variablePath = null;
        return true;
    }
    return false;
  }

  /// Renames variable folder [from] to [to] (`stats` → `totals.stats`):
  /// every variable under it moves and `{{Variables.…}}` references follow.
  /// Returns whether it renamed; the reason for a refusal is in [notice].
  /// Undoable.
  bool renameVariableFolder(String from, String to, {bool mutate = true}) {
    bool apply() {
      final ReportTemplate t = _template;
      final String prefix = '${from.toLowerCase()}.';
      final List<ReportVariable> moving = <ReportVariable>[
        for (final ReportVariable x in t.variables)
          if (x.name.toLowerCase().startsWith(prefix)) x,
      ];
      if (moving.isEmpty || to.trim().isEmpty) {
        return false;
      }
      final ReportTemplate probe = ReportTemplate()
        ..variables.addAll(<ReportVariable>[
          for (final ReportVariable x in t.variables)
            if (!moving.contains(x)) x,
        ]);
      final Map<String, String> renames = <String, String>{};
      for (final ReportVariable x in moving) {
        final String next = '$to${x.name.substring(from.length)}';
        final String? problem = variableNameProblem(probe, next);
        if (problem != null) {
          _notice = problem;
          return false;
        }
        probe.variables.add(ReportVariable(name: next));
        renames[x.name] = next;
      }
      for (final ReportVariable x in moving) {
        x.name = renames[x.name]!;
      }
      _variablePath = to;
      _renameVariableRefsMany(renames);
      return true;
    }

    if (!mutate) {
      return apply();
    }
    var done = false;
    _mutate(() => done = apply());
    notifyListeners();
    return done;
  }

  /// Why [name] cannot name a variable other than [self] of [t], or null.
  static String? variableNameProblem(
    ReportTemplate t,
    String name, {
    ReportVariable? self,
  }) {
    if (!ReportVariable.isValidName(name)) {
      return '"$name" is not a valid name: use letters, digits and _, and '
          'dots for folders (stats.sum)';
    }
    final String lower = name.toLowerCase();
    for (final ReportVariable o in t.variables) {
      if (identical(o, self)) {
        continue;
      }
      final String other = o.name.toLowerCase();
      if (other == lower) {
        return 'Another variable is already named "${o.name}"';
      }
      if (other.startsWith('$lower.') || lower.startsWith('$other.')) {
        return '"$name" clashes with "${o.name}": a name cannot be both a '
            'variable and a folder';
      }
    }
    return null;
  }

  ReportVariable _newVariable(
    ReportTemplate t, {
    String? name,
    ReportVariableType type = ReportVariableType.text,
    String? value,
  }) {
    bool taken(String n) => t.variables.any(
      (ReportVariable o) => o.name.toLowerCase() == n.toLowerCase(),
    );
    var candidate = name ?? 'variable1';
    var n = 1;
    while (taken(candidate)) {
      n++;
      candidate = '${name ?? 'variable'}$n';
    }
    final ReportVariable v = ReportVariable(
      name: candidate,
      type: type,
      value: value ?? _variableDefault(type),
    );
    t.variables.add(v);
    return v;
  }

  bool _applyVariable(ReportTemplate t, String key, String v) {
    final List<String> parts = key.split('.');
    final int? i = parts.length == 3 ? int.tryParse(parts[1]) : null;
    if (i == null || i < 0 || i >= t.variables.length) {
      return false;
    }
    final ReportVariable x = t.variables[i];
    switch (parts[2]) {
      case 'name':
        final String n = v.trim();
        if (n == x.name) {
          return false;
        }
        final String? problem = variableNameProblem(t, n, self: x);
        if (problem != null) {
          _notice = problem;
          return false;
        }
        final String old = x.name;
        x.name = n;
        if (_variablePath == old) {
          _variablePath = n;
        }
        _renameVariableRefs(old, n);
      case 'type':
        final ReportVariableType? type = reportEnumByName(
          ReportVariableType.values,
          v,
        );
        if (type == null || type == x.type) {
          return false;
        }
        x.type = type;
        if (x.error != null) {
          x.value = _variableDefault(type);
        }
      case 'value':
        final String old = x.value;
        x.value = x.type == ReportVariableType.text ? v : v.trim();
        if (x.error != null) {
          x.value = old;
          return false;
        }
      case 'format':
        x.format = _opt(v);
      case 'description':
        x.description = v.trim();
      case 'prompt':
        x.prompt = v == 'true';
        if (!x.prompt) {
          x.required = false;
        }
      case 'required':
        x.required = v == 'true';
        if (x.required) {
          x.prompt = true;
        }
      case 'remove':
        t.variables.removeAt(i);
      default:
        return false;
    }
    return true;
  }

  /// Rewrites `Variables.old` references after a rename.
  void _renameVariableRefs(String old, String now) =>
      _renameVariableRefsMany(<String, String>{old: now});

  /// Rewrites `Variables.old` references for every old → new pair.
  void _renameVariableRefsMany(Map<String, String> renames) {
    final String xml = toXml();
    var renamed = xml;
    for (final MapEntry<String, String> r in renames.entries) {
      final RegExp ref = RegExp(
        '(?<![A-Za-z0-9_.\u0600-\u06FF])((?:Variables|Vars|Var)\\.)'
        '${RegExp.escape(r.key)}(?![A-Za-z0-9_.\u0600-\u06FF])',
        caseSensitive: false,
        unicode: true,
      );
      renamed = renamed.replaceAllMapped(
        ref,
        (Match m) => '${m.group(1)}${r.value}',
      );
    }
    if (renamed == xml) {
      return;
    }
    final ReportParseResult parsed = QudsReportXmlParser().parse(renamed);
    if (parsed.hasErrors) {
      return;
    }
    _template = parsed.templateOrThrow;
    _selection.clear();
  }

  /// Replaces the variables of the report and the [title] of the dialog that
  /// asks for them. What used the names of [renamed] (old to new) follows.
  /// Undoable.
  void setDialog({
    required String title,
    required List<ReportVariable> variables,
    Map<String, String> renamed = const <String, String>{},
  }) => _mutate(() {
    _template
      ..dialogTitle = title
      ..variables.clear()
      ..variables.addAll(variables);
    if (renamed.isNotEmpty) {
      _renameVariableRefsMany(renamed);
    }
    return true;
  });

  /// Adds a template variable and returns it (unique [name], default value
  /// for [type]). Undoable.
  ReportVariable addVariable({
    String? name,
    ReportVariableType type = ReportVariableType.text,
    String? value,
  }) {
    late ReportVariable added;
    _mutate(() {
      added = _newVariable(_template, name: name, type: type, value: value);
      return true;
    });
    return added;
  }

  /// Inserts `{{Variables.name}}` (with its format): at the caret while
  /// editing text or an inspector value (bare `Variables.name` in
  /// expressions), else as a new text box in the selected band. Returns the
  /// created element, if any.
  ReportElement? insertVariable(String name) {
    ReportVariable? v;
    for (final ReportVariable x in _template.variables) {
      if (x.name.toLowerCase() == name.toLowerCase()) {
        v = x;
      }
    }
    if (v == null) {
      return null;
    }
    if (editingId != null && textEditor.editing) {
      textEditor.replaceRange(
        textEditor.selectionStart,
        textEditor.selectionEnd,
        v.placeholder,
      );
      return null;
    }
    if (editingProperty != null && propertyEditor.editing) {
      ReportPropertyKind? kind;
      for (final ReportProperty p in properties) {
        if (p.key == editingProperty) {
          kind = p.kind;
        }
      }
      propertyEditor.replaceRange(
        propertyEditor.selectionStart,
        propertyEditor.selectionEnd,
        kind == ReportPropertyKind.expression
            ? 'Variables.${v.name}'
            : v.placeholder,
      );
      return null;
    }
    final ReportBandKind kind = _insertionBand();
    final ReportTemplate t = _template;
    final double left = t.mirrored
        ? t.pageWidth - t.margins.right
        : t.margins.left;
    final ReportElement? e = addElement(
      ReportDesignTool.text,
      kind,
      ReportRect(left, _bandBottom(kind), 0, 0),
    );
    if (e is ReportTextElement) {
      e.text = v.placeholder;
      _changed();
    }
    return e;
  }

  /// Band that receives inserted elements: the selection's band, else the
  /// first of report header / page header / detail (a report header is
  /// added to an empty template).
  ReportBandKind _insertionBand() {
    ReportBandKind? kind = _selectedBand;
    final ReportElement? p = primary;
    if (p != null) {
      kind = _template.findElement(p.id)?.$1.kind;
    }
    if (kind == null || _template.band(kind) == null) {
      kind = null;
      for (final ReportBandKind k in const <ReportBandKind>[
        ReportBandKind.reportHeader,
        ReportBandKind.pageHeader,
        ReportBandKind.detail,
      ]) {
        if (kind == null && _template.band(k) != null) {
          kind = k;
        }
      }
      kind ??= _template.bands.isEmpty ? null : _template.bands.first.kind;
    }
    if (kind == null) {
      addBand(ReportBandKind.reportHeader);
      kind = ReportBandKind.reportHeader;
    }
    return kind;
  }

  double _bandBottom(ReportBandKind kind) {
    var top = 0.0;
    for (final ReportElement e in _bandFor(kind)!.elements) {
      if (!e.overhang) {
        top = _max(top, e.y + e.height);
      }
    }
    return top;
  }

  // --------------------------------------------------------- documents

  /// Names of the embedded Word documents, sorted case-insensitively.
  List<String> get documentNames => documents.keys.toList()
    ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// Embeds [docx] under a key derived from [fileName] and returns the key;
  /// null when it is not a `.docx`. With [assignToSelection] the selected
  /// Word documents show it, in the same undo step.
  String? addDocument(
    String fileName,
    Uint8List docx, {
    bool assignToSelection = false,
  }) {
    if (!ReportWordContent.isReadable(docx)) {
      return null;
    }
    final String key = ReportPackage.keyFor(fileName, taken: documents.keys);
    _mutate(() {
      documents[key] = docx;
      if (assignToSelection) {
        for (final ReportElement e in selectedElements) {
          if (e is ReportWordElement) {
            e.source = key;
          }
        }
      }
      return true;
    });
    return key;
  }

  /// Puts [docx] in place of embedded document [name], so every element that
  /// shows it changes. Returns whether it replaced. Undoable.
  bool replaceDocument(String name, Uint8List docx) {
    if (!documents.containsKey(name) || !ReportWordContent.isReadable(docx)) {
      return false;
    }
    _mutate(() {
      documents[name] = docx;
      return true;
    });
    return true;
  }

  /// Removes embedded document [name]; the elements that show it print
  /// nothing. Returns whether it existed. Undoable.
  bool removeDocument(String name) {
    if (!documents.containsKey(name)) {
      return false;
    }
    _mutate(() {
      documents.remove(name);
      for (final (_, ReportElement e) in _template.allElements) {
        if (e is ReportWordElement && e.source.trim() == name) {
          e.source = '';
        }
      }
      return true;
    });
    return true;
  }

  /// Asks [documentPicker] for a file and embeds it for the selected Word
  /// document, or in place of embedded document [replacing]. Returns the
  /// name, or null when nothing changed; a file that is not a `.docx` leaves
  /// a [notice].
  Future<String?> importDocument({String? replacing}) async {
    final ReportDocumentPicker? picker = documentPicker;
    if (picker == null) {
      return null;
    }
    final ({String name, Uint8List bytes})? file = await picker();
    if (file == null || _disposed) {
      return null;
    }
    final String? key = replacing == null
        ? addDocument(file.name, file.bytes, assignToSelection: true)
        : (replaceDocument(replacing, file.bytes) ? replacing : null);
    if (key == null) {
      _notice = 'The chosen file is not a Word document (.docx or .rtf)';
      notifyListeners();
    }
    return key;
  }

  bool _setDocumentProperty(String key) {
    if (!key.startsWith('document.')) {
      return false;
    }
    final ReportElement? e = primary;
    if (e is! ReportWordElement) {
      return true;
    }
    final String name = e.source.trim();
    switch (key) {
      case 'document.import':
        unawaited(importDocument());
      case 'document.replace':
        unawaited(importDocument(replacing: name));
      case 'document.remove':
        removeDocument(name);
    }
    return true;
  }

  List<ReportProperty> _wordProps(ReportWordElement e) {
    final bool rich = isRichText(e);
    final String g = rich ? 'Rich Text' : 'Word document';
    final bool embedded = documents.containsKey(e.source.trim());
    final ReportBand? band = _template.findElement(e.id)?.$1;
    ReportProperty action(String key, String text) => ReportProperty(
      key: key,
      label: '',
      kind: ReportPropertyKind.action,
      value: text,
      group: g,
    );
    return <ReportProperty>[
      ReportProperty(
        key: 'source',
        label: 'Source',
        kind: ReportPropertyKind.text,
        value: e.source,
        presets: <String>[
          if (!rich) ...documentNames,
          if (band != null) ..._richTextFields(band),
          if (rich) ...documentNames,
        ],
        hint: rich
            ? 'Field with the .docx or RTF, such as {{item.notes}}'
            : 'Embedded document name, or {{expression}} with a .docx or RTF',
        group: g,
      ),
      if (documentPicker != null)
        action('document.import', 'Import Word document…'),
      if (documentPicker != null && embedded)
        action('document.replace', 'Replace Word document…'),
      if (embedded) action('document.remove', 'Remove'),
      ReportProperty(
        key: 'canGrow',
        label: 'Can grow',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.canGrow),
        group: g,
      ),
      ReportProperty(
        key: 'canShrink',
        label: 'Can shrink',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.canShrink),
        group: g,
      ),
      ReportProperty(
        key: 'stretch',
        label: 'Stretch to band',
        kind: ReportPropertyKind.toggle,
        value: _bool(e.stretch),
        group: g,
      ),
      ReportProperty(
        key: 'padding',
        label: 'Padding',
        kind: ReportPropertyKind.length,
        value: _len(e.padding),
        group: g,
      ),
      ..._boxProps(
        e.background,
        e.borderColor,
        e.borderWidth,
        g,
        e.borderSides,
      ),
    ];
  }

  bool _applyWord(ReportWordElement e, String key, String v) {
    switch (key) {
      case 'source':
        e.source = v.trim();
      case 'canGrow':
        e.canGrow = _parseBool(v);
      case 'canShrink':
        e.canShrink = _parseBool(v);
      case 'stretch':
        e.stretch = _parseBool(v);
      case 'padding':
        final double? n = _parseLen(v);
        if (n == null || n < 0) {
          return false;
        }
        e.padding = n;
      case 'background':
        e.background = _opt(v);
      case 'borderColor':
        e.borderColor = _opt(v);
      case 'borderWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.borderWidth = n;
      default:
        final double? w = _applySide(e.borderSides, e.borderWidth, key, v);
        if (w == null) {
          return false;
        }
        e.borderWidth = w;
    }
    return true;
  }

  // ------------------------------------------------------------ images

  /// Embedded image keys, sorted case-insensitively.
  List<String> get imageNames => images.keys.toList()
    ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// Embeds PNG / JPEG [bytes] under a key derived from [fileName]
  /// ([ReportPackage.keyFor]) and returns the key; null when [bytes] are
  /// neither PNG nor JPEG. With [assignToSelection] the selected image
  /// elements switch to the new key in the same undo step.
  String? addImage(
    String fileName,
    Uint8List bytes, {
    bool assignToSelection = false,
  }) {
    if (ReportImageFormat.sniff(bytes) == null) {
      return null;
    }
    final String key = ReportPackage.keyFor(fileName, taken: images.keys);
    _mutate(() {
      images[key] = bytes;
      if (assignToSelection) {
        for (final ReportElement e in selectedElements) {
          if (e is ReportImageElement) {
            e.source = key;
          }
        }
      }
      return true;
    });
    return key;
  }

  /// Renames embedded image [from] to [to] and repoints `<Image>` elements
  /// whose source is exactly [from]. Returns whether it renamed. Undoable.
  bool renameImage(String from, String to) {
    final String name = to.trim();
    if (!images.containsKey(from) ||
        name == from ||
        !ReportPackage.isValidKey(name) ||
        images.keys.any(
          (String k) => k != from && k.toLowerCase() == name.toLowerCase(),
        )) {
      return false;
    }
    _mutate(() {
      images[name] = images.remove(from)!;
      for (final ReportBand band in _template.bands) {
        for (final ReportElement e in band.elements) {
          if (e is ReportImageElement && e.source.trim() == from) {
            e.source = name;
          }
        }
      }
      return true;
    });
    return true;
  }

  /// Swaps the pixels of embedded image [name] for PNG / JPEG [bytes] and
  /// keeps its key, so every element showing it updates at once. Returns
  /// whether it replaced. Undoable.
  bool replaceImage(String name, Uint8List bytes) {
    if (!images.containsKey(name) || ReportImageFormat.sniff(bytes) == null) {
      return false;
    }
    _mutate(() {
      images[name] = bytes;
      return true;
    });
    return true;
  }

  /// Asks [imagePicker] for a file and puts it in place of embedded image
  /// [name] ([replaceImage]). Returns whether it replaced; a file that is
  /// neither PNG nor JPEG leaves a [notice].
  Future<bool> importReplacement(String name) async {
    final ReportImagePicker? picker = imagePicker;
    if (picker == null || !images.containsKey(name)) {
      return false;
    }
    final ({String name, Uint8List bytes})? file = await picker();
    if (file == null || _disposed) {
      return false;
    }
    if (replaceImage(name, file.bytes)) {
      return true;
    }
    _notice = 'The chosen file is not a PNG or JPEG image';
    notifyListeners();
    return false;
  }

  /// Removes embedded image [name]; elements that use it draw nothing until
  /// it is re-added. Returns whether it existed. Undoable.
  bool removeImage(String name) {
    if (!images.containsKey(name)) {
      return false;
    }
    _mutate(() => images.remove(name) != null);
    return true;
  }

  /// Adds an `<Image>` showing embedded image [name] to the insertion band
  /// (at most 40 mm on its long side, keeping the aspect ratio) and selects
  /// it. Returns the element, or null when [name] is not embedded.
  /// Reads a shapefile, GeoJSON, or `.qmap` from [shapePicker], embeds it,
  /// and points the selected shape map at it. Returns the layer name.
  Future<String?> importShape() async {
    final ReportShapePicker? picker = shapePicker;
    if (picker == null) {
      return null;
    }
    final ({String name, Uint8List bytes, Uint8List? attributes})? picked =
        await picker();
    if (picked == null) {
      return null;
    }
    final ReportShapeFile file;
    try {
      final ReportElement? selected = primary;
      final String? keyField = selected is ReportChartElement
          ? selected.shapeKey
          : null;
      file = ReportShapeLayer.read(
        picked.bytes,
        attributes: picked.attributes,
        keyField: keyField,
      );
    } on ReportShapeException catch (e) {
      _notice = e.message;
      notifyListeners();
      return null;
    }
    final String key = ReportPackage.keyFor(picked.name, taken: shapes.keys);
    final Uint8List encoded = file.layer.encode();
    _mutate(() {
      shapes[key] = encoded;
      final ReportElement? selected = primary;
      if (selected is ReportChartElement && selected.chartType.isShapeMap) {
        selected.shape = key;
        final String? field = file.keyField;
        if (field != null && field.isNotEmpty) {
          selected.shapeKey = field;
        }
        final String? label = file.nameField;
        final String current = (selected.labelField ?? '').trim();
        final bool known = file.layer.fields.any(
          (String name) => name.toLowerCase() == current.toLowerCase(),
        );
        if (label != null && label.isNotEmpty && (current.isEmpty || !known)) {
          selected.labelField = label;
        }
        final String table = shapeTableName(key);
        final String set = (selected.dataSet ?? '').trim().toLowerCase();
        if (set.isEmpty || set == 'data.items') {
          selected.dataSet = 'Data.$table';
        }
        _wireShapeMap(selected, forceKey: true);
        _dataTable = table;
      }
      return true;
    });
    return key;
  }

  /// Drops an embedded shape file and points every map that used it back
  /// at the world atlas. The atlas itself is not a file in the report.
  bool removeShape([String? name]) {
    final ReportElement? current = primary;
    final String key =
        (name ?? (current is ReportChartElement ? current.shape : '')).trim();
    if (key.isEmpty || key == 'world' || !shapes.containsKey(key)) {
      return false;
    }
    _mutate(() {
      shapes.remove(key);
      for (final ReportBand band in _template.bands) {
        for (final ReportElement element in band.elements) {
          if (element is ReportChartElement && element.shape == key) {
            element.shape = 'world';
          }
        }
      }
      return true;
    });
    return true;
  }

  /// Points a shape map at the table column that matches its region key and
  /// the numeric column drawn on each region. A custom expression that
  /// already names a column of the table is left as the user wrote it.
  void _wireShapeMap(ReportChartElement e, {bool forceKey = false}) {
    final ReportDataTableView? table = _chartTable(e);
    final String row = _rowToken(e);
    final String? keyCol = _shapeKeyColumn(table, e.shapeKey);
    final String category = (e.category ?? '').trim();
    final String typedKey = (e.shapeKey ?? '').trim();
    if (forceKey && (keyCol != null || typedKey.isNotEmpty)) {
      e.category = '$row.${keyCol ?? typedKey}';
    } else if (_isPlaceholderCategory(category) ||
        _missingColumn(category, table)) {
      if (keyCol != null) {
        e.category = '$row.$keyCol';
      } else if (typedKey.isNotEmpty) {
        e.category = '$row.$typedKey';
      }
    }
    _wireRegionColor(e, table, row, keyCol ?? typedKey);
    final String? measure = _measureColumn(table, keyCol ?? typedKey);
    if (measure == null) {
      return;
    }
    if (e.series.isEmpty) {
      e.series.add(ReportChartSeries(name: measure, value: '$row.$measure'));
      return;
    }
    if (_isPlaceholderValue(e.series.first.value)) {
      e.series.first.value = '$row.$measure';
    }
  }

  ReportDataTableView? _chartTable(ReportChartElement e) {
    final String? set = e.dataSet;
    if (set == null || set.trim().isEmpty) {
      return null;
    }
    final String path = ReportData.normalizePath(
      set.trim().replaceFirst(RegExp(r'^Data\.', caseSensitive: false), ''),
    );
    for (final ReportDataTableView t in dataTables) {
      if (!t.isFields && t.name.toLowerCase() == path.toLowerCase()) {
        return t;
      }
    }
    return null;
  }

  String _rowToken(ReportChartElement e) {
    final String category = (e.category ?? '').trim();
    final int dot = category.indexOf('.');
    if (dot > 0) {
      final String head = category.substring(0, dot);
      if (head == 'item' || head == 'Row' || head == 'row') {
        return head;
      }
    }
    return e.dataSet == null ? 'item' : 'Row';
  }

  String? _shapeKeyColumn(ReportDataTableView? table, String? shapeKey) {
    if (table == null) {
      return null;
    }
    final String requested = (shapeKey ?? '').trim();
    if (requested.isNotEmpty) {
      for (final ReportDataColumnView c in table.columns) {
        if (c.name.toLowerCase() == requested.toLowerCase()) {
          return c.name;
        }
      }
    }
    for (final String name in const <String>[
      'iso_a2',
      'iso_a3',
      'adm0_a3',
      'code',
      'country',
      'region',
    ]) {
      for (final ReportDataColumnView c in table.columns) {
        if (c.name.toLowerCase() == name) {
          return c.name;
        }
      }
    }
    for (final ReportDataColumnView c in table.columns) {
      if (c.type == ReportDataType.text) {
        return c.name;
      }
    }
    return null;
  }

  void _wireRegionColor(
    ReportChartElement e,
    ReportDataTableView? table,
    String row,
    String keyColumn,
  ) {
    if ((e.regionColor ?? '').trim().isNotEmpty || table == null) {
      return;
    }
    for (final String name in const <String>[
      'color',
      'colour',
      'fill',
      'regioncolor',
    ]) {
      for (final ReportDataColumnView column in table.columns) {
        final String lower = column.name.toLowerCase();
        if (lower == name && lower != keyColumn.toLowerCase()) {
          e.regionColor = '$row.${column.name}';
          return;
        }
      }
    }
  }

  String? _measureColumn(ReportDataTableView? table, String? keyColumn) {
    if (table == null) {
      return null;
    }
    for (final ReportDataColumnView c in table.columns) {
      if (c.type == ReportDataType.number &&
          c.name.toLowerCase() != keyColumn?.toLowerCase()) {
        return c.name;
      }
    }
    return null;
  }

  bool _isPlaceholderCategory(String category) {
    return category.isEmpty ||
        RegExp(
          r'^(Row|item|row)\.category$',
          caseSensitive: false,
        ).hasMatch(category);
  }

  bool _isPlaceholderValue(String value) {
    return value.trim().isEmpty ||
        RegExp(
          r'^(Row|item|row)\.(total|value\d*)$',
          caseSensitive: false,
        ).hasMatch(value.trim());
  }

  bool _missingColumn(String expression, ReportDataTableView? table) {
    final String text = expression.trim();
    final int dot = text.lastIndexOf('.');
    if (dot <= 0 || dot == text.length - 1 || text.contains('(')) {
      return false;
    }
    final String head = text.substring(0, dot);
    if (head != 'item' && head != 'Row' && head != 'row') {
      return false;
    }
    return !_namesTableColumn(text, table);
  }

  bool _namesTableColumn(String expression, ReportDataTableView? table) {
    if (table == null) {
      return false;
    }
    final int dot = expression.trim().lastIndexOf('.');
    if (dot < 0 || dot == expression.trim().length - 1) {
      return false;
    }
    final String name = expression.trim().substring(dot + 1);
    for (final ReportDataColumnView c in table.columns) {
      if (c.name.toLowerCase() == name.toLowerCase()) {
        return true;
      }
    }
    return false;
  }

  ReportImageElement? insertImage(String name) {
    final Uint8List? bytes = images[name];
    if (bytes == null) {
      return null;
    }
    const double side = 40 * 72 / 25.4;
    final ImageSize? size = ImageFit.readSize(bytes);
    final double aspect = size == null ? 1 : size.widthPx / size.heightPx;
    final double w = aspect >= 1 ? side : side * aspect;
    final double h = aspect >= 1 ? side / aspect : side;
    final ReportBandKind kind = _insertionBand();
    final ReportTemplate t = _template;
    final double left = t.mirrored
        ? t.pageWidth - t.margins.right - w
        : t.margins.left;
    final ReportElement? e = addElement(
      ReportDesignTool.image,
      kind,
      ReportRect(left, _bandBottom(kind), w, h),
    );
    if (e is! ReportImageElement) {
      return null;
    }
    e.source = name;
    _changed();
    return e;
  }

  /// Asks [imagePicker] for a file and embeds it ([addImage]); returns the
  /// new key, or null when cancelled, unsupported, or there is no picker.
  Future<String?> importImage({bool assignToSelection = false}) async {
    final ReportImagePicker? picker = imagePicker;
    if (picker == null) {
      return null;
    }
    final ({String name, Uint8List bytes})? file = await picker();
    if (file == null || _disposed) {
      return null;
    }
    return addImage(
      file.name,
      file.bytes,
      assignToSelection: assignToSelection,
    );
  }

  static String _imageInfo(Uint8List bytes) {
    final ImageSize? size = ImageFit.readSize(bytes);
    final String type = ReportImageFormat.sniff(bytes) == ReportImageFormat.jpeg
        ? 'JPEG'
        : 'PNG';
    final String kb = _byteSize(bytes.length);
    return size == null
        ? '$type, $kb'
        : '$type ${size.widthPx}×${size.heightPx}, $kb';
  }

  List<ReportProperty> _imageProps() {
    const String g = 'Images';
    final List<String> names = imageNames;
    final List<ReportProperty> out = <ReportProperty>[
      if (imagePicker != null)
        ReportProperty(
          key: 'image+',
          label: names.isEmpty ? 'No embedded images' : 'Embedded images',
          kind: ReportPropertyKind.action,
          value: 'Import image…',
          group: g,
        ),
    ];
    for (int i = 0; i < names.length; i++) {
      final String name = names[i];
      final String group = '$name · ${_imageInfo(images[name]!)}';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'img.$i.name',
          label: 'Name',
          kind: ReportPropertyKind.text,
          value: name,
          hint: 'Letters, digits, _ and -; used as <Image source="…">',
          group: group,
        ),
        if (imagePicker != null)
          ReportProperty(
            key: 'img.$i.replace',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Replace image…',
            group: group,
          ),
        ReportProperty(
          key: 'img.$i.insert',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Insert into report',
          group: group,
        ),
        ReportProperty(
          key: 'img.$i.remove',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Remove',
          group: group,
        ),
      ]);
    }
    return out;
  }

  /// Handles the image keys of [setProperty]; returns whether [key] was one.
  bool _setImageProperty(String key, String value) {
    if (key == 'image+' || key == 'source.import') {
      unawaited(importImage(assignToSelection: key == 'source.import'));
      return true;
    }
    if (key == 'source.replace') {
      final ReportElement? e = primary;
      if (e is ReportImageElement) {
        unawaited(importReplacement(e.source.trim()));
      }
      return true;
    }
    final RegExpMatch? m = RegExp(
      r'^img\.(\d+)\.(name|replace|insert|remove)$',
    ).firstMatch(key);
    if (m == null) {
      return false;
    }
    final List<String> names = imageNames;
    final int i = int.parse(m.group(1)!);
    if (i >= names.length) {
      return true;
    }
    switch (m.group(2)) {
      case 'name':
        renameImage(names[i], value);
      case 'replace':
        unawaited(importReplacement(names[i]));
      case 'insert':
        insertImage(names[i]);
      case 'remove':
        removeImage(names[i]);
    }
    return true;
  }

  // ------------------------------------------------------------ names

  bool _rename(ReportElement e, String requested) {
    if (selectedElements.length > 1) {
      _notice = 'Select a single element to rename it';
      return false;
    }
    if (isInherited(e)) {
      _notice = 'Elements of the base report cannot be renamed';
      return false;
    }
    final String name = requested.isEmpty
        ? _template.uniqueElementName(e.namePrefix, except: e)
        : requested;
    if (name == e.name) {
      return false;
    }
    if (!ReportTemplate.isValidElementName(name)) {
      _notice =
          '"$name" is not a valid name: start with a letter or _, then use '
          'letters, digits or _';
      return false;
    }
    final (ReportBand, ReportElement)? other = _template.elementNamed(name);
    if (other != null && !identical(other.$2, e)) {
      _notice = 'Another element is already named "${other.$2.name}"';
      return false;
    }
    e.name = name;
    return true;
  }

  // ------------------------------------------------------------ data

  static final RegExp _isoDate = RegExp(
    r'^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$',
  );

  static final RegExp _cellKey = RegExp(r'^cell\.(\d+)\.(\d+)$');

  static const String _identChar = r'\w\u00C0-\uFFFF';

  /// Copy of [data] with ISO date strings turned back into dates (JSON
  /// stores dates as text).
  static Map<String, Object?> _revive(Map<String, Object?> data) {
    Object? walk(Object? v) => switch (v) {
      final Map<String, Object?> m => <String, Object?>{
        for (final MapEntry<String, Object?> e in m.entries)
          e.key: walk(e.value),
      },
      final Uint8List bytes => bytes,
      final List<Object?> l => <Object?>[for (final Object? x in l) walk(x)],
      final String s when _isoDate.hasMatch(s) => DateTime.tryParse(s) ?? s,
      _ => v,
    };
    final Object? out = walk(data);
    return out is Map<String, Object?> ? out : <String, Object?>{};
  }

  /// Design-time data saved in the report package (`data/sample.json`);
  /// null while the explorer shows data inferred from the layout. Editing
  /// a cell, row, or column in the explorer creates it.
  Map<String, Object?>? get sampleData => _sample;

  /// Whether the report carries its own [sampleData].
  bool get hasSampleData => _sample != null;

  /// Replaces [sampleData] (null discards it and returns to inferred
  /// data). Undoable.
  void setSampleData(Map<String, Object?>? data) {
    _mutate(() {
      _sample = data == null ? null : _revive(data);
      return true;
    });
  }

  /// Tables of the data explorer: the fields table first, then every data
  /// set declared in the schema, bound in the layout, or present in
  /// [mockData].
  List<ReportDataTableView> get dataTables {
    final String key = '$_revision|$_dataRevision|$mockRows';
    final List<ReportDataTableView>? cached = _dataViews;
    if (cached != null && key == _dataViewsKey) {
      return cached;
    }
    _dataViewsKey = key;
    return _dataViews = _viewsOf(mockData);
  }

  List<ReportDataTableView>? _outline;
  String _outlineKey = '';

  /// [dataTables] with only the first rows of each table, for a list of the
  /// fields that stays quick with a lot of data.
  List<ReportDataTableView> get dataOutline {
    final String key = '$_revision|$_dataRevision|$mockRows';
    final List<ReportDataTableView>? cached = _outline;
    // Dragging changes the report at each step, but not its data.
    if (cached != null && (key == _outlineKey || _gestureBase != null)) {
      return cached;
    }
    Object? few(Object? v) => switch (v) {
      final Map<String, Object?> m => <String, Object?>{
        for (final MapEntry<String, Object?> e in m.entries)
          e.key: few(e.value),
      },
      final Uint8List bytes => bytes,
      final List<Object?> l => l.take(20).map(few).toList(),
      _ => v,
    };
    _outlineKey = key;
    final List<ReportDataTableView> views = _viewsOf(
      few(mockData)! as Map<String, Object?>,
      nested: true,
    );
    if (_mockOverride != null || _sample != null) {
      return _outline = views;
    }
    // Made-up rows have the fields of every table.
    return _outline = <ReportDataTableView>[
      for (final ReportDataTableView t in views)
        !t.isFields && t.columns.any((ReportDataColumnView c) => c.inSchema)
            ? ReportDataTableView(
                name: t.name,
                columns: <ReportDataColumnView>[
                  for (final ReportDataColumnView c in t.columns)
                    if (c.inSchema) c,
                ],
                rows: const <List<ReportValue>>[],
                description: t.description,
                inSchema: true,
              )
            : t,
    ];
  }

  /// With [nested], also the lists inside rows (`orders.lines`), with the
  /// rows of every list.
  List<ReportDataTableView> _viewsOf(
    Map<String, Object?> raw, {
    bool nested = false,
  }) {
    ReportRecord prepared;
    try {
      prepared = engine.prepare(raw);
    } on Object {
      prepared = ReportRecord.empty;
    }
    final ReportDataSchema schema = _template.dataSchema;
    final List<String> names = <String>[];
    void add(String name) {
      final String p = ReportData.normalizePath(name);
      if (p.isNotEmpty &&
          !names.any((String n) => n.toLowerCase() == p.toLowerCase())) {
        names.add(p);
      }
    }

    for (final ReportDataTable t in schema.tables) {
      add(t.name);
    }
    ReportMockData.datasets(_template).forEach(add);
    _listPaths(raw, '', add, nested: nested);
    if (nested) {
      // Each list goes after the one it is inside of.
      final List<String> all = <String>[...names];
      bool inside(String n, String o) =>
          n.toLowerCase().startsWith('${o.toLowerCase()}.');
      names.clear();
      void put(String name) {
        if (!names.contains(name)) {
          names.add(name);
          all.where((String n) => inside(n, name)).forEach(put);
        }
      }

      all
          .where((String n) => !all.any((String o) => inside(n, o)))
          .forEach(put);
    } else {
      final List<String> all = <String>[...names];
      names.removeWhere(
        (String n) =>
            // The query of a list has to be somewhere to be edited.
            !isQueryTable(n) &&
            all.any(
              (String o) => n.toLowerCase().startsWith('${o.toLowerCase()}.'),
            ),
      );
    }
    return <ReportDataTableView>[
      _fieldsView(prepared, schema, names),
      for (final String n in names) _tableView(n, prepared, schema),
    ];
  }

  static void _listPaths(
    Map<String, Object?> m,
    String prefix,
    void Function(String) add, {
    bool nested = false,
  }) {
    for (final MapEntry<String, Object?> e in m.entries) {
      final String path = prefix.isEmpty ? e.key : '$prefix.${e.key}';
      final Object? v = e.value;
      if (v is List<Object?> &&
          (v.isEmpty || v.every((Object? x) => x is Map<String, Object?>))) {
        if (v is Uint8List) {
          continue;
        }
        add(path);
        if (nested) {
          for (final Object? row in v) {
            _listPaths(row! as Map<String, Object?>, path, (String inner) {
              // Records inside rows are not tables.
              add(inner);
            }, nested: true);
          }
        }
      } else if (v is Map<String, Object?>) {
        _listPaths(v, path, add, nested: nested);
      }
    }
  }

  static ReportValue? _valueAt(ReportRecord root, String path) {
    ReportValue? at = root;
    for (final String s in ReportData.normalizePath(path).split('.')) {
      if (at is ReportList) {
        // Of a list inside rows, those of every row.
        final List<ReportValue> all = <ReportValue>[];
        for (final ReportValue row in at.items) {
          final ReportValue? v = row is ReportRecord ? row.field(s) : null;
          if (v is ReportList) {
            all.addAll(v.items);
          } else if (v != null) {
            all.add(v);
          }
        }
        at = ReportList(all);
        continue;
      }
      if (at is! ReportRecord) {
        return null;
      }
      at = at.field(s);
    }
    return at;
  }

  static String? _expressionError(String? source) {
    if (source == null || source.trim().isEmpty) {
      return null;
    }
    try {
      ReportExpression.parse(source);
      return null;
    } on ReportExpressionException catch (e) {
      return e.message;
    }
  }

  ReportDataTableView _tableView(
    String name,
    ReportRecord prepared,
    ReportDataSchema schema,
  ) {
    final ReportDataTable? table = schema.table(name);
    final ReportValue? at = _valueAt(prepared, name);
    final List<ReportRecord> rows = <ReportRecord>[
      if (at is ReportList)
        for (final ReportValue v in at.items)
          if (v is ReportRecord) v,
    ];
    final List<ReportDataColumnView> columns = <ReportDataColumnView>[];
    final Set<String> seen = <String>{};
    for (final ReportDataColumn c in table?.columns ?? <ReportDataColumn>[]) {
      seen.add(c.name.toLowerCase());
      columns.add(
        ReportDataColumnView(
          name: c.name,
          type: c.type,
          expression: c.isCalculated ? c.expression : null,
          format: c.format,
          description: c.description,
          inSchema: true,
          error: _expressionError(c.expression),
        ),
      );
    }
    final Iterable<ReportRecord> sample = rows.take(500);
    for (final ReportRecord r in sample) {
      for (final String k in r.fields.keys) {
        if (seen.add(k.toLowerCase())) {
          columns.add(
            ReportDataColumnView(
              name: k,
              type: ReportDataType.infer(<Object?>[
                for (final ReportRecord x in sample) x.field(k)?.toDart(),
              ]),
            ),
          );
        }
      }
    }
    return ReportDataTableView(
      name: name,
      columns: columns,
      rows: <List<ReportValue>>[
        for (final ReportRecord r in rows)
          <ReportValue>[
            for (final ReportDataColumnView c in columns)
              r.field(c.name) ?? ReportNull.instance,
          ],
      ],
      description: (table?.description ?? '').isNotEmpty
          ? table!.description
          : shapeKeyForTable(name) == null
          ? ''
          : 'Attributes of the map file',
      inSchema: table != null,
    );
  }

  ReportDataTableView _fieldsView(
    ReportRecord prepared,
    ReportDataSchema schema,
    List<String> tables,
  ) {
    final Set<String> skip = <String>{
      for (final String t in tables) t.toLowerCase(),
    };
    final List<String> paths = <String>[];
    void walk(ReportRecord r, String prefix) {
      for (final MapEntry<String, ReportValue> e in r.fields.entries) {
        final String path = prefix.isEmpty ? e.key : '$prefix.${e.key}';
        if (skip.contains(path.toLowerCase())) {
          continue;
        }
        final ReportValue v = e.value;
        if (v is ReportRecord && v.fields.isNotEmpty) {
          walk(v, path);
        } else {
          paths.add(path);
        }
      }
    }

    walk(prepared, '');
    for (final ReportDataField f in schema.fields) {
      final String p = ReportData.normalizePath(f.name);
      if (!paths.any((String x) => x.toLowerCase() == p.toLowerCase())) {
        paths.add(p);
      }
    }
    _fieldPaths = paths;
    ReportDataType typeOf(String p, ReportValue? v) =>
        schema.field(p)?.type ?? ReportDataType.infer(<Object?>[v?.toDart()]);
    return ReportDataTableView(
      name: '',
      columns: const <ReportDataColumnView>[
        ReportDataColumnView(name: 'Field', type: ReportDataType.text),
        ReportDataColumnView(name: 'Value', type: ReportDataType.text),
        ReportDataColumnView(name: 'Type', type: ReportDataType.text),
      ],
      rows: <List<ReportValue>>[
        for (final String p in paths)
          <ReportValue>[
            ReportText(p),
            _valueAt(prepared, p) ?? ReportNull.instance,
            ReportText(typeOf(p, _valueAt(prepared, p)).name),
          ],
      ],
      inSchema: schema.fields.isNotEmpty,
    );
  }

  ReportDataTableView? _view(String name) {
    final String key = ReportData.normalizePath(name).toLowerCase();
    for (final ReportDataTableView t in dataTables) {
      if (t.name.toLowerCase() == key) {
        return t;
      }
    }
    return null;
  }

  /// Table shown by the explorer: the one picked with [selectDataTable],
  /// else the first data set, else the fields table.
  ReportDataTableView get dataTable {
    final List<ReportDataTableView> tables = dataTables;
    final String? want = _dataTable;
    ReportDataTableView? out = want == null ? null : _view(want);
    out ??= tables.length > 1 ? tables[1] : tables.first;
    if (_dataRow >= out.rows.length) {
      _dataRow = out.rows.length - 1;
    }
    if (_dataColumn >= out.columns.length) {
      _dataColumn = out.columns.length - 1;
    }
    return out;
  }

  /// Selected row of [dataTable] (-1 for none).
  int get dataRow {
    dataTable;
    return _dataRow;
  }

  /// Selected column of [dataTable] (-1 for none).
  int get dataColumn {
    dataTable;
    return _dataColumn;
  }

  /// Shows table [name] in the explorer ('' for the fields table).
  void selectDataTable(String name) {
    _endEdits();
    _dataTable = ReportData.normalizePath(name);
    _dataRow = -1;
    _dataColumn = -1;
    notifyListeners();
  }

  /// Selects a cell of [dataTable]; a [row] of -1 selects the whole
  /// [column] (its properties show in the inspector), a [column] of -1 the
  /// whole row.
  void selectDataCell(int row, int column) {
    _endEdits();
    final ReportDataTableView t = dataTable;
    _dataTable = t.name;
    _dataRow = row.clamp(-1, t.rows.length - 1);
    _dataColumn = column.clamp(-1, t.columns.length - 1);
    notifyListeners();
  }

  /// Whether the explorer can edit data (false while [hasHostData]).
  bool get dataEditable => !hasHostData;

  /// Text of [value] for editing (no display format).
  String _sharedCell(ReportDataTableView t, int column) {
    if (t.rows.isEmpty || column < 0 || column >= t.columns.length) {
      return '';
    }
    final String first = dataCellText(t.rows.first[column]);
    for (final List<ReportValue> row in t.rows.skip(1)) {
      if (dataCellText(row[column]) != first) {
        return '';
      }
    }
    return first;
  }

  static String dataCellText(ReportValue value) => switch (value) {
    ReportNull() => '',
    ReportList(:final List<ReportValue> items) => '[${items.length} items]',
    ReportRecord(:final Map<String, ReportValue> fields) =>
      '{${fields.length} fields}',
    ReportBinary(:final Uint8List bytes) => '${_byteSize(bytes.length)} data',
    _ => value.displayText,
  };

  ReportFormatter? _formatter;
  ReportFormatDefaults? _formatterDefaults;

  /// Text of [value] in [column] as the grid shows it (column format
  /// applied).
  String dataCellDisplay(ReportDataColumnView column, ReportValue value) {
    final String? format = column.format?.trim();
    if (format == null || format.isEmpty || value is ReportNull) {
      return dataCellText(value);
    }
    if (_formatter == null ||
        !identical(_formatterDefaults, _template.formats)) {
      _formatterDefaults = _template.formats;
      _formatter = ReportFormatter(defaults: _template.formats);
    }
    try {
      return _formatter!.format(value, format);
    } on Object {
      return dataCellText(value);
    }
  }

  /// Whether cell ([row], [column]) of [dataTable] can be typed into:
  /// stored columns of editable data, and the Value column of the fields.
  bool canEditDataCell(int row, int column) {
    final ReportDataTableView t = dataTable;
    if (hasHostData ||
        isQueryTable(t.name) ||
        row < 0 ||
        row >= t.rows.length ||
        column < 0 ||
        column >= t.columns.length) {
      return false;
    }
    final ReportValue v = t.rows[row][column];
    if (v is ReportList || v is ReportRecord || v is ReportBinary) {
      return false;
    }
    return t.isFields ? column == 1 : !t.columns[column].isCalculated;
  }

  /// Cell of [dataTable] being edited, if any.
  ({int row, int column})? get editingDataCell {
    final RegExpMatch? m = _cellKey.firstMatch(editingProperty ?? '');
    return m == null
        ? null
        : (row: int.parse(m.group(1)!), column: int.parse(m.group(2)!));
  }

  /// Starts editing a cell of [dataTable] with its current text, or with
  /// [initial] (the first typed character). Returns whether it started.
  bool beginCellEdit(int row, int column, {String? initial}) {
    _endEdits();
    if (!canEditDataCell(row, column)) {
      return false;
    }
    final ReportDataTableView t = dataTable;
    _dataTable = t.name;
    _dataRow = row;
    _dataColumn = column;
    editingProperty = 'cell.$row.$column';
    propertyEditor.begin(initial ?? dataCellText(t.rows[row][column]));
    if (initial == null) {
      propertyEditor.selectAll();
    }
    notifyListeners();
    return true;
  }

  bool _blockedByQuery(String table) {
    if (!isQueryTable(table)) {
      return false;
    }
    _notice = 'Rows come from the SQL query';
    notifyListeners();
    return true;
  }

  bool _blockedByHost() {
    if (!hasHostData) {
      return false;
    }
    _notice = 'The preview data comes from the host app and is read-only';
    notifyListeners();
    return true;
  }

  /// Runs [edit] on a copy of [mockData] and keeps the result as
  /// [sampleData], as one undo step. The old map is never mutated, so undo
  /// restores the same object.
  bool _editSample(bool Function(ReportData data) edit) {
    if (_blockedByHost()) {
      return false;
    }
    final _Snapshot before = _snapshot();
    final ReportData next = ReportData(ReportData.copyMap(mockData));
    if (!edit(next)) {
      notifyListeners();
      return false;
    }
    // Rows of a database are not to be saved inside the report.
    for (final ReportDataTable t in _template.dataSchema.tables) {
      if (t.isQuery) {
        next.remove(t.name);
      }
    }
    _sample = next.values;
    _push(before);
    _changed();
    return true;
  }

  static (bool, Object?) _parseValue(String text, ReportDataType type) {
    final String s = text.trim();
    if (s.isEmpty) {
      return (true, null);
    }
    switch (type) {
      case ReportDataType.text:
        return (true, text);
      case ReportDataType.number:
        final num? n = ReportDataType.parseNumber(s);
        return (n != null, n);
      case ReportDataType.boolean:
        final bool? b = ReportDataType.parseBool(s);
        return (b != null, b);
      case ReportDataType.date:
        final DateTime? d = DateTime.tryParse(s);
        return (d != null, d);
    }
  }

  static String? _rawKey(Map<String, Object?> row, String name) {
    if (row.containsKey(name)) {
      return name;
    }
    final String lower = name.toLowerCase();
    for (final String k in row.keys) {
      if (k.toLowerCase() == lower) {
        return k;
      }
    }
    return null;
  }

  /// The list at [path] in [data], created when missing.
  static List<Object?> _rawList(ReportData data, String path) {
    final Object? at = data.get(path);
    if (at is List<Object?>) {
      return at;
    }
    final List<Object?> created = <Object?>[];
    data.set(path, created);
    return created;
  }

  /// Positions of the records in [list] (explorer rows skip other items).
  static List<int> _recordPositions(List<Object?> list) => <int>[
    for (int i = 0; i < list.length; i++)
      if (list[i] is Map<String, Object?>) i,
  ];

  ReportDataTableView? _tableFor(String? table) {
    final ReportDataTableView t = table == null
        ? dataTable
        : (_view(table) ??
              ReportDataTableView(
                name: ReportData.normalizePath(table),
                columns: const <ReportDataColumnView>[],
                rows: const <List<ReportValue>>[],
              ));
    return t.isFields ? null : t;
  }

  /// Sets cell ([row], [column]) of [table] (default: [dataTable]) from
  /// [text], parsed by the column type; empty text clears it. Returns
  /// whether it changed. Undoable.
  bool setDataCell(int row, int column, String text, {String? table}) {
    final ReportDataTableView t = table == null
        ? dataTable
        : (_view(table) ?? dataTable);
    if (row < 0 ||
        row >= t.rows.length ||
        column < 0 ||
        column >= t.columns.length) {
      return false;
    }
    if (t.isFields) {
      return column == 1 && row < _fieldPaths.length
          ? setDataField(_fieldPaths[row], text)
          : false;
    }
    final ReportDataColumnView col = t.columns[column];
    if (col.isCalculated) {
      _notice = '"${col.name}" is calculated: edit its formula instead';
      notifyListeners();
      return false;
    }
    final (bool ok, Object? value) = _parseValue(text, col.type);
    if (!ok) {
      _notice = '"${text.trim()}" is not a valid ${col.type.name}';
      notifyListeners();
      return false;
    }
    return _editSample((ReportData d) {
      final List<Map<String, Object?>> rows = d.rows(t.name);
      if (row >= rows.length) {
        return false;
      }
      final Map<String, Object?> r = rows[row];
      final String key = _rawKey(r, col.name) ?? col.name;
      if (r.containsKey(key) && r[key] == value) {
        return false;
      }
      r[key] = value;
      _writeShapeCell(t.name, row, col.name, value);
      return true;
    });
  }

  /// Inserts an empty row into [table] (default: [dataTable]) at [at]
  /// (default: after the selected row, else at the end) and selects it.
  /// Undoable.
  bool addDataRow({int? at, String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null || _blockedByQuery(t.name)) {
      return false;
    }
    if (shapeKeyForTable(t.name) != null) {
      _notice = 'Rows come from the map file';
      notifyListeners();
      return false;
    }
    return _editSample((ReportData d) {
      final List<Object?> list = _rawList(d, t.name);
      final List<int> positions = _recordPositions(list);
      final int want = at ?? (_dataRow >= 0 ? _dataRow + 1 : positions.length);
      final int index = want.clamp(0, positions.length);
      final int insertAt = index < positions.length
          ? positions[index]
          : list.length;
      list.insert(insertAt, <String, Object?>{
        for (final ReportDataColumnView c in t.columns)
          if (!c.isCalculated) c.name: null,
      });
      _dataTable = t.name;
      _dataRow = index;
      return true;
    });
  }

  /// Deletes [rows] (explorer indices) from [table] (default: [dataTable]).
  /// Undoable.
  bool removeDataRows(Iterable<int> rows, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null || _blockedByQuery(t.name)) {
      return false;
    }
    if (shapeKeyForTable(t.name) != null) {
      _notice = 'Rows come from the map file';
      notifyListeners();
      return false;
    }
    final List<int> order = rows.toSet().toList()..sort();
    return _editSample((ReportData d) {
      final Object? at = d.get(t.name);
      if (at is! List<Object?>) {
        return false;
      }
      final List<int> positions = _recordPositions(at);
      var any = false;
      for (final int k in order.reversed) {
        if (k >= 0 && k < positions.length) {
          at.removeAt(positions[k]);
          any = true;
        }
      }
      return any;
    });
  }

  /// The schema table of [view], created when missing and completed with
  /// the columns found only in the data (with their inferred types), so the
  /// explorer keeps its column order once the structure is edited.
  ReportDataTable _schemaTable(ReportDataTableView view) {
    final ReportDataSchema schema = _template.dataSchema;
    ReportDataTable? t = schema.table(view.name);
    if (t == null) {
      t = ReportDataTable(name: view.name);
      schema.tables.add(t);
    }
    for (final ReportDataColumnView c in view.columns) {
      if (t.column(c.name) == null) {
        t.columns.add(
          ReportDataColumn(
            name: c.name,
            type: c.type,
            expression: c.expression,
            format: c.format,
            description: c.description,
          ),
        );
      }
    }
    return t;
  }

  /// Runs [edit] as one undo step: on the sample data when it is editable
  /// (also materializing inferred data), else on the template only.
  bool _editStructure(bool Function(ReportData? data) edit) {
    if (hasHostData) {
      var changed = false;
      _mutate(() => changed = edit(null));
      return changed;
    }
    return _editSample(edit);
  }

  String _freeName(Iterable<String> taken, String base) {
    final Set<String> used = <String>{
      for (final String t in taken) t.toLowerCase(),
    };
    for (int i = 1; ; i++) {
      final String candidate = '$base$i';
      if (!used.contains(candidate.toLowerCase())) {
        return candidate;
      }
    }
  }

  bool _rejectName(String name, Iterable<String> taken, String what) {
    if (!ReportData.isValidName(name)) {
      _notice =
          '"$name" is not a valid $what name: start with a letter or _, '
          'then use letters, digits or _';
      notifyListeners();
      return true;
    }
    if (taken.any((String t) => t.toLowerCase() == name.toLowerCase())) {
      _notice = 'A $what named "$name" already exists';
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Adds a column to [table] (default: [dataTable]): stored (empty in
  /// every row) or, with an [expression], calculated per row. Selects it
  /// and returns its name; null when [name] is invalid or taken. Undoable.
  String? addDataColumn({
    String? name,
    ReportDataType type = ReportDataType.text,
    String? expression,
    String? table,
  }) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return null;
    }
    final bool calculated = expression != null && expression.trim().isNotEmpty;
    final Iterable<String> taken = t.columns.map(
      (ReportDataColumnView c) => c.name,
    );
    final String n =
        name?.trim() ?? _freeName(taken, calculated ? 'calc' : 'column');
    if (_rejectName(n, taken, 'column')) {
      return null;
    }
    final bool done = _editStructure((ReportData? d) {
      _schemaTable(t).columns.add(
        ReportDataColumn(
          name: n,
          type: type,
          expression: calculated ? expression.trim() : null,
        ),
      );
      if (d != null && !calculated) {
        _rawList(d, t.name);
        for (final Map<String, Object?> r in d.rows(t.name)) {
          r[n] = null;
        }
      }
      return true;
    });
    if (!done) {
      return null;
    }
    _dataTable = t.name;
    _dataRow = -1;
    _dataColumn = t.columns.length;
    notifyListeners();
    return n;
  }

  /// Adds a stored column and writes [value] into every row. Selects it
  /// and returns its name; null when [name] is invalid or taken. Undoable.
  String? addConstantColumn({
    String? name,
    String value = '',
    ReportDataType type = ReportDataType.text,
    String? table,
  }) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return null;
    }
    final Iterable<String> taken = t.columns.map(
      (ReportDataColumnView c) => c.name,
    );
    final String n = name?.trim() ?? _freeName(taken, 'constant');
    if (_rejectName(n, taken, 'column')) {
      return null;
    }
    final (bool ok, Object? parsed) = _parseValue(value, type);
    if (!ok) {
      _notice = '"${value.trim()}" is not a valid ${type.name}';
      notifyListeners();
      return null;
    }
    final bool done = _editStructure((ReportData? d) {
      _schemaTable(t).columns.add(ReportDataColumn(name: n, type: type));
      if (d != null) {
        _rawList(d, t.name);
        for (final Map<String, Object?> r in d.rows(t.name)) {
          r[n] = parsed;
        }
      }
      _writeShapeColumn(t.name, n, parsed);
      return true;
    });
    if (!done) {
      return null;
    }
    _dataTable = t.name;
    _dataRow = -1;
    _dataColumn = t.columns.length;
    beginPropertyEdit('data.col.fill');
    return n;
  }

  /// Writes [text] into every row of column [name]. A shape attribute is
  /// written back into the map file as well. Undoable.
  bool fillDataColumn(String name, String text, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return false;
    }
    final ReportDataColumnView? col = _columnView(t, name);
    if (col == null || col.isCalculated) {
      return false;
    }
    final (bool ok, Object? value) = _parseValue(text, col.type);
    if (!ok) {
      _notice = '"${text.trim()}" is not a valid ${col.type.name}';
      notifyListeners();
      return false;
    }
    return _editSample((ReportData d) {
      final List<Map<String, Object?>> rows = d.rows(t.name);
      var changed = false;
      for (final Map<String, Object?> r in rows) {
        final String key = _rawKey(r, col.name) ?? col.name;
        if (r[key] != value) {
          r[key] = value;
          changed = true;
        }
      }
      if (!changed && rows.isNotEmpty) {
        return false;
      }
      _writeShapeColumn(t.name, col.name, value);
      return true;
    });
  }

  ReportDataColumnView? _columnView(ReportDataTableView t, String name) {
    final String want = name.trim().toLowerCase();
    for (final ReportDataColumnView c in t.columns) {
      if (c.name.toLowerCase() == want) {
        return c;
      }
    }
    return null;
  }

  /// Removes column [name] from [table] (default: [dataTable]): from the
  /// schema and from every row. Undoable.
  bool removeDataColumn(String name, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null ||
        !t.columns.any(
          (ReportDataColumnView c) =>
              c.name.toLowerCase() == name.toLowerCase(),
        )) {
      return false;
    }
    final bool done = _editStructure((ReportData? d) {
      final ReportDataTable? st = _template.dataSchema.table(t.name);
      st?.columns.removeWhere(
        (ReportDataColumn c) => c.name.toLowerCase() == name.toLowerCase(),
      );
      if (d != null) {
        for (final Map<String, Object?> r in d.rows(t.name)) {
          final String? key = _rawKey(r, name);
          if (key != null) {
            r.remove(key);
          }
        }
      }
      return true;
    });
    if (done) {
      _dataColumn = -1;
      notifyListeners();
    }
    return done;
  }

  /// Renames column [from] of [table] (default: [dataTable]) to [to] in the
  /// schema and every row, and rewrites the layout's bindings
  /// (`item.from`, `items.from`). Undoable.
  bool renameDataColumn(String from, String to, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    final String n = to.trim();
    if (t == null || n == from) {
      return false;
    }
    if (_blockedByHost()) {
      return false;
    }
    final Iterable<String> taken = <String>[
      for (final ReportDataColumnView c in t.columns)
        if (c.name.toLowerCase() != from.toLowerCase()) c.name,
    ];
    if (_rejectName(n, taken, 'column')) {
      return false;
    }
    return _editSample((ReportData d) {
      final ReportDataTable st = _schemaTable(t);
      st.column(from)?.name = n;
      final Object? at = d.get(t.name);
      if (at is List<Object?>) {
        for (int i = 0; i < at.length; i++) {
          final Object? r = at[i];
          if (r is Map<String, Object?>) {
            final String? key = _rawKey(r, from);
            if (key != null) {
              at[i] = <String, Object?>{
                for (final MapEntry<String, Object?> e in r.entries)
                  (e.key == key ? n : e.key): e.value,
              };
            }
          }
        }
      }
      _rewriteColumn(t.name, from, n);
      return true;
    });
  }

  /// Sets the type of column [name] of [table] (default: [dataTable]) and
  /// converts its stored values. Undoable.
  bool setDataColumnType(String name, ReportDataType type, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return false;
    }
    return _editStructure((ReportData? d) {
      final ReportDataColumn? c = _schemaTable(t).column(name);
      if (c == null || c.type == type) {
        return false;
      }
      c.type = type;
      if (d != null && !c.isCalculated) {
        for (final Map<String, Object?> r in d.rows(t.name)) {
          final String? key = _rawKey(r, name);
          if (key != null) {
            r[key] = type.coerce(r[key]);
          }
        }
      }
      return true;
    });
  }

  /// Sets the formula of column [name] of [table] (default: [dataTable]);
  /// empty makes it a stored column. Undoable.
  bool setDataColumnExpression(
    String name,
    String expression, {
    String? table,
  }) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return false;
    }
    var changed = false;
    _mutate(() {
      final ReportDataColumn? c = _schemaTable(t).column(name);
      final String? next = expression.trim().isEmpty ? null : expression.trim();
      if (c == null || c.expression == next) {
        return false;
      }
      c.expression = next;
      return changed = true;
    });
    return changed;
  }

  bool _setSchemaColumn(
    String name,
    String? table,
    bool Function(ReportDataColumn c) edit,
  ) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return false;
    }
    var changed = false;
    _mutate(() {
      final ReportDataColumn? c = _schemaTable(t).column(name);
      return changed = c != null && edit(c);
    });
    return changed;
  }

  /// Sets the display format of column [name] (`n2`, `date:dd/MM/yyyy`).
  /// Undoable.
  bool setDataColumnFormat(String name, String format, {String? table}) =>
      _setSchemaColumn(name, table, (ReportDataColumn c) {
        final String? next = _opt(format);
        if (c.format == next) {
          return false;
        }
        c.format = next;
        return true;
      });

  /// Sets the description of column [name]. Undoable.
  bool setDataColumnDescription(
    String name,
    String description, {
    String? table,
  }) => _setSchemaColumn(name, table, (ReportDataColumn c) {
    if (c.description == description.trim()) {
      return false;
    }
    c.description = description.trim();
    return true;
  });

  /// Sets the description of [table] (default: [dataTable]). Undoable.
  bool setDataTableDescription(String description, {String? table}) {
    final ReportDataTableView? t = _tableFor(table);
    if (t == null) {
      return false;
    }
    var changed = false;
    _mutate(() {
      final ReportDataTable st = _schemaTable(t);
      if (st.description == description.trim()) {
        return false;
      }
      st.description = description.trim();
      return changed = true;
    });
    return changed;
  }

  bool _rejectPath(String path, String what, {bool inRows = false}) {
    if (!ReportData.isValidPath(path)) {
      _notice =
          '"$path" is not a valid $what name: use letters, digits or _, '
          'with dots between levels (customer.name)';
      notifyListeners();
      return true;
    }
    final List<String> segs = path.split('.');
    for (int i = 1; i <= segs.length; i++) {
      final String prefix = segs.take(i).join('.');
      final Object? v = ReportData.valueAt(mockData, prefix);
      final bool last = i == segs.length;
      final bool declared = _template.dataSchema.fields.any(
        (ReportDataField f) =>
            ReportData.normalizePath(f.name).toLowerCase() ==
            prefix.toLowerCase(),
      );
      if ((last && (v != null || declared || _view(prefix) != null)) ||
          (!last &&
              v != null &&
              v is! Map<String, Object?> &&
              !(inRows && v is List<Object?>))) {
        _notice = '"$prefix" already exists';
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  /// Adds an empty table [name] (a data set path such as `orders`) to the
  /// schema and the sample data, and shows it. Undoable.
  bool addDataTable(String name) {
    final String n = ReportData.normalizePath(name);
    if (_rejectPath(n, 'table')) {
      return false;
    }
    final bool done = _editStructure((ReportData? d) {
      _template.dataSchema.tables.add(ReportDataTable(name: n));
      d?.set(n, <Object?>[]);
      return true;
    });
    if (done) {
      selectDataTable(n);
    }
    return done;
  }

  /// Removes table [name] from the schema and the sample data. Undoable.
  bool removeDataTable(String name) {
    final String n = ReportData.normalizePath(name);
    if (n.isEmpty || _view(n) == null) {
      return false;
    }
    if (shapeKeyForTable(n) != null) {
      _notice =
          'This table comes from the map file. Remove the map file to drop it.';
      notifyListeners();
      return false;
    }
    final bool done = _editStructure((ReportData? d) {
      final ReportDataSchema s = _template.dataSchema;
      s.tables.removeWhere(
        (ReportDataTable t) =>
            ReportData.normalizePath(t.name).toLowerCase() == n.toLowerCase(),
      );
      d?.remove(n);
      return true;
    });
    if (done) {
      _dataTable = null;
      _dataRow = -1;
      _dataColumn = -1;
      notifyListeners();
    }
    return done;
  }

  ReportDataType _fieldType(String path) =>
      _template.dataSchema.field(path)?.type ??
      ReportDataType.infer(<Object?>[ReportData.valueAt(mockData, path)]);

  /// Sets single-value field [path] (`customer.name`) from [text], parsed
  /// by its type; empty text clears it. Undoable.
  bool setDataField(String path, String text) {
    final String p = ReportData.normalizePath(path);
    final ReportDataType type = _fieldType(p);
    final (bool ok, Object? value) = _parseValue(text, type);
    if (!ok) {
      _notice = '"${text.trim()}" is not a valid ${type.name}';
      notifyListeners();
      return false;
    }
    return _editSample((ReportData d) {
      if (d.get(p) == value && value != null) {
        return false;
      }
      d.set(p, value);
      return true;
    });
  }

  /// Adds single-value field [path] (empty) to the schema and the sample
  /// data. Undoable.
  bool addDataField(String path, {ReportDataType type = ReportDataType.text}) {
    final String p = ReportData.normalizePath(path);
    if (_rejectPath(p, 'field')) {
      return false;
    }
    final bool done = _editStructure((ReportData? d) {
      _template.dataSchema.fields.add(ReportDataField(name: p, type: type));
      d?.set(p, null);
      return true;
    });
    if (done) {
      _dataTable = '';
      dataTables;
      _dataRow = _fieldPaths.indexWhere(
        (String x) => x.toLowerCase() == p.toLowerCase(),
      );
      notifyListeners();
    }
    return done;
  }

  /// Removes field [path] from the schema and the sample data. Undoable.
  bool removeDataField(String path) {
    final String p = ReportData.normalizePath(path);
    final bool done = _editStructure((ReportData? d) {
      final int before = _template.dataSchema.fields.length;
      _template.dataSchema.fields.removeWhere(
        (ReportDataField f) =>
            ReportData.normalizePath(f.name).toLowerCase() == p.toLowerCase(),
      );
      final bool removed = d?.remove(p) ?? false;
      return removed || _template.dataSchema.fields.length != before;
    });
    if (done) {
      _dataRow = -1;
      notifyListeners();
    }
    return done;
  }

  /// Moves field [from] to path [to] and rewrites the layout's bindings
  /// (`Data.from`, bare `from`). Undoable.
  bool renameDataField(String from, String to) {
    final String a = ReportData.normalizePath(from);
    final String b = ReportData.normalizePath(to);
    if (a == b || _blockedByHost() || _rejectPath(b, 'field')) {
      return false;
    }
    return _editSample((ReportData d) {
      final Object? v = d.get(a);
      d
        ..remove(a)
        ..set(b, v);
      final ReportDataField? f = _template.dataSchema.field(a);
      f?.name = b;
      _rewriteField(a, b);
      return true;
    });
  }

  /// Sets the type of field [path] and converts its value. Undoable.
  bool setDataFieldType(String path, ReportDataType type) {
    final String p = ReportData.normalizePath(path);
    return _editStructure((ReportData? d) {
      final ReportDataSchema s = _template.dataSchema;
      ReportDataField? f = s.field(p);
      if (f == null) {
        f = ReportDataField(name: p, type: _fieldType(p));
        s.fields.add(f);
      }
      if (f.type == type) {
        return false;
      }
      f.type = type;
      if (d != null) {
        d.set(p, type.coerce(d.get(p)));
      }
      return true;
    });
  }

  /// Sets the description of field [path]. Undoable.
  bool setDataFieldDescription(String path, String description) {
    final String p = ReportData.normalizePath(path);
    var changed = false;
    _mutate(() {
      final ReportDataSchema s = _template.dataSchema;
      ReportDataField? f = s.field(p);
      if (f == null) {
        f = ReportDataField(name: p, type: _fieldType(p));
        s.fields.add(f);
      }
      if (f.description == description.trim()) {
        return false;
      }
      f.description = description.trim();
      return changed = true;
    });
    return changed;
  }

  /// Imports a data file: CSV rows replace the rows of the selected table
  /// (a new table named after the file while the fields are shown); a JSON
  /// object replaces the sample data and a JSON array of objects the rows
  /// of the table. Returns whether it imported; [notice] explains a
  /// failure. Undoable.
  bool importDataText(String fileName, String text) {
    if (_blockedByHost()) {
      return false;
    }
    final String lower = fileName.toLowerCase();
    final ReportDataTableView view = dataTable;
    String target() {
      if (!view.isFields) {
        return view.name;
      }
      var stem = fileName.split(RegExp(r'[\\/]')).last;
      final int dot = stem.lastIndexOf('.');
      if (dot > 0) {
        stem = stem.substring(0, dot);
      }
      stem = stem.replaceAll(RegExp('[^$_identChar]+'), '_');
      if (stem.isEmpty || RegExp('^[0-9_]').hasMatch(stem)) {
        stem = 'table$stem';
      }
      final Iterable<String> taken = dataTables.map(
        (ReportDataTableView t) => t.name,
      );
      return taken.any((String t) => t.toLowerCase() == stem.toLowerCase())
          ? _freeName(taken, stem)
          : stem;
    }

    try {
      if (lower.endsWith('.csv') ||
          lower.endsWith('.tsv') ||
          lower.endsWith('.txt')) {
        return _importRows(
          target(),
          ReportCsv.rows(text, delimiter: lower.endsWith('.tsv') ? '\t' : null),
        );
      }
      final Object? decoded = ReportData.fromJsonValue(
        jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text),
      );
      if (decoded is Map<String, Object?>) {
        setSampleData(decoded);
        _dataTable = null;
        _dataRow = -1;
        _dataColumn = -1;
        notifyListeners();
        return true;
      }
      if (decoded is List<Object?> &&
          decoded.every((Object? x) => x is Map<String, Object?>)) {
        return _importRows(target(), <Map<String, Object?>>[
          for (final Object? x in decoded)
            if (x is Map<String, Object?>) x,
        ]);
      }
      _notice = 'JSON data must be an object or an array of objects';
    } on ReportDataException catch (e) {
      _notice = e.message;
    } on FormatException catch (e) {
      _notice = 'Invalid JSON: ${e.message}';
    }
    notifyListeners();
    return false;
  }

  bool _importRows(String table, List<Map<String, Object?>> rows) {
    final bool done = _editSample((ReportData d) {
      d.setTable(table, <Map<String, Object?>>[
        for (final Map<String, Object?> r in rows) _revive(r),
      ]);
      return true;
    });
    if (done) {
      _dataTable = table;
      _dataRow = -1;
      _dataColumn = -1;
      _notice =
          'Imported ${rows.length} row${rows.length == 1 ? '' : 's'} '
          'into $table';
      notifyListeners();
    }
    return done;
  }

  /// Asks [dataPicker] for a file and imports it ([importDataText]).
  Future<bool> importDataFile() async {
    final ReportDataPicker? picker = dataPicker;
    if (picker == null) {
      return false;
    }
    final ({String name, String text})? file = await picker();
    if (file == null || _disposed) {
      return false;
    }
    return importDataText(file.name, file.text);
  }

  void _rewriteElement(ReportElement e, String Function(String) f) {
    final String? when = e.visibleWhen;
    if (when != null) {
      e.visibleWhen = f(when);
    }
    String? opt(String? s) => s == null ? null : f(s);
    e
      ..beforePrint = opt(e.beforePrint)
      ..afterPrint = opt(e.afterPrint);
    switch (e) {
      case ReportTextElement():
        e.text = f(e.text);
      case ReportImageElement():
        e.source = f(e.source);
      case ReportWordElement():
        e.source = f(e.source);
      case ReportBarcodeElement():
        e.data = f(e.data);
      case ReportShapeElement():
        e.checkedWhen = opt(e.checkedWhen);
      case ReportTableElement():
        for (final ReportTableColumn c in e.columns) {
          c.header = f(c.header);
        }
        for (final ReportTableCell c in <ReportTableCell>[
          ...e.cells,
          ...e.footerCells,
        ]) {
          c
            ..field = opt(c.field)
            ..text = opt(c.text);
        }
      case ReportChartElement():
        e
          ..title = f(e.title)
          ..category = opt(e.category);
        for (final ReportChartSeries s in e.series) {
          s
            ..name = f(s.name)
            ..value = f(s.value);
        }
        for (final ReportChartPoint p in e.points) {
          p
            ..label = f(p.label)
            ..value = f(p.value);
        }
      case ReportCrosstabElement():
        e
          ..rowField = f(e.rowField)
          ..columnField = f(e.columnField)
          ..valueField = f(e.valueField)
          ..dataSet = opt(e.dataSet);
      case ReportSubreportElement():
        e.dataSet = opt(e.dataSet);
    }
  }

  void _rewriteColumn(String table, String from, String to) {
    const String before = '(?<![$_identChar.])';
    const String after = '(?![$_identChar])';
    final String t = RegExp.escape(table);
    final String c = RegExp.escape(from);
    final RegExp member = RegExp(
      '$before((?:Data\\.)?$t)\\.$c$after',
      caseSensitive: false,
    );
    final RegExp rowRef = RegExp(
      '$before(item|row|record)\\.$c$after',
      caseSensitive: false,
    );
    String all(String s) =>
        s.replaceAllMapped(member, (Match m) => '${m.group(1)}.$to');
    String rows(String s) =>
        all(s).replaceAllMapped(rowRef, (Match m) => '${m.group(1)}.$to');
    _template.script = all(_template.script);
    final String key = table.toLowerCase();
    final String detail = ReportData.normalizePath(
      _template.detail?.dataSet ?? '',
    ).toLowerCase();
    for (final ReportBand band in _template.bands) {
      final String Function(String) bandFn = detail == key ? rows : all;
      String? opt(String? s) => s == null ? null : bandFn(s);
      band
        ..groupBy = opt(band.groupBy)
        ..sortBy = opt(band.sortBy)
        ..filter = opt(band.filter)
        ..visibleWhen = opt(band.visibleWhen)
        ..beforePrint = opt(band.beforePrint)
        ..afterPrint = opt(band.afterPrint);
      for (final ReportElement e in band.elements) {
        final String? own = switch (e) {
          ReportTableElement(:final String? dataSet) => dataSet,
          ReportChartElement(:final String? dataSet) => dataSet,
          _ => null,
        };
        final String scope = own != null && own.trim().isNotEmpty
            ? ReportData.normalizePath(own).toLowerCase()
            : detail;
        _rewriteElement(e, scope == key ? rows : all);
      }
    }
    final RegExp bare = RegExp('$before$c$after(?!\\s*\\()');
    for (final ReportDataColumn col
        in _template.dataSchema.table(table)?.columns ?? <ReportDataColumn>[]) {
      final String? x = col.expression;
      if (x != null) {
        col.expression = rows(x).replaceAll(bare, to);
      }
    }
  }

  void _rewriteField(String from, String to) {
    const String before = '(?<![$_identChar.])';
    const String after = '(?![$_identChar])';
    final RegExp re = RegExp(
      '$before(Data\\.)?${RegExp.escape(from)}$after(?!\\s*\\()',
      caseSensitive: false,
    );
    String f(String s) =>
        s.replaceAllMapped(re, (Match m) => '${m.group(1) ?? ''}$to');
    _template.script = f(_template.script);
    for (final ReportBand band in _template.bands) {
      String? opt(String? s) => s == null ? null : f(s);
      band
        ..groupBy = opt(band.groupBy)
        ..sortBy = opt(band.sortBy)
        ..filter = opt(band.filter)
        ..visibleWhen = opt(band.visibleWhen)
        ..beforePrint = opt(band.beforePrint)
        ..afterPrint = opt(band.afterPrint);
      for (final ReportElement e in band.elements) {
        _rewriteElement(e, f);
      }
    }
  }

  static List<String> get _typeNames => <String>[
    for (final ReportDataType t in ReportDataType.values) t.name,
  ];

  List<ReportProperty> _dataProps() {
    final ReportDataTableView t = dataTable;
    final bool host = hasHostData;
    final List<ReportProperty> out = <ReportProperty>[];
    if (t.isFields) {
      const String g = 'Fields';
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'data.fields',
          label: 'Fields',
          kind: ReportPropertyKind.note,
          value:
              '${t.rows.length} single value${t.rows.length == 1 ? '' : 's'}'
              ', used as {{Data.name}}',
          group: g,
        ),
        const ReportProperty(
          key: 'data.field+',
          label: 'New field',
          kind: ReportPropertyKind.text,
          value: '',
          hint: 'customer.name',
          group: g,
        ),
      ]);
      if (_dataRow >= 0 && _dataRow < _fieldPaths.length) {
        final String p = _fieldPaths[_dataRow];
        final String fg = 'Field · $p';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'data.field.name',
            label: 'Name',
            kind: ReportPropertyKind.text,
            value: p,
            group: fg,
          ),
          ReportProperty(
            key: 'data.field.type',
            label: 'Type',
            kind: ReportPropertyKind.choice,
            value: _fieldType(p).name,
            options: _typeNames,
            group: fg,
          ),
          ReportProperty(
            key: 'data.field.description',
            label: 'Description',
            kind: ReportPropertyKind.text,
            value: _template.dataSchema.field(p)?.description ?? '',
            group: fg,
          ),
          ReportProperty(
            key: 'data.field.remove',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Delete field',
            group: fg,
          ),
        ]);
      }
    } else {
      final String g = 'Table · ${t.name}';
      final bool query = isQueryTable(t.name);
      if (query) {
        out.addAll(_queryProps(_template.dataSchema.table(t.name)!));
      }
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'data.size',
          label: 'Size',
          kind: ReportPropertyKind.note,
          value:
              '${_strings.count(t.rows.length, 'row')} · '
              '${_strings.count(t.columns.length, 'column')}',
          group: g,
        ),
        ReportProperty(
          key: 'data.description',
          label: 'Description',
          kind: ReportPropertyKind.text,
          value: t.description,
          group: g,
        ),
        if (!host && !query && shapeKeyForTable(t.name) == null)
          ReportProperty(
            key: 'data.row+',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Add row',
            group: g,
          ),
        if (!query)
          ReportProperty(
            key: 'data.col+',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Add column',
            group: g,
          ),
        ReportProperty(
          key: 'data.calc+',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Add calculated column',
          group: g,
        ),
        if (!host && !query)
          ReportProperty(
            key: 'data.const+',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Add constant column',
            group: g,
          ),
        if (!host &&
            !query &&
            _dataRow >= 0 &&
            shapeKeyForTable(t.name) == null)
          ReportProperty(
            key: 'data.row.remove',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Delete row ${_dataRow + 1}',
            group: g,
          ),
        if (shapeKeyForTable(t.name) == null)
          ReportProperty(
            key: 'data.table.remove',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Delete table',
            group: g,
          ),
      ]);
      if (_dataColumn >= 0 && _dataColumn < t.columns.length) {
        final ReportDataColumnView c = t.columns[_dataColumn];
        final String cg = 'Column · ${c.name}';
        out.addAll(<ReportProperty>[
          ReportProperty(
            key: 'data.col.name',
            label: 'Name',
            kind: ReportPropertyKind.text,
            value: c.name,
            hint: 'used as item.${c.name}',
            group: cg,
          ),
          ReportProperty(
            key: 'data.col.type',
            label: 'Type',
            kind: ReportPropertyKind.choice,
            value: c.type.name,
            options: _typeNames,
            group: cg,
          ),
          ReportProperty(
            key: 'data.col.expression',
            label: 'Formula',
            kind: ReportPropertyKind.expression,
            value: c.expression ?? '',
            hint: 'qty * price — columns of this table by name',
            group: cg,
          ),
          if (!c.isCalculated && !host && !query)
            ReportProperty(
              key: 'data.col.fill',
              label: 'Value on every row',
              kind: ReportPropertyKind.text,
              value: _sharedCell(t, _dataColumn),
              hint: 'Writes this into every row',
              group: cg,
            ),
          if (c.error != null)
            ReportProperty(
              key: 'data.col.error',
              label: 'Error',
              kind: ReportPropertyKind.note,
              value: c.error!,
              group: cg,
            ),
          ReportProperty(
            key: 'data.col.format',
            label: 'Format',
            kind: ReportPropertyKind.text,
            value: c.format ?? '',
            group: cg,
          ),
          ReportProperty(
            key: 'data.col.description',
            label: 'Description',
            kind: ReportPropertyKind.text,
            value: c.description,
            group: cg,
          ),
          ReportProperty(
            key: 'data.col.remove',
            label: '',
            kind: ReportPropertyKind.action,
            value: 'Delete column',
            group: cg,
          ),
        ]);
      }
    }
    const String sg = 'Sample data';
    out.addAll(<ReportProperty>[
      ReportProperty(
        key: 'data.source',
        label: 'Source',
        kind: ReportPropertyKind.note,
        value: host
            ? 'Supplied by the host app (read-only)'
            : hasSampleData
            ? 'Saved with the report'
            : 'Generated from the layout; edits save it with the report',
        group: sg,
      ),
      const ReportProperty(
        key: 'data.table+',
        label: 'New table',
        kind: ReportPropertyKind.text,
        value: '',
        hint: 'orders',
        group: sg,
      ),
      if (_sqlConnectors.isNotEmpty)
        const ReportProperty(
          key: 'data.query+',
          label: 'New SQL table',
          kind: ReportPropertyKind.text,
          value: '',
          hint: 'orders',
          group: sg,
        ),
      if (dataPicker != null && !host)
        const ReportProperty(
          key: 'data.import',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Import CSV / JSON…',
          group: sg,
        ),
      if (hasSampleData && !host)
        const ReportProperty(
          key: 'data.reset',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Discard sample data',
          group: sg,
        ),
    ]);
    return out;
  }

  List<ReportProperty> _queryProps(ReportDataTable t) {
    const String g = 'SQL query';
    final List<String> parameters = ReportSql.parameters(t.sql);
    return <ReportProperty>[
      ReportProperty(
        key: 'data.connection',
        label: 'Connection',
        kind: ReportPropertyKind.choice,
        value: t.connection,
        options: <String>[
          ..._sqlConnectors.keys,
          if (!_sqlConnectors.containsKey(t.connection)) t.connection,
        ],
        group: g,
      ),
      ReportProperty(
        key: 'data.sql',
        label: 'SQL',
        kind: ReportPropertyKind.multiline,
        value: t.sql,
        hint: 'SELECT … WHERE date >= :from',
        group: g,
      ),
      if (parameters.isNotEmpty)
        ReportProperty(
          key: 'data.sql.parameters',
          label: 'Parameters',
          kind: ReportPropertyKind.note,
          value: <String>[
            for (final String p in parameters)
              if (t.parameter(p) case final String x) ':$p = $x' else ':$p',
          ].join(', '),
          group: g,
        ),
      if (_template.dataSchema.parentOf(t.name) != null ||
          engine.isRowQuery(t, data: mockData))
        ReportProperty(
          key: 'data.sql.rows',
          label: 'For each row of',
          kind: ReportPropertyKind.note,
          value: t.name.substring(0, t.name.lastIndexOf('.')),
          group: g,
        ),
      if (_sqlConnectors.isNotEmpty)
        const ReportProperty(
          key: 'data.sql.run',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Run query',
          group: g,
        ),
    ];
  }

  /// Adds a calculated column (`0`, ready to edit) on the current table,
  /// or the first table when the fields list is selected.
  void _addFormulaField() {
    String? table = dataTable.isFields ? null : dataTable.name;
    if (table == null) {
      for (final ReportDataTableView v in dataTables) {
        if (!v.isFields) {
          table = v.name;
          break;
        }
      }
    }
    if (table == null) {
      _notice = 'Add a table before a formula field';
      return;
    }
    final String? n = addDataColumn(
      type: ReportDataType.number,
      expression: '0',
      table: table,
    );
    if (n != null) {
      beginPropertyEdit('data.col.expression');
    }
  }

  /// Handles the data explorer keys of [setProperty]; returns whether [key]
  /// was one.
  bool _setDataProperty(String key, String value) {
    final RegExpMatch? cell = _cellKey.firstMatch(key);
    if (cell != null) {
      setDataCell(int.parse(cell.group(1)!), int.parse(cell.group(2)!), value);
      notifyListeners();
      return true;
    }
    if (!key.startsWith('data.')) {
      return false;
    }
    final ReportDataTableView t = dataTable;
    final ReportDataColumnView? col =
        !t.isFields && _dataColumn >= 0 && _dataColumn < t.columns.length
        ? t.columns[_dataColumn]
        : null;
    final String? field =
        t.isFields && _dataRow >= 0 && _dataRow < _fieldPaths.length
        ? _fieldPaths[_dataRow]
        : null;
    final ReportDataType? type = ReportDataType.fromName(value);
    switch (key) {
      case 'data.row+':
        addDataRow();
      case 'data.col+':
        addDataColumn();
        beginPropertyEdit('data.col.name');
      case 'data.calc+' || 'data.formula+':
        _addFormulaField();
      case 'data.const+':
        addConstantColumn();
      case 'data.col.fill' when col != null:
        fillDataColumn(col.name, value);
      case 'data.row.remove':
        if (_dataRow >= 0) {
          removeDataRows(<int>[_dataRow]);
        }
      case 'data.table.remove':
        removeDataTable(t.name);
      case 'data.description':
        setDataTableDescription(value);
      case 'data.table+':
        if (value.trim().isNotEmpty) {
          addDataTable(value.trim());
        }
      case 'data.query+':
        if (value.trim().isNotEmpty && addQueryTable(value.trim())) {
          beginPropertyEdit('data.sql');
        }
      case 'data.connection':
        setQuery(t.name, connection: value);
      case 'data.sql':
        setQuery(t.name, sql: value);
      case 'data.sql.run':
        unawaited(runQuery(t.name));
      case 'data.import':
        unawaited(importDataFile());
      case 'data.reset':
        setSampleData(null);
      case 'data.col.name' when col != null:
        renameDataColumn(col.name, value);
      case 'data.col.type' when col != null && type != null:
        setDataColumnType(col.name, type);
      case 'data.col.expression' when col != null:
        setDataColumnExpression(col.name, value);
      case 'data.col.format' when col != null:
        setDataColumnFormat(col.name, value);
      case 'data.col.description' when col != null:
        setDataColumnDescription(col.name, value);
      case 'data.col.remove' when col != null:
        removeDataColumn(col.name);
      case 'data.field+':
        if (value.trim().isNotEmpty) {
          addDataField(value.trim());
        }
      case 'data.field.name' when field != null:
        renameDataField(field, value);
      case 'data.field.type' when field != null && type != null:
        setDataFieldType(field, type);
      case 'data.field.description' when field != null:
        setDataFieldDescription(field, value);
      case 'data.field.remove' when field != null:
        removeDataField(field);
    }
    notifyListeners();
    return true;
  }

  // ------------------------------------------------------------ fonts

  /// Embedded font families, sorted case-insensitively.
  List<String> get embeddedFamilies => embeddedFonts.keys.toList()
    ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// Installed fonts listed on the Fonts page (the list is hidden while
  /// null). Assigning does not notify; call [refresh].
  ReportDeviceFonts? get deviceFonts => _deviceFonts;

  set deviceFonts(ReportDeviceFonts? value) {
    if (identical(value, _deviceFonts)) {
      return;
    }
    _deviceFonts = value;
    _deviceFamilies = null;
    _deviceError = null;
    _deviceLoading = false;
  }

  /// Families reported by [deviceFonts], once [loadDeviceFamilies] has run
  /// (opening the Fonts page runs it).
  List<String>? get deviceFamilies => _deviceFamilies;

  /// Result of the last font import or embed, for the status bar; cleared by
  /// the next template change.
  String? get notice => _notice;

  /// Filter of the Fonts page's device list (case-insensitive substring).
  String get fontSearch => _fontSearch;

  set fontSearch(String value) {
    if (value == _fontSearch) {
      return;
    }
    _fontSearch = value;
    notifyListeners();
  }

  /// Lists [deviceFonts] once; later calls reuse the list.
  Future<void> loadDeviceFamilies() async {
    final ReportDeviceFonts? source = _deviceFonts;
    if (source == null || _deviceFamilies != null || _deviceLoading) {
      return;
    }
    _deviceLoading = true;
    _deviceError = null;
    List<String>? list;
    Object? error;
    try {
      list = await source.families();
      if (source is ReportDeviceFontScripts) {
        _deviceScripts = await (source as ReportDeviceFontScripts).scripts();
      }
    } on Object catch (e) {
      error = e;
    }
    if (_disposed || !identical(source, _deviceFonts)) {
      return;
    }
    _deviceLoading = false;
    _deviceFamilies = list == null ? null : List<String>.unmodifiable(list);
    _deviceError = error;
    notifyListeners();
  }

  void _loadDeviceFamilies() => unawaited(loadDeviceFamilies());

  /// Embeds the TrueType face [bytes] under the family it declares, in its
  /// regular or bold slot (replacing a face already there), and returns the
  /// family. Undoable.
  ///
  /// Throws [ReportFontException] for files reports cannot use: collections,
  /// CFF outlines (`.otf`), and fonts whose license forbids embedding.
  /// Regular, bold, italic and bold-italic faces are stored in their slots.
  String addFont(Uint8List bytes) {
    final ReportFontFileInfo info = _uprightFace(bytes);
    _mutate(() {
      _putFace(info, bytes);
      return true;
    });
    return info.family;
  }

  /// Embeds [files] as [family], replacing any embedded faces of that
  /// family. Undoable. Throws [ReportFontException] like [addFont], or when
  /// [family] cannot name a package folder.
  void embedFont(String family, ReportFontFiles files) {
    if (!ReportPackage.isValidFontFamily(family)) {
      throw ReportFontException('"$family" cannot be used as a family name');
    }
    for (final Uint8List? face in <Uint8List?>[files.regular, files.bold]) {
      if (face != null) {
        _uprightFace(face);
      }
    }
    _mutate(() {
      embeddedFonts[family] = files;
      _fontsRevision++;
      return true;
    });
  }

  /// Removes embedded family [family]; text that uses it falls back to the
  /// host fonts. Returns whether it existed. Undoable.
  bool removeFont(String family) {
    if (!embeddedFonts.containsKey(family)) {
      return false;
    }
    _mutate(() {
      _fontsRevision++;
      return embeddedFonts.remove(family) != null;
    });
    return true;
  }

  /// Asks [fontPicker] for files and embeds them ([addFont]) as one undo
  /// step; returns the families added. Unusable files are skipped and
  /// reported in [notice].
  Future<List<String>> importFonts() async {
    final ReportFontPicker? picker = fontPicker;
    if (picker == null) {
      return const <String>[];
    }
    final List<({String name, Uint8List bytes})>? files = await picker();
    if (files == null || files.isEmpty || _disposed) {
      return const <String>[];
    }
    final List<(ReportFontFileInfo, Uint8List)> faces =
        <(ReportFontFileInfo, Uint8List)>[];
    final List<String> errors = <String>[];
    for (final ({String name, Uint8List bytes}) file in files) {
      try {
        faces.add((_uprightFace(file.bytes), file.bytes));
      } on ReportFontException catch (e) {
        errors.add('${file.name}: ${e.message}');
      }
    }
    final List<String> added = <String>[
      ...<String>{
        for (final (ReportFontFileInfo info, _) in faces) info.family,
      },
    ];
    if (faces.isNotEmpty) {
      _mutate(() {
        for (final (ReportFontFileInfo info, Uint8List bytes) in faces) {
          _putFace(info, bytes);
        }
        return true;
      });
    }
    _notice = <String>[
      if (added.isNotEmpty) 'Embedded ${added.join(', ')}',
      ...errors,
    ].join('  ·  ');
    notifyListeners();
    return added;
  }

  /// Loads [family] from [deviceFonts] and embeds it ([embedFont]); returns
  /// whether it was embedded. The outcome is reported in [notice].
  Future<bool> embedDeviceFont(String family) async {
    final ReportDeviceFonts? source = _deviceFonts;
    if (source == null || !_embedding.add(family)) {
      return false;
    }
    notifyListeners();
    String message;
    var ok = false;
    try {
      final ReportFontFiles? files = await source.load(family);
      if (_disposed) {
        return false;
      }
      if (files == null) {
        message = '$family has no regular or bold TrueType face';
      } else {
        embedFont(family, files);
        ok = true;
        message =
            'Embedded $family (${_faceNames(files)}, '
            '${_byteSize(files.byteLength)})';
      }
    } on Object catch (e) {
      if (_disposed) {
        return false;
      }
      message =
          'Could not embed $family: '
          '${e is ReportFontException ? e.message : e}';
    }
    _embedding.remove(family);
    _notice = message;
    notifyListeners();
    return ok;
  }

  /// Embeds [family] from the device when a font field names an installed
  /// family that neither the host nor the report has.
  Future<void> _embedIfInstalled(String family) async {
    if (_deviceFonts == null ||
        family.isEmpty ||
        embeddedFonts.containsKey(family) ||
        fonts.has(family)) {
      return;
    }
    await loadDeviceFamilies();
    if (!_disposed && (_deviceFamilies?.contains(family) ?? false)) {
      await embedDeviceFont(family);
    }
  }

  ReportFontFileInfo _uprightFace(Uint8List bytes) {
    final ReportFontFileInfo info = ReportFontFile.inspect(bytes);
    if (!ReportPackage.isValidFontFamily(info.family)) {
      throw ReportFontException(
        '"${info.family}" cannot be used as a family name',
      );
    }
    return info;
  }

  void _putFace(ReportFontFileInfo info, Uint8List bytes) {
    final ReportFontFiles? old = embeddedFonts[info.family];
    embeddedFonts[info.family] = old == null
        ? ReportFontFiles(
            regular: !info.bold && !info.italic ? bytes : null,
            bold: info.bold && !info.italic ? bytes : null,
            italic: !info.bold && info.italic ? bytes : null,
            boldItalic: info.bold && info.italic ? bytes : null,
          )
        : old.withFace(bytes, bold: info.bold, italic: info.italic);
    _fontsRevision++;
  }

  static String _faceNames(ReportFontFiles f) => <String>[
    if (f.regular != null) 'Regular',
    if (f.bold != null) 'Bold',
    if (f.italic != null) 'Italic',
    if (f.boldItalic != null) 'Bold Italic',
  ].join(' + ');

  static String _byteSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(bytes < 10240 ? 1 : 0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  int _fontUses(String family) {
    var n = 0;
    for (final (ReportBand _, ReportElement e) in _template.allElements) {
      final String? f = switch (e) {
        ReportTextElement(:final ReportTextStyle style) => style.fontFamily,
        ReportChartElement(:final String? fontFamily) => fontFamily,
        _ => null,
      };
      if (f?.trim() == family) {
        n++;
      }
    }
    return n;
  }

  /// Most device families listed at once; the search narrows the rest.
  static const int maxDeviceRows = 60;

  List<String> _deviceMatches() {
    final List<String> all = _deviceFamilies ?? const <String>[];
    final String q = _fontSearch.trim().toLowerCase();
    return <String>[
      for (final String f in all)
        if (!embeddedFonts.containsKey(f) &&
            (q.isEmpty || f.toLowerCase().contains(q)))
          f,
    ];
  }

  List<ReportProperty> _fontProps() {
    const String add = 'Add a font';
    final List<String> names = embeddedFamilies;
    final List<ReportProperty> out = <ReportProperty>[
      if (_deviceFonts != null)
        const ReportProperty(
          key: 'font.add',
          label: 'Installed font…',
          kind: ReportPropertyKind.text,
          value: '',
          hint: 'Search installed fonts',
          group: add,
        ),
      if (fontPicker != null)
        const ReportProperty(
          key: 'font+',
          label: add,
          kind: ReportPropertyKind.action,
          value: 'Import font file…',
          group: add,
        ),
    ];
    const String g = 'Embedded fonts';
    if (names.isEmpty) {
      out.add(
        const ReportProperty(
          key: 'font.none',
          label: '',
          kind: ReportPropertyKind.note,
          value:
              'Embedded fonts are saved inside the .qrep so the report looks '
              'the same on every machine.',
          group: g,
        ),
      );
    }
    for (int i = 0; i < names.length; i++) {
      final String family = names[i];
      final ReportFontFiles files = embeddedFonts[family]!;
      final int uses = _fontUses(family);
      final bool isDefault = _template.defaultFont == family;
      out.addAll(<ReportProperty>[
        ReportProperty(
          key: 'font.$i.card',
          label: family,
          kind: ReportPropertyKind.note,
          value: '${_faceNames(files)} · ${_byteSize(files.byteLength)}',
          group: g,
        ),
        ReportProperty(
          key: 'font.$i.uses',
          label: 'Used by',
          kind: ReportPropertyKind.note,
          value: isDefault
              ? (uses == 0
                    ? 'All text without its own font'
                    : 'All text without its own font, +$uses')
              : (uses == 0 ? 'No elements' : '$uses'),
          group: g,
        ),
        ReportProperty(
          key: 'font.$i.default',
          label: 'Report default',
          kind: ReportPropertyKind.toggle,
          value: _bool(isDefault),
          group: g,
        ),
        ReportProperty(
          key: 'font.$i.remove',
          label: '',
          kind: ReportPropertyKind.action,
          value: 'Remove font',
          group: g,
        ),
      ]);
    }
    if (_deviceFonts != null &&
        (_deviceFamilies == null || _deviceError != null)) {
      _loadDeviceFamilies();
    }
    return out;
  }

  /// Whether property [key] names a font family (the inspector previews
  /// each suggestion in its own face).
  static bool isFontKey(String key) {
    final String leaf = key.split('.').last;
    return leaf == 'fontFamily' || leaf == 'defaultFont' || key == 'font.add';
  }

  Map<String, Set<ReportScript>> _deviceScripts =
      const <String, Set<ReportScript>>{};
  final Map<ReportFontFiles, Set<ReportScript>> _embeddedScripts =
      Map<ReportFontFiles, Set<ReportScript>>.identity();

  static final RegExp _arabicName = RegExp(
    'arab|naskh|kufi|amiri|cairo|tajawal|almarai|lateef|harmattan|'
    'scheherazade|changa|reem|markazi|mada|lalezar|rakkas|jomhuria|'
    'mirza|katibeh|aref|ruqaa|thuluth|diwani|nastaliq|vazir|sahel|'
    'shabnam|samim|tanha|droid arabic|kacst|hacen|ge ss|dubai|janna',
    caseSensitive: false,
  );

  /// Writing systems [family] covers: read from embedded files and from
  /// [ReportDeviceFontScripts] hosts, else guessed from the family name.
  Set<ReportScript> fontScripts(String family) {
    final ReportFontFiles? files = embeddedFonts[family];
    if (files != null) {
      return _embeddedScripts.putIfAbsent(files, () {
        try {
          return ReportFontFile.inspect(files.regular ?? files.bold!).scripts;
        } on ReportFontException {
          return const <ReportScript>{};
        }
      });
    }
    final Set<ReportScript>? device = _deviceScripts[family];
    if (device != null && device.isNotEmpty) {
      return device;
    }
    if (_arabicName.hasMatch(family)) {
      return const <ReportScript>{ReportScript.arabic};
    }
    return const <ReportScript>{ReportScript.latin};
  }

  /// Sample text that shows [family] in its own script.
  String fontPreviewText(String family) =>
      ReportScript.previewText(fontScripts(family));

  ReportCompletionResult _fontCompletion(
    String text, {
    required String query,
    required bool installedOnly,
  }) {
    _loadDeviceFamilies();
    final String q = query.trim().toLowerCase();
    final Set<String> seen = <String>{};
    final List<ReportCompletionItem> first = <ReportCompletionItem>[];
    final List<ReportCompletionItem> rest = <ReportCompletionItem>[];
    void offer(String family, String detail) {
      if (!seen.add(family.toLowerCase())) {
        return;
      }
      final String lower = family.toLowerCase();
      if (q.isNotEmpty && !lower.contains(q)) {
        return;
      }
      final ReportCompletionItem item = ReportCompletionItem(
        label: family,
        insert: family,
        kind: ReportCompletionKind.field,
        detail: detail,
      );
      (q.isNotEmpty && lower.startsWith(q) ? first : rest).add(item);
    }

    if (!installedOnly) {
      for (final String f in embeddedFamilies) {
        offer(f, 'In this report');
      }
      for (final String f in fontFamilies) {
        offer(f, 'Built in');
      }
    } else {
      seen.addAll(embeddedFonts.keys.map((String f) => f.toLowerCase()));
    }
    for (final String f in _deviceFamilies ?? const <String>[]) {
      offer(f, 'Installed on this device');
    }
    return ReportCompletionResult(
      start: 0,
      end: text.length,
      items: <ReportCompletionItem>[...first, ...rest],
    );
  }

  /// Handles the font keys of [setProperty]; returns whether [key] was one.
  bool _setFontProperty(String key, String value) {
    if (key == 'font+') {
      unawaited(importFonts());
      return true;
    }
    if (key == 'font.search') {
      fontSearch = value.trim();
      return true;
    }
    if (key == 'font.add') {
      final String family = value.trim();
      if (family.isNotEmpty) {
        unawaited(embedDeviceFont(family));
      }
      return true;
    }
    if (RegExp(r'^font\.\d+\.(card|uses)$').hasMatch(key)) {
      return true;
    }
    if (key.startsWith('dev.')) {
      final int? i = int.tryParse(key.substring(4));
      final List<String> matches = _deviceMatches();
      if (i != null && i < matches.length) {
        unawaited(embedDeviceFont(matches[i]));
      }
      return true;
    }
    final RegExpMatch? m = RegExp(
      r'^font\.(\d+)\.(default|remove)$',
    ).firstMatch(key);
    if (m == null) {
      return key.startsWith('font.');
    }
    final List<String> names = embeddedFamilies;
    final int i = int.parse(m.group(1)!);
    if (i >= names.length) {
      return true;
    }
    final String family = names[i];
    if (m.group(2) == 'remove') {
      removeFont(family);
      return true;
    }
    final String next = _parseBool(value) ? family : '';
    _mutate(() {
      if (_template.defaultFont == next) {
        return false;
      }
      _template.defaultFont = next;
      return true;
    });
    return true;
  }

  bool _applyElement(ReportElement e, String key, String v) {
    switch (key) {
      case 'name':
        return _rename(e, v.trim());
      case 'visibleWhen':
        e.visibleWhen = _opt(v);
        return true;
      case 'beforePrint':
        e.beforePrint = _opt(v);
        return true;
      case 'afterPrint':
        e.afterPrint = _opt(v);
        return true;
      case 'x' || 'y' || 'width' || 'height':
        final double? n = _parseLen(v);
        if (n == null || (n < 0 && key != 'x')) {
          return false;
        }
        switch (key) {
          case 'x':
            e.x = _round(n);
          case 'y':
            e.y = _round(n);
          case 'width':
            e.width = _round(n);
          default:
            e.height = _round(n);
        }
        return true;
    }
    return switch (e) {
      ReportTextElement() => _applyText(e, key, v),
      ReportImageElement() => _applyImage(e, key, v),
      ReportBarcodeElement() => _applyBarcode(e, key, v),
      ReportShapeElement() => _applyShape(e, key, v),
      ReportTableElement() => _applyTable(e, key, v),
      ReportChartElement() => _applyChart(e, key, v),
      ReportCrosstabElement() => _applyCrosstab(e, key, v),
      ReportSubreportElement() => _applySubreport(e, key, v),
      ReportWordElement() => _applyWord(e, key, v),
    };
  }

  List<ReportProperty> _crosstabProps(ReportCrosstabElement e) {
    const String g = 'Crosstab';
    return <ReportProperty>[
      ReportProperty(
        key: 'dataSet',
        label: 'Data set',
        kind: ReportPropertyKind.text,
        value: e.dataSet ?? '',
        group: g,
      ),
      ReportProperty(
        key: 'rowField',
        label: 'Row field',
        kind: ReportPropertyKind.expression,
        value: e.rowField,
        group: g,
      ),
      ReportProperty(
        key: 'columnField',
        label: 'Column field',
        kind: ReportPropertyKind.expression,
        value: e.columnField,
        group: g,
      ),
      ReportProperty(
        key: 'valueField',
        label: 'Value field',
        kind: ReportPropertyKind.expression,
        value: e.valueField,
        group: g,
      ),
      ReportProperty(
        key: 'aggregate',
        label: 'Aggregate',
        kind: ReportPropertyKind.choice,
        value: e.aggregate.name,
        options: _names(ReportChartAggregate.values),
        group: g,
      ),
      ReportProperty(
        key: 'maxColumns',
        label: 'Max columns',
        kind: ReportPropertyKind.number,
        value: _num(e.maxColumns.toDouble()),
        group: g,
      ),
    ];
  }

  List<ReportProperty> _subreportProps(ReportSubreportElement e) {
    const String g = 'Subreport';
    return <ReportProperty>[
      ReportProperty(
        key: 'subreport.edit',
        label: '',
        kind: ReportPropertyKind.action,
        value: 'Edit content…',
        group: g,
      ),
      ReportProperty(
        key: 'templateName',
        label: 'Template',
        kind: ReportPropertyKind.text,
        value: e.templateName,
        presets: _template.subreports.keys.toList()..sort(),
        group: g,
      ),
      ReportProperty(
        key: 'dataSet',
        label: 'Data set',
        kind: ReportPropertyKind.expression,
        value: e.dataSet ?? '',
        group: g,
      ),
    ];
  }

  bool _applyCrosstab(ReportCrosstabElement e, String key, String v) {
    switch (key) {
      case 'dataSet':
        e.dataSet = _opt(v);
      case 'rowField':
        e.rowField = v.trim();
      case 'columnField':
        e.columnField = v.trim();
      case 'valueField':
        e.valueField = v.trim();
      case 'aggregate':
        final ReportChartAggregate? a = reportEnumByName(
          ReportChartAggregate.values,
          v,
        );
        if (a == null || a == e.aggregate) {
          return false;
        }
        e.aggregate = a;
      case 'maxColumns':
        final double? n = _parseNum(v);
        if (n == null) {
          return false;
        }
        e.maxColumns = n.round().clamp(1, 64);
      default:
        return false;
    }
    return true;
  }

  bool _applySubreport(ReportSubreportElement e, String key, String v) {
    switch (key) {
      case 'templateName':
        e.templateName = v.trim();
      case 'dataSet':
        e.dataSet = _opt(v);
      default:
        return false;
    }
    return true;
  }

  bool _applyChart(ReportChartElement e, String key, String v) {
    final List<String> dot = key.split('.');
    if (dot.length == 2 &&
        (dot[0] == 'title' || dot[0] == 'labels' || dot[0] == 'legend')) {
      final ReportTextStyle style = switch (dot[0]) {
        'title' => e.titleStyle,
        'labels' => e.labelStyle,
        _ => e.legendStyle,
      };
      switch (dot[1]) {
        case 'fontFamily':
          style.fontFamily = _opt(v);
        case 'fontSize':
          if (v.trim().isEmpty) {
            style.fontSize = null;
            return true;
          }
          final double? n = _parseNum(v);
          if (n == null || n <= 0) {
            return false;
          }
          style.fontSize = n;
        case 'bold':
          style.bold = _parseBool(v);
        case 'italic':
          style.italic = _parseBool(v);
        case 'color':
          style.color = _opt(v);
        default:
          return false;
      }
      return true;
    }
    final List<String> parts = key.split('.');
    if (parts.length == 3) {
      final int? i = int.tryParse(parts[1]);
      if (i == null || i < 0) {
        return false;
      }
      if (parts[0] == 'series' && i < e.series.length) {
        final ReportChartSeries s = e.series[i];
        switch (parts[2]) {
          case 'name':
            s.name = v;
          case 'value':
            if (v.trim().isEmpty) {
              return false;
            }
            s.value = v.trim();
          case 'color':
            s.color = _opt(v);
          case 'x':
            s.x = _opt(v);
          case 'size':
            s.size = _opt(v);
          case 'style':
            final ReportSeriesStyle? style = reportEnumByName(
              ReportSeriesStyle.values,
              v,
            );
            if (style == null) {
              return false;
            }
            s.style = style;
          case 'secondary':
            s.secondary = _parseBool(v);
          default:
            return false;
        }
        return true;
      }
      if (parts[0] == 'point' && i < e.points.length) {
        final ReportChartPoint p = e.points[i];
        switch (parts[2]) {
          case 'label':
            p.label = v;
          case 'value':
            if (v.trim().isEmpty) {
              return false;
            }
            p.value = v.trim();
          case 'color':
            p.color = _opt(v);
          case 'x':
            p.x = _opt(v);
          case 'size':
            p.size = _opt(v);
          case 'total':
            p.total = _parseBool(v);
          default:
            return false;
        }
        return true;
      }
      return false;
    }
    switch (key) {
      case 'chartType':
        final ReportChartType? t = reportEnumByName(ReportChartType.values, v);
        if (t == null) {
          return false;
        }
        e.chartType = t;
        if (t.isShapeMap) {
          _wireShapeMap(e);
        }
      case 'shape':
        e.shape = v.trim().isEmpty ? 'world' : v.trim();
      case 'shapeKey':
        e.shapeKey = _opt(v);
        if (e.chartType.isShapeMap) {
          _wireShapeMap(e, forceKey: true);
        }
      case 'showLabels':
        e.showLabels = _parseBool(v);
      case 'labelField':
        e.labelField = _opt(v);
      case 'lowColor':
        e.lowColor = _opt(v);
      case 'highColor':
        e.highColor = _opt(v);
      case 'emptyColor':
        e.emptyColor = _opt(v);
      case 'regionColor':
        e.regionColor = _opt(v);
      case 'shape.import':
        unawaited(importShape());
        return false;
      case 'shape.remove':
        removeShape(e.shape);
        return false;
      case 'title':
        e.title = v;
      case 'showLegend':
        e.showLegend = _parseBool(v);
      case 'showValues':
        e.showValues = _parseBool(v);
      case 'showGrid':
        e.showGrid = _parseBool(v);
      case 'showAxes':
        e.showAxes = _parseBool(v);
      case 'valueFormat':
        e.valueFormat = _opt(v);
      case 'dataSet':
        e.dataSet = _opt(v);
        if (e.chartType.isShapeMap) {
          _wireShapeMap(e);
        }
      case 'category':
        e.category = _opt(v);
      case 'aggregate':
        final ReportChartAggregate? a = reportEnumByName(
          ReportChartAggregate.values,
          v,
        );
        if (a == null) {
          return false;
        }
        e.aggregate = a;
      case 'sortBy':
        final ReportChartSort? s = reportEnumByName(ReportChartSort.values, v);
        if (s == null) {
          return false;
        }
        e.sortBy = s;
      case 'descending':
        e.descending = _parseBool(v);
      case 'limit':
        final int? n = int.tryParse(v.trim());
        if (n == null || n < 0) {
          return false;
        }
        e.limit = n;
      case 'seriesCount':
        final int? n = int.tryParse(v.trim());
        if (n == null || n < 0 || n > 12) {
          return false;
        }
        final String row = e.dataSet == null ? 'item' : 'Row';
        while (e.series.length > n) {
          e.series.removeLast();
        }
        while (e.series.length < n) {
          e.series.add(
            ReportChartSeries(
              name: 'Series ${e.series.length + 1}',
              value: '$row.value${e.series.length + 1}',
            ),
          );
        }
        if (n > 0) {
          e.category ??= '$row.category';
        } else if (e.points.isEmpty) {
          e.points.addAll(<ReportChartPoint>[
            ReportChartPoint(label: 'A', value: '40'),
            ReportChartPoint(label: 'B', value: '25'),
            ReportChartPoint(label: 'C', value: '35'),
          ]);
        }
      case 'pointCount':
        final int? n = int.tryParse(v.trim());
        if (n == null || n < 0 || n > 40) {
          return false;
        }
        while (e.points.length > n) {
          e.points.removeLast();
        }
        while (e.points.length < n) {
          e.points.add(
            ReportChartPoint(
              label: String.fromCharCode(0x41 + e.points.length % 26),
              value: '${10 * (e.points.length + 1)}',
            ),
          );
        }
      case 'fontSize':
        final double? n = _parseNum(v);
        if (n == null || n <= 0) {
          return false;
        }
        e.fontSize = n;
      case 'fontFamily':
        e.fontFamily = _opt(v);
      case 'bold':
        e.bold = _parseBool(v);
      case 'italic':
        e.italic = _parseBool(v);
      case 'textColor':
        e.textColor = _opt(v);
      case 'palette':
        e.palette
          ..clear()
          ..addAll(<String>[
            for (final String c in v.split(RegExp(r'[,;\s]+')))
              if (c.isNotEmpty) c,
          ]);
      case 'background':
        e.background = _opt(v);
      case 'borderColor':
        e.borderColor = _opt(v);
      case 'borderWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.borderWidth = n;
      case 'depth':
        final double? depth = _parseNum(v);
        if (depth == null || depth < 0) {
          return false;
        }
        e.depth = depth;
      case 'skew':
        final double? skew = _parseNum(v);
        if (skew == null) {
          return false;
        }
        e.skew = skew;
      case 'hole':
        final double? hole = _parseNum(v);
        if (hole == null || hole < 0 || hole > 0.9) {
          return false;
        }
        e.hole = hole;
      case 'startAngle':
        final double? angle = _parseNum(v);
        if (angle == null) {
          return false;
        }
        e.startAngle = angle;
      case 'smooth':
        e.smooth = _parseBool(v);
      case 'showMarkers':
        switch (v.trim().toLowerCase()) {
          case 'auto' || '':
            e.showMarkers = null;
          case 'on' || 'true':
            e.showMarkers = true;
          case 'off' || 'false':
            e.showMarkers = false;
          default:
            return false;
        }
      case 'markerSize':
        final double? marker = _parseNum(v);
        if (marker == null || marker <= 0) {
          return false;
        }
        e.markerSize = marker;
      case 'lineWidth':
        final double? width = _parseNum(v);
        if (width == null || width < 0) {
          return false;
        }
        e.lineWidth = width;
      case 'axisMin':
        e.axisMin = v.trim().isEmpty ? null : _parseNum(v);
        if (v.trim().isNotEmpty && e.axisMin == null) {
          return false;
        }
      case 'axisMax':
        e.axisMax = v.trim().isEmpty ? null : _parseNum(v);
        if (v.trim().isNotEmpty && e.axisMax == null) {
          return false;
        }
      case 'axisMin2':
        e.axisMin2 = v.trim().isEmpty ? null : _parseNum(v);
        if (v.trim().isNotEmpty && e.axisMin2 == null) {
          return false;
        }
      case 'axisMax2':
        e.axisMax2 = v.trim().isEmpty ? null : _parseNum(v);
        if (v.trim().isNotEmpty && e.axisMax2 == null) {
          return false;
        }
      case 'target':
        e.target = _opt(v);
      case 'showPercent':
        e.showPercent = _parseBool(v);
      case 'lastIsTotal':
        e.lastIsTotal = _parseBool(v);
      case 'bands':
        final int? bands = int.tryParse(v.trim());
        if (bands == null || bands < 0 || bands > 8) {
          return false;
        }
        e.bands = bands;
      case 'increaseColor':
        e.increaseColor = _opt(v);
      case 'decreaseColor':
        e.decreaseColor = _opt(v);
      case 'totalColor':
        e.totalColor = _opt(v);
      default:
        return false;
    }
    return true;
  }

  bool _applyText(ReportTextElement e, String key, String v) {
    switch (key) {
      case 'text':
        e.text = v;
      case 'format':
        e.format = _opt(v);
      case 'align':
        final ReportTextAlign? a = reportEnumByName(ReportTextAlign.values, v);
        if (a == null) {
          return false;
        }
        e.align = a;
      case 'verticalAlign':
        final ReportVerticalAlign? a = reportEnumByName(
          ReportVerticalAlign.values,
          v,
        );
        if (a == null) {
          return false;
        }
        e.verticalAlign = a;
      case 'direction':
        final ReportTextDirection? d = reportEnumByName(
          ReportTextDirection.values,
          v,
        );
        if (d == null) {
          return false;
        }
        e.direction = d;
      case 'editable':
        e.editable = _parseBool(v);
      case 'canGrow':
        e.canGrow = _parseBool(v);
      case 'canShrink':
        e.canShrink = _parseBool(v);
      case 'stretch':
        e.stretch = _parseBool(v);
      case 'wordWrap':
        e.wordWrap = _parseBool(v);
      case 'rotation':
        final double? n = _parseNum(v);
        if (n == null) {
          return false;
        }
        e.rotation = reportRotation(n);
      case 'overhang':
        e.overhang = _parseBool(v);
      case 'hideZeros':
        e.hideZeros = _parseBool(v);
      case 'markup':
        e.markup = _parseBool(v);
      case 'hideRepeated':
        e.hideRepeated = _parseBool(v);
      case 'padding':
        final double? n = _parseLen(v);
        if (n == null || n < 0) {
          return false;
        }
        e.padding = n;
      case 'lineSpacing':
        final double? n = _parseNum(v);
        if (n == null || n <= 0) {
          return false;
        }
        e.lineSpacing = n;
      case 'fontFamily':
        e.style.fontFamily = _opt(v);
      case 'fontSize':
        if (v.trim().isEmpty) {
          e.style.fontSize = null;
          return true;
        }
        final double? n = _parseNum(v);
        if (n == null || n <= 0) {
          return false;
        }
        e.style.fontSize = n;
      case 'bold':
        e.style.bold = _parseBool(v);
      case 'italic':
        e.style.italic = _parseBool(v);
      case 'underline':
        e.style.underline = _parseBool(v);
      case 'color':
        e.style.color = _opt(v);
      case 'background':
        e.background = _opt(v);
      case 'borderColor':
        e.borderColor = _opt(v);
      case 'borderWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.borderWidth = n;
      default:
        final double? w = _applySide(e.borderSides, e.borderWidth, key, v);
        if (w == null) {
          return false;
        }
        e.borderWidth = w;
    }
    return true;
  }

  bool _applyImage(ReportImageElement e, String key, String v) {
    switch (key) {
      case 'source':
        if (v.endsWith('…')) {
          return false;
        }
        e.source = v.trim();
      case 'overhang':
        e.overhang = _parseBool(v);
      case 'fit':
        final ReportImageFit? f = reportEnumByName(ReportImageFit.values, v);
        if (f == null) {
          return false;
        }
        e.fit = f;
      case 'background':
        e.background = _opt(v);
      case 'borderColor':
        e.borderColor = _opt(v);
      case 'borderWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.borderWidth = n;
      default:
        final double? w = _applySide(e.borderSides, e.borderWidth, key, v);
        if (w == null) {
          return false;
        }
        e.borderWidth = w;
    }
    return true;
  }

  bool _applyBarcode(ReportBarcodeElement e, String key, String v) {
    switch (key) {
      case 'data':
        e.data = v;
      case 'symbology':
        final ReportBarcodeType? s = reportEnumByName(
          ReportBarcodeType.values,
          v,
        );
        if (s == null) {
          return false;
        }
        e.symbology = s;
      case 'showText':
        e.showText = _parseBool(v);
      case 'rotation':
        final double? n = _parseNum(v);
        if (n == null) {
          return false;
        }
        e.rotation = reportRotation(n);
      case 'fontSize':
        final double? n = _parseNum(v);
        if (n == null || n <= 0) {
          return false;
        }
        e.fontSize = n;
      case 'color':
        e.color = _opt(v);
      case 'background':
        e.background = _opt(v);
      default:
        return false;
    }
    return true;
  }

  bool _applyShape(ReportShapeElement e, String key, String v) {
    switch (key) {
      case 'kind':
        final ReportShapeKind? k = reportEnumByName(ReportShapeKind.values, v);
        if (k == null) {
          return false;
        }
        e.kind = k;
      case 'strokeColor':
        e.strokeColor = _opt(v);
      case 'strokeWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.strokeWidth = n;
      case 'fill':
        e.fill = _opt(v);
      case 'cornerRadius':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.cornerRadius = n;
      case 'lineStyle':
        final ReportLineStyle? s = reportEnumByName(ReportLineStyle.values, v);
        if (s == null) {
          return false;
        }
        e.lineStyle = s;
      case 'overhang':
        e.overhang = _parseBool(v);
      case 'stretch':
        e.stretch = _parseBool(v);
      case 'editable':
        e.editable = _parseBool(v);
      case 'checkedWhen':
        e.checkedWhen = _opt(v);
      case 'rising':
        e.rising = _parseBool(v);
      default:
        return false;
    }
    return true;
  }

  bool _applyTable(ReportTableElement e, String key, String v) {
    final List<String> parts = key.split('.');
    if (parts.length == 3) {
      final int? i = int.tryParse(parts[1]);
      if (i == null || i < 0 || i >= e.columns.length) {
        return false;
      }
      return _applyColumn(e, parts[0], i, parts[2], v);
    }
    switch (key) {
      case 'dataSet':
        e.dataSet = _opt(v);
      case 'columns':
        final int? n = int.tryParse(v.trim());
        if (n == null || n < 1 || n > 40) {
          return false;
        }
        _resizeColumns(e, n);
      case 'showHeader':
        e.showHeader = _parseBool(v);
      case 'repeatHeader':
        e.repeatHeader = _parseBool(v);
      case 'showGrid':
        e.showGrid = _parseBool(v);
      case 'footer':
        if (_parseBool(v)) {
          if (e.footerCells.isEmpty) {
            e.footerCells.addAll(<ReportTableCell>[
              for (int i = 0; i < e.columns.length; i++)
                ReportTableCell(text: ''),
            ]);
          }
        } else {
          e.footerCells.clear();
        }
      case 'rowHeight' || 'headerHeight':
        double? n;
        if (v.trim().isNotEmpty) {
          n = _parseLen(v);
          if (n == null || n <= 0) {
            return false;
          }
        }
        if (key == 'rowHeight') {
          e.rowHeight = n;
        } else {
          e.headerHeight = n;
        }
      case 'padding':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.padding = n;
      case 'fontSize' || 'headerFontSize':
        double? n;
        if (v.trim().isNotEmpty) {
          n = _parseNum(v);
          if (n == null || n <= 0) {
            return false;
          }
        }
        if (key == 'fontSize') {
          e.fontSize = n;
        } else {
          e.headerFontSize = n;
        }
      case 'headerBold':
        e.headerBold = _parseBool(v);
      case 'headerBackground':
        e.headerBackground = _opt(v);
      case 'headerColor':
        e.headerColor = _opt(v);
      case 'color':
        e.color = _opt(v);
      case 'stripeColor':
        e.stripeColor = _opt(v);
      case 'borderColor':
        e.borderColor = _opt(v);
      case 'borderWidth':
        final double? n = _parseNum(v);
        if (n == null || n < 0) {
          return false;
        }
        e.borderWidth = n;
      default:
        return false;
    }
    return true;
  }

  bool _applyColumn(
    ReportTableElement e,
    String scope,
    int i,
    String field,
    String v,
  ) {
    while (e.cells.length <= i) {
      e.cells.add(ReportTableCell());
    }
    final ReportTableColumn col = e.columns[i];
    final ReportTableCell cell = e.cells[i];
    switch ('$scope.$field') {
      case 'col.header':
        col.header = v;
      case 'col.width':
        if (v.trim().isEmpty) {
          col.width = null;
          return true;
        }
        final double? n = _parseLen(v);
        if (n == null || n <= 0) {
          return false;
        }
        col.width = n;
      case 'col.align':
        final ReportTextAlign? a = reportEnumByName(ReportTextAlign.values, v);
        if (a == null) {
          return false;
        }
        col.align = a;
      case 'cell.field':
        cell.field = _opt(v);
      case 'cell.text':
        cell.text = v.isEmpty ? null : v;
      case 'cell.format':
        cell.format = _opt(v);
      case 'cell.hideZeros':
        cell.hideZeros = _parseBool(v);
      case 'cell.bold':
        cell.bold = _parseBool(v);
      case 'foot.text':
        while (e.footerCells.length <= i) {
          e.footerCells.add(ReportTableCell(text: ''));
        }
        e.footerCells[i]
          ..field = null
          ..text = v;
      default:
        return false;
    }
    return true;
  }

  /// Puts the group of [b], with its header and footer, at place [to] of
  /// those of its list. The others keep their order.
  bool _moveGroup(ReportBand b, int to) {
    final List<ReportGroupBands> groups = _template.groupsIn(b.section);
    final int from = groups.indexWhere(
      (ReportGroupBands g) => g.level == b.level,
    );
    if (to < 0 || to >= groups.length || to == from) {
      return false;
    }
    if (groups.any(
      (ReportGroupBands g) =>
          g.header != null && _inheritsBand(g.header!) ||
          g.footer != null && _inheritsBand(g.footer!),
    )) {
      _notice = 'The groups of the base report cannot be changed';
      return false;
    }
    final List<int> levels = <int>[
      for (final ReportGroupBands g in groups) g.level,
    ];
    groups.insert(to, groups.removeAt(from));
    for (int i = 0; i < groups.length; i++) {
      groups[i].header?.level = levels[i];
      groups[i].footer?.level = levels[i];
    }
    _template.sortBands();
    _setBand(b);
    return true;
  }

  bool _applyBand(ReportBand b, String key, String v) {
    switch (key) {
      case 'height':
        final double? n = _parseLen(v);
        if (n == null || n < 0) {
          return false;
        }
        b.height = _round(n);
      case 'background':
        b.background = _opt(v);
      case 'visibleWhen':
        b.visibleWhen = _opt(v);
      case 'beforePrint':
        b.beforePrint = _opt(v);
      case 'afterPrint':
        b.afterPrint = _opt(v);
      case 'dataSet':
        b.dataSet = _opt(v);
      case 'level':
        final int level = _hosts(b).indexOf(v);
        if (level < 0 || level == _template.depthOf(b.section)) {
          return false;
        }
        final List<int> inside = _inside(b.section);
        final int by = level - _template.depthOf(b.section);
        for (final int id in <int>[b.section, ...inside]) {
          final ReportBand moved = _template.bandIn(
            ReportBandKind.detail,
            id,
          )!;
          moved.level = _max(0, (moved.level + by).toDouble()).toInt();
        }
        b.level = level;
        _fixLevels();
      case 'groupLevel':
        return _moveGroup(b, (int.tryParse(v.trim()) ?? 0) - 1);
      case 'rowHeight':
        if (v.trim().isEmpty) {
          b.rowHeight = null;
          return true;
        }
        final double? n = _parseLen(v);
        if (n == null || n <= 0) {
          return false;
        }
        b.rowHeight = n;
      case 'copies':
        b.copies = _opt(v);
      case 'printAtBottom':
        b.printAtBottom = _parseBool(v);
      case 'printChildWhenHidden':
        b.printChildWhenHidden = _parseBool(v);
      case 'columns':
        final int? n = int.tryParse(v.trim());
        if (n == null || n < 1 || n > 50) {
          return false;
        }
        b.columns = n;
      case 'columnWidth':
        final double? n = v.trim().isEmpty ? null : _parseLen(v);
        if (v.trim().isNotEmpty && (n == null || n <= 0)) {
          return false;
        }
        b.columnWidth = n;
      case 'columnGap':
        final double? n = _parseLen(v);
        if (n == null || n < 0) {
          return false;
        }
        b.columnGap = n;
      case 'columnOrder':
        final ReportColumnOrder? order = reportEnumByName(
          ReportColumnOrder.values,
          v,
        );
        if (order == null) {
          return false;
        }
        b.columnOrder = order;
      case 'crossDataSet':
        b.crossDataSet = _opt(v);
        if (b.crossDataSet != null && b.crossWidth == null) {
          b.crossWidth = 25 * 72 / 25.4;
          if (b.crossLeft == 0) {
            b.crossLeft = _round(
              (_template.coordinateOrigin == ReportCoordinateOrigin.margin
                      ? 0
                      : _template.margins.left) +
                  50 * 72 / 25.4,
            );
          }
        }
      case 'crossBy':
        b.crossBy = _opt(v);
      case 'crossLeft':
        final double? n = _parseLen(v);
        if (n == null || n < 0) {
          return false;
        }
        b.crossLeft = n;
      case 'crossWidth':
        final double? n = _parseLen(v);
        if (n == null || n <= 0) {
          return false;
        }
        b.crossWidth = n;
      case 'crossRepeat':
        b.crossRepeat = _parseBool(v);
      case 'sortBy' || 'crossSortBy':
        final String? s = _opt(v);
        if (s != null) {
          try {
            for (final ({String source, bool? descending}) k
                in ReportExpression.sortKeys(s)) {
              ReportExpression.parse(k.source);
            }
          } on ReportExpressionException {
            return false;
          }
        }
        if (key == 'sortBy') {
          b.sortBy = s;
        } else {
          b.crossSortBy = s;
        }
      case 'sortDescending':
        b.sortDescending = _parseBool(v);
      case 'filter':
        b.filter = _opt(v);
      case 'groupBy':
        b.groupBy = _opt(v);
      case 'printOnFirstPage':
        b.printOnFirstPage = _parseBool(v);
      case 'printOnLastPage':
        b.printOnLastPage = _parseBool(v);
      case 'newPageBefore':
        b.newPageBefore = _parseBool(v);
      case 'newPageAfter':
        b.newPageAfter = _parseBool(v);
      case 'keepTogether':
        b.keepTogether = _parseBool(v);
      case 'repeatOnEveryPage':
        b.repeatOnEveryPage = _parseBool(v);
      default:
        return false;
    }
    return true;
  }

  bool _applyReport(String key, String v) {
    final ReportTemplate t = _template;
    if (key.startsWith('margin.')) {
      final double? n = _parseLen(v);
      if (n == null || n < 0) {
        return false;
      }
      switch (key) {
        case 'margin.top':
          t.margins.top = n;
        case 'margin.bottom':
          t.margins.bottom = n;
        case 'margin.left':
          t.margins.left = n;
        case 'margin.right':
          t.margins.right = n;
        default:
          return false;
      }
      return true;
    }
    if (key == 'var+' || key.startsWith('vfolder')) {
      return _applyVariableFolder(t, key, v);
    }
    if (key == 'color+') {
      final int eq = v.indexOf('=');
      if (eq <= 0) {
        return false;
      }
      final String name = v.substring(0, eq).trim();
      final String value = v.substring(eq + 1).trim();
      if (name.isEmpty) {
        return false;
      }
      if (ReportColor.tryParse(value) == null) {
        return false;
      }
      t.colors[name] = value;
      return true;
    }
    if (key.startsWith('color.')) {
      final String name = key.substring(6);
      if (v.trim().isEmpty) {
        return t.colors.remove(name) != null;
      }
      if (ReportColor.tryParse(v) == null) {
        return false;
      }
      t.colors[name] = v.trim();
      return true;
    }
    if (key.startsWith('var.')) {
      return _applyVariable(t, key, v);
    }
    switch (key) {
      case 'name':
        final String name = v.trim();
        if (name.isEmpty) {
          return false;
        }
        if (isDesignPage && name != t.name) {
          final bool taken = t.subreports.keys.any(
            (String s) =>
                s != t.name && s.toLowerCase() == name.toLowerCase(),
          );
          if (taken || !ReportPackage.isValidKey(name)) {
            _notice = taken
                ? 'Another page or subreport has that name'
                : 'A page name has letters without accents, digits, - and _';
            return false;
          }
        }
        t.name = name;
      case 'isRtl':
        t.isRtl = _parseBool(v);
      case 'mirrorRtl':
        t.mirrorRtl = _parseBool(v);
      case 'script':
        t.script = v.trim();
      case 'defaultFont':
        t.defaultFont = v.trim();
      case 'defaultFontSize':
        final double? n = _parseNum(v);
        if (n == null || n <= 0) {
          return false;
        }
        t.defaultFontSize = n;
      case 'language':
        if (!ReportFormatter.languages.containsKey(v)) {
          return false;
        }
        t.formats = t.formats.copyWith(language: v);
      case 'unit':
        final ReportUnit? u = reportEnumByName(ReportUnit.values, v);
        if (u == null) {
          return false;
        }
        t.unit = u;
      case 'pageSize':
        final ReportPageSize? s = ReportPageSize.byName(v);
        if (s == null) {
          return false;
        }
        t.pageSize = s;
      case 'orientation':
        final ReportOrientation? o = reportEnumByName(
          ReportOrientation.values,
          v,
        );
        if (o == null) {
          return false;
        }
        t.orientation = o;
      case 'endless':
        t.endless = _parseBool(v);
      case 'visibleWhen':
        t.visibleWhen = _opt(v);
      case 'resetPageNumbers':
        t.resetPageNumbers = _parseBool(v);
      case 'watermark':
        if (v.trim().isEmpty) {
          t.watermark = null;
        } else {
          (t.watermark ??= ReportWatermark()).text = v;
        }
      case 'watermark.color':
        t.watermark?.color = _opt(v);
      case 'watermark.fontSize':
        final double? n = _parseNum(v);
        if (v.trim().isNotEmpty && (n == null || n <= 0)) {
          return false;
        }
        t.watermark?.fontSize = n;
      case 'watermark.angle':
        final double? n = _parseNum(v);
        if (v.trim().isNotEmpty && n == null) {
          return false;
        }
        t.watermark?.angle = n?.round();
      case 'watermark.bold':
        t.watermark?.bold = _parseBool(v);
      case 'watermark.visibleWhen':
        t.watermark?.visibleWhen = _opt(v);
      case 'coordinateOrigin':
        final ReportCoordinateOrigin? o = reportEnumByName(
          ReportCoordinateOrigin.values,
          v,
        );
        if (o == null) {
          return false;
        }
        t.coordinateOrigin = o;
      default:
        return false;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _subreport
      ?..removeListener(_syncSubreport)
      ..dispose();
    _subreport = null;
    textEditor.bridge.detach();
    propertyEditor.bridge.detach();
    super.dispose();
  }
}

class _ShapeRows {
  const _ShapeRows({
    required this.bytes,
    required this.columns,
    required this.sources,
    required this.rows,
  });

  const _ShapeRows.empty()
    : bytes = null,
      columns = const <String>[],
      sources = const <String>[],
      rows = const <Map<String, Object?>>[];

  final Uint8List? bytes;
  final List<String> columns;
  final List<String> sources;
  final List<Map<String, Object?>> rows;

  int indexOf(String column) {
    final String want = column.trim().toLowerCase();
    for (int i = 0; i < columns.length; i++) {
      if (columns[i].toLowerCase() == want) {
        return i;
      }
    }
    return -1;
  }

  List<Object?> asList() => <Object?>[
    for (final Map<String, Object?> row in rows) Map<String, Object?>.of(row),
  ];
}
