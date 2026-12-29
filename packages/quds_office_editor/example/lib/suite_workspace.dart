import 'studio_downloads_manager.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crisp_diacritics/crisp_diacritics.dart'
    show Amount, MarkKind, MarkOption, MarkedScript;
import 'package:crisp_link_safety_flutter/crisp_link_safety_flutter.dart';
import 'package:desktop_drop/desktop_drop.dart' as desktop;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as print_pdf show PdfPageFormat;
import 'package:printing/printing.dart' show Printing;
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_proofing_harper/quds_proofing_harper.dart';
import 'package:quds_proofing_spacy/quds_proofing_spacy_grammar.dart';
import 'package:share_plus/share_plus.dart';

import 'sample_library.dart';
import 'studio_about.dart';
import 'studio_active_assistant.dart';
import 'studio_assistant_client.dart';
import 'studio_assistant_panel.dart';
import 'studio_assistant_settings.dart';
import 'studio_assistant_tools.dart';
import 'studio_error_text.dart';
import 'studio_file_assistant.dart';
import 'studio_catalog_strings.dart';
import 'studio_chrome.dart';
import 'studio_table_size_picker.dart';
import 'studio_material_theme.dart';
import 'studio_page_layout_dialog.dart';
import 'studio_paragraph_dialog.dart';
import 'studio_ribbon_customization.dart';
import 'studio_review_strip.dart';
import 'studio_ribbon_preferences.dart';
import 'studio_script_keyboard.dart';
import 'studio_script_keyboard_host.dart';
import 'studio_script_keyboard_pane.dart';
import 'studio_marker_dialog.dart';
import 'studio_marker_models.dart';
import 'studio_marks_review_dialog.dart';
import 'studio_script_marks.dart';
import 'studio_settings.dart';
import 'studio_sheet_dialogs.dart';
import 'studio_shortcuts.dart';
import 'studio_desktop_menu.dart';
import 'studio_diagnostics.dart';
import 'studio_document_recovery.dart';
import 'studio_document_session.dart';
import 'studio_document_tabs.dart';
import 'studio_files.dart';
import 'studio_fonts.dart';
import 'studio_recent_files.dart';
import 'studio_find_pane.dart';
import 'studio_iso_image.dart';
import 'studio_iso_image_dialog.dart';
import 'studio_linguistic_analysis.dart';
import 'studio_link_dialog.dart';
import 'studio_link_safety.dart';
import 'studio_locale.dart';
import 'studio_mail.dart';
import 'studio_demo_data_stub.dart'
    if (dart.library.io) 'studio_demo_data.dart'
    as demo;
import 'studio_calendar_unavailable.dart'
    if (dart.library.io) 'studio_calendar.dart';
import 'studio_contacts_unavailable.dart'
    if (dart.library.io) 'studio_contacts.dart';
import 'studio_notes_unavailable.dart' if (dart.library.io) 'studio_notes.dart';
import 'studio_mail_compose_request.dart';
import 'studio_connections_unavailable.dart'
    if (dart.library.io) 'studio_connections_dialog.dart';
import 'studio_sheet_tabs.dart';
import 'studio_strings.dart';
import 'studio_tasks_unavailable.dart' if (dart.library.io) 'studio_tasks.dart';
import 'studio_pdf_gallery.dart';
import 'studio_pdf_gallery_dialog.dart';
import 'studio_pdf_go_to.dart';
import 'studio_pdf_location.dart' show studioBookmarkLocation;
import 'studio_pdf_forms.dart';
import 'studio_pdf_layers.dart';
import 'studio_pdf_navigation_edit.dart';
import 'studio_pdf_navigation_menu.dart';
import 'studio_pdf_office.dart';
import 'studio_pdf_ocr.dart';
import 'studio_pdf_organizer.dart';
import 'studio_pdf_password.dart';
import 'studio_pdf_outline_presentation.dart';
import 'studio_pdf_properties.dart';
import 'studio_pdf_reading_pane.dart';
import 'studio_pdf_redacted_copy.dart';
import 'studio_pdf_redaction_dialog.dart';
import 'studio_pdf_redaction_marks.dart';
import 'studio_pdf_restricted_print.dart';
import 'studio_ocr_model.dart';
import 'studio_pdf_tools.dart';
import 'studio_pdf_surface.dart';
import 'studio_pdf_thumbnails.dart';
import 'studio_arabic_morph_host.dart';
import 'studio_language_id_host.dart';
import 'studio_hunspell_host.dart';
import 'studio_spacy_host.dart';
import 'studio_spacy_setup.dart';
import 'studio_window.dart';
import 'studio_zotero.dart';
import 'studio_plural.dart';
import 'studio_pdf_archive.dart';
import 'studio_pdf_archive_dialog.dart';
import 'studio_picture_wrap.dart';
import 'studio_picture_outline_dialog.dart';
import 'studio_print_dialog.dart';

part 'suite_workspace_scripts.dart';
part 'suite_workspace_settings.dart';

Uint8List _buildOrganizedPdf(PdfPageOrganizerPlan plan) => plan.buildPdf();

enum SuiteApp { word, excel, powerpoint, pdf }

const _studioAssistantEnabled = bool.fromEnvironment(
  'CRISPOFFICE_ASSISTANT_ENABLED',
  defaultValue: true,
);

enum SuiteLook { light, dark, highContrast }

enum _SavePhase { idle, picking, saving }

enum _RibbonTab {
  file,
  home,
  insert,
  layout,
  review,
  formulas,
  data,
  design,
  transitions,
  animations,
  view,
}

class SuiteWorkspace extends StatefulWidget {
  const SuiteWorkspace({
    super.key,
    this.zoteroTransportFactory,
    this.ribbonPreferences,
    this.settingsStore,
    this.recentFiles,
    this.documentRecovery,
    this.initialWord,
    this.initialWorkbook,
    this.initialPresentation,
    this.mailBuilder,
    this.demoData = false,
    this.assistantClientFactory,
    this.assistantSettingsStore,
    this.markerModels,
  });

  /// Creates a connection owned by one Zotero workspace. Hosts may supply
  /// their own client configuration; the workspace disposes it when closed.
  final StudioZoteroTransport Function()? zoteroTransportFactory;

  /// Optional shared preferences; the host owns an injected instance.
  final StudioRibbonPreferences? ribbonPreferences;

  /// Where the Studio settings persist; defaults to the platform store
  /// (in memory under `flutter test`).
  final StudioSettingsStore? settingsStore;
  final StudioRecentFiles? recentFiles;
  final StudioDocumentRecovery? documentRecovery;

  /// Documents (and their window titles) opened instead of the built-in
  /// samples, e.g. for demos and store screenshots.
  final ({String name, WmlDocument document})? initialWord;
  final ({String name, SmlWorkbook workbook})? initialWorkbook;
  final ({String name, PmlPresentation presentation})? initialPresentation;

  /// Builds the Mail page instead of the default account session. It gets
  /// the workspace strings and the title bar; hosts such as screenshot
  /// tests use it to show Mail without contacting a server.
  final Widget Function(StudioStrings strings, WidgetBuilder chrome)?
  mailBuilder;

  /// Shows clearly fictional demo Mail and Calendar data for recordings and
  /// walkthroughs. The shipping default is false.
  final bool demoData;

  /// Optional BYOK assistant dependencies. The workspace owns clients returned
  /// by the factory; settings and credentials remain outside document files.
  final StudioAssistantClient Function()? assistantClientFactory;
  final StudioAssistantSettingsStore? assistantSettingsStore;

  /// The models that add marks; those of the app by default.
  final StudioMarkerModels? markerModels;

  @override
  State<SuiteWorkspace> createState() => _SuiteWorkspaceState();
}

class _SuiteWorkspaceState extends State<SuiteWorkspace> {
  SuiteApp _app = SuiteApp.word;
  VoidCallback? _newMailItem;
  VoidCallback? _newTaskItem;
  VoidCallback? _newCalendarItem;
  VoidCallback? _newContact;
  VoidCallback? _newNote;

  bool get _productivityActive =>
      _mailOpen || _tasksOpen || _calendarOpen || _contactsOpen || _notesOpen;
  VoidCallback? get _newProductivityItem => _notesOpen
      ? _newNote
      : _contactsOpen
      ? _newContact
      : _calendarOpen
      ? _newCalendarItem
      : _tasksOpen
      ? _newTaskItem
      : _mailOpen
      ? _newMailItem
      : null;

  void _createProductivityItem() {
    if (ModalRoute.isCurrentOf(context) ?? true) _newProductivityItem?.call();
  }

  bool _closingFile = false;
  bool get _hasActiveFile => !_activeSession.isClosed;
  SuiteLook _look = SuiteLook.light;
  OfficeInteractionMode _mode = OfficeInteractionMode.editing;
  _RibbonTab _tab = _RibbonTab.home;
  final _editorTabs = <SuiteApp, _RibbonTab>{};
  StudioLanguage _language = StudioLanguage.ofDevice();
  bool get _arabic => _language == StudioLanguage.ar;
  set _arabic(bool value) =>
      _language = value ? StudioLanguage.ar : StudioLanguage.en;
  StudioStrings get _strings => StudioStrings(_language);
  String _t(String en, String de, String ar) => switch (_language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };
  var _wordRulers = true;

  /// The text of documents is as wide as the window, not as their pages.
  var _wordWraps = false;
  var _showWordFormattingMarks = false;
  var _sheetGridlines = true;
  var _sheetHeaders = true;
  var _slideHandles = true;
  var _showNotes = false;
  var _showComments = false;
  var _showOutline = false;
  var _showAssistant = false;
  final _assistantPanelKey = GlobalKey();
  StudioAssistantClient? _assistantClient;
  late final _assistantSettings =
      widget.assistantSettingsStore ?? StudioAssistantSettingsStore();
  late final StudioRibbonPreferences _ribbonPreferences;
  Map<String, String> _shortcutOverrides = const <String, String>{};
  final _workspaceDirectionChord = OfficeDirectionKeyChord();

  late final StudioScriptKeyboard _scriptKeyboard = _createScriptKeyboard();
  (String, bool, Map<String, String>, Map<String, String>)?
  _scriptKeyboardShown;
  StudioScriptKeyboardHostState? _scriptKeyboardHost;
  (bool, bool, StudioLanguage, Color, ThemeData, ShortcutActivator?)?
  _scriptKeyboardHosted;
  bool _showScriptKeyboard = false;
  bool _changingScript = false;

  /// Whether each word is shown before the rules add marks to it.
  bool _reviewMarks = false;
  WmlDocument? _kitabCheckedFor;
  late final _StudioSettingsBinding _settings = _StudioSettingsBinding(
    widget.settingsStore ?? StudioSettingsStore(),
  );
  OfficeLengthUnit _lengthUnit = OfficeLengthUnit.millimeters;
  var _showAnimPane = true;

  /// In a window as narrow as a phone's the pane takes much of the slide, so
  /// that it opens only when asked for.
  var _showNarrowAnimPane = false;
  var _showSheetNav = true;
  Timer? _pasteOptionsTimer;
  bool get _showPasteOptions =>
      _app == SuiteApp.word &&
      _canMutate &&
      _pasteOptionsTimer != null &&
      _word.canFormatLastPaste;
  final GlobalKey _settingsButtonKey = GlobalKey();
  final GlobalKey _themeScopeKey = GlobalKey();
  final GlobalKey _accountButtonKey = GlobalKey();
  final FocusNode _wordFocus = FocusNode(debugLabel: 'studio-word');
  final FocusNode _sheetFocus = FocusNode(debugLabel: 'studio-sheet');
  final FocusNode _slideFocus = FocusNode(debugLabel: 'studio-slide');

  final _wordRecoveryIds = Expando<String>();
  var _wordSession = StudioDocumentSession<WordEditorController>(
    'CrispOffice product brief.docx',
  );
  var _sheetSession = StudioDocumentSession<SheetEditorController>(
    'Budget.xlsx',
  );
  var _slideSession = StudioDocumentSession<SlideEditorController>(
    'Studio deck.pptx',
  );
  var _pdfSession = StudioDocumentSession<PdfEditorController>('Studio.pdf');

  /// Every open document per editor in tab order, including the active one.
  late final Map<SuiteApp, List<StudioDocumentSession<Object>>> _openDocuments =
      {
        for (final app in SuiteApp.values) app: [_session(app)],
      };

  StudioDocumentSession<Object> _session(SuiteApp app) => switch (app) {
    SuiteApp.word => _wordSession,
    SuiteApp.excel => _sheetSession,
    SuiteApp.powerpoint => _slideSession,
    SuiteApp.pdf => _pdfSession,
  };

  StudioDocumentSession<Object> get _activeSession => _session(_app);
  WordEditorController get _word => _wordSession.controller!;
  String get _wordName => _wordSession.name;
  String get _sheetName => _sheetSession.name;
  String get _slideName => _slideSession.name;
  String get _pdfName => _pdfSession.name;
  String? get _pdfPath => _pdfSession.writablePath;

  final ZoteroSession _zoteroSession = ZoteroSession();
  bool _zoteroOpen = false;
  int _zoteroHostGeneration = 0;
  SheetEditorController? get _sheetController => _sheetSession.controller;
  SlideEditorController? get _slidesController => _slideSession.controller;
  PdfEditorController? get _pdfController => _pdfSession.controller;
  Object? _lastPdfChromeKey;
  final _pdfViewportPage = ValueNotifier<int>(0);
  final _pdfStatusRevision = ValueNotifier<int>(0);

  // Only the active document of an editor drives the workspace chrome, so
  // _activateDocument moves these listeners along with the slot.
  SheetEditorController get _sheet =>
      _sheetSession.controller ??= (_createSheet()..addListener(_rebuild));
  SlideEditorController get _slides =>
      _slideSession.controller ??= (_createSlides()..addListener(_rebuild));
  PdfEditorController get _pdf =>
      _pdfSession.controller ??= (_createPdf()..addListener(_rebuildPdfChrome));
  WmlDocument? _commentDraftDocument;
  final Map<int, _CommentReplyDraft> _commentReplyDrafts =
      <int, _CommentReplyDraft>{};
  Timer? _commentReviewTimer;
  final TextEditingController _pdfFind = TextEditingController();
  Timer? _pdfFindDebounce;
  final TextEditingController _slideNotesEdit = TextEditingController();
  int _notesSlideIndex = -1;
  final VirtualViewport _commentViewport = VirtualViewport();
  final GlobalKey _commentCanvasKey = GlobalKey(
    debugLabel: 'studio-comment-caret-context',
  );
  OverlayEntry? _commentContextMenu;
  bool Function()? _commentContextIsCurrent;
  bool _commentContextKeyboard = false;
  OverlayEntry? _slideSorterMenu;
  var _savePhase = _SavePhase.idle;
  var _saveHeavy = false;
  var _saveProgress = 0.0;
  String? _saveDisplayName;
  Timer? _saveTicker;
  var _opening = false;
  var _handlingPickedFile = false;
  var _documentDropActive = false;
  final _wordFileDropKey = GlobalKey();
  WordEditorController? _wordOpenPreview;
  var _openHeavy = false;
  var _openProgress = 0.0;
  var _openStage = 'archive';
  String? _openDetail;
  String _openName = '';
  Timer? _openTicker;

  late final StudioPdfViewerEvents _pdfEvents;
  var _pdfNightMode = false;
  var _pdfSwipeHorizontal = false;
  var _pdfPageSnap = true;
  var _pdfPageFling = true;
  var _pdfEnableSwipe = true;
  var _pdfShowScroll = true;
  var _pdfPreventLinks = false;
  PdfFitPolicy _pdfFitPolicy = PdfFitPolicy.width;
  StudioPdfSampleKind _galleryKind = StudioPdfSampleKind.templates;
  String _galleryGroup = StudioPdfGallery.templateGroups.first;
  String? _gallerySampleId;

  OfficeSurfaceConfig? _cachedConfig;
  Object? _configKey;
  var _rebuildScheduled = false;
  var _slideshowFullscreen = false;
  var _findOpen = false;
  var _pdfSideTab = 0; // Page previews, bookmarks, then reading order.
  final ValueNotifier<int> _navigationRevision = ValueNotifier<int>(0);
  final _pdfOutline = StudioPdfOutlinePresentation();
  OverlayEntry? _pdfNavigationMenu;
  PdfFile? _pdfNavigationMenuFile;
  var _findReplace = false;
  var _printPreview = false;
  static const MethodChannel _aboutChannel = MethodChannel('crispoffice/about');
  bool _nativeDialogOpen = false;
  bool _mailOpen = false;
  bool _mailEverOpened = false;
  bool _tasksOpen = false;
  bool _tasksEverOpened = false;
  bool _calendarOpen = false;
  bool _calendarEverOpened = false;
  bool _contactsOpen = false;
  bool _contactsEverOpened = false;
  bool _notesOpen = false;
  bool _notesEverOpened = false;

  @override
  void initState() {
    super.initState();
    _ribbonPreferences = widget.ribbonPreferences ?? StudioRibbonPreferences();
    _ribbonPreferences.addListener(_ribbonPreferencesChanged);
    unawaited(_ribbonPreferences.load());
    _aboutChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'show' && mounted) {
        await _showNativeDialog(_showAbout);
      }
    });
    _pdfEvents = StudioPdfViewerEvents(
      onChanged: () {
        scheduleMicrotask(() {
          if (mounted) _pdfStatusRevision.value++;
        });
      },
    );
    _wordSession.controller = WordEditorController(
      document: widget.initialWord?.document ?? SampleLibrary.wordBriefing(),
    );
    _word.viewport.fit = ViewportFit.narrow;
    _word.onFollowExternalLink = _openExternalLink;
    _wordSession.name = widget.initialWord?.name ?? _wordName;
    _sheetSession.name = widget.initialWorkbook?.name ?? _sheetName;
    _slideSession.name = widget.initialPresentation?.name ?? _slideName;
    _bindHostActions(_word);
    studioSpacyHost.addListener(_syncSpacyGrammar);
    unawaited(studioSpacyHost.restoreGrammarOptIn().catchError((Object _) {}));
    // Re-verifies dictionaries the user installed earlier (no network).
    studioHunspellHost.addListener(_syncHunspell);
    unawaited(studioHunspellHost.refresh().catchError((Object _) {}));
    // Re-verifies and loads an installed Arabic morphology database (no
    // network); nothing happens until the user has downloaded it.
    studioArabicMorphHost.addListener(_syncArabicMorph);
    unawaited(studioArabicMorphHost.refresh().catchError((Object _) {}));
    // The bundled language model (no network): once loaded, proofing routes
    // paragraphs by their detected language unless the user turns it off.
    studioLanguageIdHost.addListener(_syncLanguageId);
    _syncLanguageId();
    unawaited(studioLanguageIdHost.load().catchError((Object _) {}));
    _word.addListener(_rebuildWord);
    // Proofing results and settings reach panes and comment canvases built
    // here; they notify rarely, unlike edits (see _rebuildWord).
    _wordProofing = _word.proofing..addListener(_rebuildWordProofing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      StudioWindow.setTitle('$_chromeTitle — CrispOffice');
    });
    unawaited(_restoreSettings());
  }

  WordEditorController _createWord() {
    final controller = WordEditorController()
      ..onFollowExternalLink = _openExternalLink
      ..viewport.fit = ViewportFit.narrow;
    _bindHostActions(controller);
    controller.proofing
      ..enabled = _word.proofing.enabled
      ..schedule = _word.proofing.schedule;
    return controller;
  }

  PdfEditorController _createPdf() =>
      PdfEditorController.fromBytes(studioSamplePdf())
        ..onOpenUri = (raw) {
          unawaited(_openDocumentUri(raw));
        };

  SheetEditorController _createSheet([SmlWorkbook? workbook]) {
    final controller = SheetEditorController(
      workbook:
          workbook ??
          widget.initialWorkbook?.workbook ??
          SampleLibrary.excelBudget(),
      formulaLocale:
          widget.initialWorkbook?.workbook.formulaLocale ??
          WidgetsBinding.instance.platformDispatcher.locale.toString(),
    );
    _bindHostActions(controller);
    return controller;
  }

  SlideEditorController _createSlides([PmlPresentation? presentation]) {
    final controller = SlideEditorController(
      presentation:
          presentation ??
          widget.initialPresentation?.presentation ??
          SampleLibrary.slideDeck(),
    );
    _bindHostActions(controller);
    controller.onPlayMedia = (PmlShape shape) {
      _toast(
        _t(
          'Playing ${shape.mediaName}',
          '${shape.mediaName} wird abgespielt',
          'تشغيل ${shape.mediaName}',
        ),
      );
    };
    return controller;
  }

  /// Word notifies on every keystroke and caret move. Most of the chrome
  /// (ribbon, panes, title) only shows formatting, selection and history
  /// state, so the workspace rebuilds when [_wordChromeKey] changes; the
  /// status line listens to the controller itself. Anything not in the key
  /// is refreshed by one trailing rebuild after notifications pause.
  void _rebuildWord() {
    if (_app == SuiteApp.pdf) return;
    if (_app != SuiteApp.word) {
      _rebuild();
      return;
    }
    final List<Object?> key = _wordChromeKey();
    if (_lastWordChromeKey != null && listEquals(key, _lastWordChromeKey)) {
      _rebuildSideEffects();
      _wordChromeTimer?.cancel();
      _wordChromeTimer = Timer(_wordChromeSettle, () {
        _wordChromeTimer = null;
        if (_app == SuiteApp.pdf) return;
        _rebuild();
        // The editor may already be idle. _rebuild queues a post-frame
        // callback, which by itself does not request the frame it needs.
        WidgetsBinding.instance.ensureVisualUpdate();
      });
      return;
    }
    _wordChromeTimer?.cancel();
    _wordChromeTimer = null;
    _rebuild();
  }

  void _rebuildWordProofing() {
    // Background proofing remains available when the user returns to Word.
    if (_app != SuiteApp.pdf) _rebuild();
  }

  final _wordViewportPage = ValueNotifier<int>(0);
  late Listenable _wordStatusChanges = Listenable.merge([
    _word,
    _wordViewportPage,
  ]);
  double _wordPointerScale = 1;

  void _wordViewportChanged() {
    final page = _word.visiblePageIndex;
    final previousPage = _wordViewportPage.value;
    _wordViewportPage.value = page;
    final scale = _word.viewport.scale;
    if (_wordPointerScale != scale) {
      _wordPointerScale = scale;
      _word.refreshView();
      return;
    }
    // Only the View ribbon's page navigation buttons depend on whether
    // scrolling reached the first or last page.
    final lastPage = _word.pageCount - 1;
    if (_app == SuiteApp.word &&
        _tab == _RibbonTab.view &&
        ((previousPage == 0) != (page == 0) ||
            (previousPage == lastPage) != (page == lastPage))) {
      setState(() {});
    }
  }

  static const Duration _wordChromeSettle = Duration(milliseconds: 400);
  Timer? _wordChromeTimer;
  List<Object?>? _lastWordChromeKey;
  WordProofingSession? _wordProofing;

  /// Everything the Word chrome shows that typing can change.
  List<Object?> _wordChromeKey() {
    final WordEditorController w = _word;
    final List<WmlParagraph> paras = w.isEditingHeaderFooter
        ? const <WmlParagraph>[]
        : w.document.paragraphs.toList();
    final int at = w.documentCaret.paragraphIndex;
    final WmlParagraph? para = at >= 0 && at < paras.length ? paras[at] : null;
    final WmlParagraphProps? pp = para?.properties;
    // Body typing: derive caret run, table and section from the paragraph
    // already found instead of walking the document once per getter (each
    // of activeRunProps, tableAtCaret and sectionAtCaret lists every
    // paragraph). Other editing targets keep the controller's getters.
    final bool body =
        para != null &&
        !w.isEditingComment &&
        !w.isEditingHeaderFooter &&
        w.noteEditingTarget == null;
    final WmlRunProps run = body
        ? WmlRunEdit.propsAt(para, w.documentCaret.logicalIndex)
        : w.activeRunProps;
    return <Object?>[
      w.document,
      w.config,
      w.canUndo,
      w.canRedo,
      w.isDirty,
      w.pageCount,
      w.viewport.scale,
      at,
      w.documentCaret.isCollapsed,
      w.isEditingComment,
      w.isEditingHeaderFooter,
      w.isEditingHeader,
      w.isEditingFooter,
      w.editingHeaderFooterVariant,
      w.editingSectionIndex,
      w.selectedCommentId,
      w.selectedVisual,
      w.selectedEquation,
      w.selectedRevision,
      // Not selectedProofingIssue: validating it captures the document for
      // proofing on every keystroke.
      w.chosenProofingIssue,
      body ? WordTable.locationOfParagraph(w.document, para) : w.tableAtCaret,
      body
          ? w.document.sections[w.document.sectionIndexOf(para)]
          : w.sectionAtCaret,
      w.reviewPaneVisible,
      w.reviewPaneTab,
      w.pictureCropMode,
      w.noteEditingTarget == null,
      w.proofing.draftConfigurationKey,
      w.document.trackRevisions,
      run.styleId,
      run.bold,
      run.italic,
      run.underline,
      run.strike,
      run.smallCaps,
      run.vertAlign,
      run.fontSizeHalfPoints,
      run.asciiFont,
      run.csFont,
      run.color,
      run.highlight,
      run.proofingLanguage,
      pp?.styleId,
      pp?.headingLevel,
      pp?.justification,
      pp?.listLabel,
      pp?.numId,
      pp?.rightToLeft,
      pp?.indent.left,
      pp?.indent.right,
      pp?.indent.firstLine,
      pp?.indent.hanging,
      pp?.spacingBefore,
      pp?.spacingAfter,
      pp?.lineSpacing,
      pp?.lineSpacingRule,
      pp?.shadingFill,
      pp?.borderColor,
      pp?.dropCapLines,
      pp?.proofingLanguage,
      para == null ? null : PaintRunText.looksRtl(para.text),
    ];
  }

  void _rebuildSideEffects() {
    _commentReviewTimer?.cancel();
    if (_commentContextMenu != null &&
        !(_commentContextIsCurrent?.call() ?? false)) {
      _dismissCommentContext();
    }
    _syncCommentReplyDrafts();
  }

  void _rebuildPdfChrome() {
    final pdf = _pdfController;
    if (pdf == null || _app != SuiteApp.pdf) return;
    final page = pdf.pageIndex;
    if (_pdfViewportPage.value != page) {
      // A controller can notify while the viewer is processing new options.
      // Keep sidebar rebuilds out of that widget update.
      scheduleMicrotask(() {
        if (mounted && identical(_pdfController, pdf)) {
          _pdfViewportPage.value = pdf.pageIndex;
        }
      });
    }
    final chrome = (
      pdf.file,
      page > 0,
      page < pdf.pageCount - 1,
      (pdf.viewport.scale * 100).round(),
      pdf.contentRevision,
      pdf.isDirty,
      pdf.canUndo,
      pdf.canRedo,
      pdf.canGoBack,
      pdf.canGoForward,
      pdf.findIndex,
      pdf.findMarks.length,
    );
    // Only the first and last pages affect the navigation commands.
    // The sidebar and footer track the actual page independently.
    if (chrome == _lastPdfChromeKey) return;
    _lastPdfChromeKey = chrome;
    _rebuild();
  }

  void _rebuild() {
    if (_pdfNavigationMenu != null &&
        !identical(_pdfNavigationMenuFile, _pdfController?.file)) {
      _dismissPdfNavigationMenu();
    }
    if (_app == SuiteApp.word) {
      _lastWordChromeKey = _wordChromeKey();
      _wordPointerScale = _word.viewport.scale;
      _wordViewportPage.value = _word.visiblePageIndex;
    }
    _commentReviewTimer?.cancel();
    if (_commentContextMenu != null &&
        !(_commentContextIsCurrent?.call() ?? false)) {
      _dismissCommentContext();
    }
    _syncCommentReplyDrafts();
    if (!mounted || _rebuildScheduled) {
      return;
    }
    _rebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildScheduled = false;
      if (mounted) {
        setState(() {
          if (_app == SuiteApp.word &&
              _tab == _RibbonTab.design &&
              _word.selectedEquation == null) {
            _tab = _visibleRibbonTabs.contains(_RibbonTab.insert)
                ? _RibbonTab.insert
                : _RibbonTab.home;
          }
        });
        StudioWindow.setTitle('$_chromeTitle — CrispOffice');
        _syncSlideshowFullscreen();
      }
    });
  }

  void _syncSlideshowFullscreen() {
    final bool want = _app == SuiteApp.powerpoint && _slides.isPresenting;
    if (want == _slideshowFullscreen) {
      return;
    }
    _slideshowFullscreen = want;
    StudioWindow.setFullScreen(want);
  }

  OfficeController get _active => switch (_app) {
    SuiteApp.word => _word,
    SuiteApp.excel => _sheet,
    SuiteApp.powerpoint => _slides,
    SuiteApp.pdf => _word,
  };

  Color get _appAccent => switch (_app) {
    SuiteApp.word => const Color(0xFF2B579A),
    SuiteApp.excel => const Color(0xFF217346),
    SuiteApp.powerpoint => const Color(0xFFB7472A),
    SuiteApp.pdf => const Color(0xFFC0392B),
  };

  Color get _accent => _look == SuiteLook.highContrast
      ? const Color(0xFFFFFF00)
      : _look == SuiteLook.dark
      ? Color.lerp(_appAccent, Colors.white, 0.48)!
      : _appAccent;

  ThemeData? _materialThemeCache;
  ThemeData? _materialThemeBase;
  Object? _materialThemeKey;

  static const _mailAccent = Color(0xFF285A93);

  /// Rebuilt only when its inputs change. A fresh ThemeData per workspace
  /// build (every keystroke) made every Theme-dependent widget rebuild and
  /// recomputed the seeded color scheme.
  ThemeData get _materialTheme {
    final base = Theme.of(context);
    final key = (_look, _appAccent);
    final cached = _materialThemeCache;
    if (cached != null &&
        identical(base, _materialThemeBase) &&
        key == _materialThemeKey) {
      return cached;
    }
    _materialThemeBase = base;
    _materialThemeKey = key;
    return _materialThemeCache = studioMaterialTheme(
      base,
      office: _officeTheme,
      accent: _appAccent,
      dark: _look != SuiteLook.light,
      highContrast: _look == SuiteLook.highContrast,
    );
  }

  BuildContext get _themedContext => _themeScopeKey.currentContext ?? context;

  OfficeTheme get _officeTheme {
    const String arabicBody = 'Tajawal';
    return switch (_look) {
      SuiteLook.light => OfficeTheme.light.copyWith(
        focusRing: _accent,
        fontFamily: arabicBody,
      ),
      SuiteLook.dark => OfficeTheme.dark.copyWith(
        focusRing: _accent,
        fontFamily: arabicBody,
      ),
      SuiteLook.highContrast => OfficeTheme.highContrast.copyWith(
        fontFamily: arabicBody,
      ),
    };
  }

  /// Editor labels in the Studio language; German also switches the
  /// editor's review, proofing and notes chrome to German.
  OfficeStrings get _officeStrings => switch (_language) {
    StudioLanguage.en => OfficeStrings.english,
    StudioLanguage.de => OfficeStrings.german,
    StudioLanguage.ar => OfficeStrings.arabic,
  };

  OfficeSurfaceConfig get _config {
    final Object key = (
      _app,
      _look,
      _mode,
      _language,
      _wordRulers,
      _showWordFormattingMarks,
      _sheetGridlines,
      _sheetHeaders,
      _slideHandles,
      _lengthUnit,
      _showNotes,
    );
    if (_cachedConfig != null && _configKey == key) {
      return _cachedConfig!;
    }
    _configKey = key;
    _cachedConfig = OfficeSurfaceConfig(
      mode: _mode,
      theme: _officeTheme,
      showRulers: _app == SuiteApp.word && _wordRulers,
      showFormattingMarks: _app == SuiteApp.word && _showWordFormattingMarks,
      showFormulaBar: true,
      showGridHeaders: _sheetHeaders,
      showGridlines: _sheetGridlines,
      showSlideHandles: _slideHandles,
      lengthUnit: _lengthUnit,
      textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
      strings: _officeStrings,
      formFactor: OfficeFormFactor.automatic,
      density: OfficeDensity.comfortable,
      adaptiveChrome: true,
      interactiveRulers: _wordRulers,
      showNotesPane: _app == SuiteApp.word && _showNotes,
    );
    return _cachedConfig!;
  }

  bool get _canMutate => _mode == OfficeInteractionMode.editing && !_opening;

  StudioRecentFiles get _recentFiles =>
      widget.recentFiles ?? StudioRecentFiles.local;

  @override
  void dispose() {
    if (_scriptKeyboardHost case final host?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (host.mounted) host.update();
      });
    }
    _scriptKeyboard.dispose();
    _assistantClient?.dispose();
    _pasteOptionsTimer?.cancel();
    _wordViewportPage.dispose();
    _pdfViewportPage.dispose();
    _pdfStatusRevision.dispose();
    for (final app in SuiteApp.values) {
      for (final session in _openDocuments[app]!) {
        session.releaseAccess();
        if (!identical(session, _session(app))) _disposeDocument(session);
      }
    }
    _wordFooterTimer?.cancel();
    _wordOpenPreview?.dispose();
    _ribbonPreferences.removeListener(_ribbonPreferencesChanged);
    if (widget.ribbonPreferences == null) _ribbonPreferences.dispose();
    _aboutChannel.setMethodCallHandler(null);
    studioSpacyHost.removeListener(_syncSpacyGrammar);
    studioHunspellHost.removeListener(_syncHunspell);
    studioArabicMorphHost.removeListener(_syncArabicMorph);
    studioLanguageIdHost.removeListener(_syncLanguageId);
    _spacyGrammarEpoch++;
    _wordChromeTimer?.cancel();
    _wordProofing?.removeListener(_rebuildWordProofing);
    _word
      ..removeListener(_rebuildWord)
      ..dispose();
    _sheetController
      ?..removeListener(_rebuild)
      ..dispose();
    _slidesController
      ?..removeListener(_rebuild)
      ..dispose();
    _pdfController
      ?..removeListener(_rebuildPdfChrome)
      ..dispose();
    _commentReviewTimer?.cancel();
    _commentReplyDrafts.clear();
    _pdfFindDebounce?.cancel();
    _pdfFind.dispose();
    _navigationRevision.dispose();
    _slideNotesEdit.dispose();
    _commentContextKeyboard = false;
    _wordFocus.dispose();
    _sheetFocus.dispose();
    _slideFocus.dispose();
    _saveTicker?.cancel();
    _openTicker?.cancel();
    _dismissCommentContext();
    OfficeContextMenu.dismiss(_slideSorterMenu);
    _slideSorterMenu = null;
    _dismissPdfNavigationMenu();
    if (_slideshowFullscreen) {
      StudioWindow.setFullScreen(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _persistSettingsIfChanged();
    _loadKitabFonts();
    _updateScriptKeyboardHost();
    StudioLocale.show(context, _language);
    final bool dark = _look != SuiteLook.light;
    return _documentDropTarget(
      _materialTheme.colorScheme.primary,
      Theme(
        data: _materialTheme,
        child: Directionality(
          textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
          child: Builder(
            key: _themeScopeKey,
            builder: (themedContext) => StudioNativeMenus(
              fileLabel: _t('File', 'Datei', 'ملف'),
              editLabel: _t('Edit', 'Bearbeiten', 'تحرير'),
              viewLabel: _t('View', 'Ansicht', 'عرض'),
              windowLabel: _t('Window', 'Fenster', 'نافذة'),
              aboutLabel: _t(
                'About CrispOffice',
                'Über CrispOffice',
                'حول CrispOffice',
              ),
              settingsLabel: '${_strings.settings}…',
              fileGroups: _fileMenuGroups,
              editGroups: _desktopEditGroups,
              viewGroups: _desktopViewGroups,
              onAbout: () => _showNativeDialog(_showAbout),
              onSettings: () => _showNativeDialog(_openSettings),
              child: CallbackShortcuts(
                bindings: _reservedShortcutBindings(),
                child: StudioWindowScope(
                  onCloseRequested: _confirmCloseWorkspace,
                  onChanged: () {
                    if (mounted) {
                      setState(() {});
                    }
                  },
                  child: Focus(
                    autofocus: true,
                    onKeyEvent: _onWorkspaceKey,
                    child: Directionality(
                      textDirection: _arabic
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      child: Scaffold(
                        backgroundColor: dark
                            ? const Color(0xFF1B1B1B)
                            : const Color(0xFFE8E8E8),
                        body: IndexedStack(
                          index: _notesOpen
                              ? 5
                              : _contactsOpen
                              ? 4
                              : _calendarOpen
                              ? 3
                              : (_tasksOpen ? 2 : (_mailOpen ? 1 : 0)),
                          children: <Widget>[
                            TickerMode(
                              enabled: !_productivityActive,
                              child: _editorPane(dark),
                            ),
                            if (_mailEverOpened)
                              _organizerPane(_mailOpen, _mailPane())
                            else
                              const SizedBox.shrink(),
                            if (_tasksEverOpened)
                              _organizerPane(
                                _tasksOpen,
                                buildStudioTasks(
                                  _t('Tasks', 'Aufgaben', 'المهام'),
                                  _closeTasks,
                                  registerNewItem: (action) =>
                                      _newTaskItem = action,
                                  language: _language,
                                  chromeBuilder: (_) => _titleBar(tasks: true),
                                  compactRibbon: _ribbonPreferences.compact,
                                  showCommandLabels:
                                      _ribbonPreferences.showCommandLabels,
                                  showGroupLabels: false,
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (_calendarEverOpened)
                              _organizerPane(
                                _calendarOpen,
                                widget.demoData
                                    ? demo.buildStudioDemoCalendar(
                                        _t('Calendar', 'Kalender', 'التقويم'),
                                        (_) => _titleBar(calendar: true),
                                        _openConnections,
                                        active: _calendarOpen,
                                        language: _language,
                                        registerNewItem: (action) =>
                                            _newCalendarItem = action,
                                        compactRibbon:
                                            _ribbonPreferences.compact,
                                        showCommandLabels: _ribbonPreferences
                                            .showCommandLabels,
                                        showGroupLabels: false,
                                      )
                                    : buildStudioCalendar(
                                        _t('Calendar', 'Kalender', 'التقويم'),
                                        (_) => _titleBar(calendar: true),
                                        _openConnections,
                                        active: _calendarOpen,
                                        language: _language,
                                        registerNewItem: (action) =>
                                            _newCalendarItem = action,
                                        compactRibbon:
                                            _ribbonPreferences.compact,
                                        showCommandLabels: _ribbonPreferences
                                            .showCommandLabels,
                                        showGroupLabels: false,
                                      ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (_contactsEverOpened)
                              _organizerPane(
                                _contactsOpen,
                                buildStudioContacts(
                                  (_) => _titleBar(contacts: true),
                                  _openConnections,
                                  writeMail: _writeMailTo,
                                  active: _contactsOpen,
                                  language: _language,
                                  registerNewItem: (action) =>
                                      _newContact = action,
                                  compactRibbon: _ribbonPreferences.compact,
                                  showCommandLabels:
                                      _ribbonPreferences.showCommandLabels,
                                  showGroupLabels: false,
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (_notesEverOpened)
                              _organizerPane(
                                _notesOpen,
                                buildStudioNotes(
                                  (_) => _titleBar(notes: true),
                                  _openConnections,
                                  active: _notesOpen,
                                  language: _language,
                                  registerNewItem: (action) =>
                                      _newNote = action,
                                  compactRibbon: _ribbonPreferences.compact,
                                  showCommandLabels:
                                      _ribbonPreferences.showCommandLabels,
                                  showGroupLabels: false,
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _slideShowFromStart() {
    if (_app != SuiteApp.powerpoint) {
      return;
    }
    if (_slides.isPresenting) {
      _slides.endShow();
      return;
    }
    if (_slides.isPreviewing) {
      _slides.endShow();
    }
    _slides.startShow(from: 0);
    _slides.startPresenter();
  }

  void _slideShowFromCurrent() {
    if (_app != SuiteApp.powerpoint) {
      return;
    }
    if (_slides.isPresenting) {
      _slides.endShow();
      return;
    }
    if (_slides.isPreviewing) {
      _slides.endShow();
    }
    _slides.startShow(from: _slides.activeSlideIndex);
    _slides.startPresenter();
  }

  void _slideShowEscape() {
    if (_app == SuiteApp.powerpoint &&
        (_slides.isPresenting || _slides.isPreviewing)) {
      _slides.endShow();
    }
  }

  void _toggleBold() {
    if (!_canMutate) return;
    switch (_app) {
      case SuiteApp.word:
        _word.applyRunFormat((WmlRunProps p) => p.bold = !p.bold);
      case SuiteApp.excel:
        _navigateOffice(_sheet, () {
          _sheet.commitPendingEdits();
          _sheet.setSelectionFontBold(!_sheet.selectionFontBold);
        });
      case SuiteApp.powerpoint:
        if (!_canEditSlideText) return;
        final shape = _slides.selected!;
        final bold =
            shape.textBold ??
            (shape.resolvedRichText.firstOrNull?.runs.firstOrNull?.bold ??
                false);
        _slides.commitPendingEdits();
        _slides.updateSelected(bold: !bold);
      case SuiteApp.pdf:
        return;
    }
  }

  void _toggleItalic() {
    if (!_canMutate || _app != SuiteApp.word) {
      return;
    }
    _word.applyRunFormat((WmlRunProps p) => p.italic = !p.italic);
  }

  void _toggleUnderline() {
    if (!_canMutate || _app != SuiteApp.word) {
      return;
    }
    _word.applyRunFormat((WmlRunProps p) {
      p.underline = p.underline == WmlUnderline.none
          ? WmlUnderline.single
          : WmlUnderline.none;
    });
  }

  bool get _canUndo =>
      _canMutate && (_app == SuiteApp.pdf ? _pdf.canUndo : _active.canUndo);

  bool get _canRedo =>
      _canMutate && (_app == SuiteApp.pdf ? _pdf.canRedo : _active.canRedo);

  void _undo() => _app == SuiteApp.pdf ? _pdf.undo() : _active.undo();

  void _redo() => _app == SuiteApp.pdf ? _pdf.redo() : _active.redo();

  void _selectAll() {
    if (_app == SuiteApp.pdf) {
      _pdf.selectAll();
      return;
    }
    _active.selectAll();
  }

  void _copy() {
    _active.copyToClipboard();
  }

  void _cut() {
    if (!_canMutate) {
      return;
    }
    _active.cutToClipboard();
  }

  void _paste() => _pasteMode(OfficePasteMode.keepSource);

  Future<void> _pasteMode(OfficePasteMode mode) async {
    if (!_canMutate) {
      return;
    }
    final controller = _active;
    if (controller is WordEditorController) {
      await controller.pasteFromClipboard(
        mode: mode,
        offerFormatting: true,
        isCurrent: () =>
            mounted &&
            _wordRouteIsCurrent &&
            !_productivityActive &&
            identical(_active, controller) &&
            _canMutate,
      );
    } else {
      await controller.pasteFromClipboard(mode: mode);
    }
    if (mounted &&
        identical(_active, controller) &&
        !_productivityActive &&
        controller is WordEditorController &&
        controller.canFormatLastPaste) {
      _pasteOptionsTimer?.cancel();
      setState(() {
        _pasteOptionsTimer = Timer(const Duration(seconds: 10), () {
          setState(_clearPasteOptions);
        });
      });
    }
  }

  void _clearPasteOptions() {
    _pasteOptionsTimer?.cancel();
    _pasteOptionsTimer = null;
    _word.discardLastPasteFormatting();
  }

  Future<void> _showNativeDialog(Future<void> Function() open) async {
    if (!mounted || _nativeDialogOpen) return;
    _nativeDialogOpen = true;
    try {
      await StudioWindow.show();
      // Mail is an inline pane. Its dialogs and the workspace dialogs share
      // the root navigator, so native About/Settings actions remain available
      // while Mail is visible. The root navigator shows them above the pane.
      if (mounted) await open();
    } finally {
      _nativeDialogOpen = false;
    }
  }

  Map<ShortcutActivator, VoidCallback>
  _baseShortcutBindings() => <ShortcutActivator, VoidCallback>{
    if (StudioWindow.isDesktop) ...<ShortcutActivator, VoidCallback>{
      _fileShortcut(LogicalKeyboardKey.keyN): _newActiveFile,
      _fileShortcut(LogicalKeyboardKey.keyO): _openFile,
      _fileShortcut(LogicalKeyboardKey.keyW): _closeActiveFile,
    },
    if (_app == SuiteApp.word) ...{
      const SingleActivator(LogicalKeyboardKey.digit8, meta: true):
          _toggleWordFormattingMarks,
      const SingleActivator(
        LogicalKeyboardKey.digit8,
        control: true,
        shift: true,
      ): _toggleWordFormattingMarks,
    },
    const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true):
        _saveFileAs,
    const SingleActivator(LogicalKeyboardKey.keyS, meta: true, shift: true):
        _saveFileAs,
    const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
    const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undo,
    const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
    const SingleActivator(LogicalKeyboardKey.keyY, meta: true): _redo,
    const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
        _redo,
    const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
        _redo,
    const SingleActivator(LogicalKeyboardKey.keyA, control: true): _selectAll,
    const SingleActivator(LogicalKeyboardKey.keyA, meta: true): _selectAll,
    const SingleActivator(LogicalKeyboardKey.keyC, control: true): _copy,
    const SingleActivator(LogicalKeyboardKey.keyC, meta: true): _copy,
    if (studioZoteroDesktopAvailable) ...{
      const SingleActivator(LogicalKeyboardKey.keyC, control: true, alt: true):
          _addEditZoteroCitation,
      const SingleActivator(LogicalKeyboardKey.keyC, meta: true, alt: true):
          _addEditZoteroCitation,
      const SingleActivator(LogicalKeyboardKey.keyR, control: true, alt: true):
          _refreshZoteroCitations,
      const SingleActivator(LogicalKeyboardKey.keyR, meta: true, alt: true):
          _refreshZoteroCitations,
    },
    const SingleActivator(LogicalKeyboardKey.keyX, control: true): _cut,
    const SingleActivator(LogicalKeyboardKey.keyX, meta: true): _cut,
    const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
    const SingleActivator(LogicalKeyboardKey.keyV, meta: true): _paste,
    const SingleActivator(
      LogicalKeyboardKey.keyV,
      control: true,
      shift: true,
    ): () =>
        _pasteMode(OfficePasteMode.keepTextOnly),
    const SingleActivator(
      LogicalKeyboardKey.keyV,
      meta: true,
      shift: true,
    ): () =>
        _pasteMode(OfficePasteMode.keepTextOnly),
    const SingleActivator(LogicalKeyboardKey.escape): _workspaceEscape,
    const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openFind,
    const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openFind,
    const SingleActivator(LogicalKeyboardKey.keyH, control: true): _openReplace,
    const SingleActivator(LogicalKeyboardKey.f3): _findNext,
    const SingleActivator(LogicalKeyboardKey.f7): _showSpelling,
    const SingleActivator(LogicalKeyboardKey.f7, shift: true):
        _word.requestThesaurus,
    const SingleActivator(LogicalKeyboardKey.keyB, control: true): _toggleBold,
    const SingleActivator(LogicalKeyboardKey.keyB, meta: true): _toggleBold,
    const SingleActivator(LogicalKeyboardKey.keyI, control: true):
        _toggleItalic,
    const SingleActivator(LogicalKeyboardKey.keyI, meta: true): _toggleItalic,
    const SingleActivator(LogicalKeyboardKey.keyU, control: true):
        _toggleUnderline,
    const SingleActivator(LogicalKeyboardKey.keyU, meta: true):
        _toggleUnderline,
    const SingleActivator(LogicalKeyboardKey.keyS, control: true): _saveFile,
    const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _saveFile,
    const SingleActivator(LogicalKeyboardKey.equal, control: true):
        _shortcutZoomIn,
    const SingleActivator(LogicalKeyboardKey.equal, meta: true):
        _shortcutZoomIn,
    const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
        _shortcutZoomIn,
    const SingleActivator(LogicalKeyboardKey.add, control: true):
        _shortcutZoomIn,
    const SingleActivator(LogicalKeyboardKey.minus, control: true):
        _shortcutZoomOut,
    const SingleActivator(LogicalKeyboardKey.minus, meta: true):
        _shortcutZoomOut,
    const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
        _shortcutZoomOut,
    const SingleActivator(LogicalKeyboardKey.digit0, control: true):
        _shortcutZoomReset,
    const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
        _shortcutZoomReset,
  };

  Map<SingleActivator, VoidCallback> _contextualShortcuts() {
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return {};
    final help = {
      const SingleActivator(LogicalKeyboardKey.f1): _openWorkspaceHelp,
    };
    if (!_hasActiveFile || !_fileActionsAvailable) return help;
    final mac = StudioWindow.isMacOS;
    return {
      ...help,
      if (!mac) const SingleActivator(LogicalKeyboardKey.f12): _saveFileAs,
      if (mac) ...{
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true): _findNext,
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true, shift: true):
            _findPrevious,
      },
      if (_app != SuiteApp.powerpoint) ...{
        const SingleActivator(LogicalKeyboardKey.f5): _goTo,
        if (!mac)
          const SingleActivator(LogicalKeyboardKey.keyG, control: true): _goTo,
      },
      if (_app == SuiteApp.pdf) ...{
        _pdfHistoryShortcut(forward: false): _pdf.goBack,
        _pdfHistoryShortcut(forward: true): _pdf.goForward,
        if (_canEditPdfNavigation) _pdfAddBookmarkShortcut: _editPdfBookmark,
        _pdfPropertiesShortcut: _openPdfProperties,
      },
      if (_app == SuiteApp.word && _wordFullFormat)
        const SingleActivator(LogicalKeyboardKey.f3, shift: true):
            _word.cycleTextCase,
      if (_app == SuiteApp.excel && _canMutate)
        const SingleActivator(LogicalKeyboardKey.f3, shift: true):
            _openFunctionGuide,
      if (_app == SuiteApp.excel && _canMutate)
        const SingleActivator(LogicalKeyboardKey.f11, shift: true): _addSheet,
      if (_app == SuiteApp.powerpoint) ...{
        const SingleActivator(LogicalKeyboardKey.f5): _slideShowFromStart,
        const SingleActivator(LogicalKeyboardKey.f5, shift: true):
            _slideShowFromCurrent,
        if (mac) ...{
          const SingleActivator(
            LogicalKeyboardKey.enter,
            meta: true,
            shift: true,
          ): _slideShowFromStart,
          const SingleActivator(LogicalKeyboardKey.enter, meta: true):
              _slideShowFromCurrent,
        },
        if (_canMutate) ...{
          if (mac)
            const SingleActivator(
              LogicalKeyboardKey.keyN,
              meta: true,
              shift: true,
            ): _addSlide
          else
            const SingleActivator(LogicalKeyboardKey.keyM, control: true):
                _addSlide,
          SingleActivator(
            LogicalKeyboardKey.keyD,
            control: !mac,
            meta: mac,
            shift: mac,
          ): _duplicateSlide,
        },
      },
    };
  }

  Future<void> _openWorkspaceHelp() async {
    final mac = StudioWindow.isMacOS;
    final command = mac ? '⌘' : 'Ctrl+';
    await showDialog<void>(
      context: _themedContext,
      builder: (context) => AlertDialog(
        title: Text(
          _t('CrispOffice Help', 'CrispOffice-Hilfe', 'مساعدة CrispOffice'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _t(
                '${command}O opens a file. ${command}W closes the current file.',
                '${command}O öffnet eine Datei. ${command}W schließt die aktuelle Datei.',
                'يفتح ${command}O ملفًا، ويغلق ${command}W الملف الحالي.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _t(
                '${command}P prints. ${command}Shift+P exports PDF.',
                '${command}P druckt. ${command}Shift+P exportiert als PDF.',
                'يطبع ${command}P، ويصدر ${command}Shift+P إلى PDF.',
              ),
            ),
            if (_app == SuiteApp.excel) ...[
              const SizedBox(height: 8),
              Text(
                _t(
                  'F2 edits a cell. ${mac ? 'Option' : 'Alt'}+Enter inserts a line break.',
                  'F2 bearbeitet eine Zelle. ${mac ? 'Option' : 'Alt'}+Eingabe fügt einen Zeilenumbruch ein.',
                  'يحرر F2 خلية، ويضيف ${mac ? 'Option' : 'Alt'}+Enter فاصل أسطر.',
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              unawaited(_openShortcutSettings());
            },
            child: Text(
              _t(
                'Keyboard shortcuts…',
                'Tastenkürzel…',
                'اختصارات لوحة المفاتيح…',
              ),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_strings.close),
          ),
        ],
      ),
    );
  }

  Future<void> _goTo() async {
    final targetApp = _app;
    if (targetApp == SuiteApp.pdf) {
      final file = _pdf.file;
      if (file == null) return;
      final target = await showStudioPdfGoTo(
        _themedContext,
        file: file,
        currentPage: _pdf.pageIndex,
        t: _t,
      );
      if (!mounted ||
          target == null ||
          _app != targetApp ||
          !identical(file, _pdf.file)) {
        return;
      }
      if (target.destination case final destination?) {
        _pdf.goToDestination(destination);
      } else {
        _pdf.goToPage(target.pageIndex);
      }
      return;
    }
    final sheet = targetApp == SuiteApp.excel;
    final label = sheet
        ? _t('Cell reference', 'Zellbezug', 'مرجع الخلية')
        : _t('Page number', 'Seitenzahl', 'رقم الصفحة');
    var input = '';
    final target = await showDialog<String>(
      context: _themedContext,
      builder: (context) => AlertDialog(
        title: Text(_t('Go To…', 'Gehe zu…', 'انتقال إلى…')),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onChanged: (value) => input = value,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input),
            child: Text(_t('Go', 'Gehe zu', 'انتقال')),
          ),
        ],
      ),
    );
    if (!mounted || target == null || targetApp != _app) return;
    try {
      if (sheet) {
        final address = target.trim();
        if (address.length > 16) throw const FormatException();
        final ref =
            _sheet.workbook
                .namedRange(address, onSheet: _sheet.sheet)
                ?.range
                .start ??
            SmlCellRef.parse(address);
        if (ref.col < 0 ||
            ref.col >= SmlWorksheet.excelColumnCount ||
            ref.row < 0 ||
            ref.row >= SmlWorksheet.excelRowCount) {
          throw const FormatException();
        }
        _navigateOffice(_sheet, () {
          _sheet.commitPendingEdits();
          _sheet.moveSelectionTo(ref);
        });
        _sheetFocus.requestFocus();
      } else {
        final page = int.tryParse(target.trim()) ?? 0;
        final pages = _word.pagedLayout.pages;
        if (page < 1 || page > pages.length) throw const FormatException();
        final first = pages[page - 1].lines.firstOrNull;
        if (first != null) _word.jumpToParagraph(first.paragraphIndex);
        if (_word.wrapsToWindow) {
          _wordFocus.requestFocus();
          return;
        }
        final viewport = _word.viewport;
        viewport.origin = Offset(
          viewport.origin.dx,
          _word.documentLaidOut.pageStackTop(
            page - 1,
            viewport.scale * 96 / 72,
          ),
        );
        _word.refresh();
        _wordFocus.requestFocus();
      }
    } on FormatException {
      _toast(_t('Invalid destination.', 'Ungültiges Ziel.', 'وجهة غير صالحة.'));
    }
  }

  static String _shortcutCode(SingleActivator key) => StudioShortcutBinding(
    keyId: key.trigger.keyId,
    control: key.control,
    shift: key.shift,
    alt: key.alt,
    meta: key.meta,
  ).encode();

  static final Map<String, List<SingleActivator>> _shortcutAliases = {
    'edit.redo': [
      const SingleActivator(LogicalKeyboardKey.keyY, meta: true),
      const SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: true,
        shift: true,
      ),
    ],
    'view.zoomIn': [
      const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true),
      const SingleActivator(LogicalKeyboardKey.add, control: true),
    ],
    'view.zoomOut': [
      const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true),
    ],
  };

  Set<String> _reservedShortcutCodes(
    Map<ShortcutActivator, VoidCallback> base,
  ) {
    final configurable = <String>{
      for (final action in StudioShortcutCatalog.actions)
        for (final mac in [false, true])
          if (action.defaultBinding(mac: mac) case final binding?)
            binding.encode(),
      for (final aliases in _shortcutAliases.values)
        for (final alias in aliases) _shortcutCode(alias),
    };
    return {
      for (final key in _contextualShortcuts().keys) _shortcutCode(key),
      if (StudioWindow.isMacOS) ...[
        _shortcutCode(
          const SingleActivator(LogicalKeyboardKey.keyH, meta: true),
        ),
        _shortcutCode(
          const SingleActivator(LogicalKeyboardKey.keyH, meta: true, alt: true),
        ),
        _shortcutCode(
          const SingleActivator(LogicalKeyboardKey.keyM, meta: true),
        ),
        _shortcutCode(
          const SingleActivator(LogicalKeyboardKey.keyM, meta: true, alt: true),
        ),
        _shortcutCode(
          const SingleActivator(LogicalKeyboardKey.keyQ, meta: true),
        ),
      ],
      for (final key in base.keys.whereType<SingleActivator>())
        if (!configurable.contains(_shortcutCode(key))) _shortcutCode(key),
    };
  }

  Map<String, String> _acceptedShortcutOverrides(
    Map<ShortcutActivator, VoidCallback> base,
  ) {
    final reserved = _reservedShortcutCodes(base);
    return {
      for (final entry in _shortcutOverrides.entries)
        if (StudioShortcutBinding.tryParse(entry.value) case final binding?)
          if (!reserved.contains(binding.encode())) entry.key: entry.value,
    };
  }

  Map<ShortcutActivator, VoidCallback> _withShortcutOverrides(
    Map<ShortcutActivator, VoidCallback> base, {
    void Function(String id, VoidCallback callback)? onMatch,
  }) {
    // Mail owns its focused key handlers. Keep the incoming empty shortcut map
    // so native text editing can reach Flutter's default text shortcuts.
    if (_productivityActive) {
      return const <ShortcutActivator, VoidCallback>{};
    }
    final overrides = _acceptedShortcutOverrides(base);
    final aliasCodes = {
      for (final aliases in _shortcutAliases.values)
        for (final alias in aliases) _shortcutCode(alias),
    };
    base.removeWhere(
      (key, _) =>
          key is SingleActivator && aliasCodes.contains(_shortcutCode(key)),
    );
    final callbacks = _shortcutCallbacks();
    if (!StudioWindow.isDesktop) {
      callbacks.remove('file.new');
      callbacks.remove('file.open');
      callbacks.remove('file.close');
    }
    final guarded = <String, VoidCallback>{
      for (final entry in callbacks.entries)
        entry.key: () {
          if (onMatch != null) {
            onMatch(entry.key, entry.value);
          } else if (_shortcutAllowed(entry.key)) {
            entry.value();
          }
        },
    };
    final merged = StudioShortcutCatalog.mergeBindings(
      base,
      overrides: overrides,
      callbacks: guarded,
      mac: StudioWindow.isMacOS,
    );
    final occupied = {
      for (final key in merged.keys.whereType<SingleActivator>())
        _shortcutCode(key),
    };
    // Preserve established alternate keys only while that action still uses
    // its default. A remap must remove the old Ctrl+Y/keypad route as well.
    for (final entry in _shortcutAliases.entries) {
      final callback = guarded[entry.key];
      if (callback == null || overrides.containsKey(entry.key)) continue;
      for (final alias in entry.value) {
        if (occupied.add(_shortcutCode(alias))) merged[alias] = callback;
      }
    }
    return merged;
  }

  Map<ShortcutActivator, VoidCallback> _reservedShortcutBindings() {
    if (_productivityActive || !_hasActiveFile) {
      return const <ShortcutActivator, VoidCallback>{};
    }
    final base = _baseShortcutBindings();
    final reserved = _reservedShortcutCodes(base);
    return {
      for (final entry in base.entries)
        if (entry.key is! SingleActivator ||
            reserved.contains(_shortcutCode(entry.key as SingleActivator)))
          entry.key: entry.value,
    };
  }

  Set<String> _managedShortcutCodes(Map<ShortcutActivator, VoidCallback> base) {
    final overrides = _acceptedShortcutOverrides(base);
    final callbacks = _shortcutCallbacks();
    if (!StudioWindow.isDesktop) {
      callbacks.remove('file.new');
      callbacks.remove('file.open');
      callbacks.remove('file.close');
    }
    return {
      for (final action in StudioShortcutCatalog.actions)
        if (callbacks.containsKey(action.id)) ...{
          for (final mac in [false, true])
            if (action.defaultBinding(mac: mac) case final binding?)
              binding.encode(),
          if (overrides[action.id] case final stored?)
            StudioShortcutBinding.tryParse(stored)!.encode(),
          for (final alias
              in _shortcutAliases[action.id] ?? <SingleActivator>[])
            _shortcutCode(alias),
        },
    };
  }

  KeyEventResult _dispatchConfiguredShortcut(
    KeyEvent event, {
    OfficeController? document,
  }) {
    if (!mounted || (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (event is KeyDownEvent &&
        (key.keyId >= LogicalKeyboardKey.f1.keyId &&
                key.keyId <= LogicalKeyboardKey.f12.keyId ||
            keyboard.isControlPressed ||
            keyboard.isMetaPressed ||
            (_app == SuiteApp.pdf && keyboard.isAltPressed)) &&
        _focusedTextInput == null &&
        (document == null ||
            (_app != SuiteApp.pdf && identical(document, _active)))) {
      for (final entry in _contextualShortcuts().entries) {
        if (entry.key.accepts(event, keyboard)) {
          _workspaceDirectionChord.reset();
          entry.value();
          return KeyEventResult.handled;
        }
      }
    }
    final code = StudioShortcutBinding(
      keyId: event.logicalKey.keyId,
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      meta: keyboard.isMetaPressed,
    ).encode();
    final base = _baseShortcutBindings();
    if (!_managedShortcutCodes(base).contains(code)) {
      return KeyEventResult.ignored;
    }
    // A document must not fall back to an old default after its host retired
    // the chord. Native text fields, however, retain their own default keys.
    final declined = document == null
        ? KeyEventResult.ignored
        : KeyEventResult.handled;
    if (document != null) _workspaceDirectionChord.reset();
    if (_productivityActive ||
        !mounted ||
        !_wordRouteIsCurrent ||
        (document != null &&
            (_app == SuiteApp.pdf || !identical(document, _active)))) {
      return declined;
    }
    if (document != null) {
      final composing = switch (document) {
        WordEditorController controller => controller.input.composing,
        SheetEditorController controller =>
          controller.cellEditor.bridge.composing,
        SlideEditorController controller =>
          controller.textEditor.bridge.composing,
        _ => TextRange.empty,
      };
      if (composing.isValid && !composing.isCollapsed) return declined;
    }
    var dispatched = false;
    final bindings = _withShortcutOverrides(
      base,
      onMatch: (id, callback) {
        if (_shortcutAllowed(id)) {
          dispatched = true;
          callback();
        }
      },
    );
    for (final entry in bindings.entries) {
      if (entry.key.accepts(event, keyboard)) {
        entry.value();
        break;
      }
    }
    if (dispatched) _workspaceDirectionChord.reset();
    return dispatched ? KeyEventResult.handled : declined;
  }

  EditableText? get _focusedTextInput {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final widget = focusContext?.widget;
    return widget is EditableText
        ? widget
        : focusContext?.findAncestorWidgetOfExactType<EditableText>();
  }

  KeyEventResult _onWorkspaceKey(FocusNode node, KeyEvent event) {
    if (_productivityActive &&
        event is KeyDownEvent &&
        (_menuBinding('file.new')?.accepts(event, HardwareKeyboard.instance) ??
            false)) {
      _createProductivityItem();
      return KeyEventResult.handled;
    }
    final shortcut = _dispatchConfiguredShortcut(event);
    if (shortcut != KeyEventResult.ignored) return shortcut;
    if (_focusedTextInput != null) {
      _workspaceDirectionChord.reset();
      return KeyEventResult.ignored;
    }
    return _onWorkspaceDirectionKey(node, event);
  }

  bool _shortcutAllowed(String id) {
    if (!mounted) return false;
    // Native text Actions remain valid in Mail or a dialog. Their fallback
    // separately refuses to reach a hidden document.
    if (id.startsWith('edit.')) {
      return _hasActiveFile || _focusedTextInput != null;
    }
    if (_productivityActive || !_wordRouteIsCurrent) {
      return false;
    }
    if (id == 'file.new' || id == 'file.open') return _fileActionsAvailable;
    if (!_hasActiveFile) return false;
    if (id == 'view.nextDocument' || id == 'view.previousDocument') {
      return _canSwitchDocument && _openDocuments[_app]!.length > 1;
    }
    if (id.startsWith('file.')) return _fileActionsAvailable;
    if (id == 'view.scriptKeyboard') return _app != SuiteApp.pdf;
    final textInput = _focusedTextInput != null;
    if (id == 'view.formattingMarks') {
      return _app == SuiteApp.word && !_printPreview && !textInput;
    }
    final commentFormatting =
        id == 'format.bold' ||
        id == 'format.italic' ||
        id == 'format.underline';
    if (id == 'format.bold' && _app != SuiteApp.word) {
      return _canMutate &&
          !textInput &&
          (_app == SuiteApp.excel ||
              _app == SuiteApp.powerpoint && _canEditSlideText);
    }
    if (id.startsWith('format.') ||
        id.startsWith('insert.') ||
        id == 'review.trackChanges') {
      return _app == SuiteApp.word &&
          _word.config.allowsMutation &&
          (commentFormatting ? _canMutate : _wordFullFormat) &&
          !textInput;
    }
    if (id.startsWith('review.')) {
      return _app == SuiteApp.word && !textInput;
    }
    return true;
  }

  Map<String, VoidCallback> _shortcutCallbacks() => <String, VoidCallback>{
    'file.new': () => unawaited(_newActiveFile()),
    'file.open': () => unawaited(_openFile()),
    'file.save': () => unawaited(_saveFile()),
    'file.saveAs': () => unawaited(_saveFileAs()),
    'file.close': () => unawaited(_closeActiveFile()),
    'view.nextDocument': () => _cycleDocument(1),
    'view.previousDocument': () => _cycleDocument(-1),
    'file.print': _printFile,
    'file.exportPdf': _exportPdf,
    'edit.undo': () => _dispatchTextAction(
      const UndoTextIntent(SelectionChangedCause.keyboard),
      _undo,
    ),
    'edit.redo': () => _dispatchTextAction(
      const RedoTextIntent(SelectionChangedCause.keyboard),
      _redo,
    ),
    'edit.cut': () => _dispatchTextAction(
      const CopySelectionTextIntent.cut(SelectionChangedCause.keyboard),
      _cut,
    ),
    'edit.copy': () => _dispatchTextAction(CopySelectionTextIntent.copy, _copy),
    'edit.paste': () => _dispatchTextAction(
      const PasteTextIntent(SelectionChangedCause.keyboard),
      _paste,
    ),
    'edit.pastePlain': () => _dispatchTextAction(
      const PasteTextIntent(SelectionChangedCause.keyboard),
      () => unawaited(_pasteMode(OfficePasteMode.keepTextOnly)),
    ),
    'edit.selectAll': () => _dispatchTextAction(
      const SelectAllTextIntent(SelectionChangedCause.keyboard),
      _selectAll,
    ),
    'format.bold': _toggleBold,
    'format.italic': _toggleItalic,
    'format.underline': _toggleUnderline,
    'format.superscript': () => _toggleVertAlign(WmlVertAlign.superscript),
    'format.subscript': () => _toggleVertAlign(WmlVertAlign.subscript),
    'format.alignLeft': () => _setAlign(WmlJustification.left),
    'format.center': () => _setAlign(WmlJustification.center),
    'format.alignRight': () => _setAlign(WmlJustification.right),
    'format.justify': () => _setAlign(WmlJustification.justify),
    'format.bullets': () => _word.toggleList(numbered: false),
    'format.normalStyle': () => _word.applyStyle('Normal'),
    'format.numbering': () => _word.toggleList(numbered: true),
    'format.indent': () => _nudgeIndent(18),
    'format.outdent': () => _nudgeIndent(-18),
    'format.growFont': () => _nudgeFontSize(2),
    'format.shrinkFont': () => _nudgeFontSize(-2),
    'format.singleSpacing': () => _setLineSpacing(1.0),
    'format.doubleSpacing': () => _setLineSpacing(2.0),
    'format.oneAndHalfSpacing': () => _setLineSpacing(1.5),
    for (var level = 1; level <= 3; level++)
      'format.heading$level': () => _word.applyHeading(level),
    'insert.pageBreak': _insertPageBreak,
    'insert.columnBreak': _word.insertColumnBreak,
    'insert.link': () => unawaited(_insertWordLink(kind: StudioLinkKind.web)),
    'insert.comment': _newWordComment,
    'review.trackChanges': () =>
        _word.setTrackRevisions(!_word.document.trackRevisions),
    'review.spelling': () => unawaited(_showSpelling()),
    'review.thesaurus': _word.requestThesaurus,
    'navigate.find': _openFind,
    'navigate.replace': _openReplace,
    'view.formattingMarks': _toggleWordFormattingMarks,
    'view.scriptKeyboard': _toggleScriptKeyboard,
    'view.zoomIn': _shortcutZoomIn,
    'view.zoomOut': _shortcutZoomOut,
    'view.zoomReset': _shortcutZoomReset,
  };

  SingleActivator _fileShortcut(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(
        key,
        meta: StudioWindow.isMacOS,
        control: !StudioWindow.isMacOS,
        shift: shift,
      );

  SingleActivator? _menuBinding(String id) =>
      StudioShortcutCatalog.menuBindings(
        _acceptedShortcutOverrides(_baseShortcutBindings()),
        mac: StudioWindow.isMacOS,
      )[id]?.activator;

  bool get _fileActionsAvailable =>
      _fileActionIdle && (ModalRoute.isCurrentOf(context) ?? true);

  bool get _fileActionIdle =>
      !_opening && !_isSaving && !_sharing && !_productivityActive;

  bool get _hasTitleFileMenu =>
      kIsWeb || (StudioWindow.isDesktop && !StudioWindow.isMacOS);

  List<List<StudioMenuAction>> get _desktopViewGroups => _app == SuiteApp.pdf
      ? [
          _pdfNavigationActions(),
          _pdfNavigationEditActions(),
          _pdfInteractiveActions(),
        ]
      : <List<StudioMenuAction>>[
          <StudioMenuAction>[
            StudioMenuAction(
              id: 'sheet-navigation',
              label: _sheetsPaneLabel,
              icon: Icons.view_sidebar_outlined,
              onSelected: _app == SuiteApp.excel
                  ? () => setState(() => _showSheetNav = !_showSheetNav)
                  : null,
            ),
          ],
        ];

  List<List<StudioMenuAction>> get _fileMenuGroups {
    final groups = _fileCommandGroups;
    return [...groups, if (_app == SuiteApp.pdf) _pdfFileActions];
  }

  List<List<StudioMenuAction>> get _fileCommandGroups {
    final bool enabled = _fileActionsAvailable;
    final bool hasFile = enabled && _hasActiveFile;
    final bindings = StudioShortcutCatalog.menuBindings(
      _acceptedShortcutOverrides(_baseShortcutBindings()),
      mac: StudioWindow.isMacOS,
    );
    return <List<StudioMenuAction>>[
      <StudioMenuAction>[
        StudioMenuAction(
          id: 'new',
          label: _notesOpen
              ? _t('New Note', 'Neue Notiz', 'ملاحظة جديدة')
              : _contactsOpen
              ? _t('New Contact', 'Neuer Kontakt', 'جهة اتصال جديدة')
              : _calendarOpen
              ? _t('New Event', 'Neuer Termin', 'حدث جديد')
              : _tasksOpen
              ? _t('New Task', 'Neue Aufgabe', 'مهمة جديدة')
              : _mailOpen
              ? _t('New Message', 'Neue Nachricht', 'رسالة جديدة')
              : _t('New', 'Neu', 'جديد'),
          icon: Icons.note_add_outlined,
          shortcut: bindings['file.new']?.activator,
          onSelected: _productivityActive
              ? _createProductivityItem
              : enabled
              ? _newActiveFile
              : null,
        ),
        StudioMenuAction(
          id: 'open',
          label: _t('Open…', 'Öffnen…', 'فتح…'),
          icon: Icons.folder_open,
          shortcut: bindings['file.open']?.activator,
          onSelected: enabled ? _openFile : null,
        ),
        if (!kIsWeb)
          StudioMenuAction(
            id: 'recent-files',
            label: _recentFilesLabel,
            icon: Icons.history,
            onSelected: enabled ? _openRecentFiles : null,
          ),
      ],
      <StudioMenuAction>[
        StudioMenuAction(
          id: 'save',
          label: _strings.save,
          icon: Icons.save_outlined,
          shortcut: bindings['file.save']?.activator,
          onSelected: hasFile ? _saveFile : null,
        ),
        StudioMenuAction(
          id: 'save-as',
          label: _t('Save As…', 'Speichern unter…', 'حفظ باسم…'),
          icon: Icons.save_as_outlined,
          shortcut: bindings['file.saveAs']?.activator,
          onSelected: hasFile ? _saveFileAs : null,
        ),
        if (_app == SuiteApp.word &&
            StudioWindow.isDesktop &&
            !_productivityActive)
          StudioMenuAction(
            id: 'create-recovery-copy',
            label: _t(
              'Create Recovery Copy',
              'Wiederherstellungskopie erstellen',
              'إنشاء نسخة استرداد',
            ),
            icon: Icons.backup_outlined,
            onSelected: hasFile ? _createWordRecoveryCopy : null,
          ),
        if (_app == SuiteApp.word &&
            StudioWindow.isDesktop &&
            !_productivityActive)
          StudioMenuAction(
            id: 'restore-recovery-copy',
            label: _t(
              'Recovery Copies…',
              'Wiederherstellungskopien…',
              'نسخ الاسترداد…',
            ),
            icon: Icons.restore,
            onSelected: enabled ? _showWordRecoveryCopies : null,
          ),
        StudioMenuAction(
          id: 'share',
          label: _t('Share…', 'Teilen…', 'مشاركة…'),
          icon: Icons.ios_share_outlined,
          onSelected: _canShareFile ? _shareFile : null,
        ),
        StudioMenuAction(
          id: 'print',
          label: _t('Print…', 'Drucken…', 'طباعة…'),
          icon: Icons.print_outlined,
          shortcut: bindings['file.print']?.activator,
          onSelected: hasFile && _canPrintActive ? _printFile : null,
        ),
        StudioMenuAction(
          id: 'export-pdf',
          label: _t('Export PDF…', 'PDF exportieren…', 'تصدير PDF…'),
          icon: Icons.picture_as_pdf_outlined,
          shortcut: bindings['file.exportPdf']?.activator,
          onSelected: hasFile ? _exportPdf : null,
        ),
        if (_app == SuiteApp.word)
          StudioMenuAction(
            id: 'export-odt',
            label: _t('Export ODT…', 'ODT exportieren…', 'تصدير ODT…'),
            icon: Icons.file_download_outlined,
            onSelected: _canExportOdt ? _exportOdt : null,
          ),
        if (_app == SuiteApp.word)
          StudioMenuAction(
            id: 'export-zotero-odt',
            label: _t(
              'Export Zotero ODT…',
              'Zotero-ODT exportieren…',
              'تصدير ODT مع بيانات Zotero…',
            ),
            icon: Icons.file_download_outlined,
            onSelected: _canExportOdt
                ? () => _exportOdt(editableZotero: true)
                : null,
          ),
      ],
      <StudioMenuAction>[
        StudioMenuAction(
          id: 'close',
          label: _t('Close File', 'Datei schließen', 'إغلاق الملف'),
          icon: Icons.close,
          shortcut: bindings['file.close']?.activator,
          onSelected: hasFile ? _closeActiveFile : null,
        ),
        StudioMenuAction(
          id: 'reload-sample',
          label: _t(
            'Reload sample',
            StudioStrings.de('Reload sample'),
            'إعادة العينة',
          ),
          icon: Icons.refresh,
          onSelected: hasFile
              ? () => _reloadSample(switch (_app) {
                  SuiteApp.word => _resetWord,
                  SuiteApp.excel => _resetSheet,
                  SuiteApp.powerpoint => _resetSlides,
                  SuiteApp.pdf => _resetPdf,
                })
              : null,
        ),
      ],
    ];
  }

  List<StudioMenuAction> get _pdfFileActions => [
    StudioMenuAction(
      id: 'pdf-properties',
      label: _pdfPropertiesLabel,
      icon: Icons.info_outline,
      shortcut: _pdfPropertiesShortcut,
      onSelected: _hasActiveFile && _fileActionsAvailable && _pdf.file != null
          ? _openPdfProperties
          : null,
    ),
    _pdfOrganizeAction(),
    if (StudioWindow.isMacOS) _pdfRedactionAction(),
  ];

  StudioCmd _ribbonFileCommand(StudioMenuAction action) => StudioCmd(
    key: ValueKey('ribbon-file-${action.id}'),
    icon: action.icon,
    label: action.label,
    accent: _accent,
    foreground: _officeTheme.chromeText,
    onPressed: action.onSelected,
  );

  void _dispatchTextAction<T extends Intent>(T intent, VoidCallback fallback) {
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    if (focusContext != null) {
      final Action<T>? action = Actions.maybeFind<T>(focusContext);
      if (action != null) {
        if (action.isEnabled(intent)) Actions.invoke(focusContext, intent);
        return;
      }
    }
    if (!_productivityActive && (ModalRoute.isCurrentOf(context) ?? true)) {
      fallback();
    }
  }

  List<List<StudioMenuAction>> get _desktopEditGroups =>
      <List<StudioMenuAction>>[
        <StudioMenuAction>[
          StudioMenuAction(
            id: 'undo',
            label: _strings.undo,
            icon: Icons.undo,
            shortcut: _menuBinding('edit.undo'),
            onSelected: () => _dispatchTextAction(
              const UndoTextIntent(SelectionChangedCause.keyboard),
              _undo,
            ),
          ),
          StudioMenuAction(
            id: 'redo',
            label: _strings.redo,
            icon: Icons.redo,
            shortcut: _menuBinding('edit.redo'),
            onSelected: () => _dispatchTextAction(
              const RedoTextIntent(SelectionChangedCause.keyboard),
              _redo,
            ),
          ),
        ],
        <StudioMenuAction>[
          StudioMenuAction(
            id: 'cut',
            label: _t('Cut', 'Ausschneiden', 'قص'),
            icon: Icons.content_cut,
            shortcut: _menuBinding('edit.cut'),
            onSelected: () => _dispatchTextAction(
              const CopySelectionTextIntent.cut(SelectionChangedCause.keyboard),
              _cut,
            ),
          ),
          StudioMenuAction(
            id: 'copy',
            label: _t('Copy', 'Kopieren', 'نسخ'),
            icon: Icons.content_copy,
            shortcut: _menuBinding('edit.copy'),
            onSelected: () =>
                _dispatchTextAction(CopySelectionTextIntent.copy, _copy),
          ),
          StudioMenuAction(
            id: 'paste',
            label: _t('Paste', 'Einfügen', 'لصق'),
            icon: Icons.content_paste,
            shortcut: _menuBinding('edit.paste'),
            onSelected: () => _dispatchTextAction(
              const PasteTextIntent(SelectionChangedCause.keyboard),
              _paste,
            ),
          ),
          StudioMenuAction(
            id: 'paste-plain',
            label: _t(
              'Paste as Plain Text',
              'Als reinen Text einfügen',
              'لصق كنص عادي',
            ),
            icon: Icons.format_clear,
            shortcut: _menuBinding('edit.pastePlain'),
            onSelected: () => _dispatchTextAction(
              const PasteTextIntent(SelectionChangedCause.keyboard),
              () => unawaited(_pasteMode(OfficePasteMode.keepTextOnly)),
            ),
          ),
          StudioMenuAction(
            id: 'select-all',
            label: _t('Select All', 'Alles auswählen', 'تحديد الكل'),
            icon: Icons.select_all,
            shortcut: _menuBinding('edit.selectAll'),
            onSelected: () => _dispatchTextAction(
              const SelectAllTextIntent(SelectionChangedCause.keyboard),
              _selectAll,
            ),
          ),
        ],
      ];

  Future<void> _newActiveFile() async {
    final SuiteApp requestedApp = _app;
    await StudioWindow.show();
    if (!mounted || !_fileActionsAvailable || _app != requestedApp) return;
    if (!_canReplaceDocument(_app, keepBlank: true)) {
      _activateDocument(_app, _newSession(_app));
    }
    switch (_app) {
      case SuiteApp.word:
        _newWord();
      case SuiteApp.excel:
        _newSheet();
      case SuiteApp.powerpoint:
        _newSlides();
      case SuiteApp.pdf:
        _newPdf();
    }
    if (_app != SuiteApp.pdf) {
      _active.commands.clear();
      _active.markClean();
    }
    setState(() {
      _tab = _app == SuiteApp.pdf ? _RibbonTab.view : _RibbonTab.home;
    });
  }

  Future<void> _closeActiveFile() async {
    if (_closingFile || !_shortcutAllowed('file.close')) return;
    _closingFile = true;
    final app = _app;
    final closingSession = _activeSession;
    try {
      if (app != SuiteApp.pdf) {
        try {
          _active.commitPendingEdits();
        } on StateError catch (error) {
          if (app != SuiteApp.excel ||
              _sheet.lastValidationError != error.message) {
            rethrow;
          }
          _toastRejected(
            _t(
              'Correct the current cell before closing the file.',
              'Korrigieren Sie die aktuelle Zelle, bevor Sie die Datei schließen.',
              'صحّح الخلية الحالية قبل إغلاق الملف.',
            ),
          );
          return;
        }
      }
      if (!await _confirmSaveActiveFile() ||
          !mounted ||
          _app != app ||
          !identical(_activeSession, closingSession)) {
        return;
      }
      final open = _openDocuments[app]!;
      if (open.length > 1) {
        final index = open.indexOf(closingSession);
        _activateDocument(app, open[index == 0 ? 1 : index - 1]);
        setState(() => open.remove(closingSession));
        closingSession
          ..isClosed = true
          ..releaseAccess();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _disposeDocument(closingSession),
        );
        return;
      }
      switch (app) {
        case SuiteApp.word:
          _newWord();
        case SuiteApp.excel:
          _newSheet();
        case SuiteApp.powerpoint:
          _newSlides();
        case SuiteApp.pdf:
          final previous = _pdfController;
          _pdfSession.controller = null;
          _lastPdfChromeKey = null;
          _dismissPdfNavigationMenu();
          _pdfSession.replace(_pdfName);
          _pdfFindDebounce?.cancel();
          _pdfFind.clear();
          if (previous != null) {
            previous.removeListener(_rebuildPdfChrome);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => previous.dispose(),
            );
          }
      }
      if (app != SuiteApp.pdf) {
        _active.commands.clear();
        _active.markClean();
      }
      _dismissCommentContext();
      _zoteroHostGeneration++;
      setState(() {
        _session(app).isClosed = true;
        _findOpen = false;
        _clearPasteOptions();
      });
      unawaited(StudioWindow.setTitle(_strings.appTitle));
    } finally {
      _closingFile = false;
    }
  }

  Widget _closedFileView() => Center(
    key: const ValueKey<String>('studio-closed-file'),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_t('No file open', 'Keine Datei geöffnet', 'لا يوجد ملف مفتوح')),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              autofocus: true,
              onPressed: _newActiveFile,
              icon: const Icon(Icons.note_add_outlined),
              label: Text(_t('New', 'Neu', 'جديد')),
            ),
            OutlinedButton.icon(
              onPressed: _openFile,
              icon: const Icon(Icons.folder_open),
              label: Text(_t('Open…', 'Öffnen…', 'فتح…')),
            ),
            if (!kIsWeb)
              TextButton(
                onPressed: _openRecentFiles,
                child: Text(_recentFilesLabel),
              ),
          ],
        ),
      ],
    ),
  );

  Future<void> _saveFileAs() async {
    if (!_fileActionsAvailable) return;
    await _saveFile(saveAs: true);
  }

  Future<void> _reloadSample(VoidCallback reset) async {
    final SuiteApp requestedApp = _app;
    if (!_fileActionsAvailable ||
        !await _confirmSaveActiveFile() ||
        !mounted ||
        _app != requestedApp) {
      return;
    }
    reset();
    if (_app != SuiteApp.pdf) {
      _active.commands.clear();
      _active.markClean();
    }
    setState(() {});
  }

  Future<bool> _confirmSaveActiveFile({bool fromPdfTools = false}) async {
    if (!_hasActiveFile) return true;
    final requestedApp = _app;
    final requestedSession = _activeSession;
    bool sameSession() =>
        mounted &&
        _app == requestedApp &&
        identical(_activeSession, requestedSession);
    bool isDirty() =>
        requestedSession.needsSave ||
        (requestedApp == SuiteApp.pdf ? _pdf.isDirty : _active.isDirty);
    if (!isDirty()) return true;
    final bool? save = await showDialog<bool>(
      context: _themedContext,
      builder: (BuildContext context) => AlertDialog(
        title: Text(
          _t('Save changes?', 'Änderungen speichern?', 'حفظ التغييرات؟'),
        ),
        content: Text(
          _t(
            'Save changes to "$_activeName" before closing it?',
            'Änderungen an „$_activeName“ vor dem Schließen speichern?',
            'هل تريد حفظ التغييرات في "$_activeName" قبل إغلاقه؟',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_t('Don’t Save', 'Nicht speichern', 'عدم الحفظ')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_strings.save),
          ),
        ],
      ),
    );
    if (!sameSession() || save == null) return false;
    if (!save) return true;
    return await _saveFile(fromPdfTools: fromPdfTools) &&
        sameSession() &&
        !isDirty();
  }

  Future<bool> _confirmCloseWorkspace() async {
    if (_closingFile || _opening || _isSaving) return false;
    final workspaceRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    // Dismiss each route through its own close guard. In particular the Mail
    // composer must save its latest revision before its account store closes;
    // popUntil would bypass PopScope and cancel the pending autosave on dispose.
    while (workspaceRoute != null && !workspaceRoute.isCurrent) {
      Route<dynamic>? closingRoute;
      navigator.popUntil((route) {
        closingRoute = route;
        return true; // Inspect the top route without removing anything.
      });
      final route = closingRoute;
      if (route == null || identical(route, workspaceRoute)) return false;
      final handled = await navigator.maybePop();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !handled || route.isActive) {
        // A guard may be saving asynchronously or displaying a save error.
        // Keep its route and account alive; a later Quit can retry after it
        // closes. Do not spin, force-pop, or approve closing the native window.
        return false;
      }
      if (route is TransitionRoute<dynamic>) await route.completed;
      if (!mounted || !navigator.mounted) return false;
    }
    // Mail is cached inline while switching apps. Quit is terminal, so dispose
    // it now and let its draft owner flush before approving the native close.
    if (_mailEverOpened ||
        _tasksEverOpened ||
        _calendarEverOpened ||
        _contactsEverOpened ||
        _notesEverOpened) {
      setState(() {
        _mailOpen = false;
        _mailEverOpened = false;
        _tasksOpen = false;
        _tasksEverOpened = false;
        _calendarEverOpened = false;
        _calendarOpen = false;
        _contactsEverOpened = false;
        _contactsOpen = false;
        _notesEverOpened = false;
        _notesOpen = false;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return false;
    }
    final SuiteApp previous = _app;
    for (final SuiteApp app in SuiteApp.values) {
      final original = _session(app);
      for (final session in List.of(_openDocuments[app]!)) {
        if (!_isUnsaved(session)) continue;
        _switchApp(app);
        _activateDocument(app, session);
        if (!await _confirmSaveActiveFile() || !mounted) return false;
      }
      _activateDocument(app, original);
    }
    if (mounted) _switchApp(previous);
    await _ribbonPreferences.flush();
    return true;
  }

  /// Mobile builds use the native status bar and home indicator areas, so
  /// chrome labels, switchers and actions must sit inside the safe area.
  /// Widget tests run on the VM and keep the desktop chrome geometry.
  bool get _usesTouchChrome =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  Widget _titleBar({
    BuildContext? mailContext,
    VoidCallback? onCloseMail,
    bool tasks = false,
    bool calendar = false,
    bool contacts = false,
    bool notes = false,
  }) {
    final bool touch = _usesTouchChrome;
    final EdgeInsets safe = touch
        ? MediaQuery.paddingOf(context)
        : EdgeInsets.zero;
    final double barHeight = touch
        ? 44.0
        : (studioChromeLineHeight(context, 12) + 8)
              .clamp(32.0, double.infinity)
              .toDouble();
    final double actionWidth = touch ? 44.0 : 32.0;
    final double actionHeight = touch ? 44.0 : 36.0;
    final double actionIconSize = touch ? 20.0 : 16.0;
    final double titleWidth = touch
        ? (MediaQuery.sizeOf(context).width * 0.30)
              .clamp(80.0, 280.0)
              .toDouble()
        : 280.0;
    final document =
        mailContext == null && !tasks && !calendar && !contacts && !notes;
    void switchWorkspace(SuiteApp app) {
      if (tasks) _closeTasks();
      if (calendar) _closeCalendar();
      if (contacts) _closeContacts();
      if (notes) _closeNotes();
      if (onCloseMail != null) {
        onCloseMail();
      } else if (mailContext != null) {
        Navigator.of(mailContext).pop();
      }
      _switchApp(app);
    }

    final title = Text(
      notes
          ? _notesTitle
          : contacts
          ? _contactsTitle
          : calendar
          ? _t('Calendar', 'Kalender', 'التقويم')
          : tasks
          ? _t('Tasks', 'Aufgaben', 'المهام')
          : document
          ? _chromeTitle
          : _strings.mailTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: _narrow ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.94),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );

    return Material(
      color: document ? _appAccent : const Color(0xFF285A93),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Padding(
          padding: EdgeInsets.only(
            top: touch ? safe.top : 0,
            left: touch ? safe.left : 0,
            right: touch ? safe.right : 0,
          ),
          child: SizedBox(
            height: barHeight,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                StudioDragRegion(
                  onDoubleTap: StudioWindow.toggleMaximize,
                  child: const SizedBox.expand(),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (StudioWindow.usesNativeTrafficLights &&
                        !StudioWindow.fullscreen)
                      const SizedBox(
                        key: ValueKey<String>('native-traffic-light-space'),
                        width: 80,
                      ),
                    if (_narrow)
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _compactAppMenu(
                              switchWorkspace,
                              document: document,
                              mail: mailContext != null,
                              tasks: tasks,
                              calendar: calendar,
                              contacts: contacts,
                              notes: notes,
                            ),
                            if (document && _hasTitleFileMenu)
                              StudioFileMenu(
                                label: _t('File', 'Datei', 'ملف'),
                                groups: _fileMenuGroups,
                              ),
                            Expanded(
                              child: StudioDragRegion(
                                onDoubleTap: StudioWindow.toggleMaximize,
                                child: Row(
                                  children: [
                                    const SizedBox(width: 6),
                                    if (widget.demoData) ...[
                                      _demoBadge(),
                                      const SizedBox(width: 6),
                                    ],
                                    Expanded(child: title),
                                  ],
                                ),
                              ),
                            ),
                            if (document && _hasActiveFile) _titleQuickAccess(),
                          ],
                        ),
                      )
                    else
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SingleChildScrollView(
                            key: const ValueKey('studio-title-actions-scroll'),
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 10,
                                    right: 4,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.auto_awesome_mosaic,
                                        color: Colors.white,
                                        size: 16,
                                      ),
                                      SizedBox(width: 8),
                                      Text(
                                        _strings.appTitle,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                      if (widget.demoData) ...<Widget>[
                                        const SizedBox(width: 8),
                                        _demoBadge(),
                                      ],
                                    ],
                                  ),
                                ),
                                if (document && _hasTitleFileMenu)
                                  StudioFileMenu(
                                    label: _t('File', 'Datei', 'ملف'),
                                    groups: _fileMenuGroups,
                                  ),
                                if (document && _hasActiveFile)
                                  _titleQuickAccess(),
                                Row(
                                  children: <Widget>[
                                    StudioAppSwitcher(
                                      label: _strings.documents,
                                      icon: Icons.description_outlined,
                                      selected:
                                          document && _app == SuiteApp.word,
                                      onTap: () =>
                                          switchWorkspace(SuiteApp.word),
                                      touch: touch,
                                    ),
                                    StudioAppSwitcher(
                                      label: _strings.spreadsheets,
                                      icon: Icons.grid_on_outlined,
                                      selected:
                                          document && _app == SuiteApp.excel,
                                      onTap: () =>
                                          switchWorkspace(SuiteApp.excel),
                                      touch: touch,
                                    ),
                                    StudioAppSwitcher(
                                      label: _strings.presentations,
                                      icon: Icons.slideshow_outlined,
                                      selected:
                                          document &&
                                          _app == SuiteApp.powerpoint,
                                      onTap: () =>
                                          switchWorkspace(SuiteApp.powerpoint),
                                      touch: touch,
                                    ),
                                    StudioAppSwitcher(
                                      label: _strings.pdf,
                                      icon: Icons.picture_as_pdf_outlined,
                                      selected:
                                          document && _app == SuiteApp.pdf,
                                      onTap: () =>
                                          switchWorkspace(SuiteApp.pdf),
                                      touch: touch,
                                    ),
                                    if (kIsWeb)
                                      StudioAppSwitcher(
                                        label: _strings.mail,
                                        icon: Icons.mail_outline,
                                        selected: mailContext != null,
                                        onTap: _openMail,
                                        touch: touch,
                                      )
                                    else
                                      _organizerSwitcher(
                                        mail: mailContext != null,
                                        tasks: tasks,
                                        calendar: calendar,
                                        contacts: contacts,
                                        notes: notes,
                                      ),
                                  ],
                                ),
                                SizedBox(
                                  width: titleWidth,
                                  child: StudioDragRegion(
                                    onDoubleTap: StudioWindow.toggleMaximize,
                                    child: Align(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        child: title,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (!document)
                      IconButton(
                        key: const ValueKey('studio-script-keyboard-toggle'),
                        tooltip: _scriptStrings.keyboard,
                        isSelected: _showScriptKeyboard,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: actionWidth,
                          height: actionHeight,
                        ),
                        icon: Icon(
                          _showScriptKeyboard
                              ? Icons.keyboard_hide_outlined
                              : Icons.keyboard_outlined,
                          color: Colors.white,
                          size: actionIconSize,
                        ),
                        onPressed: _toggleScriptKeyboard,
                      ),
                    if (_narrow)
                      _compactMoreMenu(document: document)
                    else ...[
                      IconButton(
                        key: document ? _settingsButtonKey : null,
                        tooltip: _strings.settings,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: actionWidth,
                          height: actionHeight,
                        ),
                        icon: Icon(
                          Icons.settings_outlined,
                          color: Colors.white,
                          size: actionIconSize,
                        ),
                        onPressed: _openSettings,
                      ),
                      if (document)
                        IconButton(
                          key: _accountButtonKey,
                          tooltip: _strings.account,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints.tightFor(
                            width: actionWidth,
                            height: actionHeight,
                          ),
                          icon: Icon(
                            Icons.person_outline,
                            color: Colors.white,
                            size: actionIconSize,
                          ),
                          onPressed: _openAccount,
                        ),
                      if (!kIsWeb)
                        IconButton(
                          tooltip: _t(
                            'Account settings',
                            'Kontoeinstellungen',
                            'إعدادات الحساب',
                          ),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints.tightFor(
                            width: actionWidth,
                            height: actionHeight,
                          ),
                          icon: Icon(
                            Icons.manage_accounts_outlined,
                            color: Colors.white,
                            size: actionIconSize,
                          ),
                          onPressed: _openConnections,
                        ),
                    ],
                    if (StudioWindow.usesCaptionButtons)
                      const SizedBox(width: 138),
                  ],
                ),
                if (StudioWindow.usesCaptionButtons)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        StudioCaptionButton(
                          icon: Icons.minimize,
                          tooltip: _strings.minimize,
                          onPressed: StudioWindow.minimize,
                        ),
                        StudioCaptionButton(
                          icon: StudioWindow.maximized
                              ? Icons.filter_none
                              : Icons.crop_square,
                          tooltip: StudioWindow.maximized
                              ? _strings.restore
                              : _strings.maximize,
                          onPressed: StudioWindow.toggleMaximize,
                        ),
                        StudioCaptionButton(
                          icon: Icons.close,
                          tooltip: _strings.close,
                          onPressed: StudioWindow.close,
                          close: true,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Whether the window is as narrow as a phone's.
  bool get _narrow =>
      MediaQuery.sizeOf(context).width < VirtualViewport.narrowWidth;

  Widget _demoBadge() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0xFFFFD180),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      demo.studioDemoBadgeLabel,
      style: const TextStyle(
        color: Color(0xFF3E2723),
        fontSize: 10,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  /// One button for all parts of the suite: a row of them has no room.
  Widget _compactAppMenu(
    ValueChanged<SuiteApp> onApp, {
    required bool document,
    required bool mail,
    required bool tasks,
    required bool calendar,
    required bool contacts,
    required bool notes,
  }) {
    final apps = [
      for (final (app, label, icon) in [
        (SuiteApp.word, _strings.documents, Icons.description_outlined),
        (SuiteApp.excel, _strings.spreadsheets, Icons.grid_on_outlined),
        (SuiteApp.powerpoint, _strings.presentations, Icons.slideshow_outlined),
        (SuiteApp.pdf, _strings.pdf, Icons.picture_as_pdf_outlined),
      ])
        (label, icon, document && _app == app, () => onApp(app)),
      (_strings.mail, Icons.mail_outline, mail, () => unawaited(_openMail())),
      if (!kIsWeb) ...[
        (
          _t('Calendar', 'Kalender', 'التقويم'),
          Icons.calendar_month_outlined,
          calendar,
          _openCalendar,
        ),
        (
          _t('Tasks', 'Aufgaben', 'المهام'),
          Icons.checklist_outlined,
          tasks,
          _openTasks,
        ),
        (_contactsTitle, Icons.people_outline, contacts, _openContacts),
        (_notesTitle, Icons.sticky_note_2_outlined, notes, _openNotes),
      ],
    ];
    final current = apps.where((app) => app.$3).firstOrNull ?? apps.first;
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('studio-app-menu'),
      tooltip: _t('Switch app', 'App wechseln', 'تبديل التطبيق'),
      onSelected: (open) => open(),
      itemBuilder: (_) => [
        for (final (label, icon, selected, open) in apps)
          PopupMenuItem(
            value: open,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(label),
              selected: selected,
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: Row(
          children: [
            Icon(current.$2, color: Colors.white, size: 20),
            const Icon(Icons.arrow_drop_down, color: Colors.white, size: 18),
          ],
        ),
      ),
    );
  }

  /// What the wide title bar and ribbon tabs have as buttons of their own.
  Widget _compactMoreMenu({required bool document}) =>
      PopupMenuButton<VoidCallback>(
        key: const ValueKey('studio-more-menu'),
        tooltip: _t('More', 'Mehr', 'المزيد'),
        icon: const Icon(Icons.more_vert, color: Colors.white, size: 20),
        padding: EdgeInsets.zero,
        onSelected: (open) => open(),
        itemBuilder: (_) {
          PopupMenuItem<VoidCallback> item(
            IconData icon,
            String label,
            VoidCallback open,
          ) => PopupMenuItem(
            value: open,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(label),
            ),
          );
          return [
            if (document && _studioAssistantEnabled && !_opening)
              item(
                Icons.auto_awesome_outlined,
                _t('AI Assistant', 'KI-Assistent', 'مساعد الذكاء الاصطناعي'),
                _toggleAssistant,
              ),
            if (document)
              item(
                Icons.tune,
                _t('Customize Ribbon', 'Menüband anpassen', 'تخصيص الشريط'),
                _customizeRibbon,
              ),
            item(Icons.settings_outlined, _strings.settings, _openSettings),
            if (!kIsWeb)
              item(
                Icons.manage_accounts_outlined,
                _t('Account settings', 'Kontoeinstellungen', 'إعدادات الحساب'),
                _openConnections,
              ),
            item(Icons.info_outline, _strings.about, _showAbout),
            const PopupMenuDivider(),
            for (final (language, name) in _languageNames)
              CheckedPopupMenuItem(
                value: () => _setLanguage(language),
                checked: _language == language,
                child: Text(name),
              ),
          ];
        },
      );

  Widget _titleQuickAccess() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _titleQat(
          Icons.save_outlined,
          _strings.save,
          _fileActionsAvailable ? _saveFile : null,
        ),
        _titleQat(Icons.undo, _strings.undo, _canUndo ? _undo : null),
        _titleQat(Icons.redo, _strings.redo, _canRedo ? _redo : null),
      ],
    );
  }

  Widget _titleQat(IconData icon, String tooltip, VoidCallback? onPressed) {
    final bool touch = _usesTouchChrome;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: touch ? 44 : 28,
        height: touch ? 44 : 28,
      ),
      icon: Icon(
        icon,
        size: touch ? 19 : 15,
        color: onPressed == null ? Colors.white54 : Colors.white,
      ),
      onPressed: onPressed,
    );
  }

  String get _chromeTitle =>
      _hasActiveFile ? _documentLabel : _strings.appTitle;

  String get _documentLabel {
    final String name = switch (_app) {
      SuiteApp.word => _wordName,
      SuiteApp.excel => _sheetName,
      SuiteApp.powerpoint => _slideName,
      SuiteApp.pdf => _pdfName,
    };
    final String clean = name.trim().isEmpty ? _untitledName : name.trim();
    final bool dirty = _app == SuiteApp.pdf ? _pdf.isDirty : _active.isDirty;
    return dirty ? '$clean*' : clean;
  }

  String get _untitledName => switch (_app) {
    SuiteApp.word => 'Document1.docx',
    SuiteApp.excel => 'Book1.xlsx',
    SuiteApp.powerpoint => 'Presentation1.pptx',
    SuiteApp.pdf => 'Document.pdf',
  };

  String get _activeName => _activeSession.name;

  String _nameFromPicked(PickedOfficeFile picked) {
    if (picked.name.trim().isNotEmpty) {
      return picked.name.trim();
    }
    final String? path = picked.path;
    if (path != null && path.isNotEmpty) {
      return StudioFiles.nameOf(path);
    }
    return _untitledName;
  }

  void _switchApp(SuiteApp app) {
    if (_app != app) {
      _zoteroHostGeneration++;
      _dismissCommentContext();
      _dismissPdfNavigationMenu();
      setState(() {
        _editorTabs[_app] = _tab;
        _app = app;
        final preferred = _editorTabs[app];
        _tab = preferred != null && _visibleRibbonTabs.contains(preferred)
            ? preferred
            : app == SuiteApp.pdf
            ? _RibbonTab.view
            : _RibbonTab.home;
      });
    }
    StudioWindow.setTitle('$_chromeTitle — CrispOffice');
  }

  RelativeRect _menuRectFor(GlobalKey key) {
    final BuildContext? buttonContext = key.currentContext;
    final RenderBox? button = buttonContext?.findRenderObject() as RenderBox?;
    final RenderBox? overlay =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (button == null || !button.hasSize || overlay == null) {
      return RelativeRect.fromLTRB(
        MediaQuery.sizeOf(context).width - 220,
        36,
        8,
        8,
      );
    }
    final Offset topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final Offset bottomRight = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
  }

  Future<void> _openShortcutSettings() async {
    final mac = StudioWindow.isMacOS;
    await showDialog<void>(
      context: _themedContext,
      useRootNavigator: true,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final resolved = StudioShortcutCatalog.resolve(
            _acceptedShortcutOverrides(_baseShortcutBindings()),
            mac: mac,
          );
          Future<void> change(StudioShortcutAction action) async {
            final binding = await _recordShortcut(action, resolved[action.id]);
            if (!mounted || binding == null) return;
            setState(() {
              final next = Map<String, String>.of(_shortcutOverrides);
              if (binding.encode() ==
                  action.defaultBinding(mac: mac)?.encode()) {
                next.remove(action.id);
              } else {
                next[action.id] = binding.encode();
              }
              _shortcutOverrides = next;
            });
            setDialogState(() {});
          }

          return AlertDialog(
            title: Text(
              _t(
                'Keyboard shortcuts',
                'Tastenkürzel',
                'اختصارات لوحة المفاتيح',
              ),
            ),
            content: SizedBox(
              width: 680,
              height: 520,
              child: ListView.separated(
                itemCount: StudioShortcutCatalog.actions.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final action = StudioShortcutCatalog.actions[index];
                  final binding = resolved[action.id];
                  return ListTile(
                    dense: true,
                    title: Text(_strings.productivity(action.label)),
                    subtitle: Text(
                      binding?.label ??
                          _t('Not assigned', 'Nicht zugewiesen', 'غير معيّن'),
                    ),
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        IconButton(
                          tooltip: _strings.productivity('Change shortcut'),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => unawaited(change(action)),
                        ),
                        IconButton(
                          tooltip: _strings.productivity('Reset to default'),
                          icon: const Icon(Icons.restart_alt, size: 18),
                          onPressed: _shortcutOverrides.containsKey(action.id)
                              ? () {
                                  setState(() {
                                    final next = Map<String, String>.of(
                                      _shortcutOverrides,
                                    )..remove(action.id);
                                    _shortcutOverrides = next;
                                  });
                                  setDialogState(() {});
                                }
                              : null,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: _shortcutOverrides.isEmpty
                    ? null
                    : () {
                        setState(
                          () => _shortcutOverrides = const <String, String>{},
                        );
                        setDialogState(() {});
                      },
                child: Text(
                  _t('Reset all', 'Alle zurücksetzen', 'إعادة ضبط الكل'),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_strings.close),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<StudioShortcutBinding?> _recordShortcut(
    StudioShortcutAction action,
    StudioShortcutBinding? current,
  ) => showDialog<StudioShortcutBinding>(
    context: _themedContext,
    useRootNavigator: true,
    builder: (_) => _ShortcutRecorderDialog(
      action: action,
      current: current,
      validate: (binding) =>
          _reservedShortcutCodes(
            _baseShortcutBindings(),
          ).contains(binding.encode())
          ? _t(
              'This shortcut is reserved for another workspace command.',
              'Dieses Kürzel ist für einen anderen Arbeitsbereichsbefehl reserviert.',
              'هذا الاختصار محجوز لأمر آخر في مساحة العمل.',
            )
          : null,
    ),
  );

  Future<void> _openSettings() async {
    await showDialog<void>(
      context: _themedContext,
      useRootNavigator: true,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          void changed(VoidCallback update) {
            setState(update);
            setDialogState(() {});
          }

          return Theme(
            data: _materialTheme,
            child: Directionality(
              textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
              child: AlertDialog(
                title: Text(_strings.settings),
                content: SizedBox(
                  width: 460,
                  child: SingleChildScrollView(
                    padding: const EdgeInsetsDirectional.only(end: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _settingsHeading(_t('General', 'Allgemein', 'عام')),
                        ListTile(
                          leading: const Icon(Icons.download_outlined),
                          title: Text(
                            _t('Downloads', 'Downloads', 'التنزيلات'),
                          ),
                          onTap: () {
                            Navigator.pop(dialogContext);
                            unawaited(_showLanguageDownloads());
                          },
                        ),
                        ListTile(
                          key: const ValueKey<String>(
                            'studio-settings-shortcuts',
                          ),
                          leading: const Icon(Icons.keyboard_outlined),
                          title: Text(
                            _t(
                              'Keyboard shortcuts…',
                              'Tastenkürzel…',
                              'اختصارات لوحة المفاتيح…',
                            ),
                          ),
                          trailing: _settingInfo(
                            _t(
                              'Keyboard shortcuts',
                              'Tastenkürzel',
                              'اختصارات لوحة المفاتيح',
                            ),
                            _t(
                              'Choose a shortcut to record a different key combination.',
                              'Wählen Sie ein Tastenkürzel aus, um eine andere Kombination aufzuzeichnen.',
                              'اختر اختصارًا لتسجيل مجموعة مفاتيح مختلفة.',
                            ),
                          ),
                          onTap: () {
                            Navigator.pop(dialogContext);
                            unawaited(_openShortcutSettings());
                          },
                        ),
                        DropdownButtonFormField<SuiteLook>(
                          isExpanded: true,
                          initialValue: _look,
                          decoration: InputDecoration(labelText: _strings.look),
                          items: <DropdownMenuItem<SuiteLook>>[
                            for (final value in SuiteLook.values)
                              DropdownMenuItem(
                                value: value,
                                child: Text(switch (value) {
                                  SuiteLook.light => _t(
                                    'Light',
                                    'Hell',
                                    'فاتح',
                                  ),
                                  SuiteLook.dark => _t(
                                    'Dark',
                                    'Dunkel',
                                    'داكن',
                                  ),
                                  SuiteLook.highContrast => _t(
                                    'High contrast',
                                    'Hoher Kontrast',
                                    'تباين عالٍ',
                                  ),
                                }),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) changed(() => _look = value);
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<StudioLanguage>(
                          isExpanded: true,
                          initialValue: _language,
                          decoration: InputDecoration(
                            labelText: _strings.languageLabel,
                          ),
                          items: const <DropdownMenuItem<StudioLanguage>>[
                            DropdownMenuItem(
                              value: StudioLanguage.en,
                              child: Text('English'),
                            ),
                            DropdownMenuItem(
                              value: StudioLanguage.de,
                              child: Text('Deutsch'),
                            ),
                            DropdownMenuItem(
                              value: StudioLanguage.ar,
                              child: Text('العربية'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              changed(() => _language = value);
                              unawaited(_syncSpacyGrammar());
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<OfficeLengthUnit>(
                          isExpanded: true,
                          initialValue: _lengthUnit,
                          decoration: InputDecoration(
                            labelText: _strings.measurement,
                          ),
                          items: <DropdownMenuItem<OfficeLengthUnit>>[
                            DropdownMenuItem(
                              value: OfficeLengthUnit.inches,
                              child: Text(_t('Inches', 'Zoll', 'بوصة')),
                            ),
                            DropdownMenuItem(
                              value: OfficeLengthUnit.millimeters,
                              child: Text(_strings.millimetres),
                            ),
                            DropdownMenuItem(
                              value: OfficeLengthUnit.centimeters,
                              child: Text(_strings.centimetres),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              changed(() => _lengthUnit = value);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_strings.showOutline),
                          value: _showOutline,
                          onChanged: (value) =>
                              changed(() => _showOutline = value),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_strings.showComments),
                          value: _showComments,
                          onChanged: (value) =>
                              changed(() => _showComments = value),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_strings.showNotes),
                          value: _showNotes,
                          onChanged: (value) =>
                              changed(() => _showNotes = value),
                        ),
                        ..._proofingScheduleSettings(changed),
                        SwitchListTile(
                          key: const ValueKey<String>(
                            'studio-setting-detect-language',
                          ),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _t(
                              'Detect language automatically',
                              StudioStrings.de('Detect language automatically'),
                              'اكتشاف اللغة تلقائياً',
                            ),
                          ),
                          secondary: _settingInfo(
                            _t(
                              'Language detection',
                              'Spracherkennung',
                              'اكتشاف اللغة',
                            ),
                            _t(
                              'Check each paragraph with the spelling and grammar '
                                  'tools for its detected language. The document '
                                  'is not changed.',
                              StudioStrings.de(
                                'Check each paragraph with the spelling and '
                                'grammar tools for its detected language. The '
                                'document is not changed.',
                              ),
                              'تدقيق كل فقرة بأدوات اللغة المكتشفة لها دون تغيير '
                                  'المستند.',
                            ),
                          ),
                          value: _word.proofing.automaticLanguageDetection,
                          onChanged: (value) => changed(
                            () => _word.proofing.automaticLanguageDetection =
                                value,
                          ),
                        ),
                        SwitchListTile(
                          key: const ValueKey<String>(
                            'studio-setting-arabic-context',
                          ),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _t(
                              'Arabic grammar: read words in context',
                              StudioStrings.de(
                                'Arabic grammar: read words in context',
                              ),
                              'القواعد العربية: قراءة الكلمات في سياقها',
                            ),
                          ),
                          secondary: _settingInfo(
                            _t(
                              'Arabic grammar',
                              'Arabische Grammatik',
                              'القواعد العربية',
                            ),
                            _t(
                              'With the Arabic context model installed, grammar '
                                  'rules rely on the clearly most likely reading '
                                  'of each word. Off: a rule stays silent '
                                  'whenever any reading would fit.',
                              StudioStrings.de(
                                'With the Arabic context model installed, '
                                'grammar rules rely on the clearly most likely '
                                'reading of each word. Off: a rule stays silent '
                                'whenever any reading would fit.',
                              ),
                              'عند تثبيت نموذج السياق العربي تعتمد قواعد النحو '
                                  'على القراءة الأرجح بوضوح لكل كلمة. عند '
                                  'الإيقاف: تسكت القاعدة إذا صلحت أي قراءة.',
                            ),
                          ),
                          value:
                              studioArabicMorphHost.grammarReading ==
                              ArabicGrammarReading.contextual,
                          onChanged: (value) => changed(
                            () => studioArabicMorphHost.grammarReading = value
                                ? ArabicGrammarReading.contextual
                                : ArabicGrammarReading.allAnalyses,
                          ),
                        ),
                        _settingsHeading(_t('Ribbon', 'Menüband', 'الشريط')),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_strings.showRibbonLabels),
                          value: _ribbonPreferences.showGroupLabels,
                          onChanged: (value) => changed(
                            () => _ribbonPreferences.setShowGroupLabels(value),
                          ),
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.tune),
                          title: Text(
                            _t(
                              'Customize Ribbon',
                              'Menüband anpassen',
                              'تخصيص الشريط',
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.pop(dialogContext);
                            _customizeRibbon();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                actions: <Widget>[
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.windows)
                    TextButton.icon(
                      key: const ValueKey('studio-settings-about'),
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        unawaited(_showAbout());
                      },
                      icon: const Icon(Icons.info_outline),
                      label: Text(_strings.about),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(_strings.close),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _organizerSwitcher({
    required bool mail,
    required bool tasks,
    required bool calendar,
    required bool contacts,
    required bool notes,
  }) {
    final foreground = Colors.white;
    final selected = mail || tasks || calendar || contacts || notes;
    return PopupMenuButton<int>(
      key: const ValueKey('studio-organizer-menu'),
      tooltip: _t(
        'Mail, Calendar, Tasks, Contacts and Notes',
        'Mail, Kalender, Aufgaben, Kontakte und Notizen',
        'البريد والتقويم والمهام وجهات الاتصال والملاحظات',
      ),
      onSelected: (mode) {
        switch (mode) {
          case 0:
            unawaited(_openMail());
          case 1:
            _openCalendar();
          case 2:
            _openTasks();
          case 3:
            _openContacts();
          case 4:
            _openNotes();
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? foreground.withValues(alpha: .18) : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  notes
                      ? Icons.sticky_note_2_outlined
                      : contacts
                      ? Icons.people_outline
                      : tasks
                      ? Icons.checklist_outlined
                      : calendar
                      ? Icons.calendar_month_outlined
                      : Icons.mail_outline,
                  color: foreground,
                  size: 17,
                ),
                Icon(Icons.arrow_drop_down, color: foreground, size: 15),
              ],
            ),
          ),
        ),
      ),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 0,
          checked: mail,
          child: Text(_strings.mail),
        ),
        CheckedPopupMenuItem(
          value: 1,
          checked: calendar,
          child: Text(_t('Calendar', 'Kalender', 'التقويم')),
        ),
        CheckedPopupMenuItem(
          value: 2,
          checked: tasks,
          child: Text(_t('Tasks', 'Aufgaben', 'المهام')),
        ),
        CheckedPopupMenuItem(
          value: 3,
          checked: contacts,
          child: Text(_contactsTitle),
        ),
        CheckedPopupMenuItem(
          value: 4,
          checked: notes,
          child: Text(_notesTitle),
        ),
      ],
    );
  }

  Future<void> _openMail() async {
    recordStudioDiagnostic(StudioDiagnosticEvent.mailRequested);
    _zoteroHostGeneration++;
    if (!mounted) return;
    _workspaceDirectionChord.reset();
    setState(() {
      _mailEverOpened = true;
      _mailOpen = true;
      _tasksOpen = false;
      _calendarOpen = false;
      _contactsOpen = false;
      _notesOpen = false;
    });
    await StudioWindow.setTitle('${_strings.mailTitle} — CrispOffice');
  }

  void _openTasks() {
    _zoteroHostGeneration++;
    _workspaceDirectionChord.reset();
    setState(() {
      _tasksEverOpened = true;
      _tasksOpen = true;
      _calendarOpen = false;
      _contactsOpen = false;
      _notesOpen = false;
      _mailRecipient = null;
      _mailOpen = false;
    });
    unawaited(
      StudioWindow.setTitle(
        '${_t('Tasks', 'Aufgaben', 'المهام')} — CrispOffice',
      ),
    );
  }

  void _openCalendar() {
    _zoteroHostGeneration++;
    _workspaceDirectionChord.reset();
    setState(() {
      _calendarOpen = true;
      _calendarEverOpened = true;
      _contactsOpen = false;
      _notesOpen = false;
      _mailRecipient = null;
      _tasksOpen = false;
      _mailOpen = false;
    });
    unawaited(
      StudioWindow.setTitle(
        '${_t('Calendar', 'Kalender', 'التقويم')} — CrispOffice',
      ),
    );
  }

  String get _contactsTitle => _t('Contacts', 'Kontakte', 'جهات الاتصال');
  String get _notesTitle => _t('Notes', 'Notizen', 'الملاحظات');

  void _openContacts() {
    _zoteroHostGeneration++;
    _workspaceDirectionChord.reset();
    setState(() {
      _contactsOpen = true;
      _contactsEverOpened = true;
      _notesOpen = false;
      _calendarOpen = false;
      _tasksOpen = false;
      _mailOpen = false;
      _mailRecipient = null;
    });
    unawaited(StudioWindow.setTitle('$_contactsTitle — CrispOffice'));
  }

  void _closeContacts() {
    if (!_contactsOpen) return;
    _zoteroHostGeneration++;
    setState(() => _contactsOpen = false);
    unawaited(StudioWindow.setTitle('$_chromeTitle — CrispOffice'));
  }

  void _openNotes() {
    _zoteroHostGeneration++;
    _workspaceDirectionChord.reset();
    setState(() {
      _notesOpen = true;
      _notesEverOpened = true;
      _contactsOpen = false;
      _calendarOpen = false;
      _tasksOpen = false;
      _mailOpen = false;
      _mailRecipient = null;
    });
    unawaited(StudioWindow.setTitle('$_notesTitle — CrispOffice'));
  }

  void _closeNotes() {
    if (!_notesOpen) return;
    _zoteroHostGeneration++;
    setState(() => _notesOpen = false);
    unawaited(StudioWindow.setTitle('$_chromeTitle — CrispOffice'));
  }

  /// Address of a message to start as soon as a mailbox is connected.
  String? _mailRecipient;

  void _writeMailTo(String address) {
    _mailRecipient = address;
    unawaited(_openMail());
    _startRequestedMail();
  }

  void _startRequestedMail() {
    if (_mailRecipient == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final address = _mailRecipient;
      final compose = _newMailItem;
      if (!mounted || !_mailOpen || address == null || compose == null) return;
      _mailRecipient = null;
      requestStudioMailTo(address);
      compose();
      requestStudioMailTo(null);
    });
  }

  void _closeCalendar() {
    if (!_calendarOpen) return;
    _zoteroHostGeneration++;
    setState(() => _calendarOpen = false);
    final title = _tasksOpen
        ? _t('Tasks', 'Aufgaben', 'المهام')
        : _mailOpen
        ? _strings.mailTitle
        : _chromeTitle;
    unawaited(StudioWindow.setTitle('$title — CrispOffice'));
  }

  void _openConnections() =>
      unawaited(showStudioConnections(_themedContext, language: _language));

  void _closeTasks() {
    if (!_tasksOpen) return;
    _zoteroHostGeneration++;
    setState(() => _tasksOpen = false);
    unawaited(
      StudioWindow.setTitle(
        _mailOpen
            ? '${_strings.mailTitle} — CrispOffice'
            : '$_chromeTitle — CrispOffice',
      ),
    );
  }

  void _closeMail() {
    if (!_mailOpen) return;
    _zoteroHostGeneration++;
    setState(() {
      _mailOpen = false;
      _mailRecipient = null;
    });
    unawaited(StudioWindow.setTitle('$_chromeTitle — CrispOffice'));
  }

  ThemeData? _mailThemeCache;
  (ThemeData, SuiteLook)? _mailThemeKey;

  ThemeData get _mailTheme {
    final base = Theme.of(context);
    final key = (base, _look);
    if (_mailThemeKey == key) return _mailThemeCache!;
    _mailThemeKey = key;
    return _mailThemeCache = studioMaterialTheme(
      base,
      office: _officeTheme,
      accent: _mailAccent,
      dark: _look != SuiteLook.light,
      highContrast: _look == SuiteLook.highContrast,
    );
  }

  Widget _mailPane() => Builder(
    builder: (mailContext) {
      Widget chrome() =>
          _titleBar(mailContext: mailContext, onCloseMail: _closeMail);

      final Widget content;
      if (widget.mailBuilder case final builder?) {
        content = builder(_strings, (_) => chrome());
      } else if (widget.demoData) {
        content = demo.buildStudioDemoMail(
          strings: _strings,
          chromeBuilder: (_) => chrome(),
          onClose: _closeMail,
          openConnections: _openConnections,
          registerNewItem: (action) {
            _newMailItem = action;
            if (action != null) _startRequestedMail();
          },
        );
      } else {
        content = StudioMailDialog(
          strings: _strings,
          enableInboxTabs: true,
          onClose: _closeMail,
          openConnections: _openConnections,
          registerNewItem: (action) {
            _newMailItem = action;
            if (action != null) _startRequestedMail();
          },
          chromeBuilder: (_) => chrome(),
        );
      }
      return Theme(data: _mailTheme, child: content);
    },
  );

  void _setLanguage(StudioLanguage language) {
    if (_language == language) return;
    setState(() => _language = language);
    unawaited(_syncSpacyGrammar());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      // syncConfig runs in editor didUpdateWidget; re-focus so IME / caret return.
      if (_app == SuiteApp.word) {
        _wordFocus.requestFocus();
        if (_canMutate) {
          _word.attachInput();
        }
      } else if (_app == SuiteApp.excel) {
        _sheetFocus.requestFocus();
      } else {
        _slideFocus.requestFocus();
      }
    });
  }

  void _openAccount() {
    showMenu<String>(
      context: _themedContext,
      position: _menuRectFor(_accountButtonKey),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          enabled: false,
          child: Text(
            _t('Local account', StudioStrings.de('Local account'), 'حساب محلي'),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(value: 'about', child: Text(_strings.about)),
      ],
    ).then((String? value) {
      if (value == 'about') {
        _showAbout();
      }
    });
  }

  Future<void> _showAbout() => showStudioAbout(_themedContext, _strings);

  String get _modeLabel => _modeName(_mode);

  List<_RibbonTab> get _tabsForApp => switch (_app) {
    SuiteApp.word => <_RibbonTab>[
      _RibbonTab.file,
      _RibbonTab.home,
      _RibbonTab.insert,
      if (_word.selectedEquation != null) _RibbonTab.design,
      _RibbonTab.layout,
      _RibbonTab.review,
      _RibbonTab.view,
    ],
    SuiteApp.excel => const <_RibbonTab>[
      _RibbonTab.file,
      _RibbonTab.home,
      _RibbonTab.insert,
      _RibbonTab.formulas,
      _RibbonTab.data,
      _RibbonTab.view,
    ],
    SuiteApp.powerpoint => const <_RibbonTab>[
      _RibbonTab.file,
      _RibbonTab.home,
      _RibbonTab.insert,
      _RibbonTab.design,
      _RibbonTab.transitions,
      _RibbonTab.animations,
      _RibbonTab.view,
    ],
    SuiteApp.pdf => const <_RibbonTab>[
      _RibbonTab.file,
      _RibbonTab.view,
      _RibbonTab.review,
      _RibbonTab.insert,
    ],
  };

  String _tabLabel(_RibbonTab tab) => switch (tab) {
    _RibbonTab.file => switch (_app) {
      SuiteApp.word => _t('Document', 'Dokument', 'المستند'),
      SuiteApp.excel => _t('Workbook', 'Arbeitsmappe', 'المصنف'),
      SuiteApp.powerpoint => _t(
        'Presentation',
        'Präsentation',
        'العرض التقديمي',
      ),
      SuiteApp.pdf => 'PDF',
    },
    _RibbonTab.home => _t('Home', StudioStrings.de('Home'), 'الرئيسية'),
    _RibbonTab.insert =>
      _app == SuiteApp.pdf
          ? (_t('Form', StudioStrings.de('Form'), 'نموذج'))
          : (_t('Insert', StudioStrings.de('Insert'), 'إدراج')),
    _RibbonTab.layout => _t('Layout', StudioStrings.de('Layout'), 'تخطيط'),
    _RibbonTab.review =>
      _app == SuiteApp.pdf
          ? (_t('Annotate', StudioStrings.de('Annotate'), 'تعليق'))
          : (_t('Review', StudioStrings.de('Review'), 'مراجعة')),
    _RibbonTab.formulas => _t('Formulas', StudioStrings.de('Formulas'), 'صيغ'),
    _RibbonTab.data => _t('Data', StudioStrings.de('Data'), 'بيانات'),
    _RibbonTab.design =>
      _app == SuiteApp.word
          ? (_t('Equation', StudioStrings.de('Equation'), 'معادلة'))
          : (_t('Design', StudioStrings.de('Design'), 'تصميم')),
    _RibbonTab.transitions => _t(
      'Transitions',
      StudioStrings.de('Transitions'),
      'انتقالات',
    ),
    _RibbonTab.animations => _t(
      'Animations',
      StudioStrings.de('Animations'),
      'حركات',
    ),
    _RibbonTab.view => _t('View', StudioStrings.de('View'), 'عرض'),
  };

  List<_RibbonTab> get _visibleRibbonTabs {
    final available = _tabsForApp;
    final scope = StudioRibbonPreferences.tabsScope(_app.name);
    final byId = <String, _RibbonTab>{
      for (final tab in available) tab.name: tab,
    };
    final order = _ribbonPreferences.orderedIds(scope, byId.keys);
    if (order.remove('file')) order.insert(0, 'file');
    return <_RibbonTab>[
      for (final id in order)
        if (_requiredRibbonTab(byId[id]!) ||
            _ribbonPreferences.isVisible(scope, id))
          byId[id]!,
    ];
  }

  bool _requiredRibbonTab(_RibbonTab tab) =>
      tab == _RibbonTab.file ||
      (_app == SuiteApp.pdf ? tab == _RibbonTab.view : tab == _RibbonTab.home);

  void _ribbonPreferencesChanged() {
    if (!mounted) return;
    setState(() {
      final tabs = _visibleRibbonTabs;
      if (!tabs.contains(_tab)) {
        _tab = tabs.firstWhere(
          (tab) => tab != _RibbonTab.file,
          orElse: () => tabs.first,
        );
      }
    });
  }

  Future<void> _customizeRibbon() => showDialog<void>(
    context: _themedContext,
    builder: (context) => Directionality(
      textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
      child: StudioRibbonCustomization(
        key: const ValueKey('studio-ribbon-customization'),
        preferences: _ribbonPreferences,
        appId: _app.name,
        appLabel: switch (_app) {
          SuiteApp.word => _strings.documents,
          SuiteApp.excel => _strings.spreadsheets,
          SuiteApp.powerpoint => _strings.presentations,
          SuiteApp.pdf => _strings.pdf,
        },
        tabs: <StudioRibbonChoice>[
          for (final tab in _tabsForApp)
            StudioRibbonChoice(
              tab.name,
              _tabLabel(tab),
              required: _requiredRibbonTab(tab),
            ),
        ],
        groupsForTab: (id) => <StudioRibbonChoice>[
          for (final group in _defaultRibbonGroups(
            _RibbonTab.values.byName(id),
          ))
            StudioRibbonChoice(group.id, group.title),
        ],
        initialTab: _tab.name,
        text: _t,
      ),
    ),
  );

  static const _languageNames = [
    (StudioLanguage.en, 'English'),
    (StudioLanguage.de, 'Deutsch'),
    (StudioLanguage.ar, 'العربية'),
  ];

  void _toggleAssistant() {
    if (_app == SuiteApp.word) {
      setState(() {
        _showAssistant = !_showAssistant;
        if (_showAssistant) _findOpen = false;
      });
    } else {
      unawaited(_openAssistantTools(!_hasActiveFile));
    }
  }

  Widget _tabStrip(bool dark) {
    return Material(
      color: dark ? const Color(0xFF2A2A2A) : Colors.white,
      child: SizedBox(
        height: (studioChromeLineHeight(context, 13) + 18).ceilToDouble().clamp(
          32,
          double.infinity,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: <Widget>[
              if (constraints.maxWidth < 700)
                StudioIconCmd(
                  icon: Icons.menu,
                  tooltip: _t(
                    'Navigation',
                    StudioStrings.de('Navigation'),
                    'التنقل',
                  ),
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: () => _openCompactNavigation(dark),
                ),
              Expanded(
                child: SingleChildScrollView(
                  key: const ValueKey<String>('studio-ribbon-tabs-scroll'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const SizedBox(width: 4),
                      for (final _RibbonTab tab in _visibleRibbonTabs)
                        StudioTabChip(
                          key: ValueKey('ribbon-tab-${tab.name}'),
                          label: _tabLabel(tab),
                          selected: _tab == tab,
                          accent: _accent,
                          onTap: () {
                            setState(() => _tab = tab);
                            if (_ribbonPreferences.collapsed) {
                              _ribbonPreferences.setCollapsed(false);
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ),
              // A narrow title bar has these, and a menu with the rest.
              if (!StudioWindow.isDesktop && !_narrow) ...<Widget>[
                StudioIconCmd(
                  icon: Icons.undo,
                  tooltip: _strings.undo,
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _canUndo ? _undo : null,
                ),
                StudioIconCmd(
                  icon: Icons.redo,
                  tooltip: _strings.redo,
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _canRedo ? _redo : null,
                ),
              ],
              if (_studioAssistantEnabled && !_narrow)
                StudioIconCmd(
                  key: const ValueKey('studio-assistant-toggle'),
                  icon: Icons.auto_awesome_outlined,
                  tooltip: _t(
                    'AI Assistant',
                    'KI-Assistent',
                    'مساعد الذكاء الاصطناعي',
                  ),
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _opening ? null : _toggleAssistant,
                ),
              if (!_narrow)
                StudioIconCmd(
                  key: const ValueKey('studio-customize-ribbon'),
                  icon: Icons.tune,
                  tooltip: _t(
                    'Customize Ribbon',
                    'Menüband anpassen',
                    'تخصيص الشريط',
                  ),
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _customizeRibbon,
                ),
              StudioIconCmd(
                key: const ValueKey('studio-collapse-ribbon'),
                icon: _ribbonPreferences.collapsed
                    ? Icons.expand_more
                    : Icons.expand_less,
                tooltip: _ribbonPreferences.collapsed
                    ? _t('Expand ribbon', 'Menüband erweitern', 'توسيع الشريط')
                    : _t('Collapse ribbon', 'Menüband reduzieren', 'طي الشريط'),
                accent: _accent,
                foreground: _officeTheme.chromeText,
                onPressed: () => _ribbonPreferences.setCollapsed(
                  !_ribbonPreferences.collapsed,
                ),
              ),
              if (!_narrow)
                PopupMenuButton<StudioLanguage>(
                  key: const ValueKey('studio-language-dropdown'),
                  tooltip: _strings.languageLabel,
                  initialValue: _language,
                  onSelected: _setLanguage,
                  padding: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.translate,
                          size: 16,
                          color: _officeTheme.chromeText,
                        ),
                        Icon(
                          Icons.arrow_drop_down,
                          size: 16,
                          color: _officeTheme.chromeText,
                        ),
                      ],
                    ),
                  ),
                  itemBuilder: (_) => [
                    for (final (language, name) in _languageNames)
                      CheckedPopupMenuItem(
                        value: language,
                        checked: _language == language,
                        child: Text(name),
                      ),
                  ],
                ),
              SizedBox(width: _narrow ? 2 : 8),
            ],
          ),
        ),
      ),
    );
  }

  double _extraChromeTextHeight(double fontSize) =>
      math.max(0, MediaQuery.textScalerOf(context).scale(fontSize) - fontSize) *
      1.6;

  Future<void> _openCompactNavigation(bool dark) async {
    try {
      await showModalBottomSheet<void>(
        context: _themedContext,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => AnimatedBuilder(
          animation: Listenable.merge([
            _app == SuiteApp.pdf ? _pdf : _active,
            _navigationRevision,
          ]),
          builder: (context, _) => Directionality(
            textDirection: _arabic ? TextDirection.rtl : TextDirection.ltr,
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.65,
              child: _sidePane(dark),
            ),
          ),
        ),
      );
    } finally {
      _dismissPdfNavigationMenu();
    }
  }

  void _updateNavigationState(VoidCallback update) {
    setState(update);
    // The compact sheet is a separate route. Its local tabs and expansion
    // state must rebuild alongside the inline desktop navigation pane.
    _navigationRevision.value++;
  }

  Widget _ribbon() {
    if (_ribbonPreferences.collapsed) return const SizedBox.shrink();
    return StudioRibbon(
      stripKey: ValueKey('ribbon-strip-${_app.name}-${_tab.name}'),
      accent: _accent,
      compact: _ribbonPreferences.compact,
      showCommandLabels: _ribbonPreferences.showCommandLabels,
      showGroupLabels: _ribbonPreferences.showGroupLabels,
      previousTooltip: _t(
        'Previous commands',
        'Vorherige Befehle',
        'الأوامر السابقة',
      ),
      nextTooltip: _t('More commands', 'Weitere Befehle', 'المزيد من الأوامر'),
      allTooltip: _t('All commands', 'Alle Befehle', 'كل الأوامر'),
      groups: _ribbonGroups(),
    );
  }

  List<StudioRibbonGroup> _ribbonGroups() {
    final groups = _defaultRibbonGroups(_tab);
    final scope = StudioRibbonPreferences.groupsScope(_app.name, _tab.name);
    final byId = <String, StudioRibbonGroup>{
      for (final group in groups) group.id: group,
    };
    assert(
      byId.length == groups.length,
      'Ribbon group IDs must be unique within $scope: ${groups.map((group) => group.id).join(', ')}',
    );
    // Keep every command available in release builds even if a future host
    // accidentally supplies conflicting group identifiers.
    if (byId.length != groups.length) return groups;
    final visible = <StudioRibbonGroup>[
      for (final id in _ribbonPreferences.orderedIds(scope, byId.keys))
        if (_ribbonPreferences.isVisible(scope, id)) byId[id]!,
    ];
    // Corrupt settings or an unavailable contextual group must never leave a
    // blank ribbon. Customize Ribbon stays reachable in the tab strip.
    final shown = visible.isEmpty ? groups : visible;
    return _narrow && _tab == _RibbonTab.home
        ? _selectionFirst(
            shown,
            ownOrder: !listEquals(
              [for (final group in shown) group.id],
              [
                for (final group in groups)
                  if (_ribbonPreferences.isVisible(scope, group.id)) group.id,
              ],
            ),
          )
        : shown;
  }

  /// A narrow window shows about eight commands at a time. They begin with those
  /// for what is selected, then come those for text, unless the user has
  /// arranged the groups in [ownOrder].
  List<StudioRibbonGroup> _selectionFirst(
    List<StudioRibbonGroup> groups, {
    required bool ownOrder,
  }) {
    final slideObject = _app == SuiteApp.powerpoint && _slides.selected != null;
    final first = <String>[
      'picture-format',
      'chart-design',
      if (_app != SuiteApp.word || _word.selectedEquation == null) 'table',
      ...['structures', 'symbols', 'tools'],
      if (slideObject) ...['text-font', 'paragraph', 'arrange'],
      if (_app != SuiteApp.powerpoint && !ownOrder) ...[
        'font',
        if (_app == SuiteApp.word) ...['paragraph', 'styles'],
        if (_app == SuiteApp.excel) ...['alignment', 'cells'],
      ],
    ];
    return <StudioRibbonGroup>[
      for (final id in first)
        for (final group in groups)
          if (group.id == id) _togglesFirst(group),
      for (final group in groups)
        if (!first.contains(group.id)) _togglesFirst(group),
    ];
  }

  /// The font group with bold and italic before the wide lists of fonts.
  static StudioRibbonGroup _togglesFirst(StudioRibbonGroup group) {
    if (group.id != 'font') return group;
    bool list(Widget child) => child is StudioCombo || child is SizedBox;
    return StudioRibbonGroup(
      id: group.id,
      title: group.title,
      children: <Widget>[
        ...group.children.where((child) => !list(child)),
        const SizedBox(width: 4),
        ...group.children.where(list),
      ],
    );
  }

  List<StudioRibbonGroup> _defaultRibbonGroups(_RibbonTab tab) {
    final groups = switch ((_app, tab)) {
      (SuiteApp.word, _RibbonTab.file) => _fileGroups(),
      (SuiteApp.word, _RibbonTab.home) => _wordHome(),
      (SuiteApp.word, _RibbonTab.insert) => _wordInsert(),
      (SuiteApp.word, _RibbonTab.design) => _wordEquationTools(),
      (SuiteApp.word, _RibbonTab.layout) => _wordLayout(),
      (SuiteApp.word, _RibbonTab.review) => _wordReview(),
      (SuiteApp.word, _RibbonTab.view) => _wordView(),
      (SuiteApp.excel, _RibbonTab.file) => _fileGroups(),
      (SuiteApp.excel, _RibbonTab.home) => _sheetHome(),
      (SuiteApp.excel, _RibbonTab.insert) => _sheetInsert(),
      (SuiteApp.excel, _RibbonTab.formulas) => _sheetFormulas(),
      (SuiteApp.excel, _RibbonTab.data) => _sheetData(),
      (SuiteApp.excel, _RibbonTab.view) => _sheetView(),
      (SuiteApp.powerpoint, _RibbonTab.file) => _fileGroups(),
      (SuiteApp.powerpoint, _RibbonTab.home) => _slideHome(),
      (SuiteApp.powerpoint, _RibbonTab.insert) => _slideInsert(),
      (SuiteApp.powerpoint, _RibbonTab.design) => _slideDesign(),
      (SuiteApp.powerpoint, _RibbonTab.transitions) => _slideTransitions(),
      (SuiteApp.powerpoint, _RibbonTab.animations) => _slideAnimations(),
      (SuiteApp.powerpoint, _RibbonTab.view) => _slideView(),
      (SuiteApp.pdf, _RibbonTab.file) => _pdfFileGroups(),
      (SuiteApp.pdf, _RibbonTab.review) => _pdfAnnotate(),
      (SuiteApp.pdf, _RibbonTab.insert) => _pdfForm(),
      (SuiteApp.pdf, _) => _pdfView(),
      _ => _fileGroups(),
    };
    return _compactRibbonGroups(tab, groups);
  }

  StudioCommandMenu _ribbonMenu(
    String id,
    IconData icon,
    String label,
    List<StudioCmd> commands, {
    String? currentValue,
  }) => StudioCommandMenu(
    key: ValueKey('ribbon-menu-$id'),
    icon: icon,
    label: label,
    currentValue: currentValue,
    accent: _accent,
    foreground: _officeTheme.chromeText,
    commands: commands,
  );

  void _removeSheetDuplicates() {
    final rows = _sheet.removeDuplicatesInSelection();
    _toast(
      rows == 0
          ? _t(
              'No row repeats another',
              'Keine Zeile kommt doppelt vor',
              'لا توجد صفوف مكررة',
            )
          : _t(
              'Rows removed: $rows',
              'Entfernte Zeilen: $rows',
              'الصفوف المحذوفة: $rows',
            ),
    );
  }

  StudioCommandMenu _wordCaseMenu() {
    final label = _t('Change case', 'Groß- und Kleinschreibung', 'حالة الأحرف');
    return _ribbonMenu('word-case', Icons.text_format, label, <StudioCmd>[
      for (final (kind, icon, name) in [
        (
          OfficeTextCase.sentence,
          Icons.short_text,
          _t('Sentence case', 'Satzanfang groß', 'حرف كبير في أول الجملة'),
        ),
        (
          OfficeTextCase.lower,
          Icons.arrow_downward,
          _t('lowercase', 'kleinbuchstaben', 'أحرف صغيرة'),
        ),
        (
          OfficeTextCase.upper,
          Icons.arrow_upward,
          _t('UPPERCASE', 'GROSSBUCHSTABEN', 'أحرف كبيرة'),
        ),
        (
          OfficeTextCase.words,
          Icons.title,
          _t(
            'Capitalize Each Word',
            'Jedes Wort Groß',
            'حرف كبير في أول كل كلمة',
          ),
        ),
      ])
        StudioCmd(
          key: ValueKey('word-case-${kind.name}'),
          icon: icon,
          label: name,
          accent: _accent,
          foreground: _officeTheme.chromeText,
          onPressed: _wordFullFormat && _word.canChangeTextCase
              ? () => _word.setTextCase(kind)
              : null,
        ),
    ]);
  }

  Future<void> _openPageLayout({bool showColumns = false}) async {
    if (!_canMutate ||
        _app != SuiteApp.word ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    await showStudioPageLayoutDialog(
      context: _themedContext,
      controller: _word,
      language: _language,
      unit: _lengthUnit,
      showColumns: showColumns,
    );
  }

  Future<void> _openParagraphLayout() async {
    if (!_canMutate ||
        _app != SuiteApp.word ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    await showStudioParagraphDialog(
      context: _themedContext,
      controller: _word,
      language: _language,
      unit: _lengthUnit,
    );
  }

  Future<void> _openWordTabIndent() => showWordTabIndentDialog(
    _themedContext,
    controller: _word,
    unit: _lengthUnit,
    translate: (label) => _t(label, StudioStrings.de(label), label),
  );

  List<StudioRibbonGroup> _compactRibbonGroups(
    _RibbonTab tab,
    List<StudioRibbonGroup> groups,
  ) {
    final result = <StudioRibbonGroup>[];
    if (_app == SuiteApp.word && tab == _RibbonTab.layout) {
      result.add(
        StudioRibbonGroup(
          id: 'page-setup',
          title: _t('Page setup', 'Seite einrichten', 'إعداد الصفحة'),
          children: <Widget>[
            _cmd(
              Icons.settings_applications_outlined,
              _t('Page Layout…', 'Seitenlayout…', 'تخطيط الصفحة…'),
              _canMutate ? _openPageLayout : null,
            ),
          ],
        ),
      );
    }
    for (final group in groups) {
      final compact = switch ((_app, tab, group.id)) {
        (SuiteApp.word, _RibbonTab.layout, 'table-layout') => false,
        (SuiteApp.word, _RibbonTab.layout, _) => true,
        (SuiteApp.word, _RibbonTab.design, 'symbols' || 'structures') => true,
        (SuiteApp.excel, _RibbonTab.formulas, 'function') => true,
        (SuiteApp.excel, _RibbonTab.home, 'size') => true,
        (SuiteApp.excel, _RibbonTab.insert, 'illustrations') => true,
        (
          SuiteApp.powerpoint,
          _RibbonTab.insert,
          'shapes' || 'table' || 'illustrations',
        ) =>
          true,
        (SuiteApp.powerpoint, _RibbonTab.transitions, 'effect') => true,
        (
          SuiteApp.powerpoint,
          _RibbonTab.animations,
          'entrance' || 'emphasis' || 'exit' || 'motion',
        ) =>
          true,
        (SuiteApp.pdf, _RibbonTab.view, 'viewer-options') => true,
        _ => false,
      };
      final commands = group.children.whereType<StudioCmd>().toList();
      if (!compact ||
          commands.isEmpty ||
          commands.length != group.children.length) {
        result.add(group);
        continue;
      }
      if (_app == SuiteApp.word && tab == _RibbonTab.layout) {
        if (group.id == 'columns') {
          commands.add(
            _cmd(
              Icons.view_column,
              _t('Four', 'Vier', 'أربعة'),
              _canMutate ? () => _word.setSectionColumns(4, sep: true) : null,
              selected:
                  _word.sectionAtCaret.columnCount == 4 &&
                  _word.sectionAtCaret.explicitColumns.isEmpty,
            ),
          );
          commands.add(
            _cmd(
              Icons.tune,
              _t('More Columns…', 'Weitere Spalten…', 'مزيد من الأعمدة…'),
              _canMutate ? () => _openPageLayout(showColumns: true) : null,
            ),
          );
        }
        if (const {'margins', 'size', 'header'}.contains(group.id)) {
          commands.add(
            _cmd(
              Icons.tune,
              _t('Page Layout…', 'Seitenlayout…', 'تخطيط الصفحة…'),
              _canMutate ? _openPageLayout : null,
            ),
          );
        }
        if (group.id == 'paragraph') {
          commands.add(
            _cmd(
              Icons.tune,
              _t('Paragraph…', 'Absatz…', 'فقرة…'),
              _canMutate ? _openParagraphLayout : null,
            ),
          );
        }
      }
      final selected = commands
          .where((command) => command.selected)
          .map((command) => command.label)
          .toList();
      final current = selected.isNotEmpty
          ? selected.join(', ')
          : (_app == SuiteApp.word &&
                const {'margins', 'size', 'columns'}.contains(group.id))
          ? _t('Custom', 'Benutzerdefiniert', 'مخصص')
          : null;
      result.add(
        StudioRibbonGroup(
          id: group.id,
          title: group.title,
          children: <Widget>[
            _ribbonMenu(
              '${_app.name}-${tab.name}-${group.id}',
              commands.first.icon,
              group.title,
              commands,
              currentValue: current,
            ),
          ],
        ),
      );
    }
    if (tab == _RibbonTab.view) result.add(_documentModeGroup());
    return result;
  }

  String _modeName(OfficeInteractionMode mode) => switch (mode) {
    OfficeInteractionMode.editing => _t(
      'Edit document',
      'Dokument bearbeiten',
      'تحرير المستند',
    ),
    OfficeInteractionMode.selecting => _t(
      'Read and copy',
      'Lesen und kopieren',
      'قراءة ونسخ',
    ),
    OfficeInteractionMode.viewing => _t(
      'Preview only',
      'Nur Vorschau',
      'معاينة فقط',
    ),
  };

  String _modeDescription(OfficeInteractionMode mode) => switch (mode) {
    OfficeInteractionMode.editing => _t(
      'Edit text, formatting and objects.',
      'Text, Formatierung und Objekte bearbeiten.',
      'تحرير النص والتنسيق والعناصر.',
    ),
    OfficeInteractionMode.selecting => _t(
      'Read-only: select and copy without changing the document.',
      'Schreibgeschützt: auswählen und kopieren, ohne das Dokument zu ändern.',
      'للقراءة فقط: تحديد ونسخ دون تغيير المستند.',
    ),
    OfficeInteractionMode.viewing => _t(
      'Scroll and zoom without text selection or editing.',
      'Scrollen und zoomen ohne Textauswahl oder Bearbeitung.',
      'تمرير وتكبير دون تحديد النص أو تحريره.',
    ),
  };

  StudioRibbonGroup _documentModeGroup({String id = 'mode'}) =>
      StudioRibbonGroup(
        id: id,
        title: _t('Document mode', 'Dokumentmodus', 'وضع المستند'),
        children: <Widget>[
          _ribbonMenu(
            'document-mode',
            Icons.edit_document,
            _t('Document mode', 'Dokumentmodus', 'وضع المستند'),
            <StudioCmd>[
              for (final mode in <OfficeInteractionMode>[
                OfficeInteractionMode.editing,
                OfficeInteractionMode.selecting,
                OfficeInteractionMode.viewing,
              ])
                StudioCmd(
                  icon: switch (mode) {
                    OfficeInteractionMode.editing => Icons.edit_outlined,
                    OfficeInteractionMode.selecting => Icons.content_copy,
                    OfficeInteractionMode.viewing => Icons.visibility_outlined,
                  },
                  label: _modeName(mode),
                  tooltip: _modeDescription(mode),
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  selected: _mode == mode,
                  onPressed: () => setState(() => _mode = mode),
                ),
            ],
            currentValue: _modeName(_mode),
          ),
        ],
      );

  void _resetPdf() {
    _pdf.loadBytesAsync(studioSamplePdf());
    _pdfSession.replace('Studio.pdf', origin: StudioDocumentOrigin.sample);
  }

  void _newPdf() {
    _pdf.loadBytesAsync(studioSamplePdf());
    _replaceWithBlank(SuiteApp.pdf);
  }

  List<StudioRibbonGroup> _pdfFileGroups() {
    return <StudioRibbonGroup>[
      ..._fileGroups(),
      StudioRibbonGroup(
        id: 'pdf-properties',
        title: _t('Document', 'Dokument', 'المستند'),
        children: _pdfFileActions.map(_ribbonFileCommand).toList(),
      ),
      StudioRibbonGroup(
        id: 'sample-lab',
        title: _t(
          'Sample lab',
          StudioStrings.de('Sample lab'),
          'عينات تجريبية',
        ),
        children: <Widget>[
          _cmd(
            Icons.auto_awesome,
            _t(
              'PDF gallery (F1)',
              StudioStrings.de('PDF gallery (F1)'),
              'معرض PDF (F1)',
            ),
            _opening || _isSaving ? null : _openPdfSampleGallery,
          ),
          _cmd(
            Icons.build_circle_outlined,
            _t('PDF tools', StudioStrings.de('PDF tools'), 'أدوات PDF'),
            _opening || _isSaving ? null : _openPdfTools,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'convert',
        title: _t('Convert', StudioStrings.de('Convert'), 'تحويل'),
        children: <Widget>[
          _cmd(
            Icons.description_outlined,
            _strings.documents,
            _opening || _isSaving ? null : () => _convertOpenPdf('docx'),
          ),
          _cmd(
            Icons.grid_on_outlined,
            _strings.spreadsheets,
            _opening || _isSaving ? null : () => _convertOpenPdf('xlsx'),
          ),
          _cmd(
            Icons.slideshow_outlined,
            _strings.presentations,
            _opening || _isSaving ? null : () => _convertOpenPdf('pptx'),
          ),
          _cmd(
            Icons.archive_outlined,
            _t('Images to PDF/A…', 'Bilder als PDF/A…', 'تحويل صور إلى PDF/A…'),
            _fileActionsAvailable ? _exportImageArchive : null,
          ),
          if (StudioWindow.isMacOS)
            _cmd(
              Icons.picture_as_pdf_outlined,
              _t('PDF to PDF/A…', 'PDF als PDF/A…', 'تحويل PDF إلى PDF/A…'),
              _fileActionsAvailable && _pdf.pageCount > 0
                  ? _exportPdfArchive
                  : null,
            ),
        ],
      ),
      _pdfOcrGroup(),
    ];
  }

  StudioRibbonGroup _pdfOcrGroup() => StudioRibbonGroup(
    id: 'recognize',
    title: 'OCR',
    children: [
      _cmd(
        Icons.document_scanner_outlined,
        _t('Recognize text', 'Text erkennen', 'التعرّف على النص'),
        _opening ||
                _isSaving ||
                _pdf.pageCount == 0 ||
                _pdf.file?.encrypted == true
            ? null
            : _openPdfOcr,
      ),
    ],
  );

  Future<void> _openPdfOcr() {
    final controller = _pdf;
    final file = controller.file;
    return showDialog<void>(
      context: _themedContext,
      barrierDismissible: false,
      builder: (_) => StudioPdfOcrDialog(
        model: studioOcrModel,
        language: _language,
        name: _pdfName,
        pageCount: controller.pageCount,
        currentPage: controller.pageIndex,
        readBytes: controller.saveBytesAsync,
        sourcePath: _pdfPath,
        archivalProfile: file?.pdfAProfile,
        searchableCopyAllowed: file != null && PdfOcrTextLayer.canWrite(file),
      ),
    );
  }

  Future<void> _exportImageArchive() async {
    if (!_fileActionsAvailable) return;
    final app = _app;
    bool isActive() => mounted && _app == app;
    setState(() => _savePhase = _SavePhase.picking);
    try {
      await studioExportImageArchive(
        isActive: isActive,
        confirmOrder: (images) =>
            showStudioImageArchiveOrder(_themedContext, images, _t),
        onConvert: () => setState(() => _savePhase = _SavePhase.saving),
        onSaveStage: (stage) {
          if (!mounted) return;
          setState(() {
            _savePhase = stage == StudioSaveStage.picking
                ? _SavePhase.picking
                : _SavePhase.saving;
          });
        },
      );
    } on Object catch (error) {
      if (isActive()) {
        _toast(switch (error) {
          StudioExportSourceCollision() => _t(
            'Choose a different destination to keep the source images.',
            'Wählen Sie ein anderes Ziel, um die Originalbilder zu behalten.',
            'اختر وجهة أخرى للاحتفاظ بالصور الأصلية.',
          ),
          StudioImageArchivePageError(:final name, cause: UnsupportedError()) =>
            _t(
              'Choose an sRGB version of $name.',
              'Wählen Sie eine sRGB-Version von $name.',
              'اختر نسخة sRGB من $name.',
            ),
          StudioImageArchivePageError(:final name) => _t(
            'Could not convert $name.',
            '$name konnte nicht konvertiert werden.',
            'تعذّر تحويل $name.',
          ),
          _ => _t(
            'Could not export the images as PDF/A.',
            'Die Bilder konnten nicht als PDF/A exportiert werden.',
            'تعذّر تصدير الصور بصيغة PDF/A.',
          ),
        });
      }
    } finally {
      if (mounted) setState(() => _savePhase = _SavePhase.idle);
    }
  }

  Future<void> _exportPdfArchive() async {
    final controller = _pdf;
    final source = controller.file;
    if (!_fileActionsAvailable || source == null || source.pageCount == 0) {
      return;
    }
    if (source.encrypted || source.permissions?.canPrint == false) {
      _toast(
        _t(
          'Choose an unencrypted PDF for archival export.',
          'Wählen Sie für den Archivexport eine unverschlüsselte PDF-Datei.',
          'اختر ملف PDF غير مشفّر لتصديره للأرشفة.',
        ),
      );
      return;
    }
    final info = source.info;
    final revision = controller.contentRevision;
    bool isSourceCurrent() =>
        mounted &&
        _app == SuiteApp.pdf &&
        _hasActiveFile &&
        identical(controller, _pdfController) &&
        identical(source, controller.file) &&
        revision == controller.contentRevision;
    await showDialog<void>(
      context: _themedContext,
      barrierDismissible: false,
      builder: (_) => StudioPdfArchiveDialog(
        name: _pdfName,
        pageCount: source.pageCount,
        initialPage: controller.pageIndex,
        isSourceCurrent: isSourceCurrent,
        readBytes: controller.saveBytesAsync,
        sourcePath: _pdfPath,
        properties: PdfDocInfo(
          title: info.title,
          author: info.author,
          subject: info.subject,
          keywords: info.keywords,
          creator: info.creator,
          language: info.language,
        ),
        t: _t,
      ),
    );
  }

  String get _pdfPropertiesLabel =>
      _t('Document properties…', 'Dokumenteigenschaften…', 'خصائص المستند…');

  SingleActivator get _pdfPropertiesShortcut => SingleActivator(
    LogicalKeyboardKey.keyI,
    alt: true,
    meta: StudioWindow.isMacOS,
    control: !StudioWindow.isMacOS,
  );

  Future<void> _openPdfProperties({
    bool standards = false,
    bool fromNavigation = false,
  }) async {
    final available = fromNavigation ? _fileActionIdle : _fileActionsAvailable;
    if (_app != SuiteApp.pdf || !_hasActiveFile || !available) {
      return;
    }
    final controller = _pdf;
    final file = controller.file;
    if (file == null) return;
    final canEdit = _canMutate && controller.canEditMetadata;
    await showStudioPdfProperties(
      _themedContext,
      file: file,
      fileName: _pdfName,
      canEdit: canEdit,
      showStandards: standards,
      currentPage: controller.pageIndex,
      hasUnsavedChanges: controller.isDirty,
      t: _t,
      onApply: canEdit
          ? (edit) {
              if (!mounted ||
                  _app != SuiteApp.pdf ||
                  !_canMutate ||
                  _isSaving ||
                  !identical(file, _pdfController?.file) ||
                  !controller.canEditMetadata) {
                throw StateError('PDF properties are no longer editable');
              }
              final applied = controller.replaceDocumentInfo(
                file.info.copyWith(
                  title: edit.title,
                  author: edit.author,
                  subject: edit.subject,
                  keywords: edit.keywords,
                  creator: edit.creator,
                  language: edit.language,
                ),
              );
              if (!applied) {
                throw StateError('PDF properties change was rejected');
              }
            }
          : null,
    );
  }

  Future<void> _convertOpenPdf(String extension) async {
    if (_pdf.file == null || _opening || _isSaving) {
      return;
    }
    if (_pdf.file!.encrypted) {
      _toast(
        _t(
          'Conversion requires an unencrypted PDF.',
          'Die Konvertierung erfordert eine unverschlüsselte PDF-Datei.',
          'يتطلب التحويل ملف PDF غير مشفّر.',
        ),
      );
      return;
    }
    final PdfOfficeExportResult? result = await studioPdfOfficeDialog(
      context: _themedContext,
      strings: _strings,
      extension: extension,
      readBytes: _pdf.saveBytes,
    );
    if (result == null || !mounted) {
      return;
    }
    final String? error = result.error;
    if (error != null) {
      final reason = studioErrorText(error, _strings);
      _toast(
        error == 'empty'
            ? (_t(
                'This PDF has no pages.',
                StudioStrings.de('This PDF has no pages.'),
                'الملف بلا صفحات.',
              ))
            : (_t(
                'Convert failed: $reason',
                'Umwandeln fehlgeschlagen: $reason',
                'تعذّر التحويل: $reason',
              )),
      );
      return;
    }
    final Uint8List? bytes = result.bytes;
    if (bytes == null) {
      return;
    }
    final String stem = _pdfName.toLowerCase().endsWith('.pdf')
        ? _pdfName.substring(0, _pdfName.length - 4)
        : _pdfName;
    final String? picked = await StudioFiles.pickSavePath(
      fileName: '$stem.$extension',
    );
    if (picked == null || !mounted) {
      return;
    }
    final String path = StudioFiles.withExtension(picked, '$stem.$extension');
    try {
      await File(path).writeAsBytes(bytes, flush: true);
    } on FileSystemException catch (error) {
      final reason = studioErrorText(error, _strings);
      _toast(
        _t(
          'Save failed: $reason',
          'Speichern fehlgeschlagen: $reason',
          'تعذّر الحفظ: $reason',
        ),
      );
      return;
    }
    if (!mounted) {
      return;
    }
    final List<String> notes = _pdfConvertNotes(result.notes);
    final String saved = StudioFiles.nameOf(path);
    if (notes.isEmpty) {
      _toast(
        _t('Converted $saved', 'Umgewandelt: $saved', 'تم التحويل: $saved'),
      );
      return;
    }
    await showDialog<void>(
      context: _themedContext,
      builder: (BuildContext context) => AlertDialog(
        title: Text(
          _t(
            'Conversion notes',
            StudioStrings.de('Conversion notes'),
            'ملاحظات التحويل',
          ),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                _t(
                  'Converted $saved',
                  'Umgewandelt: $saved',
                  'تم التحويل: $saved',
                ),
              ),
              const SizedBox(height: 12),
              for (final String line in notes.take(12))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(line),
                ),
            ],
          ),
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_t('OK', StudioStrings.de('OK'), 'موافق')),
          ),
        ],
      ),
    );
  }

  List<String> _pdfConvertNotes(List<PdfOfficeExportNote> notes) {
    return <String>[
      for (final PdfOfficeExportNote note in notes)
        _pdfConvertLine(note.page, _pdfExportNoteText(note)),
    ];
  }

  String _pdfConvertLine(int? page, String message) {
    final int number = (page ?? 0) + 1;
    return _t(
      'Page $number: $message',
      'Seite $number: $message',
      'الصفحة $number: $message',
    );
  }

  String _pdfExportNoteText(PdfOfficeExportNote note) {
    return switch (note.kind) {
      'noExtractableText' => _t(
        'No extractable text on this page. Scanned pages are not read.',
        'Auf dieser Seite gibt es keinen lesbaren Text. Gescannte Seiten werden nicht gelesen.',
        'لا يوجد نص قابل للاستخراج. الصفحات الممسوحة لا تُقرأ.',
      ),
      'rotationFlattened' => _t(
        'Rotated text was written as a horizontal line.',
        'Gedrehter Text wurde als waagerechte Zeile geschrieben.',
        'كُتب النص المدار كسطر أفقي.',
      ),
      'jpegOnSlide' => _t(
        'JPEG pictures are saved in Writer. Presentations embed PNG only.',
        'JPEG-Bilder werden in Writer gespeichert. Präsentationen betten nur PNG ein.',
        'صور JPEG تُحفظ في Writer. العروض تضمّن PNG فقط.',
      ),
      'imageSkipped' =>
        note.message.startsWith('JPX')
            ? (_t(
                'JPX and JBIG2 images are not embedded.',
                'JPX- und JBIG2-Bilder werden nicht eingebettet.',
                'صور JPX وJBIG2 لا تُضمَّن.',
              ))
            : (_t(
                'Only JPEG and PNG images are embedded.',
                'Nur JPEG- und PNG-Bilder werden eingebettet.',
                'تُضمَّن صور JPEG وPNG فقط.',
              )),
      _ => note.message,
    };
  }

  Future<void> _openPdfSampleGallery() async {
    if (_opening || _isSaving) {
      return;
    }
    final StudioPdfSample? sample = await showDialog<StudioPdfSample>(
      context: _themedContext,
      builder: (BuildContext context) {
        return PdfSampleGalleryDialog(
          arabic: _arabic,
          accent: _accent,
          initialKind: _galleryKind,
          initialGroup: _galleryGroup,
          initialSampleId: _gallerySampleId,
        );
      },
    );
    if (sample == null || !mounted) {
      return;
    }
    await _loadPdfSample(sample);
  }

  Future<void> _openPdfTools() async {
    if (_app != SuiteApp.pdf || !_fileActionsAvailable) return;
    final file = _pdf.file;
    final revision = _pdf.contentRevision;
    final Uint8List? current;
    try {
      current = file == null ? null : await _pdfCopySnapshot(file);
    } on Object {
      if (mounted) _toast(_pdfCopyError);
      return;
    }
    if (!mounted ||
        _app != SuiteApp.pdf ||
        !_fileActionsAvailable ||
        !identical(file, _pdf.file) ||
        revision != _pdf.contentRevision) {
      return;
    }
    final PdfToolOutput? output = await showDialog<PdfToolOutput>(
      context: _themedContext,
      builder: (BuildContext context) {
        return PdfToolsLabDialog(
          arabic: _arabic,
          german: _language == StudioLanguage.de,
          accent: _accent,
          currentBytes: _hasActiveFile ? current : null,
          currentName: _pdfName,
          confirmOpen: () => _confirmSaveActiveFile(fromPdfTools: true),
        );
      },
    );
    if (output == null ||
        !mounted ||
        _app != SuiteApp.pdf ||
        !identical(file, _pdf.file)) {
      return;
    }
    setState(() {
      _opening = true;
      _openHeavy = false;
      _openName = output.name;
    });
    try {
      await _pdf.loadBytesAsync(output.bytes);
      if (!mounted) return;
      _switchApp(SuiteApp.pdf);
      setState(() {
        _pdfSession.replace(output.name);
      });
    } on Object {
      if (mounted) _toast(_pdfCopyError);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  String get _pdfOrganizeLabel =>
      _t('Organize pages…', 'Seiten organisieren…', 'تنظيم الصفحات…');

  String get _pdfCopyError => _t(
    'Could not create the PDF copy.',
    'Die PDF-Kopie konnte nicht erstellt werden.',
    'تعذّر إنشاء نسخة PDF.',
  );

  bool get _canOrganizePdf =>
      _app == SuiteApp.pdf &&
      _hasActiveFile &&
      _fileActionsAvailable &&
      _pdf.pageCount > 0 &&
      _pdf.file?.encrypted != true;

  StudioMenuAction _pdfOrganizeAction({int? page}) => StudioMenuAction(
    id: 'pdf-organize-pages',
    label: _pdfOrganizeLabel,
    icon: Icons.dashboard_customize_outlined,
    onSelected: _canOrganizePdf ? () => _openPdfOrganizer(page: page) : null,
  );

  bool get _canRedactPdf =>
      StudioWindow.isMacOS &&
      _app == SuiteApp.pdf &&
      _hasActiveFile &&
      _fileActionsAvailable &&
      _pdf.pageCount > 0 &&
      _pdf.file?.encrypted == false;

  StudioMenuAction _pdfRedactionAction() => StudioMenuAction(
    id: 'pdf-redaction',
    label: _t('Redact PDF…', 'PDF schwärzen…', 'تنقيح PDF…'),
    icon: Icons.hide_source_outlined,
    onSelected: _canRedactPdf ? _openPdfRedaction : null,
  );

  List<StudioPdfRedactionBox> _pdfSearchRedactionBoxes() {
    final controller = _pdf;
    final marks = controller.find(_pdfFind.text);
    final out = <StudioPdfRedactionBox>[];
    for (final mark in marks) {
      final runs = controller.lists[mark.page].runs;
      final first = mark.firstRun;
      final last = mark.lastRun;
      if (first == null || last == null || first < 0 || last >= runs.length) {
        continue;
      }
      for (var index = first; index <= last; index++) {
        final run = runs[index];
        out.add((
          page: mark.page,
          rect: Rect.fromLTWH(
            run.x,
            run.y,
            math.max(1.0, run.width),
            math.max(1.0, run.height),
          ),
        ));
      }
    }
    return out;
  }

  Future<void> _openPdfRedaction({bool searchMatches = false}) async {
    if (!_canRedactPdf) return;
    final controller = _pdf;
    final file = controller.file!;
    final revision = controller.contentRevision;
    final sourcePath = _pdfPath;
    final lists = controller.lists;
    final pages = [
      for (var index = 0; index < file.pageCount; index++) file.pageAt(index),
    ];
    bool isCurrent() =>
        mounted &&
        _app == SuiteApp.pdf &&
        identical(controller, _pdfController) &&
        identical(file, controller.file) &&
        revision == controller.contentRevision;

    final suggestions = searchMatches
        ? _pdfSearchRedactionBoxes()
        : controller.selection?.redactionBoxes(lists) ?? const [];
    final initial = studioPdfRedactionMarks(pages, suggestions, padding: 1.5);
    if (searchMatches && initial.isEmpty) return;
    final pending = studioPdfRedactionMarks(pages, [
      for (final mark in file.redactions)
        (page: mark.pageIndex, rect: _redactionRect(mark.rect)),
    ]);
    final existing = studioPdfRedactionMarks(pages, [
      for (final (page, record) in file.pageRecs.indexed)
        for (final annotation in record.annots)
          if (annotation.subtype == 'Redact')
            (page: page, rect: _redactionRect(annotation.rect)),
      for (final mark in pending)
        (page: mark.pageIndex, rect: _redactionRect(mark.rect)),
    ]);

    Future<Uint8List>? snapshot;
    Future<Uint8List> sourceBytes() {
      if (!isCurrent()) {
        throw FormatException(_pdfRedactionError);
      }
      return snapshot ??= controller.redactionSourceBytesAsync();
    }

    final saved = await showDialog<bool>(
      context: _themedContext,
      barrierDismissible: false,
      builder: (_) => StudioPdfRedactionDialog(
        pageCount: pages.length,
        file: file,
        readPage: (index) => lists[index],
        readPreview: (index) async => studioPreviewRedactionPage(
          source: await sourceBytes(),
          expectedPages: pages,
          pageIndex: index,
          regions: pending,
        ),
        initialPage: searchMatches
            ? initial.first.pageIndex
            : controller.pageIndex,
        initialMarks: initial,
        existingMarks: existing,
        t: _t,
        onExport: (marks, shouldContinue, onPage) => _saveRedactedPdf(
          sourceBytes: sourceBytes,
          pages: pages,
          regions: [...pending, ...marks],
          sourcePath: sourcePath,
          shouldContinue: () => isCurrent() && shouldContinue(),
          onPage: onPage,
        ),
      ),
    );
    if (saved == true && mounted) {
      _toast(
        _t(
          'Redacted copy saved.',
          'Geschwärzte Kopie gespeichert.',
          'تم حفظ النسخة المنقّحة.',
        ),
      );
    }
  }

  Rect _redactionRect(PdfRect rect) =>
      Rect.fromLTWH(rect.x, rect.y, rect.width, rect.height);

  String get _pdfRedactionError => _t(
    'Could not create the redacted copy.',
    'Die geschwärzte Kopie konnte nicht erstellt werden.',
    'تعذّر إنشاء النسخة المنقّحة.',
  );

  Future<bool> _saveRedactedPdf({
    required Future<Uint8List> Function() sourceBytes,
    required List<PdfPageInfo> pages,
    required List<PdfRedactRect> regions,
    required String? sourcePath,
    required bool Function() shouldContinue,
    required void Function(int) onPage,
  }) async {
    if (!shouldContinue() || _isSaving) return false;
    setState(() => _savePhase = _SavePhase.saving);
    try {
      final bytes = await studioBuildRedactedPdfCopy(
        readBytes: sourceBytes,
        pageCount: pages.length,
        expectedPages: pages,
        regions: regions,
        shouldContinue: shouldContinue,
        onPage: onPage,
      );
      if (bytes == null || !shouldContinue()) return false;
      return await StudioFiles.save(
        bytes: bytes,
        fileName: 'Redacted.pdf',
        ensureExtension: true,
        sourcePath: sourcePath,
        onStage: (stage) {
          if (!shouldContinue()) throw StateError('Redaction export stopped');
          setState(
            () => _savePhase = stage == StudioSaveStage.picking
                ? _SavePhase.picking
                : _SavePhase.saving,
          );
        },
      );
    } on StudioExportSourceCollision {
      throw StudioPdfRedactionReviewError(
        _t(
          'Choose a destination different from the source PDF.',
          'Wählen Sie ein anderes Ziel als die PDF-Quelldatei.',
          'اختر وجهة مختلفة عن ملف PDF المصدر.',
        ),
      );
    } on StudioPdfRedactionException catch (error) {
      if (!shouldContinue()) return false;
      throw StudioPdfRedactionReviewError(switch (error.reason) {
        StudioPdfRedactionFailure.noRegions => _t(
          'At least one visible region must be marked.',
          'Mindestens ein sichtbarer Bereich muss markiert sein.',
          'يجب تحديد منطقة مرئية واحدة على الأقل.',
        ),
        StudioPdfRedactionFailure.limitExceeded => _t(
          'The copy exceeds the supported size limits.',
          'Die Kopie überschreitet die unterstützten Größenlimits.',
          'النسخة تتجاوز حدود الحجم المدعومة.',
        ),
        _ => _pdfRedactionError,
      });
    } on Object {
      if (!shouldContinue()) return false;
      throw StudioPdfRedactionReviewError(_pdfRedactionError);
    } finally {
      if (mounted) setState(() => _savePhase = _SavePhase.idle);
    }
  }

  List<StudioMenuAction> _pdfInteractiveActions() {
    final available =
        _app == SuiteApp.pdf && _hasActiveFile && _fileActionsAvailable;
    final file = _pdf.file;
    return [
      StudioMenuAction(
        id: 'pdf-layers',
        label: _t('Layers…', 'Ebenen…', 'الطبقات…'),
        icon: Icons.layers_outlined,
        onSelected: available && (file?.layers.isNotEmpty ?? false)
            ? _openPdfLayers
            : null,
      ),
      StudioMenuAction(
        id: 'pdf-form-fields',
        label: _t('Form fields…', 'Formularfelder…', 'حقول النموذج…'),
        icon: Icons.fact_check_outlined,
        onSelected: available && (file?.form.fields.isNotEmpty ?? false)
            ? _openPdfForms
            : null,
      ),
    ];
  }

  Future<void> _openPdfLayers() async {
    if (_app != SuiteApp.pdf || !_hasActiveFile || !_fileActionsAvailable) {
      return;
    }
    await showStudioPdfLayers(_themedContext, controller: _pdf, t: _t);
  }

  Future<void> _openPdfForms() async {
    if (_app != SuiteApp.pdf || !_hasActiveFile || !_fileActionsAvailable) {
      return;
    }
    final file = _pdf.file;
    if (file == null || file.form.fields.isEmpty) return;
    final revision = _pdf.contentRevision;
    final values = await showStudioPdfForms(
      _themedContext,
      fields: List.unmodifiable(file.form.fields),
      canEdit: _pdf.canEditPdfDocument,
      t: _t,
    );
    if (!mounted ||
        values == null ||
        _app != SuiteApp.pdf ||
        !identical(file, _pdf.file) ||
        _pdf.contentRevision != revision) {
      return;
    }
    _pdf.setFieldValues(values);
  }

  Future<Uint8List> _pdfCopySnapshot(PdfFile file) async =>
      file.isDirty ? _pdf.saveBytesAsync() : file.originalBytes;

  Future<void> _openPdfOrganizer({int? page}) async {
    if (!_canOrganizePdf) return;
    final file = _pdf.file!;
    final name = _pdfName;
    final path = _pdfPath;
    final revision = _pdf.contentRevision;
    final Uint8List bytes;
    try {
      bytes = await _pdfCopySnapshot(file);
    } on Object {
      if (mounted) _toast(_pdfCopyError);
      return;
    }
    if (!mounted ||
        !_canOrganizePdf ||
        !identical(file, _pdf.file) ||
        revision != _pdf.contentRevision) {
      return;
    }
    PdfPageOrganizerPlan? preparedPlan;
    Uint8List? preparedBytes;
    Future<Uint8List> prepare(PdfPageOrganizerPlan plan) async {
      if (identical(plan, preparedPlan) && preparedBytes != null) {
        return preparedBytes!;
      }
      preparedPlan = null;
      preparedBytes = null;
      final bytes = await compute(
        _buildOrganizedPdf,
        plan,
        debugLabel: 'Organize PDF pages',
      );
      preparedPlan = plan;
      return preparedBytes = bytes;
    }

    final saved = await showDialog<PdfPageOrganizerPlan>(
      context: _themedContext,
      barrierDismissible: false,
      builder: (_) => PdfPageOrganizerDialog(
        file: file,
        bytes: bytes,
        name: name,
        locale: Locale(_t('en', 'de', 'ar')),
        initialPage: page ?? _pdf.pageIndex,
        previews: _pdf.lists,
        onSave: (plan) => _saveOrganizedPdf(plan, name, path, prepare),
      ),
    );
    if (saved != null && mounted) {
      _toast(
        _t('PDF copy saved.', 'PDF-Kopie gespeichert.', 'تم حفظ نسخة PDF.'),
      );
    }
  }

  Future<bool> _saveOrganizedPdf(
    PdfPageOrganizerPlan plan,
    String name,
    String? sourcePath,
    Future<Uint8List> Function(PdfPageOrganizerPlan) prepare,
  ) async {
    if (!mounted || _isSaving) return false;
    setState(() => _savePhase = _SavePhase.saving);
    try {
      final bytes = await prepare(plan);
      if (!mounted) return false;
      final suffix = plan.extract
          ? _t('extracted', 'extrahiert', 'مستخرجة')
          : _t('organized', 'organisiert', 'منظمة');
      final stem = name.replaceFirst(
        RegExp(r'\.pdf$', caseSensitive: false),
        '',
      );
      return await StudioFiles.save(
        bytes: bytes,
        fileName: '$stem-$suffix.pdf',
        ensureExtension: true,
        sourcePath: sourcePath,
        additionalSourcePaths: plan.sourcePaths,
        shouldContinue: () => mounted,
      );
    } on StudioExportSourceCollision {
      throw FormatException(
        _t(
          'Choose a destination different from the source PDFs.',
          'Wählen Sie ein anderes Ziel als die PDF-Quelldateien.',
          'اختر وجهة مختلفة عن ملفات PDF المصدر.',
        ),
      );
    } on UnsupportedError {
      throw FormatException(
        _t(
          'This PDF contains protected or interactive content that cannot be copied by the organizer.',
          'Diese PDF-Datei enthält geschützte oder interaktive Inhalte, die der Seitenorganisator nicht kopieren kann.',
          'يحتوي ملف PDF على محتوى محمي أو تفاعلي يتعذّر نسخه في منظّم الصفحات.',
        ),
      );
    } on Object {
      throw FormatException(_pdfCopyError);
    } finally {
      if (mounted) setState(() => _savePhase = _SavePhase.idle);
    }
  }

  Future<void> _loadPdfSample(StudioPdfSample sample) async {
    setState(() {
      _opening = true;
      _openHeavy = true;
      _openProgress = 0.08;
      _openStage = 'sample';
      _openName = sample.fileName;
    });
    _openTicker?.cancel();
    _openTicker = Timer.periodic(const Duration(milliseconds: 90), (_) {
      if (!mounted || !_opening) {
        return;
      }
      setState(() {
        _openProgress = (_openProgress + 0.04).clamp(0.0, 0.92);
      });
    });
    try {
      await SampleLibrary.preload();
      final OfficeFontSet fontSet = sample.id == 'office-crispoffice-word'
          ? StudioFiles.exportFontSetForWord(SampleLibrary.wordBriefing())
          : StudioFiles.exportFontSetCovering(<String>[
              sample.titleEn,
              sample.blurbEn,
              'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
              'حي التحرير التعافي',
            ]);
      final SfntFont? font = fontSet.primary ?? StudioFiles.latinExportFont();
      final Uint8List bytes = await Future<Uint8List>(() {
        return sample.build(font: font, fonts: fontSet);
      });
      final Directory dir = Directory(
        '${Directory.systemTemp.path}/quds_pdf_samples',
      )..createSync(recursive: true);
      final File file = File('${dir.path}/${sample.fileName}');
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted) {
        return;
      }
      _switchApp(SuiteApp.pdf);
      if (!_canReplaceDocument(SuiteApp.pdf)) {
        _activateDocument(SuiteApp.pdf, _newSession(SuiteApp.pdf));
      }
      await _pdf.loadBytesAsync(bytes);
      if (!mounted) {
        return;
      }
      final sourceIdentity = await StudioDocumentSession.resolvePath(file.path);
      if (!mounted) return;
      setState(() {
        _pdfSession.replace(
          sample.fileName,
          sourceIdentity: sourceIdentity,
          writablePath: file.path,
        );
        _openProgress = 1;
        _galleryKind = sample.kind;
        if (sample.group.isNotEmpty) {
          _galleryGroup = sample.group;
        }
        _gallerySampleId = sample.id;
      });
    } catch (error, stack) {
      debugPrint('PDF sample failed: $error\n$stack');
      if (mounted) {
        final reason = studioErrorText(error, _strings);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                'Sample failed: $reason',
                'Beispiel fehlgeschlagen: $reason',
                'تعذّر إنشاء العينة: $reason',
              ),
            ),
          ),
        );
      }
    } finally {
      _openTicker?.cancel();
      _openTicker = null;
      if (mounted) {
        setState(() {
          _opening = false;
          _openHeavy = false;
          _openProgress = 0;
          _openStage = 'archive';
          _openName = '';
        });
      }
    }
  }

  PdfViewerOptions get _pdfViewerOptions => studioPdfViewerOptions(
    nightMode: _pdfNightMode,
    swipeHorizontal: _pdfSwipeHorizontal,
    pageSnap: _pdfPageSnap,
    pageFling: _pdfPageFling,
    enableSwipe: _pdfEnableSwipe,
    showScrollIndicators: _pdfShowScroll,
    preventLinkNavigation: _pdfPreventLinks,
    fitPolicy: _pdfFitPolicy,
    backgroundColor: _pdfNightMode ? const Color(0xFF121212) : null,
  );

  void _togglePdfOption(void Function() mutate, {String? toast}) {
    setState(mutate);
    if (toast != null) {
      _toast(toast);
    }
  }

  SingleActivator _pdfHistoryShortcut({required bool forward}) =>
      StudioWindow.isMacOS
      ? SingleActivator(
          forward
              ? LogicalKeyboardKey.bracketRight
              : LogicalKeyboardKey.bracketLeft,
          meta: true,
        )
      : SingleActivator(
          forward
              ? LogicalKeyboardKey.arrowRight
              : LogicalKeyboardKey.arrowLeft,
          alt: true,
        );

  SingleActivator get _pdfAddBookmarkShortcut =>
      _fileShortcut(LogicalKeyboardKey.keyD);

  bool get _canEditPdfNavigation =>
      _app == SuiteApp.pdf &&
      _hasActiveFile &&
      !_opening &&
      !_isSaving &&
      !_productivityActive &&
      _canMutate &&
      (_pdf.file?.canEditNavigation ?? false);

  String get _pdfAddBookmarkLabel =>
      _t('Add bookmark…', 'Lesezeichen hinzufügen…', 'إضافة إشارة مرجعية…');

  String get _pdfPageNumberingLabel =>
      _t('Page numbering…', 'Seitennummerierung…', 'ترقيم الصفحات…');

  List<StudioMenuAction> _pdfNavigationEditActions() {
    final enabled = _fileActionsAvailable && _canEditPdfNavigation;
    return [
      StudioMenuAction(
        id: 'pdf-add-bookmark',
        label: _pdfAddBookmarkLabel,
        icon: Icons.bookmark_add_outlined,
        shortcut: _pdfAddBookmarkShortcut,
        onSelected: enabled ? _editPdfBookmark : null,
      ),
      StudioMenuAction(
        id: 'pdf-page-numbering',
        label: _pdfPageNumberingLabel,
        icon: Icons.format_list_numbered,
        onSelected: enabled ? _editPdfPageLabels : null,
      ),
    ];
  }

  Future<void> _editPdfBookmark({
    PdfOutlineNode? node,
    PdfOutlineNode? parent,
    int? page,
  }) async {
    if (!_canEditPdfNavigation) return;
    final editor = _pdf;
    final file = editor.file;
    final result = await showStudioPdfBookmarkEditor(
      _themedContext,
      pageCount: editor.pageCount,
      currentPage: page ?? editor.pageIndex,
      t: _t,
      initialTitle: node?.title,
      initialPage: node?.pageIndex,
      initialOpen: node?.isOpen ?? true,
      hasChildren: node?.children.isNotEmpty ?? false,
      canCaptureCurrentView: page == null || page == editor.pageIndex,
    );
    if (!mounted ||
        result == null ||
        !_canEditPdfNavigation ||
        !identical(file, _pdf.file)) {
      return;
    }
    final capture =
        result.captureCurrentView && (page == null || page == editor.pageIndex);
    final saved = node == null
        ? editor.addBookmark(
            title: result.title,
            targetPage: result.pageIndex,
            captureCurrentView: capture,
            isOpen: result.isOpen,
            parent: parent,
          )
        : editor.editBookmark(
            node,
            title: result.title,
            targetPage: result.pageIndex,
            captureCurrentView: capture,
            replaceTarget: !result.keepDestination,
            isOpen: result.isOpen,
          );
    if (saved != null) _revealPdfBookmark(saved);
  }

  void _revealPdfBookmark(PdfOutlineNode node) => _updateNavigationState(() {
    final file = _pdf.file;
    _pdfOutline.attach(file, file?.outline);
    _pdfOutline.reveal(node);
    _pdfSideTab = 1;
  });

  Future<void> _editPdfPageLabels({int? page}) async {
    if (!_canEditPdfNavigation) return;
    final file = _pdf.file;
    if (file == null) return;
    final index = page ?? _pdf.pageIndex;
    final activeRange = file.pageLabelRanges
        .where((range) => range.pageIndex <= index)
        .lastOrNull;
    final result = await showStudioPdfPageLabelsEditor(
      _themedContext,
      pageCount: file.pageCount,
      currentPage: index,
      t: _t,
      initialRange: activeRange == null
          ? null
          : StudioPdfPageLabelsEdit(
              firstPage: index,
              lastPage: index,
              style: StudioPdfPageLabelStyle.values.firstWhere(
                (style) => style.engineStyle == activeRange.style,
              ),
              prefix: activeRange.prefix,
              startNumber: activeRange.start + index - activeRange.pageIndex,
            ),
    );
    if (!mounted ||
        result == null ||
        !_canEditPdfNavigation ||
        !identical(file, _pdf.file)) {
      return;
    }
    final style = result.style.engineStyle;
    if (style == null) {
      _pdf.resetPageLabels(
        firstPage: result.firstPage,
        lastPage: result.lastPage,
      );
    } else {
      _pdf.setPageLabelRange(
        firstPage: result.firstPage,
        lastPage: result.lastPage,
        style: style,
        prefix: result.prefix,
        start: result.startNumber,
      );
    }
  }

  List<StudioMenuAction> _pdfNavigationActions() {
    final enabled =
        _fileActionsAvailable && _hasActiveFile && _pdf.pageCount > 0;
    final hasPrevious = enabled && _pdf.pageIndex > 0;
    final hasNext = enabled && _pdf.pageIndex < _pdf.pageCount - 1;
    return [
      StudioMenuAction(
        id: 'pdf-previous-view',
        label: _t('Previous view', 'Vorherige Ansicht', 'العرض السابق'),
        icon: Icons.arrow_back_rounded,
        shortcut: _pdfHistoryShortcut(forward: false),
        onSelected: enabled && _pdf.canGoBack ? _pdf.goBack : null,
      ),
      StudioMenuAction(
        id: 'pdf-next-view',
        label: _t('Next view', 'Nächste Ansicht', 'العرض التالي'),
        icon: Icons.arrow_forward_rounded,
        shortcut: _pdfHistoryShortcut(forward: true),
        onSelected: enabled && _pdf.canGoForward ? _pdf.goForward : null,
      ),
      StudioMenuAction(
        id: 'pdf-first-page',
        label: _t('First page', 'Erste Seite', 'الصفحة الأولى'),
        icon: Icons.first_page,
        onSelected: hasPrevious ? () => _pdf.goToPage(0) : null,
      ),
      StudioMenuAction(
        id: 'pdf-previous-page',
        label: _t('Previous page', 'Vorherige Seite', 'الصفحة السابقة'),
        icon: Icons.chevron_left,
        onSelected: hasPrevious
            ? () => _pdf.goToPage(_pdf.pageIndex - 1)
            : null,
      ),
      StudioMenuAction(
        id: 'pdf-next-page',
        label: _t('Next page', 'Nächste Seite', 'الصفحة التالية'),
        icon: Icons.chevron_right,
        onSelected: hasNext ? () => _pdf.goToPage(_pdf.pageIndex + 1) : null,
      ),
      StudioMenuAction(
        id: 'pdf-last-page',
        label: _t('Last page', 'Letzte Seite', 'الصفحة الأخيرة'),
        icon: Icons.last_page,
        onSelected: hasNext ? () => _pdf.goToPage(_pdf.pageCount - 1) : null,
      ),
      StudioMenuAction(
        id: 'pdf-go-to',
        label: _t('Go To…', 'Gehe zu…', 'انتقال إلى…'),
        icon: Icons.find_in_page_outlined,
        onSelected: enabled ? _goTo : null,
      ),
      StudioMenuAction(
        id: 'pdf-reading-order',
        label: _pdfReadingOrderLabel,
        icon: Icons.menu_book_outlined,
        onSelected: enabled ? _showPdfReadingOrder : null,
      ),
    ];
  }

  String get _pdfReadingOrderLabel =>
      _t('Reading order', 'Lesereihenfolge', 'ترتيب القراءة');

  void _showPdfReadingOrder() {
    _updateNavigationState(() => _pdfSideTab = 2);
    if (MediaQuery.sizeOf(context).width < 700) {
      unawaited(_openCompactNavigation(_look != SuiteLook.light));
    }
  }

  List<StudioRibbonGroup> _pdfView() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'pdf-navigation',
        title: _t('Navigation', 'Navigation', 'التنقل'),
        children: [
          for (final action in _pdfNavigationActions())
            _cmd(action.icon, action.label, action.onSelected),
        ],
      ),
      StudioRibbonGroup(
        id: 'pdf-navigation-edit',
        title: _t(
          'Bookmarks and numbering',
          'Lesezeichen und Nummerierung',
          'الإشارات المرجعية والترقيم',
        ),
        children: [
          for (final action in _pdfNavigationEditActions())
            _cmd(action.icon, action.label, action.onSelected),
        ],
      ),
      StudioRibbonGroup(
        id: 'pdf-organize',
        title: _t('Pages', 'Seiten', 'الصفحات'),
        children: [
          _cmd(
            Icons.dashboard_customize_outlined,
            _pdfOrganizeLabel,
            _canOrganizePdf ? _openPdfOrganizer : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'pdf-interactive',
        title: _t(
          'Interactive content',
          'Interaktive Inhalte',
          'المحتوى التفاعلي',
        ),
        children: [
          for (final action in _pdfInteractiveActions())
            _cmd(action.icon, action.label, action.onSelected),
        ],
      ),
      StudioRibbonGroup(
        id: 'view',
        title: _t('View', StudioStrings.de('View'), 'عرض'),
        children: <Widget>[
          _cmd(
            Icons.zoom_in,
            _t('Zoom in', StudioStrings.de('Zoom in'), 'تكبير'),
            () {
              _pdf.zoomBy(1.1);
            },
          ),
          _cmd(
            Icons.zoom_out,
            _t('Zoom out', StudioStrings.de('Zoom out'), 'تصغير'),
            () {
              _pdf.zoomBy(1 / 1.1);
            },
          ),
          _cmd(
            Icons.fit_screen_outlined,
            _t('Fit width', StudioStrings.de('Fit width'), 'عرض'),
            () {
              _togglePdfOption(() {
                _pdfFitPolicy = PdfFitPolicy.width;
                _pdf.fitVisibleWidth();
              });
            },
            selected: _pdfFitPolicy == PdfFitPolicy.width,
          ),
          _cmd(
            Icons.aspect_ratio,
            _t('Fit page', StudioStrings.de('Fit page'), 'صفحة'),
            () {
              _togglePdfOption(() {
                _pdfFitPolicy = PdfFitPolicy.page;
                final Size e = _pdf.viewport.extent;
                _pdf.fitPage(
                  e.width > 0 ? e.width : 720,
                  e.height > 0 ? e.height : 900,
                );
              });
            },
            selected: _pdfFitPolicy == PdfFitPolicy.page,
          ),
          _cmd(
            Icons.height,
            _t('Fit height', StudioStrings.de('Fit height'), 'ارتفاع'),
            () {
              _togglePdfOption(() {
                _pdfFitPolicy = PdfFitPolicy.height;
                final double h = _pdf.viewport.extent.height;
                _pdf.fitHeight(h > 0 ? h : 900);
              });
            },
            selected: _pdfFitPolicy == PdfFitPolicy.height,
          ),
          _cmd(
            Icons.search,
            _t('Find', StudioStrings.de('Find'), 'بحث'),
            _openFind,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'viewer-options',
        title: _t(
          'Viewer options',
          StudioStrings.de('Viewer options'),
          'خيارات العارض',
        ),
        children: <Widget>[
          _cmd(
            Icons.dark_mode_outlined,
            _t('Night', StudioStrings.de('Night'), 'ليلي'),
            () => _togglePdfOption(
              () => _pdfNightMode = !_pdfNightMode,
              toast: _pdfNightMode
                  ? (_t(
                      'Night mode off',
                      StudioStrings.de('Night mode off'),
                      'الوضع الليلي مغلق',
                    ))
                  : (_t(
                      'Night mode on',
                      StudioStrings.de('Night mode on'),
                      'الوضع الليلي مفعّل',
                    )),
            ),
            selected: _pdfNightMode,
          ),
          _cmd(
            Icons.swap_horiz,
            _t('Horizontal', StudioStrings.de('Horizontal'), 'أفقي'),
            () => _togglePdfOption(
              () => _pdfSwipeHorizontal = !_pdfSwipeHorizontal,
              toast: _pdfSwipeHorizontal
                  ? (_t(
                      'Vertical swipe',
                      StudioStrings.de('Vertical swipe'),
                      'تمرير عمودي',
                    ))
                  : (_t(
                      'Horizontal swipe',
                      StudioStrings.de('Horizontal swipe'),
                      'تمرير أفقي',
                    )),
            ),
            selected: _pdfSwipeHorizontal,
          ),
          _cmd(
            Icons.align_vertical_top,
            _t('Page snap', StudioStrings.de('Page snap'), 'محاذاة'),
            () => _togglePdfOption(() => _pdfPageSnap = !_pdfPageSnap),
            selected: _pdfPageSnap,
          ),
          _cmd(
            Icons.speed,
            _t('Fling', StudioStrings.de('Fling'), 'زخم'),
            () => _togglePdfOption(() => _pdfPageFling = !_pdfPageFling),
            selected: _pdfPageFling,
          ),
          _cmd(
            Icons.pan_tool_alt,
            _t('Swipe', StudioStrings.de('Swipe'), 'سحب'),
            () => _togglePdfOption(() => _pdfEnableSwipe = !_pdfEnableSwipe),
            selected: _pdfEnableSwipe,
          ),
          _cmd(
            Icons.linear_scale,
            _t('Scrollbar', StudioStrings.de('Scrollbar'), 'شريط'),
            () => _togglePdfOption(() => _pdfShowScroll = !_pdfShowScroll),
            selected: _pdfShowScroll,
          ),
          _cmd(
            Icons.link_off,
            _t('Block links', StudioStrings.de('Block links'), 'منع رابط'),
            () => _togglePdfOption(
              () => _pdfPreventLinks = !_pdfPreventLinks,
              toast: _pdfPreventLinks
                  ? (_t(
                      'Link open allowed',
                      StudioStrings.de('Link open allowed'),
                      'فتح الروابط مسموح',
                    ))
                  : (_t(
                      'Links reported only',
                      'Links werden nur gemeldet',
                      'الروابط تُبلَّغ فقط دون فتح',
                    )),
            ),
            selected: _pdfPreventLinks,
          ),
        ],
      ),
    ];
  }

  Widget _pdfFindBar(bool dark) {
    final int total = _pdf.findMarks.length;
    final int current = total == 0 || _pdf.findIndex < 0
        ? 0
        : _pdf.findIndex + 1;
    final String status = _pdfFind.text.isEmpty
        ? ''
        : total == 0
        ? (_t('No matches', StudioStrings.de('No matches'), 'لا نتائج'))
        : (_t(
            '$current of $total',
            '$current von $total',
            '$current من $total',
          ));
    return Material(
      elevation: 4,
      color: dark ? const Color(0xFF2A2A2A) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _pdfFind,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _t(
                    'Find in PDF',
                    StudioStrings.de('Find in PDF'),
                    'بحث في PDF',
                  ),
                  border: const OutlineInputBorder(),
                ),
                onChanged: _schedulePdfFind,
                onSubmitted: (_) => _pdfFindNext(),
              ),
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(status),
              ),
            IconButton(
              tooltip: _t('Previous', StudioStrings.de('Previous'), 'السابق'),
              onPressed: total == 0 ? null : _pdfFindPrevious,
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            IconButton(
              tooltip: _t('Next', StudioStrings.de('Next'), 'التالي'),
              onPressed: total == 0 ? null : _pdfFindNext,
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
            if (total > 0 && _canRedactPdf)
              IconButton(
                tooltip: _t(
                  'Redact search matches…',
                  'Suchtreffer schwärzen…',
                  'تنقيح نتائج البحث…',
                ),
                onPressed: () => _openPdfRedaction(searchMatches: true),
                icon: const Icon(Icons.hide_source_outlined),
              ),
            IconButton(onPressed: _closeFind, icon: const Icon(Icons.close)),
          ],
        ),
      ),
    );
  }

  void _schedulePdfFind(String query) {
    _pdfFindDebounce?.cancel();
    _pdfFindDebounce = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) {
        return;
      }
      _pdf.find(query);
      setState(() {});
    });
  }

  void _pdfFindNext() {
    if (_pdf.findMarks.isEmpty) {
      _pdf.find(_pdfFind.text);
    } else {
      _pdf.findNext();
    }
    setState(() {});
  }

  void _pdfFindPrevious() {
    if (_pdf.findMarks.isEmpty) {
      _pdf.find(_pdfFind.text);
    } else {
      _pdf.findPrevious();
    }
    setState(() {});
  }

  List<StudioRibbonGroup> _pdfAnnotate() {
    final redact = _pdfRedactionAction();
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'annotate',
        title: _t('Annotate', StudioStrings.de('Annotate'), 'تعليق'),
        children: <Widget>[
          _cmd(
            Icons.highlight_outlined,
            _t('Highlight', StudioStrings.de('Highlight'), 'تمييز'),
            !_pdf.canEditPdfDocument
                ? null
                : () {
                    _pdf.highlightSelection();
                  },
          ),
          for (final (subtype, icon, label) in [
            (
              'Underline',
              Icons.format_underlined,
              _t('Underline', 'Unterstreichen', 'تسطير'),
            ),
            (
              'StrikeOut',
              Icons.strikethrough_s,
              _t('Strike through', 'Durchstreichen', 'يتوسطه خط'),
            ),
            (
              'Squiggly',
              Icons.gesture,
              _t('Squiggly underline', 'Wellenlinie', 'تسطير متموج'),
            ),
          ])
            _cmd(
              icon,
              label,
              _pdf.canEditPdfDocument
                  ? () => _pdf.markSelection(subtype)
                  : null,
            ),
          _cmd(
            Icons.sticky_note_2_outlined,
            _t('Note', StudioStrings.de('Note'), 'ملاحظة'),
            !_pdf.canEditPdfDocument
                ? null
                : () {
                    _pdf.addNote(
                      const PdfRect(x: 72, y: 72, width: 24, height: 24),
                      _t('Note', StudioStrings.de('Note'), 'ملاحظة'),
                    );
                  },
          ),
        ],
      ),
      _pdfOcrGroup(),
      if (StudioWindow.isMacOS)
        StudioRibbonGroup(
          id: 'pdf-redaction',
          title: _t('Redaction', 'Schwärzung', 'التنقيح'),
          children: [_cmd(redact.icon, redact.label, redact.onSelected)],
        ),
    ];
  }

  List<StudioRibbonGroup> _pdfForm() {
    final form = _pdfInteractiveActions().last;
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'pdf-form-fields',
        title: _t('Forms', 'Formulare', 'النماذج'),
        children: [_cmd(form.icon, form.label, form.onSelected)],
      ),
      StudioRibbonGroup(
        id: 'pages',
        title: _t('Pages', StudioStrings.de('Pages'), 'صفحات'),
        children: <Widget>[
          _cmd(
            Icons.note_add_outlined,
            _t('Blank page', StudioStrings.de('Blank page'), 'صفحة'),
            !_pdf.canEditPdfDocument
                ? null
                : () {
                    _pdf.insertBlankPage(_pdf.pageIndex + 1);
                  },
          ),
          _cmd(
            Icons.rotate_right,
            _t('Rotate', StudioStrings.de('Rotate'), 'تدوير'),
            !_pdf.canEditPdfDocument
                ? null
                : () {
                    _pdf.rotateCurrentPage(90);
                  },
          ),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _fileGroups() => [
    StudioRibbonGroup(
      id: 'file',
      title: _t('File actions', 'Dateiaktionen', 'إجراءات الملف'),
      children: [
        for (final group in _fileCommandGroups)
          for (final action in group)
            if (action.id != 'print' || !_hasTitleFileMenu)
              _ribbonFileCommand(action),
      ],
    ),
    _documentModeGroup(),
  ];

  List<StudioRibbonGroup> _wordHome() {
    final activeStyle = WordStyles.ofParagraph(
      _activeParagraph,
      document: _word.document,
    );
    final paragraphStyles = <String, WmlStyle>{
      for (final style in WordStyles.catalog) style.id: style,
      for (final style in _word.document.styles) style.id: style,
      activeStyle.id: activeStyle,
    };
    return <StudioRibbonGroup>[
      _clipboardGroup(),
      StudioRibbonGroup(
        id: 'font',
        title: _t('Font', StudioStrings.de('Font'), 'خط'),
        children: <Widget>[
          StudioCombo<String>(
            value: _activeFontFamily,
            items: _fontFamilies(_activeFontFamily),
            labelOf: (String name) => name,
            previewFamily: _fontPreviewFamily,
            searchHint: _searchFontsLabel,
            noMatchesLabel: _noMatchingFontsLabel,
            searchAction: kIsWeb ? _importFontAction : null,
            width: 148,
            enabled: _wordFullFormat,
            tooltip: _t('Font', StudioStrings.de('Font'), 'الخط'),
            onSelected: _wordFullFormat ? _setFontFamily : null,
          ),
          const SizedBox(width: 4),
          StudioCombo<int>(
            value: _activeFontSizePt,
            items: OfficeTypeface.sizesPt,
            labelOf: (int pt) => '$pt',
            width: 52,
            enabled: _wordFullFormat,
            tooltip: _t('Size', StudioStrings.de('Size'), 'الحجم'),
            onSelected: _wordFullFormat ? _setFontSizePt : null,
          ),
          const SizedBox(width: 4),
          StudioCombo<StudioFaceStyle>(
            value: _activeFaceStyle,
            items: StudioFaceStyle.values,
            labelOf: _faceStyleLabel,
            width: 88,
            enabled: _canMutate,
            tooltip: _t('Style', StudioStrings.de('Style'), 'النوع'),
            onSelected: _canMutate ? _setFaceStyle : null,
          ),
          const SizedBox(width: 6),
          _icon(
            Icons.format_bold,
            _t('Bold', StudioStrings.de('Bold'), 'عريض'),
            _canMutate
                ? () =>
                      _word.applyRunFormat((WmlRunProps p) => p.bold = !p.bold)
                : null,
            selected: _word.activeRunProps.bold,
          ),
          _icon(
            Icons.format_italic,
            _t('Italic', StudioStrings.de('Italic'), 'مائل'),
            _canMutate
                ? () => _word.applyRunFormat(
                    (WmlRunProps p) => p.italic = !p.italic,
                  )
                : null,
            selected: _word.activeRunProps.italic,
          ),
          _icon(
            Icons.format_underline,
            _t('Underline', StudioStrings.de('Underline'), 'تسطير'),
            _canMutate
                ? () => _word.applyRunFormat((WmlRunProps p) {
                    p.underline = p.underline == WmlUnderline.none
                        ? WmlUnderline.single
                        : WmlUnderline.none;
                  })
                : null,
            selected: _word.activeRunProps.underline == WmlUnderline.single,
          ),
          _icon(
            Icons.format_strikethrough,
            _t('Strike', StudioStrings.de('Strike'), 'يتوسطه خط'),
            _canMutate
                ? () => _word.applyRunFormat(
                    (WmlRunProps p) => p.strike = !p.strike,
                  )
                : null,
            selected: _word.activeRunProps.strike,
          ),
          _icon(
            Icons.superscript,
            _t('Superscript', StudioStrings.de('Superscript'), 'مرتفع'),
            _wordFullFormat
                ? () => _toggleVertAlign(WmlVertAlign.superscript)
                : null,
            selected:
                _word.activeRunProps.vertAlign == WmlVertAlign.superscript,
          ),
          _icon(
            Icons.subscript,
            _t('Subscript', StudioStrings.de('Subscript'), 'منخفض'),
            _wordFullFormat
                ? () => _toggleVertAlign(WmlVertAlign.subscript)
                : null,
            selected: _word.activeRunProps.vertAlign == WmlVertAlign.subscript,
          ),
          _wordCaseMenu(),
          _icon(
            Icons.format_color_text,
            _t('Text color', StudioStrings.de('Text color'), 'لون النص'),
            _canMutate ? _cycleTextColor : null,
          ),
          _icon(
            Icons.border_color,
            _t('Highlight', StudioStrings.de('Highlight'), 'تمييز'),
            _canMutate ? _cycleHighlight : null,
          ),
          _icon(
            Icons.text_increase,
            _t('Grow', StudioStrings.de('Grow'), 'تكبير'),
            _wordFullFormat ? () => _nudgeFontSize(2) : null,
          ),
          _icon(
            Icons.text_decrease,
            _t('Shrink', StudioStrings.de('Shrink'), 'تصغير'),
            _wordFullFormat ? () => _nudgeFontSize(-2) : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'styles',
        title: _t('Styles', StudioStrings.de('Styles'), 'أنماط'),
        children: <Widget>[
          StudioCombo<String>(
            value: activeStyle.id,
            items: paragraphStyles.keys.toList(),
            labelOf: (String id) => _catalogText(
              paragraphStyles[id]!.name,
              paragraphStyles[id]!.nameAr,
            ),
            width: 168,
            enabled: _wordFullFormat,
            tooltip: _t(
              'Paragraph style',
              StudioStrings.de('Style gallery'),
              'معرض الأنماط',
            ),
            onSelected: _wordFullFormat ? _word.applyStyle : null,
          ),
          _icon(
            Icons.tune,
            _t(
              'Style tabs and indents…',
              'Tabstopps und Einzüge der Formatvorlage…',
              'علامات الجدولة والمسافات البادئة للنمط…',
            ),
            _wordFullFormat &&
                    _word.document.importedStyles.containsKey(activeStyle.id)
                ? () => showWordTabIndentDialog(
                    _themedContext,
                    controller: _word,
                    unit: _lengthUnit,
                    styleId: activeStyle.id,
                    styleName: activeStyle.name,
                    translate: (label) =>
                        _t(label, StudioStrings.de(label), label),
                  )
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'paragraph',
        title: _t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة'),
        children: <Widget>[
          IconButton(
            tooltip: _t(
              'Show/Hide Formatting Marks',
              'Formatierungszeichen ein-/ausblenden',
              'إظهار/إخفاء علامات التنسيق',
            ),
            isSelected: _showWordFormattingMarks,
            onPressed: _toggleWordFormattingMarks,
            icon: const Text('¶', style: TextStyle(fontSize: 20)),
          ),
          _icon(
            Icons.straighten,
            _t(
              'Tabs and indents…',
              'Tabstopps und Einzüge…',
              'علامات الجدولة والمسافات البادئة…',
            ),
            _wordFullFormat ? _openWordTabIndent : null,
          ),
          _icon(
            Icons.format_align_left,
            _t('Left', StudioStrings.de('Left'), 'يسار'),
            _wordFullFormat ? () => _setAlign(WmlJustification.left) : null,
            selected:
                _activeParagraph.properties.justification ==
                WmlJustification.left,
          ),
          _icon(
            Icons.format_align_center,
            _t('Center', StudioStrings.de('Center'), 'وسط'),
            _wordFullFormat ? () => _setAlign(WmlJustification.center) : null,
            selected:
                _activeParagraph.properties.justification ==
                WmlJustification.center,
          ),
          _icon(
            Icons.format_align_right,
            _t('Right', StudioStrings.de('Right'), 'يمين'),
            _wordFullFormat ? () => _setAlign(WmlJustification.right) : null,
            selected:
                _activeParagraph.properties.justification ==
                WmlJustification.right,
          ),
          _icon(
            Icons.format_align_justify,
            _t('Justify', StudioStrings.de('Justify'), 'ضبط'),
            _wordFullFormat ? () => _setAlign(WmlJustification.justify) : null,
            selected:
                _activeParagraph.properties.justification ==
                WmlJustification.justify,
          ),
          _icon(
            Icons.format_textdirection_r_to_l,
            _t(
              'Right to left (RTL)',
              'Von rechts nach links (RTL)',
              'من اليمين إلى اليسار (RTL)',
            ),
            _wordFullFormat ? () => _setWordDirection(rtl: true) : null,
            selected: _activeParagraph.properties.rightToLeft == true,
          ),
          _icon(
            Icons.format_textdirection_l_to_r,
            _t(
              'Left to right (LTR)',
              'Von links nach rechts (LTR)',
              'من اليسار إلى اليمين (LTR)',
            ),
            _wordFullFormat ? () => _setWordDirection(rtl: false) : null,
            selected: _activeParagraph.properties.rightToLeft != true,
          ),
          _icon(
            Icons.format_list_bulleted,
            _t('Bullets', StudioStrings.de('Bullets'), 'تعداد'),
            _wordFullFormat ? () => _word.toggleList(numbered: false) : null,
            selected: _activeParagraph.properties.numId == 1,
          ),
          _icon(
            Icons.format_list_numbered,
            _t('Numbering', StudioStrings.de('Numbering'), 'ترقيم'),
            _wordFullFormat ? () => _word.toggleList(numbered: true) : null,
            selected: _activeParagraph.properties.numId == 2,
          ),
          _icon(
            Icons.format_indent_increase,
            _t('Indent', StudioStrings.de('Indent'), 'زيادة المسافة'),
            _wordFullFormat ? () => _nudgeIndent(18) : null,
          ),
          _icon(
            Icons.format_indent_decrease,
            _t('Outdent', StudioStrings.de('Outdent'), 'إنقاص المسافة'),
            _wordFullFormat ? () => _nudgeIndent(-18) : null,
          ),
          _icon(
            Icons.tune,
            _t('Paragraph…', 'Absatz…', 'فقرة…'),
            _wordFullFormat ? _openParagraphLayout : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'quick-insert',
        title: _t(
          'Quick insert',
          StudioStrings.de('Quick insert'),
          'إدراج سريع',
        ),
        children: <Widget>[
          _icon(
            Icons.image_outlined,
            _t('Picture', StudioStrings.de('Picture'), 'صورة'),
            _canMutate ? _insertWordPicture : null,
          ),
          _icon(
            Icons.bar_chart,
            _t('Chart', StudioStrings.de('Chart'), 'مخطط'),
            _canMutate
                ? () => _insertWordVisual(OfficeVisualKind.chartColumn)
                : null,
          ),
          _icon(
            Icons.account_tree,
            _t('Process', StudioStrings.de('Process'), 'عملية'),
            _canMutate
                ? () => _insertWordVisual(OfficeVisualKind.diagramProcess)
                : null,
          ),
          _icon(
            Icons.grid_on,
            _t('Table', StudioStrings.de('Table'), 'جدول'),
            _canMutate ? () => _insertWordTable(3, 3) : null,
          ),
          _icon(
            Icons.functions,
            _t('Equation', StudioStrings.de('Equation'), 'معادلة'),
            _canMutate ? () => _insertWordEquation() : null,
          ),
        ],
      ),
      if (_word.selectedVisual != null) ..._visualRibbon(),
      if (_word.selectedEquation != null) ..._wordEquationTools(),
      if (_word.isInTable) ..._wordTableTools(),
    ];
  }

  List<StudioRibbonGroup> _wordTableTools() {
    final table = _word.tableAtCaret?.table;
    final canEditRows =
        _canMutate && table != null && WordTable.canEditRows(table);
    final canInsertColumn =
        _canMutate && table != null && WordTable.canInsertColumn(table);
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'table',
        title: _t('Table', StudioStrings.de('Table'), 'جدول'),
        children: <Widget>[
          // The dialogs come last where only a few commands are in sight.
          if (!_narrow) ..._wordTableLayoutButtons(),
          _cmd(
            Icons.keyboard_arrow_up,
            _t('Row above', StudioStrings.de('Row above'), 'صف أعلى'),
            canEditRows ? () => _word.insertTableRow(after: false) : null,
          ),
          _cmd(
            Icons.keyboard_arrow_down,
            _t('Row below', StudioStrings.de('Row below'), 'صف أسفل'),
            canEditRows ? () => _word.insertTableRow(after: true) : null,
          ),
          _cmd(
            Icons.keyboard_arrow_left,
            _t('Column left', StudioStrings.de('Column left'), 'عمود يسار'),
            canInsertColumn
                ? () => _word.insertTableColumn(
                    after: table.properties.rightToLeft,
                  )
                : null,
          ),
          _cmd(
            Icons.keyboard_arrow_right,
            _t('Column right', StudioStrings.de('Column right'), 'عمود يمين'),
            canInsertColumn
                ? () => _word.insertTableColumn(
                    after: !table.properties.rightToLeft,
                  )
                : null,
          ),
          _cmd(
            Icons.table_rows,
            _t('Delete row', StudioStrings.de('Delete row'), 'حذف صف'),
            canEditRows ? _word.deleteTableRow : null,
          ),
          _cmd(
            Icons.view_column,
            _t('Delete column', StudioStrings.de('Delete column'), 'حذف عمود'),
            _canMutate && _word.canDeleteTableColumn()
                ? _word.deleteTableColumn
                : null,
          ),
          _cmd(
            Icons.call_merge,
            _t('Merge', StudioStrings.de('Merge'), 'دمج'),
            _canMutate && _word.canMergeTableCells
                ? () => _word.mergeTableCells()
                : null,
          ),
          _cmd(
            Icons.call_split,
            _t('Split', StudioStrings.de('Split'), 'إلغاء الدمج'),
            _canMutate && _word.canUnmergeTableCells
                ? () => _word.unmergeTableCells()
                : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete table', StudioStrings.de('Delete table'), 'حذف الجدول'),
            _canMutate ? _word.deleteTable : null,
          ),
          if (_narrow) ..._wordTableLayoutButtons(),
        ],
      ),
    ];
  }

  List<Widget> _wordTableLayoutButtons() {
    final location = _word.tableAtCaret;
    final band = _word.selectedTableBand;
    final table = _word.selectedTable ?? band?.table ?? location?.table;
    final useCaret = _word.selectedTable == null && band == null;
    final editable =
        _canMutate && table != null && !WordTable.hasRowOmissions(table);
    return [
      _cmd(
        Icons.table_chart_outlined,
        _config.strings.tableLayout,
        editable
            ? () => showWordTableLayoutDialog(_themedContext, _word, table)
            : null,
      ),
      _cmd(
        Icons.palette_outlined,
        _config.strings.tableStyles,
        editable
            ? () => showWordTableStyleGallery(_themedContext, _word, table)
            : null,
      ),
      _cmd(
        Icons.format_align_left,
        _config.strings.convertTableToText,
        table != null && _word.canConvertTableToText(table)
            ? () => showWordTableToTextDialog(_themedContext, _word, table)
            : null,
      ),
      _cmd(
        Icons.tune,
        _config.strings.tableCellLayout,
        _canMutate && table != null
            ? () => showWordTableLayoutDialog(
                _themedContext,
                _word,
                table,
                cellLayout: true,
                rowIndex: useCaret ? location?.row : null,
                columnIndex: useCaret ? location?.col : null,
              )
            : null,
      ),
      _cmd(
        Icons.fit_screen,
        _t('Contents', StudioStrings.de('Contents'), 'محتوى'),
        editable
            ? () => _word.autoFitTable(WordTableAutoFit.contents, table: table)
            : null,
      ),
      _cmd(
        Icons.width_full,
        _t('Window', StudioStrings.de('Window'), 'نافذة'),
        editable
            ? () => _word.autoFitTable(WordTableAutoFit.window, table: table)
            : null,
      ),
      _cmd(
        Icons.view_week_outlined,
        _t('Fixed', StudioStrings.de('Fixed'), 'ثابت'),
        editable
            ? () => _word.autoFitTable(WordTableAutoFit.fixed, table: table)
            : null,
      ),
      _cmd(
        Icons.functions,
        _config.strings.tableFormula,
        location != null &&
                identical(location.table, table) &&
                _word.canSetTableFormula(
                  location.table,
                  location.row,
                  location.col,
                )
            ? () => showWordTableFormulaDialog(
                _themedContext,
                _word,
                location.table,
                location.row,
                location.col,
              )
            : null,
      ),
      _cmd(
        Icons.calculate_outlined,
        _config.strings.recalculateTableFormulas,
        editable ? _word.recalculateTableFormulas : null,
      ),
      _cmd(
        Icons.view_column_outlined,
        _t('Distribute columns', 'Spalten verteilen', 'توزيع الأعمدة'),
        editable ? () => _word.distributeTable(table, columns: true) : null,
      ),
      _cmd(
        Icons.table_rows_outlined,
        _t('Distribute rows', 'Zeilen verteilen', 'توزيع الصفوف'),
        editable ? () => _word.distributeTable(table, columns: false) : null,
      ),
      _cmd(
        Icons.splitscreen,
        _config.strings.splitCell,
        editable &&
                location != null &&
                identical(location.table, table) &&
                WordTable.canConfigureCellSplit(
                  location.table,
                  location.row,
                  location.col,
                )
            ? () => showWordSplitCellDialog(
                _themedContext,
                _word,
                location.table,
                location.row,
                location.col,
              )
            : null,
      ),
      _cmd(
        Icons.horizontal_split,
        _config.strings.splitTable,
        _canMutate &&
                location != null &&
                identical(location.table, table) &&
                _word.canSplitTable(location.table, location.row)
            ? () => showWordSplitTableDialog(
                _themedContext,
                _word,
                location.table,
                location.row,
              )
            : null,
      ),
      _cmd(
        Icons.sort_by_alpha,
        _config.strings.sortTableRows,
        _canMutate && table != null && _word.canSortTableRows(table)
            ? () => showWordSortTableDialog(
                _themedContext,
                _word,
                table,
                column: location == null || !identical(location.table, table)
                    ? null
                    : WordTable.gridStart(
                        table.rows[location.row],
                        location.col,
                      ),
              )
            : null,
      ),
      _cmd(
        Icons.vertical_align_top,
        _config.strings.joinPreviousTable,
        _canMutate && table != null && _word.canJoinTable(table, previous: true)
            ? () => _word.joinTable(table, previous: true)
            : null,
      ),
      _cmd(
        Icons.vertical_align_bottom,
        _config.strings.joinNextTable,
        _canMutate &&
                table != null &&
                _word.canJoinTable(table, previous: false)
            ? () => _word.joinTable(table, previous: false)
            : null,
      ),
    ];
  }

  bool get _zoteroHostIsCurrent =>
      mounted &&
      !_productivityActive &&
      _app == SuiteApp.word &&
      !_word.isDisposed;

  bool get _canOpenZotero =>
      _zoteroHostIsCurrent && !_zoteroOpen && _wordRouteIsCurrent;

  bool get _canRunZoteroCommand {
    final body = _word.input.composing;
    final note = _word.noteEditingTarget?.composing;
    return _canOpenZotero &&
        _canMutate &&
        _word.config.allowsMutation &&
        (!body.isValid || body.isCollapsed) &&
        (note == null || !note.isValid || note.isCollapsed);
  }

  void _addEditZoteroCitation() =>
      unawaited(_openZotero(command: ZoteroCitingCommand.addEditCitation));

  void _refreshZoteroCitations() =>
      unawaited(_openZotero(command: ZoteroCitingCommand.refresh));

  Future<void> _openZotero({ZoteroCitingCommand? command}) async {
    if (!_canOpenZotero ||
        (command != null &&
            (!_canRunZoteroCommand || !studioZoteroDesktopAvailable))) {
      return;
    }
    final transport =
        widget.zoteroTransportFactory?.call() ?? StudioZoteroTransport();
    final hostGeneration = _zoteroHostGeneration;
    setState(() => _zoteroOpen = true);
    try {
      await showWordZoteroDialog(
        context,
        controller: _word,
        session: _zoteroSession,
        transport: transport.send,
        localTransport: transport.supportsLocal ? transport.send : null,
        initialCommand: command,
        closeAfterCommand: command != null,
        isCurrent: () =>
            _zoteroHostIsCurrent && hostGeneration == _zoteroHostGeneration,
      );
    } finally {
      transport.dispose();
      if (mounted) setState(() => _zoteroOpen = false);
    }
  }

  StudioCmd _zoteroCommand(
    IconData icon,
    String label,
    ZoteroCitingCommand command, {
    String? shortcut,
  }) {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? 'Cmd+Alt'
        : 'Ctrl+Alt';
    return StudioCmd(
      icon: icon,
      label: label,
      tooltip: shortcut == null ? label : '$label ($modifier+$shortcut)',
      accent: _accent,
      foreground: _officeTheme.chromeText,
      onPressed: _canRunZoteroCommand
          ? () => _openZotero(command: command)
          : null,
    );
  }

  StudioCommandMenu _insertMenu(
    String id,
    IconData icon,
    String label,
    List<StudioCmd> commands, {
    Widget Function(MenuController controller)? menuHeader,
  }) => StudioCommandMenu(
    key: ValueKey('ribbon-menu-word-insert-$id'),
    icon: icon,
    label: label,
    accent: _accent,
    foreground: _officeTheme.chromeText,
    commands: commands,
    menuHeader: menuHeader,
  );

  List<StudioRibbonGroup> _wordInsert() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'insert',
        title: _t('Insert', 'Einfügen', 'إدراج'),
        children: <Widget>[
          _insertMenu(
            'pages',
            Icons.insert_page_break,
            _t('Pages', 'Seiten', 'صفحات'),
            <StudioCmd>[
              _cmd(
                Icons.insert_page_break,
                _t('Page break', StudioStrings.de('Page break'), 'فاصل صفحة'),
                _canMutate ? _insertPageBreak : null,
              ),
              _cmd(
                Icons.note_add_outlined,
                _t('Blank page', StudioStrings.de('Blank page'), 'صفحة فارغة'),
                _canMutate ? _insertBlankPage : null,
              ),
              _cmd(
                Icons.view_week,
                _t(
                  'Column break',
                  StudioStrings.de('Column break'),
                  'فاصل عمود',
                ),
                _canMutate
                    ? () {
                        _word.insertColumnBreak();
                        _word.refresh();
                      }
                    : null,
              ),
              _cmd(
                Icons.vertical_split_outlined,
                _t(
                  'Section break',
                  StudioStrings.de('Section break'),
                  'فاصل قسم',
                ),
                _canMutate
                    ? () {
                        _word.insertSectionBreak();
                        _word.refresh();
                      }
                    : null,
              ),
            ],
          ),
          _insertMenu(
            'table',
            Icons.table_chart,
            _t('Table', 'Tabelle', 'جدول'),
            <StudioCmd>[
              _cmd(
                Icons.table_rows_outlined,
                _config.strings.convertTextToTable,
                _canMutate && _word.canConvertTextToTable
                    ? () => showWordTextToTableDialog(_themedContext, _word)
                    : null,
              ),
              _cmd(
                Icons.draw_outlined,
                _t('Draw Table…', 'Tabelle zeichnen…', 'رسم جدول…'),
                _canMutate
                    ? () => showWordDrawTableDialog(_themedContext, _word)
                    : null,
              ),
              _cmd(
                Icons.tune,
                _t('Insert Table…', 'Tabelle einfügen…', 'إدراج جدول…'),
                _canMutate
                    ? () => showWordInsertTableDialog(_themedContext, _word)
                    : null,
              ),
              _cmd(
                Icons.table_chart,
                _t('2×2', StudioStrings.de('2×2'), '٢×٢'),
                _canMutate ? () => _insertWordTable(2, 2) : null,
              ),
              _cmd(
                Icons.grid_on,
                _t('3×3', StudioStrings.de('3×3'), '٣×٣'),
                _canMutate ? () => _insertWordTable(3, 3) : null,
              ),
              _cmd(
                Icons.table_view,
                _t('4×4', StudioStrings.de('4×4'), '٤×٤'),
                _canMutate ? () => _insertWordTable(4, 4) : null,
              ),
            ],
            menuHeader: _canMutate
                ? (menu) => StudioTableSizePicker(
                    prompt: _t('Table size', 'Tabellengröße', 'حجم الجدول'),
                    describe: (rows, columns) => _t(
                      '$columns × $rows',
                      '$columns × $rows',
                      '$columns × $rows',
                    ),
                    onPick: (rows, columns) {
                      menu.close();
                      _word.insertTable(
                        rows: rows,
                        columns: columns,
                        fitPage: true,
                        focusFirstCell: true,
                      );
                    },
                  )
                : null,
          ),
          _cmd(
            Icons.image_outlined,
            _t('Picture', StudioStrings.de('Picture'), 'صورة'),
            _canMutate ? _insertWordPicture : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'illustrations',
        title: _t('Illustrations', 'Illustrationen', 'رسوم'),
        children: <Widget>[
          _insertMenu(
            'charts',
            Icons.bar_chart,
            _t('Chart', 'Diagramm', 'رسم بياني'),
            <StudioCmd>[
              _cmd(
                Icons.bar_chart,
                _t('Column', StudioStrings.de('Column'), 'أعمدة'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.chartColumn)
                    : null,
              ),
              _cmd(
                Icons.stacked_bar_chart,
                _t('Bar', StudioStrings.de('Bar'), 'شريطي'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.chartBar)
                    : null,
              ),
              _cmd(
                Icons.pie_chart,
                _t('Pie', StudioStrings.de('Pie'), 'دائري'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.chartPie)
                    : null,
              ),
              _cmd(
                Icons.show_chart,
                _t('Line', StudioStrings.de('Line'), 'خطي'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.chartLine)
                    : null,
              ),
            ],
          ),
          _insertMenu(
            'diagram',
            Icons.account_tree,
            _t('Diagram', 'Schaubild', 'مخطط'),
            <StudioCmd>[
              _cmd(
                Icons.linear_scale,
                _t('Process', StudioStrings.de('Process'), 'عملية'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.diagramProcess)
                    : null,
              ),
              _cmd(
                Icons.sync,
                _t('Cycle', StudioStrings.de('Cycle'), 'دورة'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.diagramCycle)
                    : null,
              ),
              _cmd(
                Icons.account_tree,
                _t('Tree', StudioStrings.de('Tree'), 'هرمي'),
                _canMutate
                    ? () => _insertWordVisual(OfficeVisualKind.diagramHierarchy)
                    : null,
              ),
            ],
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'text',
        title: _t('Text', 'Text', 'نص'),
        children: <Widget>[
          _insertMenu(
            'text',
            Icons.text_fields,
            _t('Text', 'Text', 'نص'),
            <StudioCmd>[
              _cmd(
                Icons.title,
                _t('Heading 1', StudioStrings.de('Heading 1'), 'عنوان ١'),
                _canMutate
                    ? () => _word.insertHeading(
                        level: 1,
                        text: _t(
                          'New heading',
                          StudioStrings.de('New heading'),
                          'عنوان جديد',
                        ),
                      )
                    : null,
              ),
              _cmd(
                Icons.text_fields,
                _t('Heading 2', StudioStrings.de('Heading 2'), 'عنوان ٢'),
                _canMutate
                    ? () => _word.insertHeading(
                        level: 2,
                        text: _t(
                          'New subheading',
                          StudioStrings.de('New subheading'),
                          'عنوان فرعي',
                        ),
                      )
                    : null,
              ),
              _cmd(
                Icons.short_text,
                _t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة'),
                _canMutate
                    ? () {
                        _word.insertParagraphBreak();
                        _word.insertText(
                          _t(
                            'A paragraph you can type into immediately.',
                            'Ein Absatz, in dem Sie sofort schreiben können.',
                            'فقرة يمكن تحريرها مباشرة من لوحة المفاتيح.',
                          ),
                        );
                      }
                    : null,
              ),
              _cmd(
                Icons.format_quote,
                _t('Quote', StudioStrings.de('Quote'), 'اقتباس'),
                _canMutate ? _insertQuote : null,
              ),
              _cmd(
                Icons.crop_square,
                _t('Text box', StudioStrings.de('Text box'), 'إطار نص'),
                _canMutate
                    ? () {
                        _word.insertTextFrame(
                          text: _t(
                            'Text box',
                            StudioStrings.de('Text box'),
                            'إطار نص',
                          ),
                        );
                        _word.refresh();
                      }
                    : null,
              ),
            ],
          ),
          _insertMenu(
            'links',
            Icons.insert_link,
            _t('Links', 'Links', 'روابط'),
            <StudioCmd>[
              _cmd(
                Icons.link,
                _t('Web link', StudioStrings.de('Web link'), 'رابط ويب'),
                _canMutate
                    ? () => _insertWordLink(kind: StudioLinkKind.web)
                    : null,
              ),
              _cmd(
                Icons.insert_link,
                _t('Cross-ref', StudioStrings.de('Cross-ref'), 'مرجع داخلي'),
                _canMutate
                    ? () => _insertWordLink(kind: StudioLinkKind.bookmark)
                    : null,
              ),
              _cmd(
                Icons.folder_open,
                _t('File link', StudioStrings.de('File link'), 'ملف محلي'),
                _canMutate
                    ? () => _insertWordLink(kind: StudioLinkKind.file)
                    : null,
              ),
            ],
          ),
          _insertMenu(
            'notes',
            Icons.superscript,
            _t('Notes', 'Anmerkungen', 'حواشٍ'),
            <StudioCmd>[
              _cmd(
                Icons.superscript,
                _t('Footnote', StudioStrings.de('Footnote'), 'حاشية'),
                _canMutate ? () => _word.insertFootnote() : null,
              ),
              _cmd(
                Icons.subscript,
                _t('Endnote', StudioStrings.de('Endnote'), 'نهاية حاشية'),
                _canMutate ? () => _word.insertFootnote(endnote: true) : null,
              ),
            ],
          ),
          _insertMenu(
            'fields',
            Icons.pin,
            _t('Fields', 'Felder', 'حقول'),
            <StudioCmd>[
              _cmd(
                Icons.pin,
                _t('Page #', StudioStrings.de('Page #'), 'رقم صفحة'),
                _canMutate ? () => _word.insertField(WmlFieldKind.page) : null,
              ),
              _cmd(
                Icons.calendar_today,
                _t('Date', StudioStrings.de('Date'), 'تاريخ'),
                _canMutate ? () => _word.insertField(WmlFieldKind.date) : null,
              ),
              _cmd(
                Icons.branding_watermark,
                _t('Watermark', StudioStrings.de('Watermark'), 'علامة مائية'),
                _canMutate
                    ? () => _word.setWatermark(
                        _t('DRAFT', StudioStrings.de('DRAFT'), 'مسودة'),
                      )
                    : null,
              ),
            ],
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'references',
        title: _t('References', 'Verweise', 'مراجع'),
        children: <Widget>[
          _insertMenu(
            'contents',
            Icons.list_alt,
            _t('Contents', 'Verzeichnisse', 'محتويات'),
            <StudioCmd>[
              _cmd(
                Icons.list_alt,
                _t('Contents', StudioStrings.de('Contents'), 'المحتويات'),
                _canMutate
                    ? () => _word.insertTableOfContents(
                        title: _t(
                          'Table of Contents',
                          StudioStrings.de('Table of Contents'),
                          'جدول المحتويات',
                        ),
                      )
                    : null,
              ),
              _cmd(
                Icons.sync,
                _t('Update all', StudioStrings.de('Update all'), 'تحديث الكل'),
                _canMutate && WordToc.tocs(_word.document).isNotEmpty
                    ? () => _word.updateTableOfContents()
                    : null,
              ),
              _cmd(
                Icons.filter_9,
                _t(
                  'Page numbers',
                  StudioStrings.de('Page numbers'),
                  'أرقام الصفحات',
                ),
                _canMutate && WordToc.tocs(_word.document).isNotEmpty
                    ? () => _word.updateTableOfContents(pageNumbersOnly: true)
                    : null,
              ),
              _cmd(
                Icons.subtitles_outlined,
                _t('Caption', StudioStrings.de('Caption'), 'تسمية'),
                _canMutate ? () => _word.insertCaption() : null,
              ),
              _cmd(
                Icons.collections_bookmark_outlined,
                _t('Figures', StudioStrings.de('Figures'), 'جدول أشكال'),
                _canMutate ? () => _word.insertTableOfFigures() : null,
              ),
            ],
          ),
          _insertMenu(
            'references',
            Icons.format_quote,
            _t('References', 'Verweise', 'مراجع'),
            <StudioCmd>[
              _cmd(
                Icons.format_quote,
                _t('Citation', StudioStrings.de('Citation'), 'استشهاد'),
                _canMutate ? _insertStudioCitation : null,
              ),
              _cmd(
                Icons.menu_book_outlined,
                _t('Bibliography', StudioStrings.de('Bibliography'), 'مراجع'),
                _canMutate ? _word.insertBibliography : null,
              ),
              _cmd(
                Icons.bookmark_add_outlined,
                _t('Mark index', StudioStrings.de('Mark index'), 'فهرس'),
                _canMutate
                    ? () => _word.markIndexTerm(
                        _t('Term', StudioStrings.de('Term'), 'مصطلح'),
                      )
                    : null,
              ),
              _cmd(
                Icons.list_alt_outlined,
                _t('Index', StudioStrings.de('Index'), 'إدراج الفهرس'),
                _canMutate ? _word.insertIndex : null,
              ),
            ],
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'zotero',
        title: _t('Zotero', 'Zotero', 'Zotero'),
        children: <Widget>[
          _cmd(
            Icons.menu_book_outlined,
            'Zotero',
            _canOpenZotero ? _openZotero : null,
          ),
          if (studioZoteroDesktopAvailable) ...<Widget>[
            _zoteroCommand(
              Icons.format_quote,
              _t(
                'Add/Edit citation',
                StudioStrings.de('Add/Edit citation'),
                'إضافة/تحرير استشهاد',
              ),
              ZoteroCitingCommand.addEditCitation,
              shortcut: 'C',
            ),
            _zoteroCommand(
              Icons.refresh,
              _t(
                'Refresh citations',
                StudioStrings.de('Refresh citations'),
                'تحديث الاستشهادات',
              ),
              ZoteroCitingCommand.refresh,
              shortcut: 'R',
            ),
            _insertMenu(
              'zotero',
              Icons.menu_book_outlined,
              _t('Zotero tools', 'Zotero-Werkzeuge', 'أدوات Zotero'),
              <StudioCmd>[
                _zoteroCommand(
                  Icons.list_alt,
                  _t(
                    'Bibliography',
                    StudioStrings.de('Bibliography'),
                    'قائمة المراجع',
                  ),
                  ZoteroCitingCommand.addEditBibliography,
                ),
                _zoteroCommand(
                  Icons.note_add_outlined,
                  _t(
                    'Add Zotero note',
                    StudioStrings.de('Add Zotero note'),
                    'ملاحظة من Zotero',
                  ),
                  ZoteroCitingCommand.addNote,
                ),
                _zoteroCommand(
                  Icons.format_quote_outlined,
                  _t(
                    'Add Zotero annotation',
                    StudioStrings.de('Add Zotero annotation'),
                    'تعليق توضيحي من Zotero',
                  ),
                  ZoteroCitingCommand.addAnnotation,
                ),
                _zoteroCommand(
                  Icons.format_paint_outlined,
                  _t(
                    'Citation style',
                    StudioStrings.de('Citation style'),
                    'نمط الاستشهاد',
                  ),
                  ZoteroCitingCommand.setDocPrefs,
                ),
              ],
            ),
          ],
        ],
      ),
      StudioRibbonGroup(
        id: 'equations',
        title: _t('Equations', 'Formeln', 'معادلات'),
        children: <Widget>[
          _cmd(
            Icons.functions,
            _t('Equation', StudioStrings.de('Equation'), 'معادلة'),
            _canMutate ? () => _insertWordEquation() : null,
          ),
          _insertMenu(
            'equation-gallery',
            Icons.calculate_outlined,
            _t('Equation gallery', 'Formelgalerie', 'معرض المعادلات'),
            <StudioCmd>[
              for (final item in OmmlGallery.items)
                if (item.id != 'blank')
                  _cmd(
                    Icons.functions,
                    _catalogText(item.en, item.ar),
                    _canMutate ? () => _insertWordEquation(id: item.id) : null,
                  ),
            ],
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'mailings',
        title: _t('Mailings', 'Sendungen', 'مراسلات'),
        children: <Widget>[
          _cmd(
            Icons.mark_email_read_outlined,
            _t('Merge', StudioStrings.de('Merge'), 'دمج'),
            _canMutate ? _studioMergeMail : null,
          ),
        ],
      ),
      _scriptGroup(),
    ];
  }

  List<StudioRibbonGroup> _wordLayout() {
    final WmlParagraphProps para = _activeParagraph.properties;
    final WmlPageMargins margins = _word.pageMargins;
    final WmlPageSize size = _word.pageSize;
    final section = _word.sectionAtCaret;
    final int columns = section.explicitColumns.isEmpty
        ? section.columnCount
        : 0;
    return <StudioRibbonGroup>[
      if (_word.isInTable || _word.selectedTable != null)
        StudioRibbonGroup(
          id: 'table-layout',
          title: _t('Table', 'Tabelle', 'جدول'),
          children: _wordTableLayoutButtons(),
        ),
      StudioRibbonGroup(
        id: 'margins',
        title: _t('Margins', StudioStrings.de('Margins'), 'الهوامش'),
        children: <Widget>[
          _cmd(
            Icons.border_outer,
            _t('Normal', StudioStrings.de('Normal'), 'عادي'),
            _canMutate
                ? () => _word.setPageMargins(WmlPageMargins.normal)
                : null,
            selected: margins.matches(WmlPageMargins.normal),
          ),
          _cmd(
            Icons.border_clear,
            _t('Narrow', StudioStrings.de('Narrow'), 'ضيق'),
            _canMutate
                ? () => _word.setPageMargins(WmlPageMargins.narrow)
                : null,
            selected: margins.matches(WmlPageMargins.narrow),
          ),
          _cmd(
            Icons.border_style,
            _t('Moderate', StudioStrings.de('Moderate'), 'متوسط'),
            _canMutate
                ? () => _word.setPageMargins(WmlPageMargins.moderate)
                : null,
            selected: margins.matches(WmlPageMargins.moderate),
          ),
          _cmd(
            Icons.border_all,
            _t('Wide', StudioStrings.de('Wide'), 'واسع'),
            _canMutate ? () => _word.setPageMargins(WmlPageMargins.wide) : null,
            selected: margins.matches(WmlPageMargins.wide),
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'orientation',
        title: _t('Orientation', StudioStrings.de('Orientation'), 'الاتجاه'),
        children: <Widget>[
          _cmd(
            Icons.crop_portrait,
            _t('Portrait', StudioStrings.de('Portrait'), 'عمودي'),
            _canMutate ? () => _word.setPageLandscape(false) : null,
            selected: !size.isLandscape,
          ),
          _cmd(
            Icons.crop_landscape,
            _t('Landscape', StudioStrings.de('Landscape'), 'أفقي'),
            _canMutate ? () => _word.setPageLandscape(true) : null,
            selected: size.isLandscape,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'size',
        title: _t('Size', StudioStrings.de('Size'), 'الحجم'),
        children: <Widget>[
          _cmd(
            Icons.crop_din,
            'A4',
            _canMutate
                ? () => _word.setPageSize(
                    size.isLandscape
                        ? WmlPageSize.a4().landscape
                        : WmlPageSize.a4(),
                  )
                : null,
            selected: size.portrait.matches(WmlPageSize.a4()),
          ),
          _cmd(
            Icons.crop_5_4,
            'Letter',
            _canMutate
                ? () => _word.setPageSize(
                    size.isLandscape
                        ? WmlPageSize.letter().landscape
                        : WmlPageSize.letter(),
                  )
                : null,
            selected: size.portrait.matches(WmlPageSize.letter()),
          ),
          _cmd(
            Icons.crop_16_9,
            'Legal',
            _canMutate
                ? () => _word.setPageSize(
                    size.isLandscape
                        ? WmlPageSize.legal().landscape
                        : WmlPageSize.legal(),
                  )
                : null,
            selected: size.portrait.matches(WmlPageSize.legal()),
          ),
          _cmd(
            Icons.crop_3_2,
            'A3',
            _canMutate
                ? () => _word.setPageSize(
                    size.isLandscape
                        ? WmlPageSize.a3().landscape
                        : WmlPageSize.a3(),
                  )
                : null,
            selected: size.portrait.matches(WmlPageSize.a3()),
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'columns',
        title: _t('Columns', StudioStrings.de('Columns'), 'أعمدة'),
        children: <Widget>[
          _cmd(
            Icons.view_agenda,
            _t('One', StudioStrings.de('One'), 'واحد'),
            _canMutate ? () => _word.setSectionColumns(1) : null,
            selected: columns == 1,
          ),
          _cmd(
            Icons.view_column,
            _t('Two', StudioStrings.de('Two'), 'اثنان'),
            _canMutate ? () => _word.setSectionColumns(2, sep: true) : null,
            selected: columns == 2,
          ),
          _cmd(
            Icons.view_week,
            _t('Three', StudioStrings.de('Three'), 'ثلاثة'),
            _canMutate ? () => _word.setSectionColumns(3, sep: true) : null,
            selected: columns == 3,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'breaks',
        title: _t('Breaks', StudioStrings.de('Breaks'), 'فواصل'),
        children: <Widget>[
          _cmd(
            Icons.insert_page_break,
            _t('Page', StudioStrings.de('Page'), 'صفحة'),
            _canMutate ? _insertPageBreak : null,
          ),
          _cmd(
            Icons.view_week_outlined,
            _t('Column', StudioStrings.de('Column'), 'عمود'),
            _canMutate
                ? () {
                    _word.insertColumnBreak();
                    _word.refresh();
                  }
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'paragraph',
        title: _t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة'),
        children: <Widget>[
          _cmd(
            Icons.format_line_spacing,
            '1.0',
            _canMutate ? () => _setLineSpacing(1.0) : null,
            selected:
                para.lineSpacingRule == WmlLineSpacingRule.auto &&
                para.lineSpacing == 1.0,
          ),
          _cmd(
            Icons.format_line_spacing,
            '1.15',
            _canMutate ? () => _setLineSpacing(1.15) : null,
            selected:
                para.lineSpacingRule == WmlLineSpacingRule.auto &&
                para.lineSpacing == 1.15,
          ),
          _cmd(
            Icons.format_line_spacing,
            '1.5',
            _canMutate ? () => _setLineSpacing(1.5) : null,
            selected:
                para.lineSpacingRule == WmlLineSpacingRule.auto &&
                para.lineSpacing == 1.5,
          ),
          _cmd(
            Icons.format_line_spacing,
            '2.0',
            _canMutate ? () => _setLineSpacing(2.0) : null,
            selected:
                para.lineSpacingRule == WmlLineSpacingRule.auto &&
                para.lineSpacing == 2.0,
          ),
          _cmd(
            Icons.vertical_align_top,
            _t('Before+', StudioStrings.de('Before+'), 'قبل+'),
            _canMutate ? () => _nudgeParagraphSpacing(before: 6) : null,
          ),
          _cmd(
            Icons.vertical_align_bottom,
            _t('After+', StudioStrings.de('After+'), 'بعد+'),
            _canMutate ? () => _nudgeParagraphSpacing(after: 6) : null,
          ),
          _cmd(
            Icons.format_indent_increase,
            _t('Indent', StudioStrings.de('Indent'), 'مسافة'),
            _canMutate ? () => _nudgeIndent(18) : null,
          ),
          _cmd(
            Icons.format_indent_decrease,
            _t('Outdent', StudioStrings.de('Outdent'), 'إنقاص'),
            _canMutate ? () => _nudgeIndent(-18) : null,
          ),
          _cmd(
            Icons.subdirectory_arrow_right,
            _t('First line', StudioStrings.de('First line'), 'سطر أول'),
            _canMutate ? _toggleFirstLineIndent : null,
            selected: para.indent.firstLine > 0,
          ),
          _cmd(
            Icons.subdirectory_arrow_left,
            _t('Hanging', StudioStrings.de('Hanging'), 'معلّق'),
            _canMutate ? _toggleHangingIndent : null,
            selected: para.indent.hanging > 0,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'header',
        title: _t('Header', StudioStrings.de('Header'), 'ترويسة'),
        children: <Widget>[
          _cmd(
            Icons.web_asset,
            _t('Header', StudioStrings.de('Header'), 'ترويسة'),
            _canMutate
                ? () {
                    if (_word.isEditingHeader) {
                      _word.endHeaderFooterEdit();
                    } else {
                      _word.beginHeaderFooterEdit(
                        _word.visiblePageIndex,
                        footer: false,
                      );
                    }
                    setState(() {});
                  }
                : null,
            selected: _word.isEditingHeader,
          ),
          _cmd(
            Icons.web_asset_outlined,
            _t('Footer', StudioStrings.de('Footer'), 'تذييل'),
            _canMutate
                ? () {
                    if (_word.isEditingFooter) {
                      _word.endHeaderFooterEdit();
                    } else {
                      _word.beginHeaderFooterEdit(
                        _word.visiblePageIndex,
                        footer: true,
                      );
                    }
                    setState(() {});
                  }
                : null,
            selected: _word.isEditingFooter,
          ),
          _cmd(
            Icons.done,
            _t('Close', StudioStrings.de('Close'), 'إغلاق'),
            _word.isEditingHeaderFooter ? _word.endHeaderFooterEdit : null,
          ),
          _cmd(
            Icons.filter_1,
            _t('First page', StudioStrings.de('First page'), 'أول صفحة'),
            _canMutate
                ? () => _word.setDifferentFirstPage(
                    !_word.sectionAtCaret.differentFirstPage,
                  )
                : null,
            selected: _word.sectionAtCaret.differentFirstPage,
          ),
          _cmd(
            Icons.swap_vert,
            _t('Odd/even', StudioStrings.de('Odd/even'), 'فردي/زوجي'),
            _canMutate
                ? () => _word.setDifferentOddEven(
                    !_word.sectionAtCaret.differentOddEven,
                  )
                : null,
            selected: _word.sectionAtCaret.differentOddEven,
          ),
          _cmd(
            Icons.link,
            _t('Link prev', StudioStrings.de('Link prev'), 'ربط بالسابق'),
            _canMutate
                ? () => _word.setLinkToPrevious(
                    !_word.sectionAtCaret.linkToPrevious,
                  )
                : null,
            selected: _word.sectionAtCaret.linkToPrevious,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'paragraph-look',
        title: _t(
          'Paragraph look',
          StudioStrings.de('Paragraph look'),
          'مظهر الفقرة',
        ),
        children: <Widget>[
          _cmd(
            Icons.format_size,
            _t('Drop cap', StudioStrings.de('Drop cap'), 'حرف استهلالي'),
            _canMutate
                ? () => _word.setDropCap(para.dropCapLines > 0 ? 0 : 3)
                : null,
            selected: para.dropCapLines > 0,
          ),
          _cmd(
            Icons.format_list_numbered,
            _t('Line numbers', StudioStrings.de('Line numbers'), 'ترقيم أسطر'),
            _canMutate
                ? () => _word.setLineNumbers(!_word.sectionAtCaret.lineNumbers)
                : null,
            selected: _word.sectionAtCaret.lineNumbers,
          ),
          _cmd(
            Icons.format_color_fill,
            _t('Shading', StudioStrings.de('Shading'), 'تظليل'),
            _canMutate
                ? () => _word.setParagraphShading(
                    para.shadingFill == null ? 'FFF2CC' : null,
                  )
                : null,
            selected: para.shadingFill != null,
          ),
          _cmd(
            Icons.border_outer,
            _t('Border', StudioStrings.de('Border'), 'حدود'),
            _canMutate
                ? () => _word.setParagraphBorder(
                    para.borderColor == null ? '2E75B6' : null,
                  )
                : null,
            selected: para.borderColor != null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'interface',
        title: _t('Interface', StudioStrings.de('Interface'), 'واجهة'),
        children: <Widget>[
          _cmd(
            Icons.format_textdirection_r_to_l,
            'RTL',
            () => setState(() => _arabic = true),
            selected: _arabic,
            tooltip: _t(
              'Right-to-left interface (RTL)',
              'Oberfläche von rechts nach links (RTL)',
              'واجهة من اليمين إلى اليسار (RTL)',
            ),
          ),
          _cmd(
            Icons.format_textdirection_l_to_r,
            'LTR',
            () => setState(() => _arabic = false),
            selected: !_arabic,
            tooltip: _t(
              'Left-to-right interface (LTR)',
              'Oberfläche von links nach rechts (LTR)',
              'واجهة من اليسار إلى اليمين (LTR)',
            ),
          ),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _wordReview() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'proofing',
        title: _t('Proofing', StudioStrings.de('Proofing'), 'التدقيق'),
        children: <Widget>[
          _cmd(
            Icons.spellcheck,
            _t('Spelling', StudioStrings.de('Spelling'), 'تدقيق'),
            _showSpelling,
            selected:
                _word.reviewPaneVisible &&
                _word.reviewPaneTab == WordReviewPaneTab.proofing,
          ),
          _cmd(
            Icons.menu_book_outlined,
            _t('Thesaurus', StudioStrings.de('Thesaurus'), 'قاموس المرادفات'),
            _word.requestThesaurus,
          ),
          _cmd(
            Icons.download_for_offline_outlined,
            _t('Downloads', 'Downloads', 'التنزيلات'),
            _showLanguageDownloads,
          ),
          _cmd(
            Icons.edit_note,
            _t(
              'Check as you type',
              StudioStrings.de('Check as you type'),
              'تدقيق أثناء الكتابة',
            ),
            _toggleCheckAsYouType,
            selected:
                _word.proofing.enabled &&
                _word.proofing.schedule.mode != WordProofingMode.manual,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'changes',
        title: _t('Changes', StudioStrings.de('Changes'), 'تغييرات'),
        children: <Widget>[
          _cmd(
            Icons.rate_review_outlined,
            _t(
              'Review changes',
              StudioStrings.de('Review changes'),
              'مراجعة التغييرات',
            ),
            () => _word.openReviewPane(tab: WordReviewPaneTab.changes),
            selected:
                _word.reviewPaneVisible &&
                _word.reviewPaneTab == WordReviewPaneTab.changes,
          ),
          _cmd(
            Icons.track_changes,
            _t('Track', StudioStrings.de('Track'), 'تعقب'),
            _canMutate
                ? () => _word.setTrackRevisions(!_word.document.trackRevisions)
                : null,
            selected: _word.document.trackRevisions,
          ),
          _cmd(
            Icons.done_all,
            _t('Accept', StudioStrings.de('Accept'), 'قبول'),
            !_canMutate || _word.selectedRevision == null
                ? null
                : () => _word.acceptRevision(_word.selectedRevision!),
          ),
          _cmd(
            Icons.remove_done,
            _t('Reject', StudioStrings.de('Reject'), 'رفض'),
            !_canMutate || _word.selectedRevision == null
                ? null
                : () => _word.rejectRevision(_word.selectedRevision!),
          ),
          _cmd(
            Icons.keyboard_arrow_up,
            _t('Prev change', StudioStrings.de('Prev change'), 'تغيير سابق'),
            _word.document.revisions.isEmpty
                ? null
                : () => _word.stepRevision(-1),
          ),
          _cmd(
            Icons.keyboard_arrow_down,
            _t('Next change', StudioStrings.de('Next change'), 'تغيير تالٍ'),
            _word.document.revisions.isEmpty
                ? null
                : () => _word.stepRevision(1),
          ),
          _cmd(
            Icons.done_outline,
            _t('Accept all', StudioStrings.de('Accept all'), 'قبول الكل'),
            !_canMutate || _word.document.revisions.isEmpty
                ? null
                : _word.acceptAllRevisions,
          ),
          _cmd(
            Icons.remove_circle_outline,
            _t('Reject all', StudioStrings.de('Reject all'), 'رفض الكل'),
            !_canMutate || _word.document.revisions.isEmpty
                ? null
                : _word.rejectAllRevisions,
          ),
          _cmd(
            Icons.sync,
            _t(
              'Update fields',
              StudioStrings.de('Update fields'),
              'تحديث حقول',
            ),
            _canMutate ? _word.updateFields : null,
          ),
          _cmd(
            Icons.lock_outline,
            _t('Restrict', StudioStrings.de('Restrict'), 'تقييد'),
            _canMutate
                ? () =>
                      _word.setRestrictEditing(!_word.document.restrictEditing)
                : null,
            selected: _word.document.restrictEditing,
          ),
          _cmd(
            Icons.compare_arrows,
            _t('Compare', StudioStrings.de('Compare'), 'مقارنة'),
            _studioCompareDocument,
          ),
          _cmd(
            Icons.preview_outlined,
            _t(
              'Print preview',
              StudioStrings.de('Print preview'),
              'معاينة طباعة',
            ),
            () => setState(() {
              _printPreview = !_printPreview;
              if (_printPreview) _word.wrapToWindow(null);
            }),
            selected: _printPreview,
          ),
          _cmd(
            Icons.preview,
            _t('Merge record', StudioStrings.de('Merge record'), 'سجل دمج'),
            _canMutate ? _studioMergePreview : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'language-analysis',
        title: _t(
          'Language analysis',
          StudioStrings.de('Language analysis'),
          'تحليل لغوي',
        ),
        children: <Widget>[
          _cmd(
            Icons.manage_search,
            _t(
              'German analysis',
              StudioStrings.de('German analysis'),
              'تحليل الألمانية',
            ),
            _showLinguisticAnalysis,
          ),
          _cmd(
            Icons.download_for_offline_outlined,
            _t(
              'Analysis setup',
              StudioStrings.de('Analysis setup'),
              'إعداد التحليل',
            ),
            _showSpacySetup,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'select',
        title: _t('Select', StudioStrings.de('Select'), 'تحديد'),
        children: <Widget>[
          _cmd(
            Icons.select_all,
            _t('All', StudioStrings.de('All'), 'الكل'),
            _selectAllDocument,
          ),
          _cmd(
            Icons.text_fields,
            _t('Select word', StudioStrings.de('Select word'), 'تحديد كلمة'),
            _word.selectWordAtCaret,
          ),
          _cmd(
            Icons.notes,
            _t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة'),
            _word.selectParagraphAtCaret,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'edit',
        title: _t('Edit', StudioStrings.de('Edit'), 'تحرير'),
        children: <Widget>[
          _cmd(
            Icons.undo,
            _strings.undo,
            _canMutate && _word.canUndo ? _word.undo : null,
          ),
          _cmd(
            Icons.redo,
            _strings.redo,
            _canMutate && _word.canRedo ? _word.redo : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'comments',
        title: _t('Comments', StudioStrings.de('Comments'), 'تعليقات'),
        children: <Widget>[
          _cmd(
            Icons.view_sidebar_outlined,
            _t('Pane', StudioStrings.de('Pane'), 'اللوحة'),
            () => _setShowComments(!_showComments),
            selected: _showComments,
          ),
          _cmd(
            Icons.add_comment_outlined,
            _t('New', StudioStrings.de('New'), 'جديد'),
            _canMutate ? _newWordComment : null,
          ),
          _cmd(
            Icons.reply,
            _t('Reply', StudioStrings.de('Reply'), 'رد'),
            _canMutate && _word.selectedComment != null
                ? () => _replyWordComment(_word.selectedCommentId!)
                : null,
          ),
          _cmd(
            _selectedThreadResolved ? Icons.replay : Icons.task_alt,
            _selectedThreadResolved
                ? (_t('Reopen', StudioStrings.de('Reopen'), 'إعادة فتح'))
                : (_t('Resolve', StudioStrings.de('Resolve'), 'حل')),
            _canMutate && _word.selectedComment != null
                ? () => _word.setCommentResolved(
                    _word.selectedCommentId!,
                    !_selectedThreadResolved,
                  )
                : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            _canMutate && _word.selectedCommentId != null
                ? () => _word.deleteComment(_word.selectedCommentId!)
                : null,
          ),
          _cmd(
            Icons.keyboard_arrow_up,
            _t('Previous', StudioStrings.de('Previous'), 'السابق'),
            WordComment.roots(_word.document).isNotEmpty
                ? () => _word.stepComment(-1)
                : null,
          ),
          _cmd(
            Icons.keyboard_arrow_down,
            _t('Next', StudioStrings.de('Next'), 'التالي'),
            WordComment.roots(_word.document).isNotEmpty
                ? () => _word.stepComment(1)
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'document',
        title: _t('Document', StudioStrings.de('Document'), 'تحرير المستند'),
        children: <Widget>[
          _cmd(
            Icons.search,
            _t('Find', StudioStrings.de('Find'), 'بحث'),
            _openFind,
          ),
          _cmd(
            Icons.find_replace,
            _t('Replace', StudioStrings.de('Replace'), 'استبدال'),
            _canMutate ? _openReplace : null,
          ),
          _cmd(
            Icons.info_outline,
            _t('Properties', StudioStrings.de('Properties'), 'خصائص'),
            _showProperties,
          ),
        ],
      ),
    ];
  }

  String get _wordWrapsLabel => _t(
    'Wrap text to window',
    'Text an Fenster anpassen',
    'التفاف النص حسب النافذة',
  );

  void _toggleWordWraps() => setState(() => _wordWraps = !_wordWraps);

  List<StudioRibbonGroup> _wordView() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'page',
        title: _t('Page', StudioStrings.de('Page'), 'عرض الصفحة'),
        children: <Widget>[
          // A view as narrow as a phone's shows none.
          if (!_narrow && !_wordWraps)
            _cmd(
              _wordRulers ? Icons.straighten : Icons.straighten_outlined,
              _t('Rulers', StudioStrings.de('Rulers'), 'مساطر'),
              () => setState(() => _wordRulers = !_wordRulers),
              selected: _wordRulers,
            ),
          _cmd(
            Icons.wrap_text,
            _wordWrapsLabel,
            _toggleWordWraps,
            selected: _wordWraps,
          ),
          if (!_wordWraps) ...[
            _cmd(
              Icons.keyboard_arrow_up,
              _t(
                'Previous page',
                StudioStrings.de('Previous page'),
                'الصفحة السابقة',
              ),
              _word.visiblePageIndex > 0
                  ? () => _jumpWordPage(_word.visiblePageIndex - 1)
                  : null,
            ),
            _cmd(
              Icons.keyboard_arrow_down,
              _t('Next page', StudioStrings.de('Next page'), 'الصفحة التالية'),
              _word.visiblePageIndex < _word.pageCount - 1
                  ? () => _jumpWordPage(_word.visiblePageIndex + 1)
                  : null,
            ),
          ],
          ..._zoomCmds(),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _sheetHome() {
    return <StudioRibbonGroup>[
      _clipboardGroup(),
      StudioRibbonGroup(
        id: 'history',
        title: _t('History', StudioStrings.de('History'), 'سجل'),
        children: <Widget>[
          _cmd(
            Icons.undo,
            _strings.undo,
            _canMutate && _sheet.canUndo ? _sheet.undo : null,
          ),
          _cmd(
            Icons.redo,
            _strings.redo,
            _canMutate && _sheet.canRedo ? _sheet.redo : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'cells',
        title: _t('Cells', StudioStrings.de('Cells'), 'خلايا'),
        children: <Widget>[
          _cmd(
            Icons.edit_outlined,
            _t('Edit F2', StudioStrings.de('Edit F2'), 'تحرير F2'),
            _canMutate ? _sheet.beginCellEdit : null,
          ),
          _cmd(
            Icons.clear,
            _t('Clear', StudioStrings.de('Clear'), 'مسح'),
            _canMutate ? _sheet.clearSelectedCells : null,
          ),
          _cmd(
            Icons.backspace_outlined,
            _t('Clear cell', StudioStrings.de('Clear cell'), 'مسح البؤرة'),
            _canMutate ? _clearActiveCell : null,
          ),
          _cmd(
            Icons.table_rows,
            _t('Insert row', StudioStrings.de('Insert row'), 'إدراج صف'),
            _canMutate ? () => _sheet.insertSheetRows(after: false) : null,
          ),
          _cmd(
            Icons.view_column,
            _t(
              'Insert column',
              StudioStrings.de('Insert column'),
              'إدراج عمود',
            ),
            _canMutate ? () => _sheet.insertSheetCols(after: false) : null,
          ),
          _cmd(
            Icons.delete_sweep_outlined,
            _t('Delete row', StudioStrings.de('Delete row'), 'حذف صف'),
            _canMutate ? () => _sheet.deleteSheetRows() : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete column', StudioStrings.de('Delete column'), 'حذف عمود'),
            _canMutate ? () => _sheet.deleteSheetCols() : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'select',
        title: _t('Select', StudioStrings.de('Select'), 'تحديد'),
        children: <Widget>[
          _cmd(Icons.table_rows, _t('Row', StudioStrings.de('Row'), 'صف'), () {
            _sheet.selection.selectRow(_sheet.selection.focus.row);
            _sheet.refresh();
          }),
          _cmd(
            Icons.view_column,
            _t('Column', StudioStrings.de('Column'), 'عمود'),
            () {
              _sheet.selection.selectColumn(_sheet.selection.focus.col);
              _sheet.refresh();
            },
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'font',
        title: _t('Font', StudioStrings.de('Font'), 'خط'),
        children: <Widget>[
          StudioCombo<String>(
            value: _sheet.selectionFontFamily,
            items: _fontFamilies(_sheet.selectionFontFamily),
            labelOf: (String family) => family,
            previewFamily: _fontPreviewFamily,
            searchHint: _searchFontsLabel,
            noMatchesLabel: _noMatchingFontsLabel,
            searchAction: kIsWeb ? _importFontAction : null,
            width: 132,
            enabled: _canMutate,
            tooltip: _t(
              'Font family',
              StudioStrings.de('Font family'),
              'نوع الخط',
            ),
            onSelected: _canMutate ? _sheet.setSelectionFontFamily : null,
          ),
          const SizedBox(width: 4),
          StudioCombo<double>(
            value: _sheet.selectionFontSize,
            items: const <double>[
              8,
              9,
              10,
              11,
              12,
              14,
              16,
              18,
              20,
              24,
              28,
              32,
              36,
              48,
            ],
            labelOf: (double size) => size.toStringAsFixed(0),
            width: 64,
            enabled: _canMutate,
            tooltip: _t('Font size', StudioStrings.de('Font size'), 'حجم الخط'),
            onSelected: _canMutate ? _sheet.setSelectionFontSize : null,
          ),
          _cmd(
            Icons.format_bold,
            _t('Bold', StudioStrings.de('Bold'), 'عريض'),
            _canMutate
                ? () => _sheet.setSelectionFontBold(!_sheet.selectionFontBold)
                : null,
            selected: _sheet.selectionFontBold,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'alignment',
        title: _t('Alignment', StudioStrings.de('Alignment'), 'محاذاة'),
        children: <Widget>[
          _cmd(
            Icons.call_merge,
            _t(
              'Merge & Center',
              StudioStrings.de('Merge & Center'),
              'دمج وتوسيط',
            ),
            _canMutate && _sheet.canMergeAndCenter
                ? _sheet.toggleMergeAndCenter
                : null,
            selected: _sheet.hasMergedSelection,
          ),
          _cmd(
            Icons.call_split,
            _t('Unmerge', StudioStrings.de('Unmerge'), 'إلغاء الدمج'),
            _canMutate && _sheet.canUnmergeCells ? _sheet.unmergeCells : null,
          ),
          _cmd(
            Icons.format_color_fill,
            _t('Fill', StudioStrings.de('Fill'), 'تعبئة'),
            _canMutate ? _sheet.cycleSelectionFillRgb : null,
          ),
          _cmd(
            Icons.format_color_text,
            _t('Font color', StudioStrings.de('Font color'), 'لون النص'),
            _canMutate ? _sheet.cycleSelectionFontRgb : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'size',
        title: _t('Size', StudioStrings.de('Size'), 'تحجيم'),
        children: <Widget>[
          _cmd(
            Icons.unfold_more,
            _t('Wider', StudioStrings.de('Wider'), 'أوسع'),
            _canMutate ? () => _sheet.nudgeColumnWidth(16) : null,
          ),
          _cmd(
            Icons.unfold_less,
            _t('Narrower', StudioStrings.de('Narrower'), 'أضيق'),
            _canMutate ? () => _sheet.nudgeColumnWidth(-16) : null,
          ),
          _cmd(
            Icons.height,
            _t('Taller', StudioStrings.de('Taller'), 'أطول'),
            _canMutate ? () => _sheet.nudgeRowHeight(8) : null,
          ),
          _cmd(
            Icons.compress,
            _t('Shorter', StudioStrings.de('Shorter'), 'أقصر'),
            _canMutate ? () => _sheet.nudgeRowHeight(-8) : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'quick-insert',
        title: _t(
          'Quick insert',
          StudioStrings.de('Quick insert'),
          'إدراج سريع',
        ),
        children: <Widget>[
          _cmd(
            Icons.image_outlined,
            _t('Picture', StudioStrings.de('Picture'), 'صورة'),
            _canMutate ? _insertSheetPicture : null,
          ),
          _cmd(
            Icons.bar_chart,
            _t('Column', StudioStrings.de('Column'), 'أعمدة'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartColumn)
                : null,
          ),
          _cmd(
            Icons.pie_chart,
            _t('Pie', StudioStrings.de('Pie'), 'دائري'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartPie)
                : null,
          ),
        ],
      ),
      if (_sheet.selectedDrawing != null) ..._visualRibbon(),
    ];
  }

  List<StudioRibbonGroup> _sheetInsert() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'illustrations',
        title: _t('Illustrations', StudioStrings.de('Illustrations'), 'رسوم'),
        children: <Widget>[
          _cmd(
            Icons.image_outlined,
            _t('Picture', StudioStrings.de('Picture'), 'صورة'),
            _canMutate ? _insertSheetPicture : null,
          ),
          _cmd(
            Icons.bar_chart,
            _t('Column', StudioStrings.de('Column'), 'أعمدة'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartColumn)
                : null,
          ),
          _cmd(
            Icons.stacked_bar_chart,
            _t('Bar', StudioStrings.de('Bar'), 'شريطي'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartBar)
                : null,
          ),
          _cmd(
            Icons.pie_chart,
            _t('Pie', StudioStrings.de('Pie'), 'دائري'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartPie)
                : null,
          ),
          _cmd(
            Icons.show_chart,
            _t('Line', StudioStrings.de('Line'), 'خطي'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartLine)
                : null,
          ),
          _chartShapes(change: false),
          _cmd(
            Icons.account_tree,
            _t('Process', StudioStrings.de('Process'), 'عملية'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.diagramProcess)
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'cells',
        title: _t('Cells', StudioStrings.de('Cells'), 'خلايا'),
        children: <Widget>[
          _cmd(
            Icons.table_rows,
            _t('Row', StudioStrings.de('Row'), 'صف'),
            _canMutate ? () => _sheet.insertSheetRows(after: false) : null,
          ),
          _cmd(
            Icons.view_column,
            _t('Column', StudioStrings.de('Column'), 'عمود'),
            _canMutate ? () => _sheet.insertSheetCols(after: false) : null,
          ),
        ],
      ),
      _scriptKeyboardGroup(),
    ];
  }

  List<StudioRibbonGroup> _sheetFormulas() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'function',
        title: _t('Function', StudioStrings.de('Function'), 'دالة'),
        children: <Widget>[
          _cmd(
            Icons.functions,
            'SUM',
            _canMutate ? () => _insertFormula('SUM') : null,
          ),
          _cmd(
            Icons.functions,
            'AVERAGE',
            _canMutate ? () => _insertFormula('AVERAGE') : null,
          ),
          _cmd(
            Icons.functions,
            'MIN',
            _canMutate ? () => _insertFormula('MIN') : null,
          ),
          _cmd(
            Icons.functions,
            'MAX',
            _canMutate ? () => _insertFormula('MAX') : null,
          ),
          _cmd(
            Icons.functions,
            'COUNT',
            _canMutate ? () => _insertFormula('COUNT') : null,
          ),
          _cmd(
            Icons.functions,
            'COUNTA',
            _canMutate ? () => _insertFormula('COUNTA') : null,
          ),
          _cmd(Icons.functions, 'IF', _canMutate ? _insertIfFormula : null),
          _cmd(
            Icons.functions,
            'SUMIF',
            _canMutate ? () => _insertFormula('SUMIF') : null,
          ),
          _cmd(
            Icons.functions,
            'COUNTIF',
            _canMutate ? () => _insertFormula('COUNTIF') : null,
          ),
          _cmd(
            Icons.functions,
            'IFERROR',
            _canMutate ? () => _insertFormula('IFERROR') : null,
          ),
          _cmd(
            Icons.functions,
            'ROUND',
            _canMutate ? () => _insertFormula('ROUND') : null,
          ),
          _cmd(
            Icons.functions,
            'CONCAT',
            _canMutate ? () => _insertFormula('CONCAT') : null,
          ),
          _cmd(
            Icons.functions,
            'VLOOKUP',
            _canMutate ? () => _insertFormula('VLOOKUP') : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'reference',
        title: _t('Reference', StudioStrings.de('Reference'), 'مرجع'),
        children: <Widget>[
          _cmd(
            Icons.menu_book_outlined,
            _t(
              'Function guide',
              StudioStrings.de('Function guide'),
              'دليل الدوال',
            ),
            _openFunctionGuide,
          ),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _sheetData() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'sheets',
        title: _t('Sheets', StudioStrings.de('Sheets'), 'أوراق'),
        children: <Widget>[
          _cmd(
            Icons.post_add,
            _t('Insert', StudioStrings.de('Insert'), 'ورقة'),
            _canMutate && _sheet.allowsSheetChanges ? _addSheet : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            _canMutate && _sheet.canRemoveSheet(_sheet.activeSheetIndex)
                ? _deleteSheet
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'charts',
        title: _t('Charts', StudioStrings.de('Charts'), 'رسوم'),
        children: <Widget>[
          _cmd(
            Icons.bar_chart,
            _t('Column', StudioStrings.de('Column'), 'أعمدة'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartColumn)
                : null,
          ),
          _cmd(
            Icons.pie_chart,
            _t('Pie', StudioStrings.de('Pie'), 'دائري'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartPie)
                : null,
          ),
          _cmd(
            Icons.show_chart,
            _t('Line', StudioStrings.de('Line'), 'خطي'),
            _canMutate
                ? () => _insertSheetChart(OfficeVisualKind.chartLine)
                : null,
          ),
          _chartShapes(change: false),
        ],
      ),
      StudioRibbonGroup(
        id: 'data',
        title: _t('Data', StudioStrings.de('Data'), 'بيانات'),
        children: <Widget>[
          _ribbonMenu(
            'sheet-sort',
            Icons.sort_by_alpha,
            _t('Sort', StudioStrings.de('Sort'), 'فرز'),
            <StudioCmd>[
              for (final ascending in [true, false])
                StudioCmd(
                  icon: ascending ? Icons.arrow_downward : Icons.arrow_upward,
                  label: ascending
                      ? _t(
                          'Sort ascending',
                          'Aufsteigend sortieren',
                          'فرز تصاعدي',
                        )
                      : _t(
                          'Sort descending',
                          'Absteigend sortieren',
                          'فرز تنازلي',
                        ),
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _canMutate
                      ? () => _sheet.sortSelection(ascending: ascending)
                      : null,
                ),
            ],
          ),
          _cmd(
            Icons.playlist_remove,
            _t('Remove duplicates', 'Duplikate entfernen', 'إزالة التكرارات'),
            _canMutate ? _removeSheetDuplicates : null,
          ),
          _cmd(
            Icons.filter_alt,
            _t('Filter', StudioStrings.de('Filter'), 'تصفية'),
            _canMutate ? () => _sheet.filterSelection() : null,
            selected: _sheet.activeFilter != null,
          ),
          _cmd(
            Icons.filter_alt_off,
            _t('Clear', StudioStrings.de('Clear'), 'إلغاء التصفية'),
            _canMutate && _sheet.activeFilter != null
                ? _sheet.clearFilter
                : null,
          ),
          _cmd(
            Icons.bookmark_border,
            _t('Name', StudioStrings.de('Name'), 'اسم'),
            _canMutate
                ? () => _sheet.defineName(
                    'Range${_sheet.workbook.namedRanges.length + 1}',
                  )
                : null,
          ),
          _cmd(
            Icons.crop_free,
            _t('Print area', StudioStrings.de('Print area'), 'منطقة طباعة'),
            _canMutate ? () => _sheet.setPrintArea(null) : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'tools',
        title: _t('Tools', StudioStrings.de('Tools'), 'أدوات'),
        children: <Widget>[
          _cmd(
            Icons.comment_outlined,
            _t('Comment', StudioStrings.de('Comment'), 'تعليق'),
            _canMutate
                ? () => _sheet.setCellComment(
                    _t(
                      'Cell comment',
                      StudioStrings.de('Cell comment'),
                      'تعليق خلية',
                    ),
                  )
                : null,
          ),
          _cmd(
            Icons.lock_outline,
            _t('Protect', StudioStrings.de('Protect'), 'حماية'),
            _canMutate ? () => _sheetDialog(showStudioSheetProtection) : null,
            selected: _sheet.sheet.protection?.enabled ?? false,
          ),
          _cmd(
            Icons.table_chart_outlined,
            _t('Table', StudioStrings.de('Table'), 'جدول'),
            _canMutate
                ? () => _sheet.activeTable == null
                      ? _sheet.addTable(
                          baseName: _t('Table', 'Tabelle', 'جدول'),
                        )
                      : _sheetDialog(showStudioSheetTable)
                : null,
            selected: _sheet.activeTable != null,
          ),
          _cmd(
            Icons.checklist,
            _t('Validate', StudioStrings.de('Validate'), 'تحقق'),
            _canMutate ? () => _sheetDialog(showStudioSheetValidation) : null,
          ),
          _cmd(
            Icons.pivot_table_chart,
            _t('Pivot', StudioStrings.de('Pivot'), 'محور'),
            _canMutate ? () => _sheetDialog(showStudioSheetSummary) : null,
            selected: _sheet.activePivot != null,
          ),
          if (_sheet.hasPivots)
            _cmd(
              Icons.refresh,
              _t('Refresh', 'Aktualisieren', 'تحديث'),
              _canMutate ? _refreshPivots : null,
            ),
          _cmd(
            Icons.south,
            _t('Fill', StudioStrings.de('Fill'), 'تعبئة'),
            _canMutate ? () => _sheet.fillSeries() : null,
          ),
          _ribbonMenu(
            'sheet-sparkline',
            Icons.show_chart,
            _t('Sparkline', StudioStrings.de('Sparkline'), 'شرارة'),
            <StudioCmd>[
              for (final (kind, icon, label) in [
                (
                  SmlSparklineKind.line,
                  Icons.show_chart,
                  _t('Line', 'Linie', 'خط'),
                ),
                (
                  SmlSparklineKind.column,
                  Icons.bar_chart,
                  _t('Columns', 'Säulen', 'أعمدة'),
                ),
                (
                  SmlSparklineKind.winLoss,
                  Icons.unfold_more,
                  _t('Gains and losses', 'Gewinn und Verlust', 'ربح وخسارة'),
                ),
              ])
                StudioCmd(
                  icon: icon,
                  label: label,
                  accent: _accent,
                  foreground: _officeTheme.chromeText,
                  onPressed: _canMutate
                      ? () => _sheet.addSparklines(kind)
                      : null,
                ),
              StudioCmd(
                icon: Icons.delete_outline,
                label: _t('Remove', 'Entfernen', 'إزالة'),
                accent: _accent,
                foreground: _officeTheme.chromeText,
                onPressed: _canMutate && _sheet.hasSelectedSparklines
                    ? _sheet.removeSparklines
                    : null,
              ),
            ],
          ),
          _cmd(
            Icons.adjust,
            _t('Goal seek', StudioStrings.de('Goal seek'), 'هدف'),
            _canMutate ? () => _sheetDialog(showStudioGoalSeek) : null,
          ),
          _cmd(
            Icons.table_view,
            _t('CSV', StudioStrings.de('CSV'), 'CSV'),
            _canMutate ? _studioImportCsv : null,
          ),
        ],
      ),
    ];
  }

  String get _sheetsPaneLabel =>
      _t('Sheets pane', 'Tabellenblatt-Navigation', 'لوحة أوراق العمل');

  List<StudioRibbonGroup> _sheetView() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'grid',
        title: _t('Grid', StudioStrings.de('Grid'), 'عرض الشبكة'),
        children: <Widget>[
          _cmd(
            Icons.view_sidebar_outlined,
            _sheetsPaneLabel,
            () => setState(() => _showSheetNav = !_showSheetNav),
            selected: _showSheetNav,
          ),
          _cmd(
            Icons.border_all,
            _t('Gridlines', StudioStrings.de('Gridlines'), 'خطوط'),
            () => setState(() => _sheetGridlines = !_sheetGridlines),
            selected: _sheetGridlines,
          ),
          _cmd(
            Icons.view_headline,
            _t('Headers', StudioStrings.de('Headers'), 'رؤوس'),
            () => setState(() => _sheetHeaders = !_sheetHeaders),
            selected: _sheetHeaders,
          ),
          _cmd(
            Icons.ac_unit,
            _sheet.hasFrozenPanes
                ? _t(
                    'Unfreeze panes',
                    'Fixierung aufheben',
                    'إلغاء تثبيت الأجزاء',
                  )
                : _t('Freeze panes', 'Fenster fixieren', 'تثبيت الأجزاء'),
            _sheet.toggleFreezePanes,
            selected: _sheet.hasFrozenPanes,
            tooltip: _sheet.hasFrozenPanes
                ? _t(
                    'Allow fixed rows and columns to scroll again',
                    'Fixierte Zeilen und Spalten wieder mitscrollen lassen',
                    'السماح بتمرير الصفوف والأعمدة المثبتة مجددًا',
                  )
                : _t(
                    'Keep rows above and columns before the active cell visible while scrolling',
                    'Zeilen oberhalb und Spalten vor der aktiven Zelle beim Scrollen sichtbar halten',
                    'إبقاء الصفوف فوق الخلية النشطة والأعمدة قبلها ظاهرة أثناء التمرير',
                  ),
          ),
          _cmd(
            Icons.table_rows,
            _t('Freeze row', StudioStrings.de('Freeze row'), 'تجميد صف'),
            _canMutate ? _sheet.freezeTopRow : null,
            selected:
                _sheet.sheet.freezeRows == 1 && _sheet.sheet.freezeCols == 0,
          ),
          _cmd(
            Icons.view_column,
            _t(
              'Freeze column',
              StudioStrings.de('Freeze column'),
              'تجميد عمود',
            ),
            _canMutate ? _sheet.freezeFirstColumn : null,
            selected:
                _sheet.sheet.freezeCols == 1 && _sheet.sheet.freezeRows == 0,
          ),
          ..._zoomCmds(),
        ],
      ),
      StudioRibbonGroup(
        id: 'sheet-direction',
        title: _t(
          'Sheet direction',
          StudioStrings.de('Sheet direction'),
          'اتجاه الورقة',
        ),
        children: <Widget>[
          _cmd(
            Icons.format_textdirection_r_to_l,
            _t('RTL', StudioStrings.de('RTL'), 'من اليمين'),
            _canMutate ? () => _sheet.setSheetRightToLeft(true) : null,
            selected: _sheet.sheet.rightToLeft,
            tooltip: _t(
              'Right to left (RTL) — place column A on the right',
              'Von rechts nach links (RTL) – Spalte A steht rechts',
              'من اليمين إلى اليسار (RTL) – يبدأ العمود A على اليمين',
            ),
          ),
          _cmd(
            Icons.format_textdirection_l_to_r,
            _t('LTR', StudioStrings.de('LTR'), 'من اليسار'),
            _canMutate ? () => _sheet.setSheetRightToLeft(false) : null,
            selected: !_sheet.sheet.rightToLeft,
            tooltip: _t(
              'Left to right (LTR) — place column A on the left',
              'Von links nach rechts (LTR) – Spalte A steht links',
              'من اليسار إلى اليمين (LTR) – يبدأ العمود A على اليسار',
            ),
          ),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _slideHome() {
    return <StudioRibbonGroup>[
      _clipboardGroup(),
      StudioRibbonGroup(
        id: 'slides',
        title: _t('Slides', StudioStrings.de('Slides'), 'الشرائح'),
        children: <Widget>[
          _cmd(
            Icons.add_box_outlined,
            _t('New', StudioStrings.de('New'), 'جديد'),
            _canMutate ? _addSlide : null,
          ),
          _cmd(
            Icons.copy_outlined,
            _t('Duplicate', StudioStrings.de('Duplicate'), 'نسخ'),
            _canMutate ? _duplicateSlide : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            _canMutate && _slides.presentation.slides.length > 1
                ? _deleteSlide
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'navigate',
        title: _t('Navigate', StudioStrings.de('Navigate'), 'تنقل'),
        children: <Widget>[
          _cmd(
            Icons.navigate_before,
            _t('Prev', StudioStrings.de('Prev'), 'السابق'),
            () {
              _slides.setActiveSlide(_slides.activeSlideIndex - 1);
            },
          ),
          _cmd(
            Icons.navigate_next,
            _t('Next', StudioStrings.de('Next'), 'التالي'),
            () {
              _slides.setActiveSlide(_slides.activeSlideIndex + 1);
            },
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'align-and-group',
        title: _t('Arrange', StudioStrings.de('Arrange'), 'ترتيب'),
        children: <Widget>[
          _cmd(
            Icons.align_horizontal_left,
            _t('Left', StudioStrings.de('Left'), 'يسار'),
            _canMutate ? () => _slides.alignShapes(PmlAlignAxis.left) : null,
          ),
          _cmd(
            Icons.align_horizontal_center,
            _t('Center', StudioStrings.de('Center'), 'وسط'),
            _canMutate ? () => _slides.alignShapes(PmlAlignAxis.center) : null,
          ),
          _cmd(
            Icons.align_vertical_top,
            _t('Top', StudioStrings.de('Top'), 'أعلى'),
            _canMutate ? () => _slides.alignShapes(PmlAlignAxis.top) : null,
          ),
          _cmd(
            Icons.view_agenda_outlined,
            _t('Section', StudioStrings.de('Section'), 'قسم'),
            _canMutate
                ? () => _slides.addSlideSection(
                    _t(
                      'New section',
                      StudioStrings.de('New section'),
                      'قسم جديد',
                    ),
                  )
                : null,
          ),
          _cmd(
            Icons.group_work_outlined,
            _t('Group', StudioStrings.de('Group'), 'تجميع'),
            _canMutate && _slides.slide.shapes.length >= 2
                ? () => _slides.groupShapes()
                : null,
          ),
          _cmd(
            Icons.group_off_outlined,
            _t('Ungroup', StudioStrings.de('Ungroup'), 'فك'),
            _canMutate ? () => _slides.ungroupShapes() : null,
          ),
          _cmd(
            Icons.title,
            _t('Placeholder', StudioStrings.de('Placeholder'), 'عنصر نائب'),
            _canMutate
                ? () => _slides.setLayoutPlaceholder(
                    layoutName: _slides.slide.layoutName.isEmpty
                        ? 'Title Slide'
                        : _slides.slide.layoutName,
                    text: _t(
                      'Click to add title',
                      StudioStrings.de('Click to add title'),
                      'انقر للعنوان',
                    ),
                  )
                : null,
          ),
          _cmd(
            Icons.videocam_outlined,
            _t('Media', StudioStrings.de('Media'), 'وسائط'),
            _canMutate && _slides.selected != null
                ? () => _slides.setShapeMedia(
                    _slides.selected!,
                    name: 'clip.mp4',
                    bytes: <int>[0, 0, 0, 0],
                  )
                : null,
          ),
          _cmd(
            Icons.play_circle_outline,
            _t('Play', StudioStrings.de('Play'), 'تشغيل'),
            _slides.selected?.hasMedia == true
                ? () => _slides.playShapeMedia(_slides.selected!)
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'text-font',
        title: _t('Text font', StudioStrings.de('Text font'), 'خط النص'),
        children: <Widget>[
          StudioCombo<int>(
            value: _slideFontSizePt,
            items: OfficeTypeface.sizesPt,
            labelOf: (int pt) => '$pt',
            width: 52,
            enabled:
                _canMutate &&
                _slides.selected != null &&
                _slides.selected!.visual == null,
            tooltip: _t('Text size', StudioStrings.de('Text size'), 'حجم النص'),
            onSelected:
                _canMutate &&
                    _slides.selected != null &&
                    _slides.selected!.visual == null
                ? (int pt) => _slides.updateSelected(fontSizePt: pt.toDouble())
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'paragraph',
        title: _t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة'),
        children: <Widget>[
          _icon(
            Icons.format_align_left,
            _t('Left', StudioStrings.de('Left'), 'يسار'),
            _canEditSlideText
                ? () => _slides.setSelectedTextAlign(PmlTextAlign.left)
                : null,
            selected: _slides.selected?.textAlign == PmlTextAlign.left,
          ),
          _icon(
            Icons.format_align_center,
            _t('Center', StudioStrings.de('Center'), 'وسط'),
            _canEditSlideText
                ? () => _slides.setSelectedTextAlign(PmlTextAlign.center)
                : null,
            selected: _slides.selected?.textAlign == PmlTextAlign.center,
          ),
          _icon(
            Icons.format_align_right,
            _t('Right', StudioStrings.de('Right'), 'يمين'),
            _canEditSlideText
                ? () => _slides.setSelectedTextAlign(PmlTextAlign.right)
                : null,
            selected: _slides.selected?.textAlign == PmlTextAlign.right,
          ),
          _icon(
            Icons.format_align_justify,
            _t('Justify', StudioStrings.de('Justify'), 'ضبط'),
            _canEditSlideText
                ? () => _slides.setSelectedTextAlign(PmlTextAlign.justify)
                : null,
            selected: _slides.selected?.textAlign == PmlTextAlign.justify,
          ),
          _icon(
            Icons.format_textdirection_r_to_l,
            _t(
              'Right to left (RTL)',
              'Von rechts nach links (RTL)',
              'من اليمين إلى اليسار (RTL)',
            ),
            _canEditSlideText
                ? () => _slides.setSelectedTextDirection(rtl: true)
                : null,
            selected: _slides.selected?.rightToLeft == true,
          ),
          _icon(
            Icons.format_textdirection_l_to_r,
            _t(
              'Left to right (LTR)',
              'Von links nach rechts (LTR)',
              'من اليسار إلى اليمين (LTR)',
            ),
            _canEditSlideText
                ? () => _slides.setSelectedTextDirection(rtl: false)
                : null,
            selected: _slides.selected?.rightToLeft == false,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'arrange',
        title: _t('Arrange', StudioStrings.de('Arrange'), 'ترتيب'),
        children: <Widget>[
          _cmd(
            Icons.arrow_back,
            _t('Move left', 'Nach links', 'نقل لليسار'),
            _canMutate ? () => _slides.nudgeSelected(-127000, 0) : null,
          ),
          _cmd(
            Icons.arrow_forward,
            _t('Move right', 'Nach rechts', 'نقل لليمين'),
            _canMutate ? () => _slides.nudgeSelected(127000, 0) : null,
          ),
          _cmd(
            Icons.arrow_upward,
            _t('Move up', 'Nach oben', 'نقل لأعلى'),
            _canMutate ? () => _slides.nudgeSelected(0, -127000) : null,
          ),
          _cmd(
            Icons.arrow_downward,
            _t('Move down', 'Nach unten', 'نقل لأسفل'),
            _canMutate ? () => _slides.nudgeSelected(0, 127000) : null,
          ),
          _cmd(
            Icons.flip_to_front,
            _t('Forward', StudioStrings.de('Forward'), 'أمام'),
            _canMutate ? () => _slides.reorderSelected(forward: true) : null,
          ),
          _cmd(
            Icons.flip_to_back,
            _t('Back', StudioStrings.de('Back'), 'خلف'),
            _canMutate ? () => _slides.reorderSelected(forward: false) : null,
          ),
          _cmd(
            Icons.align_horizontal_left,
            _t('Left', StudioStrings.de('Left'), 'يسار'),
            _canMutate && _slides.selected != null
                ? () => _alignSelectedShape(x: 0)
                : null,
          ),
          _cmd(
            Icons.align_horizontal_center,
            _t('Center', StudioStrings.de('Center'), 'وسط'),
            _canMutate && _slides.selected != null
                ? _centerSelectedShape
                : null,
          ),
          _cmd(
            Icons.align_horizontal_right,
            _t('Right', StudioStrings.de('Right'), 'يمين'),
            _canMutate && _slides.selected != null
                ? () => _alignSelectedShape(x: 1)
                : null,
          ),
          _cmd(
            Icons.align_vertical_top,
            _t('Top', StudioStrings.de('Top'), 'أعلى'),
            _canMutate && _slides.selected != null
                ? () => _alignSelectedShape(y: 0)
                : null,
          ),
          _cmd(
            Icons.align_vertical_bottom,
            _t('Bottom', StudioStrings.de('Bottom'), 'أسفل'),
            _canMutate && _slides.selected != null
                ? () => _alignSelectedShape(y: 1)
                : null,
          ),
          _cmd(
            Icons.text_fields,
            _t('Edit text', StudioStrings.de('Edit text'), 'تحرير النص'),
            _canMutate &&
                    _slides.selected != null &&
                    _slides.selected!.visual == null
                ? _slides.beginTextEdit
                : null,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            _canMutate && _slides.selected != null
                ? _slides.deleteSelectedShape
                : null,
          ),
        ],
      ),
      if (_slides.selectedTable != null)
        StudioRibbonGroup(
          id: 'table',
          title: _t('Table', StudioStrings.de('Table'), 'جدول'),
          children: <Widget>[
            _cmd(
              Icons.table_rows,
              _t('Row above', StudioStrings.de('Row above'), 'صف أعلى'),
              _canEditSlideTable
                  ? () => _slides.insertSelectedTableRow(after: false)
                  : null,
            ),
            _cmd(
              Icons.table_rows_outlined,
              _t('Row below', StudioStrings.de('Row below'), 'صف أسفل'),
              _canEditSlideTable
                  ? () => _slides.insertSelectedTableRow(after: true)
                  : null,
            ),
            _cmd(
              Icons.view_column,
              _t('Column left', StudioStrings.de('Column left'), 'عمود يسار'),
              _canEditSlideTable
                  ? () => _slides.insertSelectedTableColumn(after: false)
                  : null,
            ),
            _cmd(
              Icons.view_week,
              _t('Column right', StudioStrings.de('Column right'), 'عمود يمين'),
              _canEditSlideTable
                  ? () => _slides.insertSelectedTableColumn(after: true)
                  : null,
            ),
            _cmd(
              Icons.delete_sweep,
              _t('Delete row', StudioStrings.de('Delete row'), 'حذف صف'),
              _canEditSlideTable && (_slides.selectedTable?.rowCount ?? 0) > 1
                  ? _slides.deleteSelectedTableRow
                  : null,
            ),
            _cmd(
              Icons.view_column_outlined,
              _t(
                'Delete column',
                StudioStrings.de('Delete column'),
                'حذف عمود',
              ),
              _canEditSlideTable && (_slides.selectedTable?.colCount ?? 0) > 1
                  ? _slides.deleteSelectedTableColumn
                  : null,
            ),
          ],
        ),
    ];
  }

  List<StudioRibbonGroup> _slideInsert() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'shapes',
        title: _t('Shapes', StudioStrings.de('Shapes'), 'أشكال'),
        children: <Widget>[
          _cmd(
            Icons.crop_square,
            _t('Card', StudioStrings.de('Card'), 'بطاقة'),
            _canMutate ? _addCardShape : null,
          ),
          _cmd(
            Icons.title,
            _t('Title', StudioStrings.de('Title'), 'عنوان'),
            _canMutate ? _addTitleShape : null,
          ),
          _cmd(
            Icons.rounded_corner,
            _t('Accent', StudioStrings.de('Accent'), 'تمييز'),
            _canMutate ? _addAccentShape : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'illustrations',
        title: _t('Illustrations', StudioStrings.de('Illustrations'), 'رسوم'),
        children: <Widget>[
          _cmd(
            Icons.image_outlined,
            _t('Picture', StudioStrings.de('Picture'), 'صورة'),
            _canMutate ? _insertSlidePicture : null,
          ),
          _cmd(
            Icons.bar_chart,
            _t('Column', StudioStrings.de('Column'), 'أعمدة'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.chartColumn)
                : null,
          ),
          _cmd(
            Icons.pie_chart,
            _t('Pie', StudioStrings.de('Pie'), 'دائري'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.chartPie)
                : null,
          ),
          _cmd(
            Icons.account_tree,
            _t('Process', StudioStrings.de('Process'), 'عملية'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.diagramProcess)
                : null,
          ),
          _cmd(
            Icons.stacked_bar_chart,
            _t('Bar', StudioStrings.de('Bar'), 'شريطي'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.chartBar)
                : null,
          ),
          _cmd(
            Icons.show_chart,
            _t('Line', StudioStrings.de('Line'), 'خطي'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.chartLine)
                : null,
          ),
          _cmd(
            Icons.sync,
            _t('Cycle', StudioStrings.de('Cycle'), 'دورة'),
            _canMutate
                ? () => _insertSlideVisual(OfficeVisualKind.diagramCycle)
                : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'table',
        title: _t('Table', StudioStrings.de('Table'), 'جدول'),
        children: <Widget>[
          _cmd(
            Icons.table_chart,
            _t('2×2', StudioStrings.de('2×2'), '٢×٢'),
            _canMutate
                ? () => _slides.insertTable(rows: 2, cols: 2, arabic: _arabic)
                : null,
          ),
          _cmd(
            Icons.grid_on,
            _t('3×3', StudioStrings.de('3×3'), '٣×٣'),
            _canMutate
                ? () => _slides.insertTable(rows: 3, cols: 3, arabic: _arabic)
                : null,
          ),
          _cmd(
            Icons.table_view,
            _t('4×4', StudioStrings.de('4×4'), '٤×٤'),
            _canMutate
                ? () => _slides.insertTable(rows: 4, cols: 4, arabic: _arabic)
                : null,
          ),
        ],
      ),
      _scriptKeyboardGroup(),
    ];
  }

  List<StudioRibbonGroup> _slideDesign() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'shape',
        title: _t('Shape', StudioStrings.de('Shape'), 'شكل'),
        children: <Widget>[
          _cmd(
            Icons.format_color_fill,
            _t('Fill', StudioStrings.de('Fill'), 'تعبئة'),
            _canMutate && _slides.selected != null ? _cycleShapeFill : null,
          ),
          _cmd(
            Icons.filter_center_focus,
            _t('Center', StudioStrings.de('Center'), 'توسيط'),
            _canMutate && _slides.selected != null
                ? _centerSelectedShape
                : null,
          ),
          _cmd(
            Icons.title,
            _t('Text', StudioStrings.de('Text'), 'نص'),
            _canMutate &&
                    _slides.selected != null &&
                    _slides.selected!.visual == null
                ? _slides.beginTextEdit
                : null,
          ),
        ],
      ),
      if (_slides.selected?.visual != null) ..._visualRibbon(),
    ];
  }

  StudioCommandMenu _ribbonChoice<T>({
    required String id,
    required IconData icon,
    required String label,
    required T current,
    required Iterable<T> values,
    required String Function(T) labelOf,
    required ValueChanged<T>? onSelected,
  }) => _ribbonMenu(id, icon, label, <StudioCmd>[
    for (final value in values)
      _cmd(
        icon,
        labelOf(value),
        onSelected == null ? null : () => onSelected(value),
        selected: current == value,
      ),
  ], currentValue: labelOf(current));

  List<PmlTransitionDir> _directionChoices(PmlTransitionDir current) =>
      <PmlTransitionDir>{
        PmlTransitionDir.left,
        PmlTransitionDir.right,
        PmlTransitionDir.up,
        PmlTransitionDir.down,
        current,
      }.toList();

  List<int> _durationChoices(int current) =>
      (<int>{350, 500, 700, 1000, 1200, current}.toList()..sort());

  String _secondsLabel(int milliseconds) {
    var value = (milliseconds / 1000)
        .toStringAsFixed(3)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    if (_language == StudioLanguage.de) value = value.replaceAll('.', ',');
    return _t('$value s', '$value s', '$value ث');
  }

  String _advanceTimeLabel(int? milliseconds) => milliseconds == null
      ? _t('Manually', 'Manuell', 'تقديم يدوي')
      : _t(
          'After ${_secondsLabel(milliseconds)}',
          'Nach ${_secondsLabel(milliseconds)}',
          'بعد ${_secondsLabel(milliseconds)}',
        );

  /// A name from the engine, which knows English and Arabic.
  String _catalogText(String en, String ar) =>
      _t(en, studioGermanCatalog[en] ?? en, ar);

  String _transitionLabel(PmlTransitionKind kind) => _catalogText(
    PmlMotionCatalog.transitionLabel(kind, arabic: false),
    PmlMotionCatalog.transitionLabel(kind, arabic: true),
  );

  String _animationLabel(PmlAnimPreset preset) => _catalogText(
    PmlMotionCatalog.animLabel(preset, arabic: false),
    PmlMotionCatalog.animLabel(preset, arabic: true),
  );

  List<StudioRibbonGroup> _slideTransitions() {
    final current = _slides.slide.transition;
    final advanceTimes = <int?>{
      null,
      2000,
      5000,
      10000,
      current.advanceAfterMs,
    };
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'preview',
        title: _t('Preview', StudioStrings.de('Preview'), 'معاينة'),
        children: <Widget>[
          _cmd(
            Icons.play_circle_outline,
            _t('Preview', StudioStrings.de('Preview'), 'معاينة'),
            _slides.previewTransition,
          ),
          _cmd(
            Icons.slideshow,
            _t('From here', StudioStrings.de('From here'), 'عرض'),
            () => _slides.startShow(
              from: _slides.activeSlideIndex,
              withTransition: _slides.activeSlideIndex > 0,
            ),
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'effect',
        title: _t('Effect', StudioStrings.de('Effect'), 'التأثير'),
        children: <Widget>[
          for (final kind in PmlMotionCatalog.transitions)
            _cmd(
              _transitionIcon(kind),
              _transitionLabel(kind),
              _canMutate
                  ? () =>
                        _slides.setSlideTransition(current.copyWith(kind: kind))
                  : null,
              selected: current.kind == kind,
            ),
        ],
      ),
      StudioRibbonGroup(
        id: 'options',
        title: _t('Options', StudioStrings.de('Options'), 'خيارات'),
        children: <Widget>[
          _ribbonChoice<PmlTransitionDir>(
            id: 'slides-transition-direction',
            icon: Icons.swap_horiz,
            label: _t('Direction', 'Richtung', 'الاتجاه'),
            current: current.direction,
            values: _directionChoices(current.direction),
            labelOf: _dirLabel,
            onSelected:
                _canMutate && PmlMotionCatalog.usesDirection(current.kind)
                ? (value) => _slides.setSlideTransition(
                    current.copyWith(direction: value),
                  )
                : null,
          ),
          _ribbonChoice<int>(
            id: 'slides-transition-duration',
            icon: Icons.timer,
            label: _t('Duration', 'Dauer', 'المدة'),
            current: current.durationMs,
            values: _durationChoices(current.durationMs),
            labelOf: _secondsLabel,
            onSelected: _canMutate
                ? (value) => _slides.setSlideTransition(
                    current.copyWith(durationMs: value),
                    preview: false,
                  )
                : null,
          ),
          _cmd(
            Icons.touch_app,
            _t('On click', StudioStrings.de('On click'), 'بالنقر'),
            _canMutate
                ? () => _slides.setSlideTransition(
                    current.copyWith(advanceOnClick: !current.advanceOnClick),
                    preview: false,
                  )
                : null,
            selected: current.advanceOnClick,
          ),
          _ribbonChoice<int?>(
            id: 'slides-transition-advance',
            icon: Icons.more_time,
            label: _t('Advance slide', 'Folienwechsel', 'تقديم الشريحة'),
            current: current.advanceAfterMs,
            values: advanceTimes,
            labelOf: _advanceTimeLabel,
            onSelected: _canMutate
                ? (value) => _slides.setSlideTransition(
                    current.copyWith(
                      advanceAfterMs: value,
                      clearAdvanceAfter: value == null,
                    ),
                    preview: false,
                  )
                : null,
          ),
          _cmd(
            Icons.copy_all,
            _t('Apply all', StudioStrings.de('Apply all'), 'الكل'),
            _canMutate
                ? () => _slides.setSlideTransition(
                    current,
                    applyToAll: true,
                    preview: false,
                  )
                : null,
          ),
        ],
      ),
    ];
  }

  List<StudioRibbonGroup> _slideAnimations() {
    final hasShape = _canMutate && _slides.selected != null;
    final active = _activeAnim;
    final index = _activeAnimIndex;
    final canChange = _canMutate && index != null && active != null;
    final trigger = active?.trigger ?? PmlAnimTrigger.onClick;
    final direction = active?.direction ?? PmlTransitionDir.left;
    final duration = active?.durationMs ?? 500;
    final delay = active?.delayMs ?? 0;
    return <StudioRibbonGroup>[
      for (final group in <(String, String, IconData, List<PmlAnimPreset>)>[
        (
          'entrance',
          _t('Entrance', StudioStrings.de('Entrance'), 'دخول'),
          Icons.login,
          PmlMotionCatalog.entrance,
        ),
        (
          'emphasis',
          _t('Emphasis', StudioStrings.de('Emphasis'), 'تأكيد'),
          Icons.highlight,
          PmlMotionCatalog.emphasis,
        ),
        (
          'exit',
          _t('Exit', StudioStrings.de('Exit'), 'خروج'),
          Icons.logout,
          PmlMotionCatalog.exit,
        ),
        (
          'motion',
          _t('Motion', StudioStrings.de('Motion'), 'مسار'),
          Icons.timeline,
          PmlMotionCatalog.motion,
        ),
      ])
        StudioRibbonGroup(
          id: group.$1,
          title: group.$2,
          children: <Widget>[
            for (final preset in group.$4)
              _cmd(
                group.$3,
                _animationLabel(preset),
                hasShape ? () => _slides.addShapeAnimation(preset) : null,
              ),
          ],
        ),
      StudioRibbonGroup(
        id: 'timing',
        title: _t('Timing', StudioStrings.de('Timing'), 'توقيت'),
        children: <Widget>[
          _cmd(
            Icons.play_arrow,
            _t('Preview', StudioStrings.de('Preview'), 'معاينة'),
            _slides.previewAnimations,
          ),
          _cmd(
            Icons.view_sidebar_outlined,
            _t('Pane', StudioStrings.de('Pane'), 'الجزء'),
            _toggleAnimationPane,
            selected: _animationPaneShown,
          ),
          _ribbonChoice<PmlAnimTrigger>(
            id: 'slides-animation-trigger',
            icon: Icons.touch_app,
            label: _t('Start', 'Start', 'بدء'),
            current: trigger,
            values: PmlAnimTrigger.values,
            labelOf: _triggerLabel,
            onSelected: canChange
                ? (value) => _slides.updateShapeAnimation(index, trigger: value)
                : null,
          ),
          _ribbonChoice<PmlTransitionDir>(
            id: 'slides-animation-direction',
            icon: Icons.swap_horiz,
            label: _t('Direction', 'Richtung', 'الاتجاه'),
            current: direction,
            values: _directionChoices(direction),
            labelOf: _dirLabel,
            onSelected:
                canChange && PmlMotionCatalog.animUsesDirection(active.preset)
                ? (value) =>
                      _slides.updateShapeAnimation(index, direction: value)
                : null,
          ),
          _ribbonChoice<int>(
            id: 'slides-animation-duration',
            icon: Icons.timer,
            label: _t('Duration', 'Dauer', 'المدة'),
            current: duration,
            values: _durationChoices(duration),
            labelOf: _secondsLabel,
            onSelected: canChange
                ? (value) =>
                      _slides.updateShapeAnimation(index, durationMs: value)
                : null,
          ),
          _ribbonChoice<int>(
            id: 'slides-animation-delay',
            icon: Icons.more_time,
            label: _t('Delay', 'Verzögerung', 'التأخير'),
            current: delay,
            values: (<int>{0, 250, 750, 1500, delay}.toList()..sort()),
            labelOf: _secondsLabel,
            onSelected: canChange
                ? (value) => _slides.updateShapeAnimation(index, delayMs: value)
                : null,
          ),
        ],
      ),
    ];
  }

  int? get _activeAnimIndex =>
      _slides.selectedAnimationIndex ??
      (_slides.slide.animations.isEmpty
          ? null
          : _slides.slide.animations.length - 1);

  PmlShapeAnimation? get _activeAnim {
    final int? index = _activeAnimIndex;
    if (index == null) {
      return null;
    }
    return _slides.slide.animations[index];
  }

  String _triggerLabel(PmlAnimTrigger trigger) {
    return switch (trigger) {
      PmlAnimTrigger.onClick => _t(
        'On click',
        StudioStrings.de('On click'),
        'عند النقر',
      ),
      PmlAnimTrigger.withPrevious => _t(
        'With previous',
        StudioStrings.de('With previous'),
        'مع السابق',
      ),
      PmlAnimTrigger.afterPrevious => _t(
        'After previous',
        StudioStrings.de('After previous'),
        'بعد السابق',
      ),
    };
  }

  String _dirLabel(PmlTransitionDir dir) {
    return switch (dir) {
      PmlTransitionDir.left => _t('Left', StudioStrings.de('Left'), 'يسار'),
      PmlTransitionDir.right => _t('Right', StudioStrings.de('Right'), 'يمين'),
      PmlTransitionDir.up => _t('Up', StudioStrings.de('Up'), 'أعلى'),
      PmlTransitionDir.down => _t('Down', StudioStrings.de('Down'), 'أسفل'),
      PmlTransitionDir.horizontal => _t(
        'Horizontal',
        StudioStrings.de('Horizontal'),
        'أفقي',
      ),
      PmlTransitionDir.vertical => _t(
        'Vertical',
        StudioStrings.de('Vertical'),
        'عمودي',
      ),
      PmlTransitionDir.inward => _t(
        'Inward',
        StudioStrings.de('Inward'),
        'للداخل',
      ),
      PmlTransitionDir.outward => _t(
        'Outward',
        StudioStrings.de('Outward'),
        'للخارج',
      ),
    };
  }

  IconData _transitionIcon(PmlTransitionKind kind) {
    return switch (kind) {
      PmlTransitionKind.none => Icons.block,
      PmlTransitionKind.morph => Icons.transform,
      PmlTransitionKind.fade ||
      PmlTransitionKind.fadeThroughBlack => Icons.blur_on,
      PmlTransitionKind.cut => Icons.content_cut,
      PmlTransitionKind.push => Icons.keyboard_double_arrow_left,
      PmlTransitionKind.wipe => Icons.cleaning_services_outlined,
      PmlTransitionKind.split ||
      PmlTransitionKind.doors => Icons.vertical_split,
      PmlTransitionKind.uncover || PmlTransitionKind.reveal => Icons.visibility,
      PmlTransitionKind.cover => Icons.layers,
      PmlTransitionKind.dissolve => Icons.grain,
      PmlTransitionKind.checkerboard => Icons.grid_on,
      PmlTransitionKind.blinds || PmlTransitionKind.comb => Icons.view_week,
      PmlTransitionKind.clock => Icons.schedule,
      PmlTransitionKind.shapeCircle => Icons.circle_outlined,
      PmlTransitionKind.shapeDiamond => Icons.diamond_outlined,
      PmlTransitionKind.shapePlus => Icons.add_box_outlined,
      PmlTransitionKind.newsflash => Icons.flash_on,
      PmlTransitionKind.zoom => Icons.zoom_in,
      PmlTransitionKind.flash => Icons.wb_sunny_outlined,
      PmlTransitionKind.strips ||
      PmlTransitionKind.randomBars => Icons.view_stream,
      PmlTransitionKind.gallery => Icons.view_carousel,
    };
  }

  List<StudioRibbonGroup> _slideView() {
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'slide-show',
        title: _t('Slide show', StudioStrings.de('Slide show'), 'عرض الشرائح'),
        children: <Widget>[
          _cmd(
            Icons.slideshow,
            _t('From start', StudioStrings.de('From start'), 'من البداية'),
            _slides.isPresenting
                ? _slides.endShow
                : () => _slides.startShow(from: 0),
            selected: _slides.isPresenting,
          ),
          _cmd(
            Icons.play_arrow,
            _t('From current', StudioStrings.de('From current'), 'من الحالية'),
            () => _slides.startShow(from: _slides.activeSlideIndex),
          ),
          _cmd(
            Icons.view_sidebar_outlined,
            _t(
              'Animation pane',
              StudioStrings.de('Animation pane'),
              'جزء الحركة',
            ),
            _toggleAnimationPane,
            selected: _animationPaneShown,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'stage',
        title: _t('Stage', StudioStrings.de('Stage'), 'مسرح'),
        children: <Widget>[
          _cmd(
            Icons.highlight_alt,
            _t('Handles', StudioStrings.de('Handles'), 'مقابض'),
            () => setState(() => _slideHandles = !_slideHandles),
            selected: _slideHandles,
          ),
          _cmd(
            Icons.notes,
            _t('Notes', StudioStrings.de('Notes'), 'ملاحظات'),
            () => setState(() => _showNotes = !_showNotes),
            selected: _showNotes,
          ),
          _cmd(
            Icons.view_compact_alt,
            _t('Layout', StudioStrings.de('Layout'), 'تخطيط'),
            _canMutate
                ? () => _slides.setStageKind(
                    _slides.stageKind == SlideStageKind.layout
                        ? SlideStageKind.slide
                        : SlideStageKind.layout,
                  )
                : null,
            selected: _slides.stageKind == SlideStageKind.layout,
          ),
          _cmd(
            Icons.layers_outlined,
            _t('Master', StudioStrings.de('Master'), 'رئيس'),
            _canMutate
                ? () => _slides.setStageKind(
                    _slides.stageKind == SlideStageKind.master
                        ? SlideStageKind.slide
                        : SlideStageKind.master,
                  )
                : null,
            selected: _slides.stageKind == SlideStageKind.master,
          ),
          ..._zoomCmds(),
        ],
      ),
    ];
  }

  List<Widget> _zoomCmds() {
    return <Widget>[
      _cmd(
        Icons.zoom_out,
        _t('Zoom out', StudioStrings.de('Zoom out'), 'تصغير'),
        () {
          _setZoom(_viewScale - 0.1);
        },
      ),
      _cmd(Icons.search, '$_zoomPercent%', () => _setZoom(1)),
      if (_app == SuiteApp.word && !_wordWraps)
        _cmd(
          Icons.width_normal_outlined,
          _t('Page width', 'Seitenbreite', 'ملء عرض الصفحة'),
          _word.fitPageWidth,
          selected: _word.viewport.fit == ViewportFit.width,
        ),
      _cmd(
        Icons.zoom_in,
        _t('Zoom in', StudioStrings.de('Zoom in'), 'تكبير'),
        () {
          _setZoom(_viewScale + 0.1);
        },
      ),
    ];
  }

  double get _viewScale =>
      _app == SuiteApp.pdf ? _pdf.viewport.scale : _active.viewport.scale;

  int get _zoomPercent => (_viewScale * 100).round();

  void _setZoom(double value) {
    if (_app == SuiteApp.pdf) {
      _pdf.setScale(value);
      setState(() {});
      return;
    }
    final controller = _active;
    if (controller is WordEditorController) {
      controller.setZoomPreservingPage(value);
      return;
    }
    controller.viewport.setScale(value);
    controller.refresh();
  }

  /// The zoom in the status bar. In a document it changes between the actual
  /// size and the width of the page, else it returns to the actual size.
  Widget _zoomStatus() {
    final fits = _app == SuiteApp.word && !_wordWraps && _zoomPercent == 100;
    return Tooltip(
      message: fits
          ? _t('Page width', 'Seitenbreite', 'ملء عرض الصفحة')
          : _t('Actual size', 'Originalgröße', 'الحجم الفعلي'),
      child: InkWell(
        key: const ValueKey('studio-status-zoom'),
        onTap: fits ? _word.fitPageWidth : () => _setZoom(1),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            '$_zoomPercent%',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ),
      ),
    );
  }

  /// On a phone the letters of a whole page are small.
  Widget _wordWrapsStatus() => Tooltip(
    message: _wordWrapsLabel,
    child: InkWell(
      key: const ValueKey('studio-status-wrap'),
      onTap: _toggleWordWraps,
      child: Semantics(
        button: true,
        toggled: _wordWraps,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: _wordWraps ? Colors.white : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Icon(
            Icons.wrap_text,
            size: 16,
            color: _wordWraps ? _appAccent : Colors.white,
          ),
        ),
      ),
    ),
  );

  void _shortcutZoomIn() {
    if (_app == SuiteApp.pdf) {
      _pdf.zoomBy(1.1);
      return;
    }
    _setZoom(_viewScale + 0.1);
  }

  void _shortcutZoomOut() {
    if (_app == SuiteApp.pdf) {
      _pdf.zoomBy(1 / 1.1);
      return;
    }
    _setZoom(_viewScale - 0.1);
  }

  void _shortcutZoomReset() {
    _setZoom(1);
  }

  String get _recentFilesLabel =>
      _t('Recent files…', 'Zuletzt geöffnet…', 'الملفات الأخيرة…');

  Future<void> _openRecentFiles() async {
    if (!_fileActionsAvailable) return;
    try {
      final files = await _recentFiles.read();
      if (!mounted || !_fileActionsAvailable) return;
      final selected = await showDialog<StudioRecentFile>(
        context: _themedContext,
        builder: (dialogContext) => AlertDialog(
          title: Text(_recentFilesLabel.replaceFirst('…', '')),
          content: SizedBox(
            width: 520,
            child: files.isEmpty
                ? Text(
                    _t(
                      'No recently opened files.',
                      'Keine kürzlich geöffneten Dateien.',
                      'لا توجد ملفات مفتوحة مؤخرًا.',
                    ),
                  )
                : SizedBox(
                    height: math.min(files.length * 72.0, 390.0),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: files.length,
                      itemBuilder: (_, index) {
                        final file = files[index];
                        return ListTile(
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            file.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(dialogContext, file),
                        );
                      },
                    ),
                  ),
          ),
          actions: [
            if (files.isNotEmpty)
              TextButton(
                onPressed: () {
                  unawaited(_recentFiles.clear().catchError((Object _) {}));
                  Navigator.pop(dialogContext);
                },
                child: Text(_t('Clear list', 'Liste leeren', 'مسح القائمة')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_strings.close),
            ),
          ],
        ),
      );
      if (selected == null || !mounted || !_fileActionsAvailable) return;
      final access = await _recentFiles.begin(selected);
      try {
        if (!mounted || !_fileActionsAvailable) return;
        final name = StudioFiles.nameOf(access.path);
        final opened = await _openPickedFile(
          PickedOfficeFile(
            bytes: Uint8List(0),
            name: name,
            kind: StudioFiles.kindOf(name, Uint8List(0)),
            path: access.path,
          ),
          recentAccess: access,
          reportFailure: false,
        );
        if (!opened && mounted) _showRecentOpenFailure();
      } finally {
        await _releaseUnclaimedFileAccess(access);
      }
    } on Object {
      if (mounted) _showRecentOpenFailure();
    }
  }

  Future<void> _releaseUnclaimedFileAccess(StudioRecentAccess? access) async {
    if (access != null &&
        !_openDocuments.values.any(
          (open) => open.any((session) => session.hasAccess(access)),
        )) {
      await access.close();
    }
  }

  void _showRecentOpenFailure() => _toast(
    _t(
      'Could not reopen the file. Choose it again with File › Open.',
      'Datei konnte nicht erneut geöffnet werden. Wählen Sie sie über Datei › Öffnen erneut aus.',
      'تعذّر إعادة فتح الملف. اختره مجددًا من ملف › فتح.',
    ),
  );

  void _didOpenFile(
    PickedOfficeFile picked,
    SuiteApp app,
    StudioRecentAccess? access, {
    required String name,
    required String? writablePath,
    required String? sourceIdentity,
  }) {
    final path = picked.path;
    setState(() {
      _session(app).replace(
        name,
        sourceIdentity: sourceIdentity,
        writablePath: writablePath,
        access: access,
      );
    });
    if (_app == app && !_productivityActive) {
      unawaited(StudioWindow.setTitle('$_chromeTitle — CrispOffice'));
    }
    if (path != null && path.isNotEmpty && !kIsWeb) {
      unawaited(
        _recentFiles
            .remember(path, _nameFromPicked(picked))
            .catchError((Object _) {}),
      );
    }
  }

  Future<void> _openFile() async {
    if (!_fileActionsAvailable) return;
    try {
      await StudioWindow.show();
      final picked = await StudioFiles.open();
      if (picked == null || !mounted) return;
      await _openPickedFile(picked);
    } on Object catch (error) {
      if (mounted) _toast(_openFailureMessage(error));
    }
  }

  Future<bool> _openPickedFile(
    PickedOfficeFile picked, {
    StudioRecentAccess? recentAccess,
    bool reportFailure = true,
  }) async {
    if (_handlingPickedFile || !_fileActionIdle) return false;
    _handlingPickedFile = true;
    try {
      return await _readPickedFile(
        picked,
        recentAccess: recentAccess,
        reportFailure: reportFailure,
      );
    } finally {
      _handlingPickedFile = false;
    }
  }

  Future<bool> _readPickedFile(
    PickedOfficeFile picked, {
    required StudioRecentAccess? recentAccess,
    required bool reportFailure,
  }) async {
    var started = false;
    final SuiteApp previousApp = _app;
    // A document that gets its own tab is loaded beside the open ones and
    // joins them only once it could be read.
    StudioDocumentSession<Object>? incoming;
    try {
      final String lowerName = picked.name.toLowerCase();
      if (lowerName.endsWith('.iso') || lowerName.endsWith('.cdr')) {
        final Uint8List imageBytes = await StudioFiles.ensureBytes(picked);
        if (!mounted) return false;
        if (!StudioIsoImage.isIso(imageBytes)) {
          _toast(
            _t(
              'This ISO image is not a supported ISO 9660 image.',
              'Dieses ISO-Abbild ist kein unterstütztes ISO-9660-Abbild.',
              'صورة ISO هذه ليست صورة ISO 9660 مدعومة.',
            ),
          );
          return false;
        }
        await showStudioIsoImageDialog(
          _themedContext,
          strings: _strings,
          image: StudioIsoImage.parse(imageBytes),
          onExtract: (entry, bytes) async {
            final saved = await StudioFiles.save(
              bytes: bytes,
              fileName: entry.name,
            );
            if (saved && mounted) {
              _toast(
                _t(
                  'Extracted ${entry.name}.',
                  '${entry.name} wurde entpackt.',
                  'تم استخراج ${entry.name}.',
                ),
              );
            }
          },
        );
        return true;
      }
      final bool isPdf = lowerName.endsWith('.pdf');
      final SuiteApp? target = isPdf
          ? SuiteApp.pdf
          : switch (picked.kind) {
              OpcPackageKind.word => SuiteApp.word,
              OpcPackageKind.sheet => SuiteApp.excel,
              OpcPackageKind.slide => SuiteApp.powerpoint,
              _ => null,
            };
      final sourceIdentity = await StudioDocumentSession.resolvePath(
        picked.path,
      );
      if (!mounted || !_fileActionIdle) return false;
      if (target != null && _activateOpenDocument(target, sourceIdentity)) {
        return true;
      }
      if (isPdf) {
        return await _openStudioPdf(picked, recentAccess, sourceIdentity);
      }
      if (target == null) {
        _toast(
          _t(
            'Unknown file format.',
            StudioStrings.de('Unknown file format.'),
            'صيغة الملف غير معروفة.',
          ),
        );
        return false;
      }
      if (target != _app) _switchApp(target);
      if (!_canReplaceDocument(target)) incoming = _newSession(target);
      started = true;
      setState(() {
        _opening = true;
        _openHeavy = _pickedFileIsHeavy(picked);
        _openProgress = 0.04;
        _openStage = 'archive';
        _openDetail = null;
        _openName = picked.name;
      });
      _startOpenTicker();
      await WidgetsBinding.instance.endOfFrame;
      Uint8List bytes = await StudioFiles.ensureBytes(picked);
      if (!mounted) {
        return false;
      }
      final bool legacyWord =
          picked.kind == OpcPackageKind.word &&
          StudioFiles.isLegacyWordDoc(picked.name, bytes);
      if (legacyWord) {
        setState(() => _openStage = 'legacy-word');
        bytes = await StudioFiles.convertLegacyWordDoc(bytes);
        if (!mounted) return false;
      }
      final legacySheet =
          picked.kind == OpcPackageKind.sheet && lowerName.endsWith('.xls');
      if (legacySheet) {
        bytes = await StudioFiles.convertLegacySheet(bytes);
        if (!mounted) return false;
      }
      setState(() {
        _openHeavy = OfficeIsolateOpen.isHeavyBytes(bytes);
      });
      void onProgress(OfficeOpenProgress progress) {
        if (!mounted || !_opening) {
          return;
        }
        setState(() {
          _openStage = progress.stage;
          _openDetail = progress.detail;
          _openProgress = progress.value;
        });
      }

      String name = _nameFromPicked(picked);
      String? writablePath = picked.path;
      switch (picked.kind) {
        case OpcPackageKind.word:
          final bool importedOdt = OdtDocumentReader.isOdt(bytes);
          final controller =
              incoming?.controller as WordEditorController? ?? _word;
          await controller.loadBytesAsync(
            bytes,
            onProgress: onProgress,
            onFirstPage: (document, layout) {
              if (!mounted || !_opening) return;
              setState(() {
                _wordOpenPreview = WordEditorController(
                  document: document,
                  initialLayout: layout,
                  config: _word.config.copyWith(
                    mode: OfficeInteractionMode.viewing,
                    autofocus: false,
                  ),
                )..viewport.fit = ViewportFit.narrow;
              });
            },
          );
          if (!mounted) return false;
          // The active representation is DOCX. Never write those bytes over
          // the source ODT path; the first save chooses a new DOCX location.
          if (importedOdt || legacyWord) {
            writablePath = null;
            name = legacyWord
                ? StudioFiles.legacyDocxName(name)
                : StudioFiles.importedOdtSaveName(name);
          }
          // Large dissertations can contain thousands of paragraphs and notes.
          // Keep automatic background proofing from competing with layout and
          // initial painting; explicit Check Document remains available.
          if (controller.document.paragraphs.length > 400 &&
              controller.proofing.schedule.backgroundCheck) {
            controller.proofing.schedule = controller.proofing.schedule
                .copyWith(backgroundCheck: false);
            _toast(
              _t(
                'Automatic background proofing is paused for this large document. Use Review › Check Document when ready.',
                'Die automatische Hintergrundprüfung ist für dieses große Dokument pausiert. Verwenden Sie Überprüfen › Dokument prüfen, wenn Sie bereit sind.',
                'تم إيقاف التدقيق التلقائي في الخلفية مؤقتًا لهذا المستند الكبير. استخدم مراجعة › تدقيق المستند عندما تكون جاهزًا.',
              ),
            );
          }
        case OpcPackageKind.sheet:
          final controller =
              incoming?.controller as SheetEditorController? ?? _sheet;
          await controller.loadBytesAsync(bytes, onProgress: onProgress);
          if (!mounted) return false;
          if (legacySheet) {
            writablePath = null;
            name = '${name.substring(0, name.length - 4)}.xlsx';
          }
        case OpcPackageKind.slide:
          final controller =
              incoming?.controller as SlideEditorController? ?? _slides;
          await controller.loadBytesAsync(bytes, onProgress: onProgress);
          if (!mounted) return false;
        case OpcPackageKind.unknown:
          break;
      }
      if (!mounted) return false;
      if (incoming case final session?) {
        incoming = null;
        _activateDocument(target, session);
      }
      setState(() => _openProgress = 1);
      _didOpenFile(
        picked,
        target,
        recentAccess,
        name: name,
        writablePath: writablePath,
        sourceIdentity: sourceIdentity,
      );
      return true;
    } catch (error) {
      if (mounted && started && _app != previousApp) _switchApp(previousApp);
      if (reportFailure && mounted) _toast(_openFailureMessage(error));
      return false;
    } finally {
      if (incoming != null) _disposeDocument(incoming);
      if (started) _stopOpenTicker();
      if (started && mounted) {
        final preview = _wordOpenPreview;
        setState(() {
          _wordOpenPreview = null;
          _opening = false;
          _openProgress = 0;
        });
        if (preview != null) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => preview.dispose(),
          );
        }
      }
    }
  }

  bool _activateOpenDocument(SuiteApp app, String? sourceIdentity) {
    for (final session in _openDocuments[app]!) {
      if (!session.matchesPath(sourceIdentity)) continue;
      if (_app != app) _switchApp(app);
      _activateDocument(app, session);
      return true;
    }
    return false;
  }

  static bool _isUnsaved(StudioDocumentSession<Object> session) =>
      !session.isClosed &&
      (session.needsSave ||
          switch (session.controller) {
            final OfficeController controller => controller.isDirty,
            final PdfEditorController controller => controller.isDirty,
            _ => false,
          });

  static void _disposeDocument(StudioDocumentSession<Object> session) =>
      (session.controller as ChangeNotifier?)?.dispose();

  /// Whether the next document may take the active slot of [app]: nothing is
  /// open there, or only starter content that was never edited.
  bool _canReplaceDocument(SuiteApp app, {bool keepBlank = false}) {
    final session = _session(app);
    if (session.isClosed) return true;
    final starter =
        session.origin == StudioDocumentOrigin.sample ||
        !keepBlank && session.origin == StudioDocumentOrigin.blank;
    return starter && !_isUnsaved(session);
  }

  StudioDocumentSession<Object> _newSession(SuiteApp app) => switch (app) {
    SuiteApp.word => StudioDocumentSession<WordEditorController>(
      _untitledNameFor(app),
    )..controller = _createWord(),
    SuiteApp.excel => StudioDocumentSession<SheetEditorController>(
      _untitledNameFor(app),
    )..controller = _createSheet(SmlWorkbook()),
    SuiteApp.powerpoint => StudioDocumentSession<SlideEditorController>(
      _untitledNameFor(app),
    )..controller = _createSlides(PmlPresentation()),
    SuiteApp.pdf => StudioDocumentSession<PdfEditorController>(
      _untitledNameFor(app),
    )..controller = _createPdf(),
  };

  void _replaceWithBlank(SuiteApp app) {
    final session = _session(app);
    var number = 1;
    while (_openDocuments[app]!.any(
      (other) =>
          !identical(other, session) &&
          other.name == _untitledNameFor(app, number),
    )) {
      number++;
    }
    session.replace(
      _untitledNameFor(app, number),
      origin: StudioDocumentOrigin.blank,
    );
  }

  static String _untitledNameFor(SuiteApp app, [int number = 1]) =>
      switch (app) {
        SuiteApp.word => 'Document$number.docx',
        SuiteApp.excel => 'Book$number.xlsx',
        SuiteApp.powerpoint => 'Presentation$number.pptx',
        SuiteApp.pdf => number == 1 ? 'Document.pdf' : 'Document$number.pdf',
      };

  bool get _canSwitchDocument =>
      _fileActionsAvailable &&
      !_closingFile &&
      !(_app == SuiteApp.powerpoint && _slides.isPresenting);

  void _cycleDocument(int step) {
    final open = _openDocuments[_app]!;
    if (!_canSwitchDocument || open.length < 2) return;
    _activateDocument(
      _app,
      open[(open.indexOf(_activeSession) + step) % open.length],
    );
  }

  Widget _documentTabs(bool dark) {
    final app = _app;
    final open = _openDocuments[app]!;
    void withOpen(
      Object id,
      void Function(StudioDocumentSession<Object> session) action,
    ) {
      if (!_canSwitchDocument || _app != app) return;
      for (final session in List.of(open)) {
        if (identical(session, id)) action(session);
      }
    }

    return StudioDocumentTabs(
      tabs: [
        for (final session in open)
          (
            id: session,
            name: session.name,
            path: session.writablePath,
            unsaved: _isUnsaved(session),
          ),
      ],
      activeId: _activeSession,
      accent: _accent,
      dark: dark,
      closeLabel: _t('Close', 'Schließen', 'إغلاق'),
      unsavedLabel: _t(
        'Unsaved changes',
        'Ungespeicherte Änderungen',
        'تغييرات غير محفوظة',
      ),
      onSelect: _opening || _isSaving
          ? null
          : (id) => withOpen(id, (session) => _activateDocument(app, session)),
      onClose: _opening || _isSaving
          ? null
          : (id) =>
                withOpen(id, (session) => unawaited(_closeDocument(session))),
    );
  }

  /// Closing a background tab shows it for the save question, then returns.
  Future<void> _closeDocument(StudioDocumentSession<Object> session) async {
    final app = _app;
    final previous = _activeSession;
    _activateDocument(app, session);
    await _closeActiveFile();
    if (mounted &&
        _app == app &&
        session.isClosed &&
        _openDocuments[app]!.contains(previous)) {
      _activateDocument(app, previous);
    }
  }

  /// Makes [session] the document of [app], adding it after the current tab
  /// when it is new. Each controller keeps its own caret, selection, scroll
  /// position, zoom and undo history.
  void _activateDocument(SuiteApp app, StudioDocumentSession<Object> session) {
    final current = _session(app);
    if (identical(current, session)) return;
    if (app == _app && _findOpen) _closeFind();
    _dismissCommentContext();
    _dismissPdfNavigationMenu();
    _zoteroHostGeneration++;
    switch (app) {
      case SuiteApp.word:
        _word.commitPendingEdits();
        _word
          ..removeListener(_rebuildWord)
          ..proofing.removeListener(_rebuildWordProofing);
        _wordChromeTimer?.cancel();
        _wordChromeTimer = null;
        _lastWordChromeKey = null;
        _wordFooterTimer?.cancel();
      case SuiteApp.excel:
        // An unfinished cell entry stays in its own controller, as it does
        // when switching to another editor.
        _sheetController?.removeListener(_rebuild);
      case SuiteApp.powerpoint:
        _slidesController?.removeListener(_rebuild);
        _notesSlideIndex = -1;
      case SuiteApp.pdf:
        _pdfController?.removeListener(_rebuildPdfChrome);
        _lastPdfChromeKey = null;
        _pdfFind.clear();
    }
    setState(() {
      final open = _openDocuments[app]!;
      if (!open.contains(session)) {
        open.insert(open.indexOf(current) + 1, session);
      }
      switch (app) {
        case SuiteApp.word:
          _wordSession = session as StudioDocumentSession<WordEditorController>;
          _word.addListener(_rebuildWord);
          _wordProofing = _word.proofing..addListener(_rebuildWordProofing);
          _wordStatusChanges = Listenable.merge([_word, _wordViewportPage]);
          _wordPointerScale = _word.viewport.scale;
          _wordViewportPage.value = _word.visiblePageIndex;
          _printPreview = false;
        case SuiteApp.excel:
          _sheetSession =
              session as StudioDocumentSession<SheetEditorController>;
          _sheetController?.addListener(_rebuild);
        case SuiteApp.powerpoint:
          _slideSession =
              session as StudioDocumentSession<SlideEditorController>;
          _slidesController?.addListener(_rebuild);
        case SuiteApp.pdf:
          _pdfSession = session as StudioDocumentSession<PdfEditorController>;
          _pdfController?.addListener(_rebuildPdfChrome);
          _pdfViewportPage.value = _pdfController?.pageIndex ?? 0;
      }
      _clearPasteOptions();
    });
    if (app == SuiteApp.word) {
      _word.proofing.configure(_wordProofingService(_word));
      _syncLanguageId();
      _spacyGrammarEpoch++;
      _spacyGrammarKey = null;
      _word.proofing.configureManual(null);
      unawaited(_syncSpacyGrammar());
    }
    if (app != _app) return;
    unawaited(StudioWindow.setTitle('$_chromeTitle — CrispOffice'));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _app != app ||
          _productivityActive ||
          !identical(session, _session(app))) {
        return;
      }
      switch (app) {
        case SuiteApp.word:
          _wordFocus.requestFocus();
        case SuiteApp.excel:
          _sheetFocus.requestFocus();
        case SuiteApp.powerpoint:
          _slideFocus.requestFocus();
        case SuiteApp.pdf:
          break;
      }
    });
  }

  Future<StudioDocumentRecovery> _documentRecovery() async {
    final injected = widget.documentRecovery;
    if (injected != null) return injected;
    final support = await getApplicationSupportDirectory();
    return StudioDocumentRecovery(
      Directory(
        '${support.path}${Platform.pathSeparator}CrispOffice'
        '${Platform.pathSeparator}DocumentRecovery',
      ),
    );
  }

  Future<void> _createWordRecoveryCopy() async {
    if (!_fileActionsAvailable || !_hasActiveFile || _app != SuiteApp.word) {
      return;
    }
    final session = _wordSession;
    final id = session.documentId;
    final word = _word;
    setState(() {
      _saveDisplayName = session.name;
      _savePhase = _SavePhase.saving;
    });
    try {
      final recovery = await _documentRecovery();
      if (!mounted || !session.owns(id)) return;
      final bytes = await word.saveBytesAsync();
      if (!mounted || !session.owns(id)) return;
      final copy = await recovery.write(
        session.name,
        bytes,
        id: _wordRecoveryIds[id],
      );
      _wordRecoveryIds[id] = copy;
      if (mounted) {
        _toast(
          _t(
            'Recovery copy created.',
            'Wiederherstellungskopie erstellt.',
            'تم إنشاء نسخة الاسترداد.',
          ),
        );
      }
    } on Object {
      if (mounted) _showRecoveryFailure();
    } finally {
      if (mounted) {
        setState(() {
          _savePhase = _SavePhase.idle;
          _saveDisplayName = null;
        });
      }
    }
  }

  Future<void> _showWordRecoveryCopies() async {
    if (!_fileActionsAvailable || _app != SuiteApp.word) return;
    try {
      final recovery = await _documentRecovery();
      final copies = await recovery.list();
      if (!mounted || !_fileActionsAvailable || _app != SuiteApp.word) return;
      final selected = await showDialog<({StudioRecoveryCopy copy, bool delete})>(
        context: _themedContext,
        builder: (context) => AlertDialog(
          title: Text(
            _t('Recovery Copies', 'Wiederherstellungskopien', 'نسخ الاسترداد'),
          ),
          content: SizedBox(
            width: 420,
            height: copies.isEmpty ? null : 280,
            child: copies.isEmpty
                ? Text(
                    _t(
                      'No recovery copies',
                      'Keine Wiederherstellungskopien',
                      'لا توجد نسخ استرداد',
                    ),
                  )
                : ListView(
                    children: [
                      for (final copy in copies)
                        ListTile(
                          title: Text(copy.name),
                          subtitle: Text(
                            '${MaterialLocalizations.of(context).formatCompactDate(copy.modified.toLocal())} '
                            '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(copy.modified.toLocal()))}',
                          ),
                          onTap: () => Navigator.pop(context, (
                            copy: copy,
                            delete: false,
                          )),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: _t(
                              'Delete Recovery Copy',
                              'Wiederherstellungskopie löschen',
                              'حذف نسخة الاسترداد',
                            ),
                            onPressed: () => Navigator.pop(context, (
                              copy: copy,
                              delete: true,
                            )),
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_strings.close),
            ),
          ],
        ),
      );
      if (selected == null ||
          !mounted ||
          !_fileActionsAvailable ||
          _app != SuiteApp.word) {
        return;
      }
      if (selected.delete) {
        final confirmed = await showDialog<bool>(
          context: _themedContext,
          builder: (context) => AlertDialog(
            title: Text(
              _t(
                'Delete this recovery copy?',
                'Diese Wiederherstellungskopie löschen?',
                'حذف نسخة الاسترداد هذه؟',
              ),
            ),
            content: Text(selected.copy.name),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('Delete', 'Löschen', 'حذف')),
              ),
            ],
          ),
        );
        if (confirmed == true) await recovery.delete(selected.copy);
        return;
      }
      final bytes = await recovery.read(selected.copy);
      if (!mounted || !_fileActionsAvailable || _app != SuiteApp.word) return;
      final opened = await _openPickedFile(
        PickedOfficeFile(
          bytes: bytes,
          name: selected.copy.name,
          kind: OpcPackageKind.word,
        ),
        reportFailure: false,
      );
      if (!mounted) return;
      if (opened) {
        _wordSession.needsSave = true;
        setState(() {});
      } else {
        _showRecoveryFailure();
      }
    } on Object {
      if (mounted) _showRecoveryFailure();
    }
  }

  void _showRecoveryFailure() => _toast(
    _t(
      'Could not access the recovery copy.',
      'Auf die Wiederherstellungskopie konnte nicht zugegriffen werden.',
      'تعذر الوصول إلى نسخة الاسترداد.',
    ),
  );

  Future<bool> _openStudioPdf(
    PickedOfficeFile picked,
    StudioRecentAccess? recentAccess,
    String? sourceIdentity,
  ) async {
    final previous = _app;
    var started = false;
    var opened = false;
    var incoming = _canReplaceDocument(SuiteApp.pdf)
        ? null
        : _newSession(SuiteApp.pdf);
    final pdf = incoming?.controller as PdfEditorController? ?? _pdf;
    try {
      final name = _nameFromPicked(picked);
      started = true;
      setState(() {
        _opening = true;
        _openHeavy = false;
        _openName = name;
        _openStage = 'archive';
      });
      final bytes = await StudioFiles.ensureBytes(picked);
      if (!mounted) return false;
      try {
        await pdf.loadBytesAsync(bytes);
      } on PdfOpenException catch (error) {
        if (!_isPdfPasswordError(error) || !mounted) rethrow;
        final unlocked = await showStudioPdfPassword(
          _themedContext,
          name: name,
          t: _t,
          unlock: (password) async {
            try {
              await pdf.loadBytesAsync(bytes, password: password);
              return true;
            } on PdfOpenException catch (error) {
              if (_isPdfPasswordError(error)) return false;
              throw FormatException(_openFailureMessage(error));
            } on Object catch (error) {
              throw FormatException(_openFailureMessage(error));
            }
          },
        );
        if (!unlocked) return true;
      }
      if (!mounted) return false;
      if (_app != SuiteApp.pdf) _switchApp(SuiteApp.pdf);
      if (incoming case final session?) {
        incoming = null;
        _activateDocument(SuiteApp.pdf, session);
      }
      _didOpenFile(
        picked,
        SuiteApp.pdf,
        recentAccess,
        name: name,
        writablePath: picked.path,
        sourceIdentity: sourceIdentity,
      );
      opened = true;
      return true;
    } finally {
      if (incoming != null) _disposeDocument(incoming);
      if (mounted &&
          !opened &&
          previous != SuiteApp.pdf &&
          _app == SuiteApp.pdf) {
        _switchApp(previous);
      }
      if (started && mounted) setState(() => _opening = false);
    }
  }

  bool _isPdfPasswordError(PdfOpenException error) =>
      error.error == PdfOpenError.wrongPassword ||
      error.error == PdfOpenError.encrypted;

  String _openFailureMessage(Object error) {
    final Object root = error is StateError ? error.message : error;
    final PdfOpenError? kind = root is PdfOpenException
        ? root.error
        : _pdfOpenErrorFromText('$error');
    if (kind != null) {
      return switch (kind) {
        PdfOpenError.encrypted || PdfOpenError.wrongPassword => _t(
          'This PDF is password-protected.',
          'Diese PDF-Datei ist mit einem Passwort geschützt.',
          'الملف محمي بكلمة مرور.',
        ),
        PdfOpenError.unsupportedFilter => _t(
          'This PDF uses a stream filter that is not decoded yet.',
          'Diese PDF-Datei nutzt eine Komprimierung, die noch nicht unterstützt wird.',
          'المحرّك لا يفكّ هذا النوع من ضغط مجاري PDF بعد.',
        ),
        PdfOpenError.unsupportedHandler => _t(
          'This PDF uses an unsupported security handler.',
          'Diese PDF-Datei nutzt eine nicht unterstützte Verschlüsselung.',
          'معالج حماية PDF غير مدعوم.',
        ),
        PdfOpenError.limit => _t(
          'The file exceeds the safety limit.',
          'Die Datei überschreitet die Sicherheitsgrenze.',
          'الملف أكبر من حد الأمان.',
        ),
        PdfOpenError.badHeader || PdfOpenError.badXref => _t(
          'The PDF is damaged or its cross-reference table is invalid.',
          'Die PDF-Datei ist beschädigt oder ihre Querverweistabelle ist ungültig.',
          'ملف PDF تالف أو جدول الإسناد غير صالح.',
        ),
      };
    }
    if ('$error'.contains('ZipDeflate') || '$error'.contains('Flate')) {
      return _t(
        'Could not inflate a stream inside the PDF.',
        'Ein Teil der PDF-Datei konnte nicht entpackt werden.',
        'تعذر فك ضغط مجرى في ملف PDF.',
      );
    }
    return _t(
      'Could not open the file. The archive may be damaged or use an unsupported compression stream.',
      'Die Datei konnte nicht geöffnet werden. Sie ist möglicherweise beschädigt oder nutzt eine nicht unterstützte Komprimierung.',
      'تعذر فتح الملف. قد يكون الأرشيف تالفاً أو مضغوطاً بطريقة غير مدعومة بعد.',
    );
  }

  PdfOpenError? _pdfOpenErrorFromText(String text) {
    for (final PdfOpenError value in PdfOpenError.values) {
      if (text.contains('PdfOpenException.$value') ||
          text.contains('PdfOpenError.$value')) {
        return value;
      }
    }
    return null;
  }

  bool _pickedFileIsHeavy(PickedOfficeFile picked) {
    if (OfficeIsolateOpen.isHeavyBytes(picked.bytes)) {
      return true;
    }
    final String? path = picked.path;
    if (path == null || kIsWeb) {
      return false;
    }
    try {
      return File(path).lengthSync() >= OfficeSaveCost.isolateThresholdBytes;
    } on FileSystemException {
      return false;
    }
  }

  void _startOpenTicker() {
    _openTicker?.cancel();
    _openTicker = Timer.periodic(const Duration(milliseconds: 90), (_) {
      if (!mounted || !_opening) {
        return;
      }
      setState(() {
        // Heavy opens receive real layout progress from the worker isolate.
        // Never invent a percentage while the engine is still working.
        if (_openHeavy) return;
        const double cap = 0.90;
        if (_openProgress < cap) _openProgress += 0.016;
      });
    });
  }

  void _stopOpenTicker() {
    _openTicker?.cancel();
    _openTicker = null;
  }

  String get _openStatusLabel {
    final int percent = (_openProgress * 100).round().clamp(0, 100);
    final String name = _openName;
    final String action = name.isEmpty
        ? (_t('Opening', StudioStrings.de('Opening'), 'جاري الفتح'))
        : (_t('Opening $name', '$name wird geöffnet', 'جاري فتح $name'));
    final String stage =
        _openDetail ??
        switch (_openStage) {
          'archive' => _t('archive', StudioStrings.de('archive'), 'الأرشيف'),
          'document' => _t('document', StudioStrings.de('document'), 'المستند'),
          'layout' => _t('layout', StudioStrings.de('layout'), 'التخطيط'),
          'formulas' => _t('formulas', StudioStrings.de('formulas'), 'الصيغ'),
          'apply' => _t('display', StudioStrings.de('display'), 'العرض'),
          'convert' => _t('convert', StudioStrings.de('convert'), 'التحويل'),
          _ => _openStage,
        };
    final String heavy = _openHeavy
        ? (_t(
            ' · large file',
            StudioStrings.de(' · large file'),
            ' · ملف كبير',
          ))
        : '';
    return '$action$heavy · $stage · $percent%';
  }

  bool get _isSaving => _savePhase != _SavePhase.idle;

  String? get _activePath => _activeSession.writablePath;

  String get _defaultSaveName {
    final String name = _activeName.trim();
    if (name.isNotEmpty) {
      return name;
    }
    return _untitledName;
  }

  OpcPackageKind get _activeKind => switch (_app) {
    SuiteApp.word => OpcPackageKind.word,
    SuiteApp.excel => OpcPackageKind.sheet,
    SuiteApp.powerpoint => OpcPackageKind.slide,
    SuiteApp.pdf => OpcPackageKind.unknown,
  };

  bool _documentSaveIsHeavy(SuiteApp app) => switch (app) {
    SuiteApp.word => OfficeSaveCost.isHeavyWord(_word.document),
    SuiteApp.excel => OfficeSaveCost.isHeavyWorkbook(_sheet.workbook),
    SuiteApp.powerpoint => OfficeSaveCost.isHeavyPresentation(
      _slides.presentation,
    ),
    SuiteApp.pdf => false,
  };

  String get _saveStatusLabel {
    if (_savePhase == _SavePhase.picking) {
      return _t(
        'Choose save location',
        StudioStrings.de('Choose save location'),
        'اختر مكان الحفظ',
      );
    }
    final int percent = (_saveProgress * 100).round();
    final String name = _saveDisplayName ?? '';
    final String action = name.isEmpty
        ? (_t('Saving', StudioStrings.de('Saving'), 'جاري الحفظ'))
        : _t('Saving $name', '„$name“ wird gespeichert', 'جاري حفظ $name');
    final String heavy = _saveHeavy
        ? (_t(
            ' · large file',
            StudioStrings.de(' · large file'),
            ' · ملف كبير',
          ))
        : '';
    return '$action$heavy · $percent%';
  }

  void _startSaveTicker() {
    _saveTicker?.cancel();
    _saveTicker = Timer.periodic(const Duration(milliseconds: 90), (_) {
      if (!mounted || _savePhase != _SavePhase.saving) {
        return;
      }
      setState(() {
        final double cap = _saveHeavy ? 0.78 : 0.88;
        final double step = _saveHeavy ? 0.006 : 0.018;
        if (_saveProgress < cap) {
          _saveProgress += step;
        }
      });
    });
  }

  void _stopSaveTicker() {
    _saveTicker?.cancel();
    _saveTicker = null;
  }

  Future<bool> _saveFile({
    bool saveAs = false,
    bool fromPdfTools = false,
  }) async {
    final canSave = fromPdfTools
        ? _app == SuiteApp.pdf && _fileActionIdle
        : _fileActionsAvailable;
    if (!canSave || !_hasActiveFile) return false;
    if (_app == SuiteApp.pdf && _pdf.file?.redactions.isNotEmpty == true) {
      _toast(
        _t(
          'Use Redact PDF to export the pending removals.',
          'Exportieren Sie die ausstehenden Schwärzungen über „PDF schwärzen“.',
          'استخدم «تنقيح PDF» لتصدير عمليات الإزالة المعلّقة.',
        ),
      );
      return false;
    }
    final SuiteApp savedApp = _app;
    final savedSession = _activeSession;
    final documentId = savedSession.documentId;
    final OfficeController? controller = savedApp == SuiteApp.pdf
        ? null
        : _active;
    final String name = _defaultSaveName;
    final String? existingPath = saveAs ? null : _activePath;
    final OpcPackageKind kind = _activeKind;
    setState(() {
      _saveDisplayName = name;
      _savePhase = _SavePhase.picking;
    });
    try {
      controller?.commitPendingEdits();
      final saveIsHeavy = _documentSaveIsHeavy(savedApp);
      final int revision = controller?.contentRevision ?? _pdf.contentRevision;
      final WmlDocument? word = savedApp == SuiteApp.word
          ? _word.document
          : null;
      final SmlWorkbook? workbook = savedApp == SuiteApp.excel
          ? _sheet.workbook
          : null;
      final PmlPresentation? presentation = savedApp == SuiteApp.powerpoint
          ? _slides.presentation
          : null;
      final PdfFile? pdfFile = savedApp == SuiteApp.pdf ? _pdf.file : null;
      bool sameDocument() =>
          savedSession.owns(documentId) &&
          switch (savedApp) {
            SuiteApp.word => identical(word, _word.document),
            SuiteApp.excel => identical(workbook, _sheet.workbook),
            SuiteApp.powerpoint => identical(
              presentation,
              _slides.presentation,
            ),
            SuiteApp.pdf => identical(pdfFile, _pdf.file),
          };
      bool markCleanIfUnchanged() {
        if (!sameDocument()) return false;
        final currentRevision =
            controller?.contentRevision ?? _pdf.contentRevision;
        if (currentRevision != revision) return false;
        savedSession.needsSave = false;
        controller != null ? controller.markClean() : _pdf.markClean();
        return true;
      }

      final editedPdf = pdfFile != null && _pdf.isDirty ? pdfFile : null;
      final Uint8List? pdfBytes = savedApp == SuiteApp.pdf
          ? await _pdf.saveBytesAsync()
          : null;
      if (!mounted) return false;

      if (kIsWeb) {
        setState(() {
          _saveHeavy = saveIsHeavy;
          _savePhase = _SavePhase.saving;
          _saveProgress = 0.04;
        });
        _startSaveTicker();
        await WidgetsBinding.instance.endOfFrame;
        final Uint8List bytes = pdfBytes ?? await controller!.saveBytesAsync();
        if (!mounted) return false;
        final bool saved = await StudioFiles.save(bytes: bytes, fileName: name);
        if (saved && mounted) markCleanIfUnchanged();
        if (saved && editedPdf != null) _reportPdfStandardsAfterSave(editedPdf);
        return saved;
      }

      String? path = existingPath;
      if (path == null) {
        setState(() => _savePhase = _SavePhase.picking);
        path = await StudioFiles.pickSavePath(fileName: name);
        if (path == null || !mounted) return false;
        path = StudioFiles.withExtension(path, name);
      }
      final sourceIdentity = await StudioDocumentSession.resolvePath(path);
      if (!mounted || !sameDocument()) return false;
      if (_openDocuments[savedApp]!.any(
        (session) =>
            !identical(session, savedSession) &&
            session.matchesPath(sourceIdentity),
      )) {
        _toast(
          _t(
            'That file is already open in another document.',
            'Diese Datei ist bereits in einem anderen Dokument geöffnet.',
            'هذا الملف مفتوح بالفعل في مستند آخر.',
          ),
        );
        return false;
      }
      setState(() {
        _saveHeavy = saveIsHeavy;
        _savePhase = _SavePhase.saving;
        _saveProgress = 0.04;
      });
      _startSaveTicker();
      await WidgetsBinding.instance.endOfFrame;
      if (pdfBytes != null) {
        await File(path).writeAsBytes(pdfBytes, flush: true);
      } else {
        await StudioFiles.saveOfficeToPath(
          path: path,
          kind: kind,
          word: word,
          workbook: workbook,
          presentation: presentation,
        );
      }
      if (!mounted) return false;
      if (sameDocument()) {
        savedSession.recordSave(
          path,
          name: StudioFiles.nameOf(path),
          sourceIdentity: sourceIdentity,
        );
      }
      final unchanged = markCleanIfUnchanged();
      if (editedPdf != null) _reportPdfStandardsAfterSave(editedPdf);
      setState(() => _saveProgress = 1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      return unchanged;
    } catch (error) {
      if (mounted) {
        _toast(
          _t(
            'Could not save the file.',
            StudioStrings.de('Could not save the file.'),
            'تعذر حفظ الملف.',
          ),
        );
      }
      return false;
    } finally {
      _stopSaveTicker();
      if (mounted) {
        setState(() {
          _savePhase = _SavePhase.idle;
          _saveHeavy = false;
          _saveProgress = 0;
          _saveDisplayName = null;
        });
      }
    }
  }

  void _reportPdfStandardsAfterSave(PdfFile file) {
    if (!mounted) return;
    final PdfConformanceInspection standards;
    try {
      standards = PdfConformanceInspection.inspect(file);
    } on Object {
      return;
    }
    if (standards.hasPdfAIdentification || standards.hasPdfUaIdentification) {
      _toast(
        _t(
          'PDF saved. Its declared standard needs validation after editing.',
          'PDF gespeichert. Der deklarierte Standard muss nach der Bearbeitung validiert werden.',
          'تم حفظ ملف PDF. يتطلب المعيار المعلن تحققًا بعد التحرير.',
        ),
      );
    }
  }

  bool get _canExportOdt =>
      _app == SuiteApp.word &&
      _hasActiveFile &&
      _fileActionsAvailable &&
      !_zoteroOpen;

  Future<void> _exportOdt({bool editableZotero = false}) async {
    if (!_canExportOdt) return;
    final document = _word.document;
    final fileName = StudioFiles.odtExportName(_wordName);
    setState(() => _savePhase = _SavePhase.saving);
    try {
      // The worker receives a detached snapshot. Edits made while the file
      // picker is open remain dirty in the active DOCX document.
      final bytes = await compute(
        editableZotero
            ? OdtDocumentWriter.writeEditableZoteroBytes
            : OdtDocumentWriter.writeBytes,
        document,
        debugLabel: editableZotero ? 'Export Zotero ODT' : 'Export ODT',
      );
      if (!mounted) return;
      final exported = await StudioFiles.save(
        bytes: bytes,
        fileName: fileName,
        ensureExtension: true,
        onStage: (stage) {
          if (!mounted) return;
          setState(() {
            _savePhase = stage == StudioSaveStage.picking
                ? _SavePhase.picking
                : _SavePhase.saving;
          });
        },
      );
      if (exported && mounted) {
        _toast(
          editableZotero
              ? _t(
                  'Exported ODT with Zotero fields.',
                  'ODT mit Zotero-Feldern exportiert.',
                  'تم تصدير ODT مع حقول Zotero.',
                )
              : _t('Exported ODT.', 'ODT exportiert.', 'تم تصدير ODT.'),
        );
      }
    } catch (error) {
      if (mounted) {
        final message = editableZotero
            ? _t(
                'Could not export Zotero ODT.',
                'Zotero-ODT konnte nicht exportiert werden.',
                'تعذر تصدير ODT مع بيانات Zotero.',
              )
            : _t(
                'Could not export ODT.',
                'ODT konnte nicht exportiert werden.',
                'تعذر تصدير ODT.',
              );
        final detail = error is FormatException
            ? error.message
            : error is UnsupportedError
            ? error.message
            : null;
        _toast(detail == null ? message : '$message $detail');
      }
    } finally {
      if (mounted) setState(() => _savePhase = _SavePhase.idle);
    }
  }

  bool _sharing = false;

  bool get _canShareFile =>
      _fileActionsAvailable &&
      _hasActiveFile &&
      (_app != SuiteApp.pdf || _pdf.file?.redactions.isEmpty == true);

  Future<void> _shareFile() async {
    if (!_canShareFile) return;
    final app = _app;
    final leaf = _defaultSaveName.split(RegExp(r'[/\\]')).last;
    final name = leaf.isEmpty || leaf == '.' || leaf == '..'
        ? _untitledName
        : leaf;
    final sourcePath = _activePath;
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    setState(() => _sharing = true);
    try {
      final bytes = app == SuiteApp.pdf
          ? await _pdf.saveBytesAsync()
          : await _active.saveBytesAsync();
      if (!mounted ||
          _app != app ||
          !(ModalRoute.isCurrentOf(context) ?? true)) {
        return;
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
        await StudioFiles.save(
          bytes: bytes,
          fileName: name,
          dialogTitle: _t(
            'Save a copy to share',
            'Kopie zum Teilen speichern',
            'حفظ نسخة للمشاركة',
          ),
          ensureExtension: true,
          sourcePath: sourcePath,
        );
      } else {
        await SharePlus.instance.share(
          ShareParams(
            subject: name,
            files: [XFile.fromData(bytes, name: name)],
            fileNameOverrides: [name],
            sharePositionOrigin: origin,
          ),
        );
      }
    } on Object {
      if (mounted) {
        _toast(
          _t(
            'Could not share the file.',
            'Die Datei konnte nicht geteilt werden.',
            'تعذّرت مشاركة الملف.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _exportPdf() => _showPrintOutput(printing: false);

  Future<void> _printFile() => _showPrintOutput(printing: true);

  bool get _canPrintActive =>
      _app != SuiteApp.pdf || _pdf.file?.printQuality != PdfPrintQuality.denied;

  bool _printOutputOpen = false;

  Future<void> _showPrintOutput({required bool printing}) async {
    if (_printOutputOpen || !_fileActionsAvailable || !_hasActiveFile) return;
    _printOutputOpen = true;
    try {
      final app = _app;
      final title = _activeName;
      final pdf = app == SuiteApp.pdf ? _pdf.file : null;
      if (!printing && pdf?.encrypted == true) {
        _toast(
          _t(
            'Use Save As to keep the PDF encrypted.',
            'Verwenden Sie „Speichern unter“, um die PDF-Verschlüsselung zu behalten.',
            'استخدم «حفظ باسم» للاحتفاظ بتشفير ملف PDF.',
          ),
        );
        return;
      }
      if (printing && pdf?.printQuality == PdfPrintQuality.denied) {
        _toast(
          _t(
            'This PDF does not allow printing.',
            'Diese PDF-Datei erlaubt keinen Druck.',
            'لا يسمح ملف PDF هذا بالطباعة.',
          ),
        );
        return;
      }
      if (app != SuiteApp.pdf) _active.commitPendingEdits();
      final Object document = switch (app) {
        SuiteApp.word => _word.document,
        SuiteApp.excel => _sheet.workbook,
        SuiteApp.powerpoint => _slides.presentation,
        SuiteApp.pdf =>
          pdf?.encrypted == true
              ? pdf!.originalBytes
              : await _pdf.saveBytesAsync(),
      };
      if (!mounted) return;
      final source = StudioPrintSource(
        document: document,
        fonts: _printFonts(),
        title: title,
        activeSheet: _sheet.activeSheetIndex + 1,
        openPdf: pdf?.encrypted == true ? pdf : null,
      );
      final output = await showDialog<StudioPrintResult>(
        context: context,
        builder: (context) => StudioPrintDialog(
          source: source,
          printing: printing,
          prepareRestrictedPrint:
              printing && pdf?.printQuality == PdfPrintQuality.lowResolution
              ? studioPrepareRestrictedPdfPrint
              : null,
          t: _t,
        ),
      );
      if (output == null || !mounted) return;
      if (printing && app == SuiteApp.word && !kIsWeb && Platform.isMacOS) {
        await const MethodChannel(
          'com.crispoffice/document_print',
        ).invokeMethod<bool>('printPdf', {'pdf': output.bytes, 'name': title});
      } else if (printing) {
        await Printing.layoutPdf(
          onLayout: (_) => output.bytes,
          name: title,
          format: print_pdf.PdfPageFormat(output.width, output.height),
          dynamicLayout: false,
        );
      } else {
        final dot = title.lastIndexOf('.');
        final stem = dot > 0 ? title.substring(0, dot) : title;
        await StudioFiles.save(
          bytes: output.bytes,
          fileName: '$stem.pdf',
          ensureExtension: true,
        );
      }
    } on Object {
      if (!mounted) return;
      _toast(
        printing
            ? _t(
                'Could not print.',
                'Drucken fehlgeschlagen.',
                'تعذرت الطباعة.',
              )
            : _t(
                'Could not export PDF.',
                'PDF konnte nicht exportiert werden.',
                'تعذر تصدير PDF.',
              ),
      );
    } finally {
      _printOutputOpen = false;
    }
  }

  OfficeFontSet _printFonts() => switch (_app) {
    SuiteApp.word => StudioFiles.exportFontSetForWord(
      _word.document,
      themeFamily: _officeTheme.fontFamily,
    ),
    SuiteApp.excel => StudioFiles.exportFontSetForWorkbook(_sheet.workbook),
    SuiteApp.powerpoint => StudioFiles.exportFontSetCovering(<String>[
      for (final PmlSlide slide in _slides.presentation.slides) ...<String>[
        slide.notes,
        for (final PmlShape shape in slide.shapes) ...<String>[
          _slides.presentation.resolveText(shape, slide),
          if (shape.visual != null) shape.visual!.title,
          if (shape.visual != null)
            for (final ChartPoint point in shape.visual!.points) point.label,
        ],
      ],
    ]),
    SuiteApp.pdf => const OfficeFontSet(),
  };

  void _refreshPivots() {
    _sheet.lastValidationError = null;
    if (_sheet.refreshPivots()) return;
    if (_sheet.lastValidationError case final message?) {
      _toast(studioSheetProblem(_language, message));
    }
  }

  void _bindHostActions(OfficeController controller) {
    controller.onPrintRequested = _printFile;
    controller.onShortcutKeyEvent = (event) =>
        _dispatchConfiguredShortcut(event, document: controller) !=
        KeyEventResult.ignored;
    if (controller is SheetEditorController) {
      controller.onInputProblem = (message, {required refused}) {
        if (!mounted || !identical(controller, _sheetController)) return;
        // Typing on in a protected cell would pile them up.
        ScaffoldMessenger.of(context).clearSnackBars();
        _toast(studioSheetProblem(_language, message));
      };
    }
    if (controller is WordEditorController) {
      // Harper remains local and initializes only for an English request.
      // Missing optional native/web artifacts are reported in the review UI.
      controller.proofing.configure(_wordProofingService(controller));
      controller.onManageProofingDownloads = () => _showLanguageDownloads();
      controller.onProofingLanguageChanged = (language) {
        if (!mounted || !identical(controller, _word)) return;
        _pendingDownloadLanguages.add(language);
        if (_languageDownloadsScheduled) return;
        _languageDownloadsScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _languageDownloadsScheduled = false;
          if (!mounted || !identical(controller, _word)) {
            _pendingDownloadLanguages.clear();
            return;
          }
          final languages = Set<String>.of(_pendingDownloadLanguages);
          _pendingDownloadLanguages.clear();
          unawaited(_showLanguageDownloads(languages: languages));
        });
      };

      // Set the Studio session's initial preference once. Rebuilding the editor
      // or returning from another app must preserve a later user opt-out.
      controller.proofing.enabled = true;
    }
    controller.onFindRequested = () {
      if (!mounted) {
        return;
      }
      setState(() {
        _findOpen = true;
        _findReplace = false;
      });
    };
    controller.onReplaceRequested = () {
      if (!mounted) {
        return;
      }
      setState(() {
        _findOpen = true;
        _findReplace = true;
      });
    };
    controller.onSpellCheckRequested = _showSpelling;
  }

  void _openFind() {
    if (_app == SuiteApp.pdf) {
      setState(() => _findOpen = true);
      return;
    }
    _active.requestFind();
  }

  void _openReplace() => _active.requestReplace();

  void _closeFind() {
    _pdfFindDebounce?.cancel();
    if (_app == SuiteApp.pdf) {
      _pdf.find('');
    } else {
      _active.closeFind();
    }
    setState(() => _findOpen = false);
  }

  void _findNext() {
    if (!_findOpen) {
      _openFind();
      return;
    }
    if (_app == SuiteApp.pdf) {
      _pdfFindNext();
      return;
    }
    _navigateOffice(_active, _active.findNext);
    setState(() {});
  }

  void _findPrevious() {
    if (!_findOpen) {
      _openFind();
      return;
    }
    if (_app == SuiteApp.pdf) {
      _pdfFindPrevious();
      return;
    }
    _navigateOffice(_active, _active.findPrevious);
    setState(() {});
  }

  void _navigateOffice(OfficeController controller, VoidCallback operation) {
    try {
      operation();
    } on StateError catch (error) {
      if (controller is! SheetEditorController ||
          controller.lastValidationError != error.message) {
        rethrow;
      }
      _toastRejected(
        _t(
          'Correct the current cell before continuing.',
          'Korrigieren Sie zuerst die aktuelle Zelle.',
          'صحّح الخلية الحالية قبل المتابعة.',
        ),
      );
    }
  }

  void _workspaceEscape() {
    if (_commentContextMenu != null) {
      _dismissCommentContext();
      return;
    }
    if (_findOpen) {
      _closeFind();
      return;
    }
    if (_app == SuiteApp.word && _word.reviewPaneVisible) {
      _word.closeReviewPane();
      _wordFocus.requestFocus();
      return;
    }
    _slideShowEscape();
  }

  Future<void> _showSpelling() async {
    if (_app != SuiteApp.word) {
      _toast(
        _t(
          'Spelling is available in Writer',
          StudioStrings.de('Spelling is available in Writer'),
          'التدقيق للمستندات',
        ),
      );
      return;
    }
    if (_word.config.allowsMutation) _word.commitPendingEdits();
    _word.openReviewPane();
    try {
      // An explicit F7/ribbon check may use opted-in manual grammar providers;
      // ordinary editing remains on the lightweight background service.
      await _word.checkDocumentProofing();
    } catch (_) {
      _toast(
        _t(
          'The document check could not finish. Try again.',
          'Die Dokumentprüfung konnte nicht abgeschlossen werden. Versuchen Sie es erneut.',
          'تعذر إكمال تدقيق المستند. حاول مجددًا.',
        ),
      );
    }
  }

  /// Fresh provider instances for the Word session's ordinary service. The
  /// Arabic rules precede an installed Arabic dictionary so that, where both
  /// agree on a correction, the rule's specific message is the one shown.
  OfficeProofingService _wordProofingService(WordEditorController controller) {
    final vocabulary = controller.proofing.vocabulary;
    return OfficeProofingService(
      providers: [
        GermanSpellingProvider(vocabulary: vocabulary),
        GermanWritingRulesProvider(),
        _arabicWritingRules(studioArabicMorphHost.morphology),
        ...studioHunspellHost.createProviders(vocabulary),
        HarperProofingProvider(vocabulary: vocabulary),
      ],
    );
  }

  /// The Arabic rules with the shared analyzer: a loaded
  /// [ArabicMorphology] while the user's Camel Morph database is installed,
  /// otherwise [UnavailableArabicMorphology], so morphology-based rules stay
  /// silent.
  ArabicWritingRulesProvider _arabicWritingRules(ArabicMorphology morphology) =>
      ArabicWritingRulesProvider(
        morphology: morphology,
        grammarReading: studioArabicMorphHost.grammarReading,
      );

  String? _arabicMorphKey;

  /// Rebuilds the Word service when the morphology database is installed,
  /// loaded or removed, so the Arabic rules receive the current analyzer.
  void _syncArabicMorph() {
    final key = studioArabicMorphHost.configurationKey;
    if (key == _arabicMorphKey) return;
    final first = _arabicMorphKey == null && key.isEmpty;
    _arabicMorphKey = key;
    if (first || !mounted) return;
    _word.proofing.configure(_wordProofingService(_word));
  }

  /// Gives the Word session the bundled language detector once it loaded.
  void _syncLanguageId() {
    final detector = studioLanguageIdHost.detector;
    if (detector == null || !mounted) return;
    _word.proofing.configureLanguageDetection(detector);
  }

  String? _hunspellKey;

  /// Rebuilds the Word service when a dictionary is installed or removed.
  void _syncHunspell() {
    final key = studioHunspellHost.configurationKey;
    if (key == _hunspellKey) return;
    final first = _hunspellKey == null && key.isEmpty;
    _hunspellKey = key;
    if (first || !mounted) return;
    _word.proofing.configure(_wordProofingService(_word));
  }

  final Set<String> _pendingDownloadLanguages = <String>{};
  bool _languageDownloadsScheduled = false;
  Future<void> _showLanguageDownloads({
    Set<String> languages = const <String>{},
  }) async {
    final fontRevision = OfficeHostFonts.registrationRevision;
    await showStudioDownloadsManager(
      _themedContext,
      languages: languages,
      language: _language,
    );
    if (!mounted) return;
    if (OfficeHostFonts.registrationRevision != fontRevision) setState(() {});
    switch (_app) {
      case SuiteApp.word:
        _wordFocus.requestFocus();
      case SuiteApp.excel:
        _sheetFocus.requestFocus();
      case SuiteApp.powerpoint:
        _slideFocus.requestFocus();
      case SuiteApp.pdf:
        break;
    }
  }

  Future<void> _showSpacySetup() async {
    await showStudioSpacySetup(_themedContext);
    if (mounted) _wordFocus.requestFocus();
  }

  int _spacyGrammarEpoch = 0;
  String? _spacyGrammarKey;

  /// Registers the optional spaCy grammar provider on the Word session's
  /// manual service exactly while the user has it enabled for a verified,
  /// grammar-qualified build. It never joins the typing-time service.
  Future<void> _syncSpacyGrammar() async {
    final status = studioSpacyHost.status;
    final key = status.grammarEnabled && status.grammarOffered
        ? '${status.configurationKey}|${_language.name}'
        : null;
    if (key == _spacyGrammarKey) return;
    _spacyGrammarKey = key;
    final epoch = ++_spacyGrammarEpoch;
    if (key == null) {
      _word.proofing.configureManual(null);
      return;
    }
    try {
      final transport = await studioSpacyHost.openGrammarTransport();
      if (!mounted || epoch != _spacyGrammarEpoch) {
        await transport.dispose();
        return;
      }
      _word.proofing.configureManual(
        OfficeProofingService(
          providers: [
            SpacyGrammarProvider.withTransport(
              transport: transport,
              enabled: true,
              vocabulary: _word.proofing.vocabulary,
              families: {
                for (final id in status.grammarFamilies)
                  ?SpacyGrammarFamily.byId(id),
              },
              // Explanations follow the UI; German for German UI, else English.
              englishMessages: _language != StudioLanguage.de,
            ),
          ],
          timeout: const Duration(seconds: 30),
        ),
      );
    } on Object catch (error) {
      if (!mounted || epoch != _spacyGrammarEpoch) return;
      _spacyGrammarKey = null;
      final reason = studioErrorText(error, _strings);
      _toast(
        _t(
          'German grammar check unavailable: $reason',
          'Die deutsche Grammatikprüfung ist nicht verfügbar: $reason',
          'تعذر تشغيل التدقيق النحوي الألماني: $reason',
        ),
      );
    }
  }

  Future<void> _showLinguisticAnalysis() async {
    await showDialog<void>(
      context: _themedContext,
      builder: (_) => StudioLinguisticAnalysisDialog(controller: _word),
    );
    if (mounted) _wordFocus.requestFocus();
  }

  Future<void> _showProperties() async {
    final OfficeDocumentProperties props = _active.documentProperties.copy();
    final TextEditingController title = TextEditingController(
      text: props.title,
    );
    final TextEditingController author = TextEditingController(
      text: props.creator,
    );
    try {
      final bool? save = await showDialog<bool>(
        context: _themedContext,
        builder: (BuildContext context) {
          return AlertDialog(
            title: Text(
              _t(
                'Document properties',
                StudioStrings.de('Document properties'),
                'خصائص المستند',
              ),
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                    controller: title,
                    decoration: InputDecoration(
                      labelText: _t(
                        'Title',
                        StudioStrings.de('Title'),
                        'العنوان',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: author,
                    decoration: InputDecoration(
                      labelText: _t(
                        'Author',
                        StudioStrings.de('Author'),
                        'المؤلف',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(_t('Cancel', StudioStrings.de('Cancel'), 'إلغاء')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('Save', StudioStrings.de('Save'), 'حفظ')),
              ),
            ],
          );
        },
      );
      if (save == true) {
        _active.documentProperties
          ..title = title.text
          ..creator = author.text;
        _active.refresh();
      }
    } finally {
      title.dispose();
      author.dispose();
    }
  }

  /// Says what to do about a rejected cell, below why it was rejected.
  void _toastRejected(String message) {
    final reason = _sheet.lastValidationError;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (reason != null) Text(studioSheetProblem(_language, reason)),
              Text(message),
            ],
          ),
        ),
      );
  }

  void _toast(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  StudioRibbonGroup _clipboardGroup() {
    final OfficeStrings strings = _officeStrings;
    return StudioRibbonGroup(
      id: 'clipboard',
      title: _t('Clipboard', StudioStrings.de('Clipboard'), 'الحافظة'),
      children: <Widget>[
        StudioPasteCmd(
          accent: _accent,
          foreground: _officeTheme.chromeText,
          pasteLabel: strings.paste,
          keepSourceLabel: strings.pasteKeepSource,
          mergeLabel: strings.pasteMerge,
          textOnlyLabel: strings.pasteTextOnly,
          onPaste: _canMutate ? _paste : null,
          onKeepSource: _canMutate
              ? () => _pasteMode(OfficePasteMode.keepSource)
              : null,
          onMerge: _canMutate
              ? () => _pasteMode(OfficePasteMode.mergeFormatting)
              : null,
          onTextOnly: _canMutate
              ? () => _pasteMode(OfficePasteMode.keepTextOnly)
              : null,
        ),
        _cmd(
          Icons.content_cut,
          strings.cut,
          _canMutate && _active.canCut ? _cut : null,
        ),
        _cmd(Icons.content_copy, strings.copy, _active.canCopy ? _copy : null),
      ],
    );
  }

  Widget _pasteOptionsBar(bool dark) {
    final OfficeStrings strings = _officeStrings;
    return Material(
      color: dark ? const Color(0xFF333333) : const Color(0xFFF3F3F3),
      child: SizedBox(
        height: 36,
        child: Row(
          children: <Widget>[
            const SizedBox(width: 12),
            Icon(Icons.content_paste, size: 16, color: _accent),
            const SizedBox(width: 8),
            Text(
              strings.paste,
              style: TextStyle(fontSize: 12, color: _officeTheme.chromeText),
            ),
            const SizedBox(width: 12),
            TextButton(
              onPressed: () =>
                  _word.formatLastPaste(OfficePasteMode.keepSource),
              child: Text(strings.pasteKeepSource),
            ),
            TextButton(
              onPressed: () =>
                  _word.formatLastPaste(OfficePasteMode.mergeFormatting),
              child: Text(strings.pasteMerge),
            ),
            TextButton(
              onPressed: () =>
                  _word.formatLastPaste(OfficePasteMode.keepTextOnly),
              child: Text(strings.pasteTextOnly),
            ),
            const Spacer(),
            IconButton(
              tooltip: _strings.close,
              onPressed: () => setState(_clearPasteOptions),
              icon: const Icon(Icons.close, size: 16),
            ),
          ],
        ),
      ),
    );
  }

  StudioCmd _cmd(
    IconData icon,
    String label,
    VoidCallback? onPressed, {
    bool selected = false,
    String? tooltip,
  }) {
    return StudioCmd(
      icon: icon,
      label: label,
      accent: _accent,
      foreground: _officeTheme.chromeText,
      onPressed: onPressed,
      selected: selected,
      tooltip: tooltip,
    );
  }

  StudioIconCmd _icon(
    IconData icon,
    String tooltip,
    VoidCallback? onPressed, {
    bool selected = false,
  }) {
    return StudioIconCmd(
      icon: icon,
      tooltip: tooltip,
      accent: _accent,
      foreground: _officeTheme.chromeText,
      onPressed: onPressed,
      selected: selected,
    );
  }

  WmlParagraph get _activeParagraph {
    List<WmlParagraph> paragraphs;
    var index = _word.documentCaret.paragraphIndex;
    if (_word.isEditingHeaderFooter) {
      final sectionIndex = _word.editingSectionIndex;
      if (sectionIndex < 0 || sectionIndex >= _word.document.sections.length) {
        return WmlParagraph();
      }
      final section = _word.document.sections[sectionIndex];
      final footer = _word.isEditingFooter;
      // Read the exact story without creating a placeholder in an empty one.
      paragraphs = switch (_word.editingHeaderFooterVariant) {
        WordHeaderFooterVariant.standard =>
          footer ? section.footer : section.header,
        WordHeaderFooterVariant.firstPage =>
          footer ? section.firstFooter : section.firstHeader,
        WordHeaderFooterVariant.evenPage =>
          footer ? section.evenFooter : section.evenHeader,
      };
      index = _word.headerFooterCaret.paragraphIndex;
    } else {
      paragraphs = _word.document.paragraphs.toList();
    }
    if (paragraphs.isEmpty) return WmlParagraph();
    return paragraphs[index.clamp(0, paragraphs.length - 1)];
  }

  bool get _wordFullFormat => _canMutate && !_word.commentFormatLimited;

  bool get _canEditSlideText =>
      _canMutate &&
      _slides.selected != null &&
      _slides.selected!.visual == null &&
      _slides.selected!.table == null;

  bool get _canEditSlideTable => _canMutate && _slides.selectedTable != null;

  void _setAlign(WmlJustification justification) {
    if (!_wordFullFormat) {
      return;
    }
    _word.applyParagraphFormat((WmlParagraphProps props) {
      props.justification = justification;
    });
  }

  void _setWordDirection({required bool rtl}) {
    if (!_wordFullFormat) {
      return;
    }
    _word.setParagraphDirection(rtl: rtl);
  }

  KeyEventResult _onWorkspaceDirectionKey(FocusNode node, KeyEvent event) {
    if (_productivityActive || !_canMutate) {
      _workspaceDirectionChord.reset();
      return KeyEventResult.ignored;
    }
    // Ctrl+Shift is also a prefix for tracking, redo and Save As. Commit a
    // direction change only when the chord is released without another key.
    final bool? rtl = _workspaceDirectionChord.handle(event);
    if (rtl == null) {
      return KeyEventResult.ignored;
    }
    switch (_app) {
      case SuiteApp.word:
        if (!_wordFullFormat) {
          return KeyEventResult.ignored;
        }
        _word.setParagraphDirection(rtl: rtl);
        return KeyEventResult.handled;
      case SuiteApp.excel:
        _sheet.setSheetRightToLeft(rtl);
        return KeyEventResult.handled;
      case SuiteApp.powerpoint:
        if (!_canEditSlideText) {
          return KeyEventResult.ignored;
        }
        _slides.setSelectedTextDirection(rtl: rtl);
        return KeyEventResult.handled;
      case SuiteApp.pdf:
        return KeyEventResult.ignored;
    }
  }

  static const List<String> _textColors = <String>[
    '000000',
    '1F4E79',
    'C00000',
    '217346',
    'B7472A',
  ];

  static const List<String?> _highlights = <String?>[
    null,
    'FFFF00',
    '00B0F0',
    '92D050',
  ];

  void _cycleTextColor() {
    _word.applyRunFormat((WmlRunProps p) {
      final int i = _textColors.indexOf(p.color);
      p.color = _textColors[(i + 1) % _textColors.length];
    });
  }

  void _cycleHighlight() {
    _word.applyRunFormat((WmlRunProps p) {
      final int i = _highlights.indexOf(p.highlight);
      p.highlight = _highlights[(i + 1) % _highlights.length];
    });
  }

  void _nudgeFontSize(int deltaHalfPoints) {
    _word.applyRunFormat((WmlRunProps p) {
      p.fontSizeHalfPoints = (p.fontSizeHalfPoints + deltaHalfPoints)
          .clamp(16, 144)
          .toInt();
    });
  }

  List<String> _fontFamilies(String current) {
    final families = <String, String>{
      for (final family in <String>[
        ...OfficeTypeface.families,
        'Aptos',
        'DejaVu Sans',
        'Liberation Mono',
        ...OfficeHostFonts.additionalFamilies,
      ])
        family.toLowerCase(): family,
    };
    final key = current.toLowerCase();
    if (families.containsKey(key)) {
      families[key] = current;
    }
    final sorted = families.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return families.containsKey(key) ? sorted : <String>[current, ...sorted];
  }

  String get _searchFontsLabel =>
      _t('Search fonts', 'Schriftarten suchen', 'البحث عن الخطوط');

  String get _noMatchingFontsLabel => _t(
    'No matching fonts',
    'Keine passenden Schriftarten',
    'لا توجد خطوط مطابقة',
  );

  Widget _importFontAction(BuildContext dialogContext) => TextButton.icon(
    icon: const Icon(Icons.upload_file_outlined),
    label: Text(_t('Open font file', 'Schriftdatei öffnen', 'فتح ملف خط')),
    onPressed: () async {
      try {
        final family = await StudioFonts.importFont();
        if (family != null &&
            dialogContext.mounted &&
            ModalRoute.of(dialogContext)?.isCurrent == true) {
          Navigator.of(dialogContext).pop(family);
        }
      } on Exception {
        if (!dialogContext.mounted) return;
        await showDialog<void>(
          context: dialogContext,
          builder: (context) => AlertDialog(
            content: Text(
              _t(
                'Choose a valid TTF or OTF font under 16 MiB.',
                'Wählen Sie eine gültige TTF- oder OTF-Schrift unter 16 MiB.',
                'اختر ملف خط TTF أو OTF صالحًا بحجم أقل من 16 ميبيبايت.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(_t('OK', 'OK', 'موافق')),
              ),
            ],
          ),
        );
      }
    },
  );

  String? _fontPreviewFamily(String family) {
    // Wingdings maps Latin letters to symbols, making its label unreadable.
    if (family.toLowerCase() == 'wingdings') return null;
    return OfficeHostFonts.paintFamily(family);
  }

  String get _activeFontFamily {
    final WmlRunProps props = _word.activeRunProps;
    final List<WmlParagraph> paras = _word.document.paragraphs.toList();
    final String paraText = paras.isEmpty
        ? ''
        : paras[_word.documentCaret.paragraphIndex.clamp(0, paras.length - 1)]
              .text;
    final bool rtl = PaintRunText.looksRtl(paraText);
    final String face = rtl
        ? (props.csFont.isNotEmpty ? props.csFont : props.asciiFont)
        : (props.asciiFont.isNotEmpty ? props.asciiFont : props.csFont);
    if (OfficeTypeface.families.contains(face)) {
      return face;
    }
    if (face.isNotEmpty) {
      return face;
    }
    return _officeTheme.fontFamily ?? OfficeTypeface.arabicTheme;
  }

  int get _activeFontSizePt {
    final int pt = _word.activeRunProps.fontSizeHalfPoints ~/ 2;
    if (OfficeTypeface.sizesPt.contains(pt)) {
      return pt;
    }
    return pt.clamp(OfficeTypeface.sizesPt.first, OfficeTypeface.sizesPt.last);
  }

  StudioFaceStyle get _activeFaceStyle {
    final WmlRunProps props = _word.activeRunProps;
    if (props.bold && props.italic) {
      return StudioFaceStyle.boldItalic;
    }
    if (props.bold) {
      return StudioFaceStyle.bold;
    }
    if (props.italic) {
      return StudioFaceStyle.italic;
    }
    return StudioFaceStyle.regular;
  }

  int get _slideFontSizePt {
    final double size = _slides.selected?.fontSizePt ?? 18;
    final int pt = size > 0 ? size.round() : 18;
    if (OfficeTypeface.sizesPt.contains(pt)) {
      return pt;
    }
    return pt.clamp(OfficeTypeface.sizesPt.first, OfficeTypeface.sizesPt.last);
  }

  String _faceStyleLabel(StudioFaceStyle style) {
    return switch (style) {
      StudioFaceStyle.regular => _t(
        'Regular',
        StudioStrings.de('Regular'),
        'عادي',
      ),
      StudioFaceStyle.bold => _t('Bold', StudioStrings.de('Bold'), 'عريض'),
      StudioFaceStyle.italic => _t(
        'Italic',
        StudioStrings.de('Italic'),
        'مائل',
      ),
      StudioFaceStyle.boldItalic => _t(
        'Bold Italic',
        StudioStrings.de('Bold Italic'),
        'عريض مائل',
      ),
    };
  }

  void _setFontFamily(String family) {
    _word.applyRunFormat((WmlRunProps p) {
      p.asciiFont = family;
      p.csFont = family;
    });
  }

  void _setFontSizePt(int pt) {
    _word.applyRunFormat((WmlRunProps p) {
      p.fontSizeHalfPoints = (pt * 2).clamp(16, 144);
    });
  }

  void _setFaceStyle(StudioFaceStyle style) {
    _word.applyRunFormat((WmlRunProps p) {
      p.bold =
          style == StudioFaceStyle.bold || style == StudioFaceStyle.boldItalic;
      p.italic =
          style == StudioFaceStyle.italic ||
          style == StudioFaceStyle.boldItalic;
    });
  }

  void _toggleVertAlign(WmlVertAlign align) {
    _word.applyRunFormat((WmlRunProps p) {
      p.vertAlign = p.vertAlign == align ? WmlVertAlign.baseline : align;
    });
  }

  void _nudgeIndent(double delta) {
    _word.applyParagraphFormat((WmlParagraphProps p) {
      final WmlIndent current = p.indent;
      p.indent = WmlIndent(
        left: (current.left + delta).clamp(0, 144),
        right: current.right,
        firstLine: current.firstLine,
        hanging: current.hanging,
      );
    });
  }

  void _insertStudioCitation() {
    _word.insertCitation(
      WmlCitation(
        tag: 'CrispOffice',
        author: _t(
          'CrispOffice',
          StudioStrings.de('CrispOffice'),
          'CrispOffice',
        ),
        title: _t(
          'Office Guide',
          StudioStrings.de('Office Guide'),
          'دليل المكتب',
        ),
        year: '2026',
      ),
    );
  }

  void _studioMergeMail() {
    if (WordMailMerge.fieldsOf(_word.document).isEmpty) {
      _word.insertText(
        _t('Dear «Name»,', StudioStrings.de('Dear «Name»,'), 'عزيزي «الاسم»،'),
      );
    }
    _word.mergeMail(<String, String>{'Name': 'Mohammed', 'الاسم': 'محمد'});
  }

  void _studioCompareDocument() {
    _showDocumentReview(WordReviewTab.compare);
  }

  void _showDocumentReview(WordReviewTab tab) {
    unawaited(
      showWordReviewDialog(
        context,
        controller: _word,
        documentName: _wordName,
        pickDocument: StudioFiles.pickComparisonDocument,
        onExportReport: (name, json) => StudioFiles.save(
          fileName: name,
          bytes: Uint8List.fromList(utf8.encode(json)),
        ),
        initialTab: tab,
        arabic: _arabic,
      ),
    );
  }

  /// Opens a dialog that changes the sheet, once the cell in work is done.
  void _sheetDialog(
    Future<void> Function(
      BuildContext context, {
      required SheetEditorController controller,
      required StudioLanguage language,
    })
    show,
  ) {
    final sheet = _sheet;
    _navigateOffice(sheet, () {
      sheet.commitPendingEdits();
      unawaited(
        show(context, controller: sheet, language: _language).then((_) {
          if (mounted && identical(sheet, _sheet)) _sheetFocus.requestFocus();
        }),
      );
    });
  }

  void _studioMergePreview() {
    final List<Map<String, String>> records = <Map<String, String>>[
      <String, String>{'Name': 'Ada', 'الاسم': 'آدا'},
      <String, String>{'Name': 'Omar', 'الاسم': 'عمر'},
    ];
    final int next = (_word.document.mailMergePreview + 1) % records.length;
    _word.previewMailMerge(records, index: next);
  }

  Future<void> _studioImportCsv() async {
    final file = await StudioFiles.pickTable();
    if (file == null || !mounted) return;
    _sheetDialog(
      (context, {required controller, required language}) =>
          showStudioCsvImport(
            context,
            controller: controller,
            language: language,
            bytes: file.bytes,
            name: file.name,
          ),
    );
  }

  void _insertWordTable(int rows, int cols) {
    if (!_canMutate || !_word.config.allowsMutation) return;
    _word.insertTable(
      rows: rows,
      columns: cols,
      columnWidths: List<double>.filled(cols, cols == 2 ? 180 : 120),
      cellText: (row, column) => _t(
        'Cell ${row + 1}×${column + 1}',
        'Zelle ${row + 1}×${column + 1}',
        'خلية ${row + 1}×${column + 1}',
      ),
    );
  }

  /// Lets the user choose a picture, which is made smaller if it does not fit
  /// into [width] and [height] in points. Null if they chose none.
  Future<OfficeVisual?> _pickPicture({
    required double width,
    required double height,
  }) async {
    final bytes = await StudioFiles.pickImage();
    if (bytes == null || !mounted) return null;
    final pixels = ImageFit.readSize(bytes) ?? const ImageSize(400, 300);
    final (w, h) = (pixels.widthPx * 0.75, pixels.heightPx * 0.75);
    final scale = [1.0, width / w, height / h].reduce(math.min);
    return OfficeVisual(
      kind: OfficeVisualKind.picture,
      title: _t('Picture', StudioStrings.de('Picture'), 'صورة'),
      imageBytes: bytes,
      width: w * scale,
      height: h * scale,
    );
  }

  Future<void> _insertWordPicture() async {
    if (_word.isEditingComment) {
      await _insertCommentPicture();
      return;
    }
    final picture = await _pickPicture(width: 450, height: 500);
    if (picture == null || !_canMutate) return;
    _insertWordVisualBlock(WmlVisual(visual: picture));
  }

  void _insertWordEquation({String id = 'blank'}) {
    final OmmlEquation math = OmmlGallery.byId(id).build();
    _word.insertEquation(math);
    setState(() {
      _tab = _visibleRibbonTabs.contains(_RibbonTab.design)
          ? _RibbonTab.design
          : _RibbonTab.home;
    });
  }

  List<StudioRibbonGroup> _wordEquationTools() {
    final bool active = _word.selectedEquation != null && _canMutate;
    final OmmlView view =
        _word.selectedEquation?.math.view ?? OmmlView.professional;
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'tools',
        title: _t('Tools', StudioStrings.de('Tools'), 'أدوات'),
        children: <Widget>[
          _cmd(
            Icons.auto_awesome,
            _t('Professional', StudioStrings.de('Professional'), 'احترافي'),
            active ? () => _word.setEquationView(OmmlView.professional) : null,
            selected: view == OmmlView.professional,
          ),
          _cmd(
            Icons.short_text,
            _t('Linear', StudioStrings.de('Linear'), 'خطي'),
            active ? () => _word.setEquationView(OmmlView.linear) : null,
            selected: view == OmmlView.linear,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            active ? _word.deleteSelectedEquation : null,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'symbols',
        title: _t('Symbols', StudioStrings.de('Symbols'), 'رموز'),
        children: <Widget>[
          for (final String symbol in const <String>[
            'π',
            'θ',
            'α',
            'β',
            'λ',
            '∞',
            '±',
            '×',
            '÷',
            '≠',
            '≤',
            '≥',
            '→',
          ])
            _cmd(
              Icons.functions,
              symbol,
              active ? () => _word.insertEquationSymbol(symbol) : null,
            ),
        ],
      ),
      StudioRibbonGroup(
        id: 'structures',
        title: _t('Structures', StudioStrings.de('Structures'), 'تراكيب'),
        children: <Widget>[
          _cmd(
            Icons.horizontal_split,
            _t('Fraction', StudioStrings.de('Fraction'), 'كسر'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.fractionBar)
                : null,
          ),
          _cmd(
            Icons.superscript,
            _t('Script', StudioStrings.de('Script'), 'أس'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.superscript)
                : null,
          ),
          _cmd(
            Icons.square_foot,
            _t('Radical', StudioStrings.de('Radical'), 'جذر'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.squareRoot)
                : null,
          ),
          _cmd(
            Icons.integration_instructions,
            '∫',
            active
                ? () => _word.applyEquationStructure(
                    OmmlStructure.integralDefinite,
                  )
                : null,
          ),
          _cmd(
            Icons.functions,
            '∑',
            active
                ? () => _word.applyEquationStructure(OmmlStructure.sum)
                : null,
          ),
          _cmd(
            Icons.data_array,
            _t('Bracket', StudioStrings.de('Bracket'), 'قوس'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.paren)
                : null,
          ),
          _cmd(
            Icons.grid_on,
            _t('Matrix', StudioStrings.de('Matrix'), 'مصفوفة'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.matrix2x2)
                : null,
          ),
          _cmd(
            Icons.architecture,
            _t('sin', StudioStrings.de('sin'), 'sin'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.sin)
                : null,
          ),
          _cmd(
            Icons.trending_flat,
            _t('Limit', StudioStrings.de('Limit'), 'نهاية'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.lim)
                : null,
          ),
          _cmd(
            Icons.change_history,
            _t('Accent', StudioStrings.de('Accent'), 'قبعة'),
            active
                ? () => _word.applyEquationStructure(OmmlStructure.accentHat)
                : null,
          ),
        ],
      ),
    ];
  }

  void _insertWordVisual(OfficeVisualKind kind) {
    final bool diagram =
        kind == OfficeVisualKind.diagramProcess ||
        kind == OfficeVisualKind.diagramCycle ||
        kind == OfficeVisualKind.diagramHierarchy;
    _insertWordVisualBlock(
      WmlVisual(
        visual: OfficeVisual(
          kind: kind,
          title: _visualTitle(kind),
          points: diagram
              ? OfficeVisual.sampleSteps(arabic: _arabic)
              : OfficeVisual.sampleSeries(arabic: _arabic),
          width: 400,
          height: diagram ? 130 : 180,
        ),
      ),
    );
  }

  String _visualTitle(OfficeVisualKind kind) {
    return switch (kind) {
      OfficeVisualKind.picture => _t(
        'Picture',
        StudioStrings.de('Picture'),
        'صورة',
      ),
      OfficeVisualKind.chartColumn => _t(
        'Column chart',
        StudioStrings.de('Column chart'),
        'أعمدة',
      ),
      OfficeVisualKind.chartBar => _t(
        'Bar chart',
        StudioStrings.de('Bar chart'),
        'شريطي',
      ),
      OfficeVisualKind.chartPie => _t(
        'Pie chart',
        StudioStrings.de('Pie chart'),
        'دائري',
      ),
      OfficeVisualKind.chartLine => _t(
        'Line chart',
        StudioStrings.de('Line chart'),
        'خطي',
      ),
      OfficeVisualKind.diagramProcess => _t(
        'Process',
        StudioStrings.de('Process'),
        'عملية',
      ),
      OfficeVisualKind.diagramCycle => _t(
        'Cycle',
        StudioStrings.de('Cycle'),
        'دورة',
      ),
      OfficeVisualKind.diagramHierarchy => _t(
        'Hierarchy',
        StudioStrings.de('Hierarchy'),
        'هرمي',
      ),
    };
  }

  List<ChartPoint> _chartPointsFromSheet() {
    final SmlRange range = _sheet.selection.range;
    if (range.start.col == range.end.col && range.start.row == range.end.row) {
      return OfficeVisual.sampleSeries(arabic: _arabic);
    }
    final List<ChartPoint> points = SheetChartData.fromRange(
      book: _sheet.workbook,
      sheet: _sheet.sheet,
      from: range.start,
      to: range.end,
    );
    return points.isEmpty ? OfficeVisual.sampleSeries(arabic: _arabic) : points;
  }

  Future<void> _insertSheetPicture() async {
    final picture = await _pickPicture(width: 400, height: 300);
    if (picture == null) return;
    final at = _sheet.selection.focus;
    _sheet.addDrawing(SmlDrawing(visual: picture, col: at.col, row: at.row));
  }

  /// The shapes for a new chart, or for the selected one if [change] is set.
  Widget _chartShapes({required bool change}) {
    final visual = change ? _sheet.selectedDrawing?.visual : null;
    final now = visual == null ? null : SheetChartShape.of(visual);
    return _ribbonMenu(
      change ? 'chart-shape' : 'chart-shapes',
      Icons.insert_chart_outlined,
      change
          ? _t('Kind', 'Art', 'النوع')
          : _t('More charts', 'Weitere Diagramme', 'مخططات أخرى'),
      <StudioCmd>[
        for (final (shape, icon, label) in [
          (
            SheetChartShape.stackedColumns,
            Icons.stacked_bar_chart,
            _t('Stacked columns', 'Gestapelte Säulen', 'أعمدة مكدسة'),
          ),
          (
            SheetChartShape.shareColumns,
            Icons.percent,
            _t('Columns of 100 %', 'Säulen zu 100 %', 'أعمدة ١٠٠٪'),
          ),
          (
            SheetChartShape.columnsWithLine,
            Icons.ssid_chart,
            _t('Columns and line', 'Säulen und Linie', 'أعمدة وخط'),
          ),
          (
            SheetChartShape.stackedBars,
            Icons.align_horizontal_left,
            _t('Stacked bars', 'Gestapelte Balken', 'أشرطة مكدسة'),
          ),
          (
            SheetChartShape.shareBars,
            Icons.percent,
            _t('Bars of 100 %', 'Balken zu 100 %', 'أشرطة ١٠٠٪'),
          ),
          (
            SheetChartShape.areas,
            Icons.area_chart,
            _t('Areas', 'Flächen', 'مساحات'),
          ),
          (
            SheetChartShape.stackedAreas,
            Icons.area_chart,
            _t('Stacked areas', 'Gestapelte Flächen', 'مساحات مكدسة'),
          ),
          (
            SheetChartShape.stackedLines,
            Icons.stacked_line_chart,
            _t('Stacked lines', 'Gestapelte Linien', 'خطوط مكدسة'),
          ),
          (SheetChartShape.ring, Icons.donut_large, _t('Ring', 'Ring', 'حلقي')),
          (
            SheetChartShape.points,
            Icons.scatter_plot,
            _t('Points', 'Punkte', 'نقاط'),
          ),
          (
            SheetChartShape.joinedPoints,
            Icons.polyline,
            _t('Points with lines', 'Punkte mit Linien', 'نقاط مع خطوط'),
          ),
          (
            SheetChartShape.bubbles,
            Icons.bubble_chart,
            _t('Bubbles', 'Blasen', 'فقاعات'),
          ),
          (
            SheetChartShape.radar,
            Icons.hexagon_outlined,
            _t('Radar', 'Netz', 'رادار'),
          ),
          (
            SheetChartShape.filledRadar,
            Icons.hexagon,
            _t('Filled radar', 'Gefülltes Netz', 'رادار ممتلئ'),
          ),
          (
            SheetChartShape.prices,
            Icons.candlestick_chart,
            _t('Prices', 'Kurse', 'أسعار'),
          ),
          (
            SheetChartShape.pricesWithVolumes,
            Icons.candlestick_chart_outlined,
            _t('Prices and volumes', 'Kurse und Volumen', 'أسعار وأحجام'),
          ),
        ])
          StudioCmd(
            icon: icon,
            label: label,
            accent: _accent,
            foreground: _officeTheme.chromeText,
            selected: now == shape,
            onPressed:
                _canMutate && (visual == null || shape.suitsVisual(visual))
                ? () => change
                      ? _sheet.changeChartShape(shape)
                      : _insertSheetShape(shape)
                : null,
          ),
      ],
    );
  }

  void _insertSheetShape(SheetChartShape shape) {
    if (_sheet.insertChart(shape)) return;
    if (shape == SheetChartShape.prices) {
      _toast(
        _t(
          'Select the highest, lowest and last prices first, after the first '
              'ones if you like.',
          'Wählen Sie zuerst Höchst-, Tiefst- und Schlusskurse aus, auf Wunsch '
              'nach den Eröffnungskursen.',
          'حدّد أولًا أعلى الأسعار وأدناها وآخرها، وقبلها أولها إن شئت.',
        ),
      );
      return;
    }
    if (shape == SheetChartShape.bubbles) {
      _toast(
        _t(
          'Select the places of the bubbles on both axes and then their sizes '
              'first.',
          'Wählen Sie zuerst die Orte der Blasen auf beiden Achsen und dahinter '
              'ihre Größen aus.',
          'حدّد أولًا مواضع الفقاعات على المحورين ثم أحجامها.',
        ),
      );
      return;
    }
    if (shape == SheetChartShape.pricesWithVolumes) {
      _toast(
        _t(
          'Select the volumes and then the highest, lowest and last prices '
              'first, after the first ones if you like.',
          'Wählen Sie zuerst die Volumen und dahinter Höchst-, Tiefst- und '
              'Schlusskurse aus, auf Wunsch nach den Eröffnungskursen.',
          'حدّد أولًا الأحجام ثم أعلى الأسعار وأدناها وآخرها، وقبلها أولها إن شئت.',
        ),
      );
      return;
    }
    _toast(
      _t(
        'Select cells with numbers for the chart first.',
        'Wählen Sie zuerst Zellen mit Zahlen für das Diagramm aus.',
        'حدّد أولًا خلايا فيها أرقام للمخطط.',
      ),
    );
  }

  void _insertSheetChart(OfficeVisualKind kind) {
    final shape = switch (kind) {
      OfficeVisualKind.chartColumn => SheetChartShape.columns,
      OfficeVisualKind.chartBar => SheetChartShape.bars,
      OfficeVisualKind.chartLine => SheetChartShape.lines,
      OfficeVisualKind.chartPie => SheetChartShape.pie,
      _ => null,
    };
    if (shape != null && _sheet.insertChart(shape)) return;
    final SmlRange range = _sheet.selection.range;
    final bool linked =
        range.start.col != range.end.col || range.start.row != range.end.row;
    _sheet.addDrawing(
      SmlDrawing(
        visual: OfficeVisual(
          kind: kind,
          title: _visualTitle(kind),
          points: _chartPointsFromSheet(),
          width: 280,
          height: 160,
        ),
        col: (_sheet.selection.focus.col + 2).clamp(0, 20),
        row: _sheet.selection.focus.row,
        sourceFromA1: linked ? range.start.a1 : null,
        sourceToA1: linked ? range.end.a1 : null,
      ),
    );
  }

  Future<void> _insertSlidePicture() async {
    const emu = 12700;
    final deck = _slides.presentation;
    final picture = await _pickPicture(
      width: deck.slideWidth * 0.8 / emu,
      height: deck.slideHeight * 0.8 / emu,
    );
    if (picture == null) return;
    final cx = (picture.width * emu).round();
    final cy = (picture.height * emu).round();
    _slides.addShape(
      PmlShape(
        id: 0,
        name: 'Picture',
        fillColor: '',
        transform: PmlTransform(
          x: (deck.slideWidth - cx) ~/ 2,
          y: (deck.slideHeight - cy) ~/ 2,
          cx: cx,
          cy: cy,
        ),
        visual: picture,
      ),
    );
  }

  void _insertSlideVisual(OfficeVisualKind kind) {
    final bool diagram =
        kind == OfficeVisualKind.diagramProcess ||
        kind == OfficeVisualKind.diagramCycle ||
        kind == OfficeVisualKind.diagramHierarchy;
    final PmlShape shape = PmlShape(
      id: 0,
      name: kind.name,
      fillColor: 'FFFFFF',
      transform: const PmlTransform(
        x: 1600000,
        y: 1100000,
        cx: 5900000,
        cy: 2800000,
      ),
      visual: OfficeVisual(
        kind: kind,
        title: _visualTitle(kind),
        points: diagram
            ? OfficeVisual.sampleSteps(arabic: _arabic)
            : OfficeVisual.sampleSeries(arabic: _arabic),
      ),
    );
    _slides.addShape(shape);
  }

  Future<void> _openDocumentUri(String raw, {String? displayedText}) async {
    try {
      final parsed = Uri.tryParse(raw);
      // Word and PDF support a compose action alongside web navigation.
      final checked =
          parsed != null &&
              parsed.isScheme('mailto') &&
              parsed.path.isNotEmpty &&
              !raw.contains(RegExp(r'[\x00-\x1f\x7f]'))
          ? parsed
          : await LinkSafetyGuard.approve(
              context,
              raw,
              displayedText: displayedText,
              languageCode: _language.name,
            );
      if (mounted && checked != null) await launchStudioLink(checked);
    } on Object {
      if (mounted) {
        _toast(
          _t(
            'Could not open the link.',
            'Der Link konnte nicht geöffnet werden.',
            'تعذّر فتح الرابط.',
          ),
        );
      }
    }
  }

  // In the Word model one anchor can contain several styled runs. The same
  // URL can belong to other anchors with different labels in the document.
  String? _wordLinkLabel(WmlHyperlink link) {
    final label = StringBuffer();
    for (final paragraph in _word.document.paragraphs) {
      for (final inline in paragraph.inlines) {
        if (inline is WmlRun && identical(inline.hyperlink, link)) {
          if (label.length + inline.text.length > 8192) return null;
          label.write(inline.text);
        } else if (label.isNotEmpty) {
          return label.toString();
        }
      }
      if (label.isNotEmpty) return label.toString();
    }
    return null;
  }

  Future<void> _openExternalLink(WmlHyperlink link) async {
    final url = link.url;
    if (url != null && url.isNotEmpty) {
      return _openDocumentUri(url, displayedText: _wordLinkLabel(link));
    }
    final file = link.file;
    if (kIsWeb || file == null || file.isEmpty) return;
    try {
      final parsed = Uri.tryParse(file);
      // Imported external relationships may store a web URL in the file field.
      if (parsed != null &&
          (parsed.isScheme('https') || parsed.isScheme('http'))) {
        await _openDocumentUri(file, displayedText: _wordLinkLabel(link));
        return;
      }
      final local = parsed != null && parsed.isScheme('file')
          ? parsed
          : File(file).absolute.uri;
      await launchStudioLink(local);
    } on Object {
      if (mounted) {
        _toast(
          _t(
            'Could not open the file.',
            'Die Datei konnte nicht geöffnet werden.',
            'تعذّر فتح الملف.',
          ),
        );
      }
    }
  }

  bool get _selectedThreadResolved {
    final int? id = _word.selectedCommentId;
    if (id == null) {
      return false;
    }
    return WordComment.byId(
          _word.document,
          WordComment.threadRootId(_word.document, id),
        )?.resolved ??
        false;
  }

  void _newWordComment() {
    if (!_canMutate) {
      return;
    }
    setState(() => _showComments = true);
    _word.insertComment(author: 'CrispOffice', initials: 'CO');
  }

  void _setShowComments(bool show) {
    if (!show) _dismissCommentContext();
    setState(() => _showComments = show);
  }

  void _dismissCommentContext() {
    _commentReviewTimer?.cancel();
    OfficeContextMenu.dismiss(_commentContextMenu);
    _commentContextMenu = null;
    _restoreCommentContextFocus();
    _commentContextIsCurrent = null;
  }

  void _restoreCommentContextFocus() {
    final restore =
        _commentContextKeyboard && (_commentContextIsCurrent?.call() ?? false);
    _commentContextKeyboard = false;
    if (restore && mounted && _wordRouteIsCurrent) _wordFocus.requestFocus();
  }

  void _syncCommentReplyDrafts() {
    final document = _word.document;
    if (!identical(_commentDraftDocument, document)) {
      _commentReplyDrafts.clear();
      _commentDraftDocument = document;
    }
    _commentReplyDrafts.removeWhere(
      (id, draft) =>
          !identical(WordComment.byId(document, id), draft.root) ||
          draft.root.parentId != null,
    );
  }

  _CommentReplyDraft _commentReplyDraft(WmlComment root) {
    _syncCommentReplyDrafts();
    return _commentReplyDrafts.putIfAbsent(
      root.id,
      () => _CommentReplyDraft(root),
    );
  }

  void _replyWordComment(int parentId) {
    if (!_canMutate || !_word.config.allowsMutation) return;
    final document = _word.document;
    final root = WordComment.byId(
      document,
      WordComment.threadRootId(document, parentId),
    );
    if (root == null || root.parentId != null) return;
    final draft = _commentReplyDraft(root);
    setState(() => _showComments = true);
    _word.endCommentEdit();
    _word.selectComment(root.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_showComments ||
          !_canMutate ||
          !identical(document, _word.document) ||
          !identical(WordComment.byId(document, root.id), root) ||
          _word.selectedCommentId != root.id) {
        return;
      }
      draft.key.currentState?.focusReply();
    });
  }

  bool _postCommentReply(_CommentReplyDraft draft) {
    _syncCommentReplyDrafts();
    final text = draft.text.trim();
    final root = draft.root;
    final selected = _word.selectedCommentId;
    if (text.isEmpty ||
        !_canMutate ||
        !_word.config.allowsMutation ||
        !identical(_commentReplyDrafts[root.id], draft) ||
        !identical(WordComment.byId(_word.document, root.id), root) ||
        selected == null ||
        WordComment.threadRootId(_word.document, selected) != root.id) {
      return false;
    }
    final before = _word.document.comments.length;
    _word.replyToComment(root.id, text: text);
    if (_word.document.comments.length != before + 1) return false;
    draft.text = '';
    return true;
  }

  void _showCommentReview(OfficeContextHit hit) {
    _commentReviewTimer?.cancel();
    final document = _word.document;
    final comment = _word.selectedComment;
    _commentReviewTimer = Timer(kDoubleTapTimeout, () {
      if (!mounted ||
          comment == null ||
          !_wordRouteIsCurrent ||
          (_word.input.composing.isValid &&
              !_word.input.composing.isCollapsed) ||
          !identical(document, _word.document) ||
          !identical(comment, _word.selectedComment)) {
        return;
      }
      final paragraph = hit.paragraph;
      final offset = hit.proofingOffset;
      if (paragraph == null || offset == null) return;
      final issue = _word.proofing.issuesAt(paragraph, offset).firstOrNull;
      if (issue == null) return;
      _word.selectProofingIssue(issue, reveal: false);
      if (_word.reviewPaneVisible) {
        _word.setReviewPaneTab(WordReviewPaneTab.proofing);
      } else {
        _showCommentContext(comment, hit, reviewOnly: true);
      }
    });
  }

  bool get _wordRouteIsCurrent => ModalRoute.of(context)?.isCurrent ?? true;

  void _showCommentCaretContext() {
    if (!mounted ||
        _app != SuiteApp.word ||
        !_showComments ||
        !_wordFocus.hasPrimaryFocus ||
        !_wordRouteIsCurrent ||
        !_word.config.allowsSelection ||
        !_word.isEditingComment ||
        (_word.input.composing.isValid && !_word.input.composing.isCollapsed)) {
      return;
    }
    final comment = _word.selectedComment;
    final canvas = _commentCanvasKey.currentContext?.findRenderObject();
    if (comment == null ||
        canvas is! RenderWordCanvas ||
        canvas.selectedCommentId != comment.id ||
        !identical(canvas.caret, _word.commentCaret)) {
      return;
    }
    var hit = canvas.contextHitForCaret();
    if (hit == null || !comment.paragraphs.contains(hit.paragraph)) return;
    // The selected finding's caret can sit just past its underline. Preserve
    // both the source offset and the identity of overlapping findings.
    final selected = _word.selectedProofingIssue;
    final caret = _word.commentCaret;
    WordProofingIssue? preferredIssue;
    if (selected != null &&
        identical(selected.paragraph, hit.paragraph) &&
        caret.selectionAnchorParagraph == caret.paragraphIndex &&
        ((caret.selectionAnchor == selected.finding.start &&
                caret.logicalIndex == selected.finding.end) ||
            (caret.selectionAnchor == selected.finding.end &&
                caret.logicalIndex == selected.finding.start))) {
      preferredIssue = selected;
      hit = canvas.contextHitForCaret(proofingOffset: selected.finding.start);
      if (hit == null) return;
    }
    _showCommentContext(
      comment,
      hit,
      keyboardNavigation: true,
      preferredIssue: preferredIssue,
    );
  }

  void _showCommentContext(
    WmlComment comment,
    OfficeContextHit hit, {
    bool reviewOnly = false,
    bool keyboardNavigation = false,
    WordProofingIssue? preferredIssue,
  }) {
    _dismissCommentContext();
    if (!_wordRouteIsCurrent ||
        !_word.config.allowsSelection ||
        (_word.input.composing.isValid && !_word.input.composing.isCollapsed)) {
      return;
    }
    final document = _word.document;
    if (!identical(comment, _word.selectedComment) ||
        !identical(WordComment.byId(document, comment.id), comment)) {
      return;
    }
    // A secondary click does not run the canvas's primary-click selection
    // handler. Route ordinary editing commands to this comment as well as
    // routing proofing commands by their explicit finding.
    if (!_word.isEditingComment) {
      _word.beginCommentEdit(comment.id);
    }
    final root = WordComment.byId(
      document,
      WordComment.threadRootId(document, comment.id),
    );
    final revision = _word.contentRevision;
    final paragraph = hit.paragraph;
    final offset = hit.proofingOffset;
    final issues =
        paragraph != null &&
            offset != null &&
            comment.paragraphs.contains(paragraph)
        ? _word.proofing.issuesAt(paragraph, offset)
        : const <WordProofingIssue>[];
    final issue = preferredIssue != null && issues.contains(preferredIssue)
        ? preferredIssue
        : issues.firstOrNull;
    final editing = _word.isEditingComment;
    final caret = (
      paragraph: _word.commentCaret.paragraphIndex,
      index: _word.commentCaret.logicalIndex,
      anchorParagraph: _word.commentCaret.selectionAnchorParagraph,
      anchor: _word.commentCaret.selectionAnchor,
    );
    bool current() =>
        mounted &&
        _app == SuiteApp.word &&
        _showComments &&
        identical(document, _word.document) &&
        identical(comment, _word.selectedComment) &&
        identical(WordComment.byId(document, comment.id), comment) &&
        root != null &&
        identical(WordComment.byId(document, root.id), root) &&
        _word.contentRevision == revision &&
        _word.isEditingComment == editing &&
        _word.commentCaret.paragraphIndex == caret.paragraph &&
        _word.commentCaret.logicalIndex == caret.index &&
        _word.commentCaret.selectionAnchorParagraph == caret.anchorParagraph &&
        _word.commentCaret.selectionAnchor == caret.anchor &&
        (issue == null || _word.proofing.isCurrent(issue));
    bool canMutateCurrent() =>
        current() &&
        _wordRouteIsCurrent &&
        _canMutate &&
        _word.config.allowsMutation &&
        !(_word.input.composing.isValid && !_word.input.composing.isCollapsed);
    if (!current()) return;
    final actions = <OfficeContextAction>[
      if (issue != null) ...[
        OfficeContextAction.caption(issue.finding.message),
        for (var i = 0; i < issue.finding.replacements.length && i < 8; i++)
          OfficeContextAction(
            id: 'proofing:replace:$i',
            label: issue.finding.replacements[i].isEmpty
                ? (_t('Delete', StudioStrings.de('Delete'), 'حذف'))
                : issue.finding.replacements[i],
            enabled: _canMutate && _word.canApplyProofingIssue(issue),
          ),
        OfficeContextAction(
          id: 'proofing:ignore',
          label: _t(
            'Ignore once',
            StudioStrings.de('Ignore once'),
            'تجاهل مرة واحدة',
          ),
        ),
        if (issue.finding.category == OfficeProofingCategory.spelling) ...[
          OfficeContextAction(
            id: 'proofing:ignoreWord',
            label: _t(
              'Ignore this word',
              StudioStrings.de('Ignore this word'),
              'تجاهل هذه الكلمة',
            ),
          ),
          OfficeContextAction(
            id: 'proofing:add',
            label: _t(
              'Add to personal words',
              'Zu eigenen Wörtern hinzufügen',
              'إضافة إلى الكلمات الشخصية',
            ),
          ),
        ],
      ],
      OfficeContextAction(
        id: 'proofing:review',
        label: _t(
          'Open writing pane',
          StudioStrings.de('Open writing pane'),
          'فتح لوحة الكتابة',
        ),
        shortcut: 'F7',
        separatorBefore: issue != null,
      ),
      if (!reviewOnly)
        ...OfficeContextMenu.word(
          hit: OfficeContextHit(
            kind: OfficeContextKind.comment,
            globalPosition: hit.globalPosition,
            commentId: comment.id,
            paragraph: paragraph,
            proofingOffset: offset,
          ),
          controller: _word,
        ),
    ];
    _commentContextIsCurrent = current;
    _commentContextKeyboard = keyboardNavigation;
    _commentContextMenu = OfficeContextMenu.show(
      context: _themedContext,
      globalPosition: hit.globalPosition,
      actions: actions,
      enableFiltering: !reviewOnly,
      keyboardNavigation: keyboardNavigation,
      onDismiss: () {
        _commentContextMenu = null;
        _restoreCommentContextFocus();
        _commentContextIsCurrent = null;
      },
      onSelect: (id) {
        if (!current() || !_wordRouteIsCurrent) return;
        if (id == 'proofing:review') {
          if (issue != null) _word.selectProofingIssue(issue, reveal: false);
          _word.openReviewPane();
          return;
        }
        if (_word.input.composing.isValid &&
            !_word.input.composing.isCollapsed) {
          return;
        }
        if (issue != null && id.startsWith('proofing:')) {
          if (id == 'proofing:ignore') {
            _word.proofing.ignoreOnce(issue);
          } else if (id == 'proofing:ignoreWord') {
            _word.proofing.ignoreWord(issue);
          } else if (id == 'proofing:add') {
            _word.proofing.addWord(issue);
          } else if (id.startsWith('proofing:replace:') && _canMutate) {
            final index = int.tryParse(id.split(':').last);
            if (index != null &&
                index >= 0 &&
                index < issue.finding.replacements.length) {
              _word.applyProofingSuggestion(
                issue,
                issue.finding.replacements[index],
              );
            }
          }
          if (!_word.proofing.enabled) {
            unawaited(_checkCommentProofing());
          }
          return;
        }
        if (id == 'copy') {
          _word.copyToClipboard();
        } else if (id == 'selectAll') {
          _word.selectAll();
        } else if (_canMutate && _word.config.allowsMutation) {
          switch (id) {
            case 'cut':
              _word.cutToClipboard(isCurrent: canMutateCurrent);
            case 'paste':
              _word.pasteFromClipboard(isCurrent: canMutateCurrent);
            case 'replyComment':
              _replyWordComment(comment.id);
            case 'resolveComment':
              _word.setCommentResolved(comment.id, true);
            case 'reopenComment':
              _word.setCommentResolved(comment.id, false);
            case 'deleteComment':
              _word.deleteComment(comment.id);
          }
        }
      },
    );
  }

  Future<void> _checkCommentProofing() async {
    try {
      await _word.proofing.checkNow(includeManualProviders: false);
    } on Object {
      if (!mounted) return;
      _toast(
        _t(
          'The document check could not finish. Try again.',
          'Die Dokumentprüfung konnte nicht abgeschlossen werden. Versuchen Sie es erneut.',
          'تعذر إكمال تدقيق المستند. حاول مجددًا.',
        ),
      );
    }
  }

  Future<void> _insertCommentPicture() async {
    final int? id = _word.selectedCommentId;
    if (id == null || !_canMutate) {
      return;
    }
    final picture = await _pickPicture(width: 180, height: 180);
    if (picture == null || !_canMutate) return;
    _word.insertCommentVisual(id, picture);
  }

  String _commentDateLabel(WmlComment comment) {
    if (comment.dateIso.isEmpty) {
      return '';
    }
    final DateTime? parsed = DateTime.tryParse(comment.dateIso);
    if (parsed == null) {
      return comment.dateIso;
    }
    final DateTime local = parsed.toLocal();
    final String mm = local.month.toString().padLeft(2, '0');
    final String dd = local.day.toString().padLeft(2, '0');
    final String hh = local.hour.toString().padLeft(2, '0');
    final String min = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$mm-$dd $hh:$min';
  }

  Color _hexColor(String hex) {
    final int value = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0;
    return Color(0xFF000000 | value);
  }

  TextStyle _commentRunStyle(WmlRunProps props) {
    return TextStyle(
      fontSize: 12,
      height: 1.35,
      fontWeight: props.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: props.italic ? FontStyle.italic : FontStyle.normal,
      decoration: props.strike
          ? TextDecoration.lineThrough
          : props.underline == WmlUnderline.none
          ? TextDecoration.none
          : TextDecoration.underline,
      color: _hexColor(props.color),
      backgroundColor: props.highlight == null
          ? null
          : _hexColor(props.highlight!),
    );
  }

  List<InlineSpan> _commentSpans(WmlComment comment) {
    final List<InlineSpan> spans = <InlineSpan>[];
    for (int i = 0; i < comment.paragraphs.length; i++) {
      if (i > 0) {
        spans.add(const TextSpan(text: '\n'));
      }
      for (final WmlInline inline in comment.paragraphs[i].inlines) {
        if (inline is WmlRun && inline.text.isNotEmpty) {
          spans.add(
            TextSpan(
              text: inline.text,
              style: _commentRunStyle(inline.properties),
            ),
          );
        }
      }
    }
    if (spans.isEmpty && comment.text.isNotEmpty) {
      spans.add(TextSpan(text: comment.text));
    }
    return spans;
  }

  Widget _wordCommentsPane(bool dark, {bool expanded = false}) {
    // Match the Word surface's current mode before its child rebuilds.
    _word.syncConfig(
      _printPreview
          ? _config.copyWith(mode: OfficeInteractionMode.viewing)
          : _config,
    );
    _syncCommentReplyDrafts();
    final Color bg = dark ? const Color(0xFF242424) : const Color(0xFFF3F3F3);
    final List<WmlComment> roots = WordComment.roots(_word.document);
    return Material(
      color: bg,
      child: SizedBox(
        key: const ValueKey<String>('studio-comments-pane'),
        width: expanded ? null : 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            StudioPaneTitle(
              text: _t('Comments', StudioStrings.de('Comments'), 'تعليقات'),
              accent: _accent,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      roots.isEmpty
                          ? (_t(
                              'No comments',
                              StudioStrings.de('No comments'),
                              'لا تعليقات',
                            ))
                          : (_t(
                              '${roots.length} threads',
                              '${roots.length} Diskussionen',
                              '${roots.length} محادثة',
                            )),
                      style: TextStyle(
                        fontSize: 11,
                        color: _officeTheme.chromeText,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _t('Hide', StudioStrings.de('Hide'), 'إخفاء'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _setShowComments(false),
                    icon: const Icon(Icons.close, size: 16),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                children: <Widget>[
                  if (roots.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _t(
                          'Select a paragraph or range, then insert a comment.',
                          'Markieren Sie einen Absatz oder Text und fügen Sie dann einen Kommentar ein.',
                          'حدّد فقرة أو جزءاً من النص ثم اضغط جديداً لإدراج تعليق.',
                        ),
                        style: TextStyle(
                          fontSize: 12,
                          color: _officeTheme.chromeText.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  for (final WmlComment root in roots) ...<Widget>[
                    _commentCard(root, root: root, dark: dark),
                    for (final WmlComment reply in WordComment.repliesOf(
                      _word.document,
                      root.id,
                    ))
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 18),
                        child: _commentCard(reply, root: root, dark: dark),
                      ),
                    if (_word.selectedCommentId != null &&
                        WordComment.threadRootId(
                              _word.document,
                              _word.selectedCommentId!,
                            ) ==
                            root.id &&
                        _canMutate)
                      _commentReplyBox(root, dark),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _commentReplyBox(WmlComment root, bool dark) {
    final draft = _commentReplyDraft(root);
    final document = _word.document;
    return _CommentReplyComposer(
      key: draft.key,
      draft: draft,
      proofing: _word.proofing,
      isCurrent: () =>
          mounted &&
          _app == SuiteApp.word &&
          _showComments &&
          !_opening &&
          _canMutate &&
          _word.config.allowsMutation &&
          _wordRouteIsCurrent &&
          identical(document, _word.document) &&
          identical(_commentReplyDrafts[root.id], draft) &&
          identical(WordComment.byId(document, root.id), root) &&
          _word.selectedCommentId != null &&
          WordComment.threadRootId(document, _word.selectedCommentId!) ==
              root.id,
      strings: _strings,
      dark: dark,
      textColor: _officeTheme.chromeText,
      accent: _accent,
      onPost: () => _postCommentReply(draft),
    );
  }

  Widget _commentCard(
    WmlComment comment, {
    required WmlComment root,
    required bool dark,
  }) {
    final bool selected = _word.selectedCommentId == comment.id;
    final bool dimmed = root.resolved;
    return Opacity(
      key: ValueKey<String>('studio-comment-${comment.id}'),
      opacity: dimmed ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: selected
              ? _accent.withValues(alpha: dark ? 0.22 : 0.12)
              : (dark ? const Color(0xFF2A2A2A) : Colors.white),
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: selected ? _accent : const Color(0x33000000),
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                InkWell(
                  onTap: () => _word.jumpToComment(comment.id),
                  child: Row(
                    children: <Widget>[
                      CircleAvatar(
                        radius: 11,
                        backgroundColor: _accent,
                        child: Text(
                          (comment.initials.isEmpty
                                  ? comment.author
                                  : comment.initials)
                              .substring(
                                0,
                                ((comment.initials.isEmpty
                                            ? comment.author
                                            : comment.initials)
                                        .length)
                                    .clamp(0, 2),
                              )
                              .toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              comment.author,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _officeTheme.chromeText,
                              ),
                            ),
                            if (_commentDateLabel(comment).isNotEmpty)
                              Text(
                                _commentDateLabel(comment),
                                style: TextStyle(
                                  fontSize: 9,
                                  color: _officeTheme.chromeText.withValues(
                                    alpha: 0.65,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (root.resolved)
                        Text(
                          _t(
                            'Resolved',
                            StudioStrings.de('Resolved'),
                            'تم الحل',
                          ),
                          style: TextStyle(
                            fontSize: 9,
                            color: _accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                if (selected && !_opening && _word.config.allowsSelection)
                  _commentBodySurface(comment)
                else
                  Text.rich(
                    TextSpan(
                      children: _commentSpans(comment).isEmpty
                          ? <InlineSpan>[
                              TextSpan(
                                text: _t(
                                  '(empty)',
                                  StudioStrings.de('(empty)'),
                                  '(فارغ)',
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontStyle: FontStyle.italic,
                                  color: _officeTheme.chromeText.withValues(
                                    alpha: 0.55,
                                  ),
                                ),
                              ),
                            ]
                          : _commentSpans(comment),
                    ),
                  ),
                if (selected)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 0,
                      children: <Widget>[
                        IconButton(
                          key: ValueKey<String>(
                            'studio-comment-reply-action-${comment.id}',
                          ),
                          tooltip: _t('Reply', StudioStrings.de('Reply'), 'رد'),
                          visualDensity: VisualDensity.compact,
                          onPressed: _canMutate
                              ? () => _replyWordComment(root.id)
                              : null,
                          icon: const Icon(Icons.reply, size: 16),
                        ),
                        IconButton(
                          tooltip: root.resolved
                              ? (_t(
                                  'Reopen',
                                  StudioStrings.de('Reopen'),
                                  'إعادة فتح',
                                ))
                              : (_t(
                                  'Resolve',
                                  StudioStrings.de('Resolve'),
                                  'حل',
                                )),
                          visualDensity: VisualDensity.compact,
                          onPressed: _canMutate
                              ? () => _word.setCommentResolved(
                                  root.id,
                                  !root.resolved,
                                )
                              : null,
                          icon: Icon(
                            root.resolved ? Icons.replay : Icons.task_alt,
                            size: 16,
                          ),
                        ),
                        IconButton(
                          tooltip: _t(
                            'Delete',
                            StudioStrings.de('Delete'),
                            'حذف',
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: _canMutate
                              ? () => _word.deleteComment(comment.id)
                              : null,
                          icon: const Icon(Icons.delete_outline, size: 16),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _commentBodySurface(WmlComment comment) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _word.setCommentSurfaceWidth(width);
          }
        });
        final LaidOutDocument? laid = _word.commentLaidOut;
        if (laid == null) {
          return const SizedBox(height: 56);
        }
        return SizedBox(
          height: _word.commentSurfaceHeight,
          child: Builder(
            key: _commentCanvasKey,
            builder: (_) => WordCanvas(
              key: ValueKey<String>('studio-comment-canvas-${comment.id}'),
              compact: true,
              document: _word.commentDocument,
              laidOut: laid,
              caret: _word.commentCaret,
              viewport: _commentViewport,
              hasFocus:
                  _word.isEditingComment &&
                  _word.selectedCommentId == comment.id,
              config: _word.config.copyWith(showRulers: false),
              selectedCommentId: comment.id,
              proofingFindings: _word.proofing.findingsByParagraph,
              onReviewTap: _showCommentReview,
              onContextMenu: (hit) => _showCommentContext(comment, hit),
              onChanged: () {
                if (!_word.isEditingComment ||
                    _word.selectedCommentId != comment.id) {
                  _word.beginCommentEdit(comment.id);
                } else {
                  // Selection, dragging, and repeated clicks must cancel a
                  // pending review tap without invalidating checked text.
                  _word.refreshView();
                }
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _insertWordLink({required StudioLinkKind kind}) async {
    if (!_canMutate) return;
    final selection = _word.documentCaret.normalizedRange;
    final link = await showStudioLinkDialog(
      _themedContext,
      kind: kind,
      text: _word.documentCaret.isCollapsed
          ? ''
          : _activeParagraph.text.substring(
              selection.startIdx,
              selection.endIdx,
            ),
      headings: WordToc.headings(_word.document),
      t: _t,
    );
    if (link == null || !mounted) return;
    _word.insertHyperlink(text: link.text, link: link.link);
  }

  void _insertQuote() {
    _word.insertParagraphBreak();
    _word.insertText(
      _t(
        'Quote: select a range, then apply formatting to that range only.',
        'Zitat: Markieren Sie Text und formatieren Sie dann nur diesen Bereich.',
        'اقتباس: حدد النص ثم طبّق تنسيق التحديد فقط.',
      ),
    );
    final WmlParagraph para = _activeParagraph;
    para.properties.indent = const WmlIndent(left: 36);
    para.properties.justification = WmlJustification.left;
    for (final WmlInline inline in para.inlines) {
      if (inline is WmlRun) {
        inline.properties.italic = true;
        inline.properties.color = '595959';
      }
    }
    _word.relayout();
    _word.refresh();
  }

  void _insertPageBreak() {
    _word.insertPageBreak();
    _word.refresh();
  }

  void _insertBlankPage() {
    _word.insertPageBreak();
    _word.insertPageBreak();
    _word.refresh();
  }

  void _setLineSpacing(double value) {
    _word.applyParagraphFormat((WmlParagraphProps p) {
      p.lineSpacing = value;
      p.lineSpacingRule = WmlLineSpacingRule.auto;
      p.explicitLineSpacing = true;
    });
  }

  void _nudgeParagraphSpacing({double before = 0, double after = 0}) {
    _word.applyParagraphFormat((WmlParagraphProps p) {
      p.spacingBefore = (p.spacingBefore + before).clamp(0, double.infinity);
      p.spacingAfter = (p.spacingAfter + after).clamp(0, double.infinity);
    });
  }

  void _toggleFirstLineIndent() {
    _word.applyParagraphFormat((WmlParagraphProps p) {
      final WmlIndent cur = p.indent;
      p.indent = WmlIndent(
        left: cur.left,
        right: cur.right,
        firstLine: cur.firstLine > 0 ? 0 : 36,
        hanging: 0,
      );
    });
  }

  void _toggleHangingIndent() {
    _word.applyParagraphFormat((WmlParagraphProps p) {
      final WmlIndent cur = p.indent;
      p.indent = WmlIndent(
        left: cur.left,
        right: cur.right,
        firstLine: 0,
        hanging: cur.hanging > 0 ? 0 : 36,
      );
    });
  }

  void _selectAllDocument() => _word.selectAll();

  void _insertWordVisualBlock(WmlVisual block) {
    if (!_canMutate || !_word.config.allowsMutation) return;
    _word.insertPicture(block.visual);
    final inserted = _word.document.visuals
        .where((visual) => identical(visual.visual, block.visual))
        .firstOrNull;
    if (inserted != null) _word.selectVisual(inserted);
  }

  void _clearActiveCell() {
    _sheet.beginCellEdit(initial: '', replace: true);
    _sheet.commitCellEdit();
  }

  /// Totals know what they are about. Other functions wait for arguments.
  void _insertFormula(String name) {
    if (const {
      'SUM',
      'AVERAGE',
      'MIN',
      'MAX',
      'COUNT',
      'COUNTA',
    }.contains(name)) {
      _sheet.insertTotals(name);
      if (_sheet.cellEditor.editing &&
          !_sheet.cellEditor.formulaBar.endsWith('()')) {
        _sheet.commitCellEdit();
      }
    } else {
      final call = '=$name()';
      _sheet.beginCellEdit(
        initial: call,
        replace: true,
        caret: call.length - 1,
      );
    }
    _sheetFocus.requestFocus();
  }

  String _fnCategoryLabel(FormulaFnCategory category) {
    return switch (category) {
      FormulaFnCategory.math => _t('Math', StudioStrings.de('Math'), 'رياضية'),
      FormulaFnCategory.statistical => _t(
        'Statistical',
        StudioStrings.de('Statistical'),
        'إحصاء',
      ),
      FormulaFnCategory.logical => _t(
        'Logical',
        StudioStrings.de('Logical'),
        'منطقية',
      ),
      FormulaFnCategory.text => _t('Text', StudioStrings.de('Text'), 'نص'),
      FormulaFnCategory.lookup => _t(
        'Lookup',
        StudioStrings.de('Lookup'),
        'بحث',
      ),
      FormulaFnCategory.information => _t(
        'Information',
        StudioStrings.de('Information'),
        'معلومات',
      ),
      FormulaFnCategory.date => _t('Date', StudioStrings.de('Date'), 'تاريخ'),
      FormulaFnCategory.financial => _t(
        'Financial',
        StudioStrings.de('Financial'),
        'مالية',
      ),
    };
  }

  Future<void> _openFunctionGuide() async {
    FormulaFnCategory? filter;
    String query = '';
    FormulaFnDoc selected = FormulaFunctionGuide.all.first;
    await showDialog<void>(
      context: _themedContext,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialog) {
            final List<FormulaFnDoc> rows = <FormulaFnDoc>[
              for (final FormulaFnDoc doc in FormulaFunctionGuide.all)
                if ((filter == null || doc.category == filter) &&
                    (query.isEmpty ||
                        doc.name.contains(query.toUpperCase()) ||
                        doc.aliases.any(
                          (String a) => a.contains(query.toUpperCase()),
                        ) ||
                        doc.summary(_arabic).contains(query)))
                  doc,
            ];
            if (rows.isNotEmpty && !rows.contains(selected)) {
              selected = rows.first;
            }
            final search = <Widget>[
              TextField(
                decoration: InputDecoration(
                  hintText: _t('Search', StudioStrings.de('Search'), 'بحث'),
                  isDense: true,
                ),
                onChanged: (String value) {
                  setDialog(() => query = value);
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<FormulaFnCategory?>(
                key: const ValueKey('studio-function-category'),
                initialValue: filter,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.filter_list, size: 18),
                ),
                items: [
                  DropdownMenuItem(
                    child: Text(_t('All', StudioStrings.de('All'), 'الكل')),
                  ),
                  for (final category in FormulaFnCategory.values)
                    DropdownMenuItem(
                      value: category,
                      child: Text(_fnCategoryLabel(category)),
                    ),
                ],
                onChanged: (category) => setDialog(() => filter = category),
              ),
              const SizedBox(height: 8),
            ];
            Widget row(FormulaFnDoc doc) => ListTile(
              dense: true,
              selected: identical(doc, selected),
              title: Text(doc.name),
              subtitle: Text(_fnCategoryLabel(doc.category), maxLines: 1),
              onTap: () => setDialog(() => selected = doc),
            );
            final details = <Widget>[
              Text(
                selected.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                selected.syntax,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              Text(selected.summary(_arabic)),
              if (selected.example.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Text(_t('Example', StudioStrings.de('Example'), 'مثال')),
                Text(selected.example),
              ],
              if (selected.aliases.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  '${_t('Aliases', StudioStrings.de('Aliases'), 'أسماء بديلة')}: '
                  '${selected.aliases.join(', ')}',
                ),
              ],
            ];
            return AlertDialog(
              title: Text(
                _t(
                  'Spreadsheet function guide',
                  StudioStrings.de('Spreadsheet function guide'),
                  'دليل دوال الإكسل',
                ),
              ),
              content: SizedBox(
                width: 720,
                height: 440,
                // On a phone the chosen function opens in the list itself.
                child: _narrow
                    ? ListView.builder(
                        itemCount: rows.length + 1,
                        itemBuilder: (context, i) {
                          if (i == 0) return Column(children: search);
                          final doc = rows[i - 1];
                          if (!identical(doc, selected)) return row(doc);
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: details,
                            ),
                          );
                        },
                      )
                    : Row(
                        children: [
                          SizedBox(
                            width: 280,
                            child: Column(
                              children: [
                                ...search,
                                Expanded(
                                  child: ListView.builder(
                                    itemCount: rows.length,
                                    itemBuilder: (_, i) => row(rows[i]),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const VerticalDivider(width: 16),
                          Expanded(child: ListView(children: details)),
                        ],
                      ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(_t('Close', StudioStrings.de('Close'), 'إغلاق')),
                ),
                if (_canMutate)
                  FilledButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      _sheet.beginCellEdit(
                        initial: '=${selected.name}(',
                        replace: true,
                      );
                    },
                    child: Text(
                      _t('Insert', StudioStrings.de('Insert'), 'إدراج'),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  void _insertIfFormula() {
    final SmlCellRef focus = _sheet.selection.focus;
    final String probe = focus.col > 0
        ? SmlCellRef(focus.col - 1, focus.row).a1
        : SmlCellRef(focus.col + 1, focus.row).a1;
    final String yes = _t('Yes', StudioStrings.de('Yes'), 'نعم');
    final String no = _t('No', StudioStrings.de('No'), 'لا');
    _sheet.beginCellEdit(initial: '=IF($probe>0,"$yes","$no")', replace: true);
    _sheetFocus.requestFocus();
  }

  void _toggleWordFormattingMarks() {
    setState(() => _showWordFormattingMarks = !_showWordFormattingMarks);
    _wordFocus.requestFocus();
  }

  void _newWord() {
    _replaceWithBlank(SuiteApp.word);
    _word.document = WmlDocument.empty(
      text: _t('New document', StudioStrings.de('New document'), 'مستند جديد'),
      rtl: _arabic,
    );
    _word.document.paragraphs.single.properties
      ..spacingAfter = 0
      ..explicitSpacingAfter = true;
    _word.documentCaret.paragraphIndex = 0;
    _word.documentCaret.logicalIndex = 0;
    _word.documentCaret.collapseSelection();
    _word.relayout();
    _word.refresh();
  }

  void _newSheet() {
    _replaceWithBlank(SuiteApp.excel);
    _sheet.cancelCellEdit();
    _sheet.workbook = SmlWorkbook();
    _sheet.setActiveSheet(0);
    _resetSheetSelection();
  }

  void _newSlides() {
    _replaceWithBlank(SuiteApp.powerpoint);
    _slides.presentation = PmlPresentation();
    _slides.setActiveSlide(0);
  }

  void _resetWord() {
    _wordSession.replace(
      'CrispOffice product brief.docx',
      origin: StudioDocumentOrigin.sample,
    );
    _word.document = SampleLibrary.wordBriefing();
    _word.documentCaret.paragraphIndex = 0;
    _word.documentCaret.logicalIndex = 0;
    _word.documentCaret.collapseSelection();
    _word.relayout();
    _word.refresh();
  }

  void _resetSheet() {
    _sheetSession.replace('Budget.xlsx', origin: StudioDocumentOrigin.sample);
    _sheet.cancelCellEdit();
    _sheet.workbook = SampleLibrary.excelBudget();
    _sheet.setActiveSheet(0);
    _resetSheetSelection();
  }

  void _resetSheetSelection() {
    // Replacing/deleting a worksheet requires an explicit reset even when its
    // numeric index is unchanged. Ordinary same-sheet navigation is a no-op.
    _sheet.selectedDrawingIndex = null;
    _sheet.selection.selectCell(const SmlCellRef(0, 0));
    _sheet.viewport.origin = Offset.zero;
    _sheet.refresh();
  }

  void _resetSlides() {
    _slideSession.replace(
      'Studio deck.pptx',
      origin: StudioDocumentOrigin.sample,
    );
    _slides.presentation = SampleLibrary.slideDeck();
    _slides.setActiveSlide(0);
  }

  void _addSlide() {
    _slides.addSlide(
      shapes: [
        PmlShape(
          id: 2,
          name: 'Title',
          text: _t('New slide', StudioStrings.de('New slide'), 'شريحة جديدة'),
          fillColor: '2B579A',
          transform: const PmlTransform(
            x: 800000,
            y: 1800000,
            cx: 7500000,
            cy: 1200000,
          ),
        ),
      ],
    );
  }

  void _duplicateSlide() => _slides.duplicateSlide(_slides.activeSlideIndex);

  void _deleteSlide() => _slides.deleteSlide(_slides.activeSlideIndex);

  void _addCardShape() {
    final PmlShape shape = PmlShape(
      id: 0,
      name: 'Card',
      text: _t('New card', StudioStrings.de('New card'), 'بطاقة جديدة'),
      fillColor: '217346',
      transform: const PmlTransform(
        x: 1400000,
        y: 1600000,
        cx: 6200000,
        cy: 1600000,
      ),
    );
    _slides.addShape(shape);
  }

  void _addTitleShape() {
    final PmlShape shape = PmlShape(
      id: 0,
      name: 'Title',
      text: _t('Slide title', StudioStrings.de('Slide title'), 'عنوان الشريحة'),
      fillColor: 'B7472A',
      transform: const PmlTransform(
        x: 600000,
        y: 400000,
        cx: 8000000,
        cy: 900000,
      ),
    );
    _slides.addShape(shape);
  }

  void _addAccentShape() {
    final PmlShape shape = PmlShape(
      id: 0,
      name: 'Accent',
      text: _t('Accent shape', StudioStrings.de('Accent shape'), 'شكل تمييز'),
      fillColor: '7030A0',
      transform: const PmlTransform(
        x: 2800000,
        y: 2000000,
        cx: 3600000,
        cy: 1400000,
      ),
    );
    _slides.addShape(shape);
  }

  static const List<String> _shapeFills = <String>[
    '2B579A',
    '217346',
    'B7472A',
    'ED7D31',
    '5B9BD5',
    '7030A0',
    'C45911',
    '548235',
  ];

  void _cycleShapeFill() {
    final PmlShape? shape = _slides.selected;
    if (shape == null) {
      return;
    }
    final int i = _shapeFills.indexOf(shape.fillColor.toUpperCase());
    final String next = _shapeFills[(i + 1) % _shapeFills.length];
    _slides.updateSelected(fillColor: next);
  }

  void _centerSelectedShape() {
    _alignSelectedShape(x: 0.5, y: 0.5);
  }

  void _alignSelectedShape({double? x, double? y}) {
    final PmlShape? shape = _slides.selected;
    if (shape == null) {
      return;
    }
    final PmlTransform t = shape.transform;
    final int nextX = x == null
        ? t.x
        : ((_slides.presentation.slideWidth - t.cx) * x).round();
    final int nextY = y == null
        ? t.y
        : ((_slides.presentation.slideHeight - t.cy) * y).round();
    _slides.applyTransform(shape, t.copyWith(x: nextX, y: nextY));
    _slides.refresh();
  }

  void _jumpWordPage(int index) {
    final int last = _word.pageCount < 1 ? 0 : _word.pageCount - 1;
    final int page = index.clamp(0, last);
    final double scale = _word.viewport.scale * (96 / 72);
    _word.viewport.origin = Offset(
      _word.viewport.origin.dx,
      _word.documentLaidOut.pageStackTop(page, scale),
    );
    _word.refreshView();
  }

  Widget _organizerPane(bool visible, Widget child) => ExcludeFocus(
    excluding: !visible,
    child: TickerMode(
      enabled: visible,
      child: RepaintBoundary(child: child),
    ),
  );

  Widget _editorPane(bool dark) => ExcludeFocus(
    excluding: _productivityActive,
    child: _app == SuiteApp.powerpoint && _slides.isPresenting
        ? ColoredBox(
            color: const Color(0xFF000000),
            child: Flex(
              direction: _narrow ? Axis.vertical : Axis.horizontal,
              children: <Widget>[
                Expanded(
                  child: QudsSlideEditor(
                    controller: _slides,
                    focusNode: _slideFocus,
                    config: _config,
                  ),
                ),
                if (_narrow)
                  Expanded(child: _presenterPane())
                else
                  SizedBox(width: 260, child: _presenterPane()),
              ],
            ),
          )
        : Column(
            children: <Widget>[
              _titleBar(),
              if (_openDocuments[_app]!.length > 1) _documentTabs(dark),
              if (_hasActiveFile || _opening) ...[
                _tabStrip(dark),
                _ribbon(),
                if (_showPasteOptions) _pasteOptionsBar(dark),
                Expanded(
                  // Panes must not carry state from
                  // one document to the next.
                  child: KeyedSubtree(
                    key: ObjectKey(_activeSession),
                    child: _body(dark),
                  ),
                ),
                _statusBar(),
              ] else
                Expanded(child: _closedFileView()),
            ],
          ),
  );

  Widget _body(bool dark) {
    return ColoredBox(
      color: dark ? const Color(0xFF121212) : const Color(0xFFD0D0D0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final assistantVisible =
              _studioAssistantEnabled &&
              _app == SuiteApp.word &&
              _showAssistant;
          final assistantOverlay =
              assistantVisible && constraints.maxWidth < 1040;
          final commentsBelow =
              _app == SuiteApp.word &&
              _showComments &&
              !assistantVisible &&
              constraints.maxWidth < 1040;
          final visualPane =
              _selectedOfficeVisual != null &&
              !assistantVisible &&
              !(_app == SuiteApp.powerpoint && _slides.isPresenting);
          final animationPane =
              _app == SuiteApp.powerpoint &&
              _animationPaneShown &&
              !_slides.isPresenting;
          final stage = Row(
            children: <Widget>[
              if (constraints.maxWidth >= 700 &&
                  (!assistantVisible || constraints.maxWidth >= 1400) &&
                  !(_app == SuiteApp.powerpoint && _slides.isPresenting) &&
                  (_app != SuiteApp.word || _showOutline) &&
                  (_app != SuiteApp.excel || _showSheetNav))
                _sidePane(dark),
              Expanded(child: _stage(dark)),
              if (_app == SuiteApp.word &&
                  _showComments &&
                  !commentsBelow &&
                  !assistantVisible)
                _wordCommentsPane(dark),
              if (visualPane && !_narrow)
                _visualPane(dark, math.min(260, constraints.maxWidth * 0.4)),
              if (animationPane && !_narrow) _animationPane(dark),
              if (assistantVisible && !assistantOverlay)
                SizedBox(width: 400, child: _assistantPane()),
            ],
          );
          if (assistantOverlay) {
            return Stack(
              children: [
                Positioned.fill(child: stage),
                PositionedDirectional(
                  top: 0,
                  bottom: 0,
                  end: 0,
                  width: math.min(400, constraints.maxWidth),
                  child: _assistantPane(),
                ),
              ],
            );
          }
          // Beside the page there is no room on a phone.
          final below = commentsBelow
              ? _wordCommentsPane(dark, expanded: true)
              : !_narrow
              ? null
              : visualPane
              ? _visualPane(dark, constraints.maxWidth)
              : animationPane
              ? _animationPane(dark)
              : null;
          if (below == null) return stage;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: stage),
              SizedBox(
                height: math.min(340, constraints.maxHeight * 0.45),
                child: below,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _assistantPane() => StudioAssistantPanel(
    key: _assistantPanelKey,
    controller: _word,
    documentId: _wordSession.documentId,
    documentName: _wordName,
    canMutate: _canMutate && !_printPreview && !_productivityActive,
    language: _language,
    client: _assistantClient ??=
        widget.assistantClientFactory?.call() ?? StudioAssistantClient(),
    settingsStore: _assistantSettings,
    onZoteroAction: _canRunZoteroCommand && studioZoteroDesktopAvailable
        ? (command) => _openZotero(command: command)
        : null,
    onOpenEditorTools: () => unawaited(_openAssistantTools(false)),
    onOpenFileTools: kIsWeb ? null : () => unawaited(_openAssistantTools(true)),
    onClose: () {
      setState(() => _showAssistant = false);
      _wordFocus.requestFocus();
    },
  );

  Future<void> _openAssistantTools(bool files) async {
    final app = _app;
    final session = _activeSession;
    final identity = session.documentId;
    final controller = session.controller;
    bool current() =>
        mounted &&
        !_productivityActive &&
        _app == app &&
        identical(session, _activeSession) &&
        (files || session.owns(identity));
    try {
      final allowCreate = files ? await _assistantWorkspaceAccess() : false;
      if (!mounted || !current() || allowCreate == null) return;
      final tools = files
          ? await pickStudioAssistantWorkspace(
              isCurrent: current,
              allowCreate: allowCreate,
            )
          : controller == null
          ? null
          : studioActiveAssistant(
              controller: controller,
              isCurrent: current,
              canEdit: _canMutate && !_printPreview,
              ocrModel: studioOcrModel,
              review: _reviewAssistantPlan,
            );
      if (!mounted || !current() || tools == null) return;
      final openFiles = await showStudioAssistantTools(
        _themedContext,
        title: files
            ? _t(
                'AI Assistant · Files',
                'KI-Assistent · Dateien',
                'مساعد الذكاء الاصطناعي · الملفات',
              )
            : _t(
                'AI Assistant · Current editor',
                'KI-Assistent · Aktueller Editor',
                'مساعد الذكاء الاصطناعي · المحرر الحالي',
              ),
        tools: tools,
        client: _assistantClient ??=
            widget.assistantClientFactory?.call() ?? StudioAssistantClient(),
        settingsStore: _assistantSettings,
        language: _language,
        offerFileWorkspace: !files && !kIsWeb,
      );
      if (openFiles && current()) await _openAssistantTools(true);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'The assistant workspace could not be opened.',
              'Der Arbeitsordner für den Assistenten konnte nicht geöffnet werden.',
              'تعذر فتح مساحة عمل المساعد.',
            ),
          ),
        ),
      );
    }
  }

  Future<bool?> _assistantWorkspaceAccess() => showDialog<bool>(
    context: _themedContext,
    builder: (context) => AlertDialog(
      title: Text(
        _t('File tool access', 'Zugriff auf Dateien', 'الوصول إلى الملفات'),
      ),
      content: Text(
        _t(
          'Choose file access for this session. Creating a file always requires approval.',
          'Wählen Sie den Dateizugriff für diese Sitzung. Das Erstellen von Dateien muss immer bestätigt werden.',
          'اختر نوع الوصول إلى الملفات لهذه الجلسة. يتطلب إنشاء ملف موافقتك دائمًا.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            _t(
              'Allow new files',
              'Neue Dateien erlauben',
              'السماح بملفات جديدة',
            ),
          ),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(_t('Read only', 'Nur lesen', 'قراءة فقط')),
        ),
      ],
    ),
  );

  Future<bool> _reviewAssistantPlan(Object before, Object after) async {
    const encoder = JsonEncoder.withIndent('  ');
    final macro = after is StudioMacroPreview ? after : null;
    return await showDialog<bool>(
          context: _themedContext,
          builder: (context) => AlertDialog(
            title: Text(
              _t(
                'Review editor changes',
                'Änderungen prüfen',
                'مراجعة التغييرات',
              ),
            ),
            scrollable: true,
            content: SizedBox(
              width: 580,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (macro != null) ...[
                    Text(_t('Plan operations', 'Planschritte', 'عمليات الخطة')),
                    for (final (index, step) in macro.steps.indexed)
                      ExpansionTile(
                        title: Text('${index + 1}. ${step.tool}'),
                        children: [
                          SelectableText(encoder.convert(step.arguments)),
                        ],
                      ),
                    ExpansionTile(
                      title: Text(
                        _t(
                          'Changed file parts (${macro.packageChanges.length})',
                          'Geänderte Dateiteile (${macro.packageChanges.length})',
                          'أجزاء الملف المتغيرة (${macro.packageChanges.length})',
                        ),
                      ),
                      children: [
                        SelectableText(encoder.convert(macro.packageChanges)),
                      ],
                    ),
                    const Divider(),
                  ],
                  Text(
                    _t(
                      'Before · Current view',
                      'Vorher · Aktuelle Ansicht',
                      'قبل · العرض الحالي',
                    ),
                  ),
                  SelectableText(encoder.convert(before)),
                  const Divider(),
                  Text(
                    _t(
                      'After · Current view',
                      'Nachher · Aktuelle Ansicht',
                      'بعد · العرض الحالي',
                    ),
                  ),
                  SelectableText(encoder.convert(macro?.view ?? after)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('Apply plan', 'Plan anwenden', 'تطبيق الخطة')),
              ),
            ],
          ),
        ) ==
        true;
  }

  Widget _stage(bool dark) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF1E1E1E) : Colors.white,
          boxShadow: const <BoxShadow>[
            BoxShadow(color: Color(0x33000000), blurRadius: 8),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            switch (_app) {
              SuiteApp.word => Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  QudsWordEditor(
                    key: ObjectKey(_word),
                    controller: _word,
                    focusNode: _wordFocus,
                    showReviewStatus: false,
                    enableImageDrop:
                        !_opening &&
                        (StudioWindow.isDesktop ||
                            kIsWeb ||
                            !Platform.environment.containsKey('FLUTTER_TEST')),
                    fileDropBuilder: StudioWindow.isDesktop
                        ? _wordDesktopDropTarget
                        : null,
                    onViewportChanged: _wordViewportChanged,
                    wrapsToWindow: _wordWraps && !_printPreview,
                    onImageDropRejected: () => _toast(
                      _t(
                        'Some images could not be imported. Use a supported image up to 12 MB.',
                        'Einige Bilder konnten nicht importiert werden. Verwenden Sie ein unterstütztes Bild bis 12 MB.',
                        'تعذر استيراد بعض الصور. استخدم صورة مدعومة لا يتجاوز حجمها 12 ميغابايت.',
                      ),
                    ),
                    onCommentContextMenuRequested: _showCommentCaretContext,
                    onRulerSettingsRequested: _openWordTabIndent,
                    config: _printPreview
                        ? _config.copyWith(
                            mode: OfficeInteractionMode.viewing,
                            showFormattingMarks: false,
                          )
                        : _config,
                  ),
                  if (_printPreview) _wordPrintPreviewBanner(),
                ],
              ),
              SuiteApp.excel => Column(
                children: <Widget>[
                  Expanded(
                    child: QudsSheetEditor(
                      controller: _sheet,
                      focusNode: _sheetFocus,
                      config: _config,
                    ),
                  ),
                  _excelSheetTabs(dark),
                ],
              ),
              SuiteApp.powerpoint => Column(
                children: <Widget>[
                  Expanded(
                    child: QudsSlideEditor(
                      controller: _slides,
                      focusNode: _slideFocus,
                      config: _config,
                    ),
                  ),
                  if (_showNotes && !_slides.isPresenting) _slideNotes(dark),
                ],
              ),
              SuiteApp.pdf => StudioPdfSurface(
                controller: _pdf,
                config: _config,
                options: _pdfViewerOptions,
                events: _pdfEvents,
                onDocumentProperties: _openPdfProperties,
                onRedactSelection: _canRedactPdf ? _openPdfRedaction : null,
                onFollowLink: (PdfLinkAction action) {
                  final String target =
                      action.uri ??
                      (action.pageIndex != null
                          ? '${_t('page', StudioStrings.de('page'), 'صفحة')} ${action.pageIndex! + 1}'
                          : '?');
                  if (_pdfPreventLinks && action.uri != null) {
                    _toast(
                      _t(
                        'Link blocked: $target',
                        'Link blockiert: $target',
                        'رابط بدون فتح: $target',
                      ),
                    );
                  }
                },
              ),
            },
            if (_findOpen && _app == SuiteApp.pdf)
              Positioned(top: 8, left: 8, right: 8, child: _pdfFindBar(dark)),
            if (_findOpen && _app != SuiteApp.pdf)
              Positioned(
                top: 0,
                bottom: 0,
                left: _arabic ? 0 : null,
                right: _arabic ? null : 0,
                child: StudioFindPane(
                  controller: _active,
                  strings: _strings,
                  accent: _accent,
                  replaceMode: _findReplace,
                  onReplaceMode: (bool value) {
                    setState(() => _findReplace = value);
                  },
                  onClose: _closeFind,
                ),
              ),
            if (_wordOpenPreview case final preview?)
              Positioned.fill(
                child: AbsorbPointer(
                  child: Column(
                    children: [
                      const LinearProgressIndicator(),
                      Expanded(
                        child: QudsWordEditor(
                          controller: preview,
                          enableLiveProofing: false,
                          showReviewStatus: false,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (_opening)
              _openProgressOverlay(dark),
          ],
        ),
      ),
    );
  }

  Widget _wordDesktopDropTarget(
    Widget canvas,
    Future<void> Function(Offset, List<WordDroppedFile>) importFiles,
  ) {
    // Keep native file drops in one plugin. The workspace target opens
    // documents, while this canvas target imports image files.
    return desktop.DropTarget(
      key: _wordFileDropKey,
      enable: !_productivityActive,
      onDragDone: (event) {
        final files = event.files.whereType<desktop.DropItemFile>().toList();
        if (files.any(_isDroppedDocument)) return;
        unawaited(
          importFiles(event.globalPosition, [
            for (final file in files) (read) => _readWordDropFile(file, read),
          ]),
        );
      },
      child: canvas,
    );
  }

  Future<Uint8List?> _readWordDropFile(
    desktop.DropItemFile file,
    Future<Uint8List?> Function(String) read,
  ) async {
    // Finder can grant immediate read access. Only resolve a bookmark if that
    // grant is missing, avoiding a platform-channel round trip on direct drops.
    final direct = await read(file.path);
    if (direct != null) return direct;
    final bookmark = file.extraAppleBookmark;
    if (bookmark == null || bookmark.isEmpty) return null;
    final drop = desktop.DesktopDrop.instance;
    var accessed = false;
    try {
      try {
        accessed = await drop.startAccessingSecurityScopedResource(
          bookmark: bookmark,
        );
      } on PlatformException {
        // Finder may also have granted direct access to this path.
      }
      return await read(file.path);
    } finally {
      if (accessed) {
        try {
          await drop.stopAccessingSecurityScopedResource(bookmark: bookmark);
        } on PlatformException {
          // A native bookmark failure must not discard an otherwise valid file.
        }
      }
    }
  }

  /// Accepts files dropped anywhere on the workspace, not only on the Word
  /// image target. A dropped document opens through the same path as Cmd+O.
  Widget _documentDropTarget(Color accent, Widget child) {
    if (kIsWeb) return child;
    return desktop.DropTarget(
      onDragEntered: (_) {
        if (!mounted || _documentDropActive) return;
        setState(() => _documentDropActive = true);
      },
      onDragExited: (_) {
        if (!mounted || !_documentDropActive) return;
        setState(() => _documentDropActive = false);
      },
      onDragDone: (details) {
        if (!mounted) return;
        setState(() => _documentDropActive = false);
        final imageTarget = _wordFileDropKey.currentContext?.findRenderObject();
        final overWordCanvas =
            _app == SuiteApp.word &&
            imageTarget is RenderBox &&
            imageTarget.hasSize &&
            imageTarget.paintBounds.contains(
              imageTarget.globalToLocal(details.globalPosition),
            );
        unawaited(
          _openDroppedFiles(details.files, overWordCanvas: overWordCanvas),
        );
      },
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          child,
          if (_documentDropActive)
            IgnorePointer(
              child: ColoredBox(
                color: accent.withValues(alpha: 0.08),
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent, width: 1.5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: Text(
                        _t(
                          'Drop a document to open it.',
                          'Dokument zum Öffnen ablegen.',
                          'أفلت مستندًا لفتحه.',
                        ),
                        style: TextStyle(
                          color: accent,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _droppedFileName(desktop.DropItemFile item) =>
      item.name.trim().isNotEmpty
      ? item.name
      : item.path.split(Platform.pathSeparator).last;

  bool _isDroppedDocument(desktop.DropItemFile item) {
    final name = _droppedFileName(item).toLowerCase();
    return StudioFiles.extensions.any(
      (extension) => name.endsWith('.$extension'),
    );
  }

  Future<void> _openDroppedFiles(
    List<desktop.DropItem> items, {
    required bool overWordCanvas,
  }) async {
    if (!_fileActionsAvailable) return;
    for (final item in items.whereType<desktop.DropItemFile>().where(
      _isDroppedDocument,
    )) {
      final name = _droppedFileName(item);
      final access = await _beginDroppedFileAccess(item, name);
      try {
        if (!mounted || !_fileActionsAvailable) return;
        Future<Uint8List?> read(String path) async {
          try {
            return await File(path).readAsBytes();
          } on FileSystemException {
            return null;
          }
        }

        final bytes = access == null
            ? await _readWordDropFile(item, read)
            : await read(access.path);
        if (!mounted) return;
        if (bytes == null || bytes.isEmpty) {
          _toast(_openFailureMessage(const FormatException('unreadable drop')));
          return;
        }
        await _openPickedFile(
          PickedOfficeFile(
            bytes: bytes,
            name: name,
            kind: StudioFiles.kindOf(name, bytes),
            path: access?.path ?? item.path,
          ),
          recentAccess: access,
        );
        return;
      } finally {
        await _releaseUnclaimedFileAccess(access);
      }
    }
    if (overWordCanvas) return;
    _toast(
      _t(
        'Drop a supported document (Writer, Calc, Impress, PDF).',
        'Ein unterstütztes Dokument ablegen (Writer, Calc, Impress, PDF).',
        'أفلت مستندًا مدعومًا (Writer أو Calc أو Impress أو PDF).',
      ),
    );
  }

  Future<StudioRecentAccess?> _beginDroppedFileAccess(
    desktop.DropItemFile item,
    String name,
  ) async {
    final bookmark = item.extraAppleBookmark;
    if (!StudioWindow.isMacOS || bookmark == null || bookmark.isEmpty) {
      return null;
    }
    try {
      return await _recentFiles.begin(
        StudioRecentFile(item.path, name, bookmark: base64Encode(bookmark)),
      );
    } on Object {
      // Older hosts and stale bookmarks can still allow a direct read.
      return null;
    }
  }

  Widget _wordPrintPreviewBanner() {
    final List<LaidOutPage> pages = _word.printPreviewPages();
    return Align(
      alignment: Alignment.topCenter,
      child: Material(
        color: const Color(0xEE2B579A),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _t(
                  'Print preview · ${pages.length} pages',
                  'Druckvorschau · ${pages.length} Seiten',
                  'معاينة طباعة · ${pages.length} صفحة',
                ),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
              IconButton(
                onPressed: () => _jumpWordPage(_word.visiblePageIndex - 1),
                icon: const Icon(Icons.chevron_left, color: Colors.white),
              ),
              IconButton(
                onPressed: () => _jumpWordPage(_word.visiblePageIndex + 1),
                icon: const Icon(Icons.chevron_right, color: Colors.white),
              ),
              IconButton(
                onPressed: () => setState(() => _printPreview = false),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _openProgressOverlay(bool dark) {
    final int percent = (_openProgress * 100).round().clamp(0, 100);
    final Color card = dark ? const Color(0xFF1E1E22) : Colors.white;
    final Color track = dark
        ? const Color(0xFF3A3A42)
        : const Color(0xFFE8E8EE);
    return ColoredBox(
      color: const Color(0xB3000000),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Material(
            color: card,
            elevation: 16,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[_accent, _accent.withValues(alpha: 0.55)],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: _accent.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.picture_as_pdf_rounded,
                          color: _accent,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _t(
                          'Preparing document',
                          StudioStrings.de('Preparing document'),
                          'جاري تجهيز المستند',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                          color: _officeTheme.chromeText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _openStatusLabel,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: _officeTheme.chromeText.withValues(
                            alpha: 0.65,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value:
                              _openHeavy &&
                                  _openStage == 'layout' &&
                                  _openProgress >= 0.82
                              ? null
                              : _openProgress.clamp(0.04, 1),
                          minHeight: 8,
                          backgroundColor: track,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '$percent%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _excelSheetTabs(bool dark) => StudioSheetTabs(
    controller: _sheet,
    strings: _strings,
    accent: _accent,
    foreground: _officeTheme.chromeText,
    dark: dark,
    enabled: _canMutate,
    run: (operation) => _navigateOffice(_sheet, operation),
  );

  void _addSheet() => _navigateOffice(
    _sheet,
    () => _sheet.addSheet(baseName: _t('Sheet', 'Tabelle', 'ورقة')),
  );

  void _deleteSheet() => _navigateOffice(
    _sheet,
    () => _sheet.deleteSheet(_sheet.activeSheetIndex),
  );

  OfficeVisual? get _selectedOfficeVisual {
    return switch (_app) {
      SuiteApp.word => _word.selectedVisual?.visual,
      SuiteApp.excel => _sheet.selectedDrawing?.visual,
      SuiteApp.powerpoint => _slides.selected?.visual,
      SuiteApp.pdf => null,
    };
  }

  void _mutateVisual(void Function(OfficeVisual visual) edit) {
    switch (_app) {
      case SuiteApp.word:
        _word.mutateSelectedVisual(edit);
      case SuiteApp.excel:
        _sheet.mutateSelectedDrawing(edit);
      case SuiteApp.powerpoint:
        _slides.mutateSelectedShapeVisual(edit);
      case SuiteApp.pdf:
        break;
    }
  }

  void _setChartKind(OfficeVisualKind kind, SheetChartShape shape) {
    if (_app == SuiteApp.excel) {
      _sheet.changeChartShape(shape);
    } else {
      _mutateVisual((visual) => visual.kind = kind);
    }
  }

  void _setPictureWrap(PictureWrap wrap) {
    if (_app == SuiteApp.word) {
      unawaited(_word.applySelectedPictureWrap(wrap));
    } else {
      _mutateVisual((visual) => visual.picture.wrap = wrap);
    }
  }

  Future<void> _tracePictureOutline(OfficeVisual visual) async {
    final controller = _word;
    final revision = controller.contentRevision;
    final traced = await controller.applySelectedPictureWrap(
      visual.picture.wrap,
      retraceOutline: true,
    );
    if (!traced &&
        mounted &&
        _app == SuiteApp.word &&
        identical(controller.selectedVisual?.visual, visual) &&
        revision == controller.contentRevision) {
      _toast(
        _t(
          'No transparent outline found',
          'Keine transparente Kontur gefunden',
          'لم يتم العثور على حدود شفافة',
        ),
      );
    }
  }

  Future<void> _editPictureOutline(OfficeVisual visual) async {
    final revision = _word.contentRevision;
    final points = await showStudioPictureOutlineDialog(
      context,
      visual,
      _language,
    );
    if (points != null &&
        mounted &&
        _app == SuiteApp.word &&
        identical(_word.selectedVisual?.visual, visual) &&
        _word.contentRevision == revision) {
      _word.setSelectedPictureOutline(points);
    }
  }

  void _deleteSelectedVisual() {
    switch (_app) {
      case SuiteApp.word:
        _word.deleteSelectedVisual();
      case SuiteApp.excel:
        _sheet.deleteSelectedDrawing();
      case SuiteApp.powerpoint:
        _slides.deleteSelectedShape();
      case SuiteApp.pdf:
        break;
    }
  }

  List<StudioRibbonGroup> _visualRibbon() {
    final OfficeVisual? visual = _selectedOfficeVisual;
    if (visual == null) {
      return const <StudioRibbonGroup>[];
    }
    if (visual.isPicture) {
      return <StudioRibbonGroup>[
        StudioRibbonGroup(
          id: 'picture-format',
          title: _t(
            'Picture format',
            StudioStrings.de('Picture format'),
            'تنسيق الصورة',
          ),
          children: <Widget>[
            _cmd(
              Icons.photo_library_outlined,
              _t('Replace', StudioStrings.de('Replace'), 'استبدال'),
              _canMutate ? _replaceSelectedPicture : null,
            ),
            _cmd(
              Icons.crop,
              _t('Crop', StudioStrings.de('Crop'), 'قص'),
              _canMutate ? _toggleWordPictureCrop : null,
              selected: _app == SuiteApp.word && _word.pictureCropMode,
            ),
            _cmd(
              Icons.crop_free,
              _t('Clear crop', StudioStrings.de('Clear crop'), 'إلغاء القص'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) {
                      v.picture
                        ..cropLeft = 0
                        ..cropTop = 0
                        ..cropRight = 0
                        ..cropBottom = 0;
                    })
                  : null,
            ),
            _cmd(
              Icons.rotate_right,
              _t('Rotate', StudioStrings.de('Rotate'), 'دوران'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) => v.rotateBy(90))
                  : null,
            ),
            _cmd(
              Icons.wb_sunny_outlined,
              _t('Bright', StudioStrings.de('Bright'), 'إضاءة'),
              _canMutate
                  ? () =>
                        _mutateVisual((OfficeVisual v) => v.bumpBrightness(0.1))
                  : null,
            ),
            _cmd(
              Icons.contrast,
              _t('Contrast', StudioStrings.de('Contrast'), 'تباين'),
              _canMutate
                  ? () =>
                        _mutateVisual((OfficeVisual v) => v.bumpContrast(0.15))
                  : null,
            ),
            _cmd(
              Icons.border_style,
              _t('Border', StudioStrings.de('Border'), 'إطار'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) => v.cycleBorder())
                  : null,
            ),
            _cmd(
              Icons.opacity,
              _t('Opacity', StudioStrings.de('Opacity'), 'شفافية'),
              _canMutate
                  ? () => _mutateVisual(
                      (OfficeVisual v) => v.bumpTransparency(0.1),
                    )
                  : null,
            ),
            _cmd(
              Icons.flip,
              _t('Flip H', StudioStrings.de('Flip H'), 'قلب أفقي'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) => v.toggleFlipH())
                  : null,
              selected: visual.picture.flipH,
            ),
            _cmd(
              Icons.flip_camera_android,
              _t('Flip V', StudioStrings.de('Flip V'), 'قلب عمودي'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) => v.toggleFlipV())
                  : null,
              selected: visual.picture.flipV,
            ),
            _cmd(
              Icons.wrap_text,
              _t('Wrap', StudioStrings.de('Wrap'), 'التفاف'),
              _canMutate
                  ? () => _setPictureWrap(
                      PictureWrap.values[(visual.picture.wrap.index + 1) %
                          PictureWrap.values.length],
                    )
                  : null,
            ),
            _cmd(
              Icons.aspect_ratio,
              _t('Lock', StudioStrings.de('Lock'), 'نسبة'),
              _canMutate
                  ? () => _mutateVisual(
                      (OfficeVisual v) =>
                          v.picture.lockAspect = !v.picture.lockAspect,
                    )
                  : null,
              selected: visual.picture.lockAspect,
            ),
            _cmd(
              Icons.blur_on,
              _t('Shadow', StudioStrings.de('Shadow'), 'ظل'),
              _canMutate
                  ? () => _mutateVisual(
                      (OfficeVisual v) => v.picture.shadow = !v.picture.shadow,
                    )
                  : null,
              selected: visual.picture.shadow,
            ),
            _cmd(
              Icons.restart_alt,
              _t('Reset', StudioStrings.de('Reset'), 'إعادة'),
              _canMutate
                  ? () => _mutateVisual((OfficeVisual v) => v.resetPicture())
                  : null,
            ),
            _cmd(
              Icons.delete_outline,
              _t('Delete', StudioStrings.de('Delete'), 'حذف'),
              _canMutate ? _deleteSelectedVisual : null,
            ),
          ],
        ),
      ];
    }
    return <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'chart-design',
        title: _t(
          'Chart design',
          StudioStrings.de('Chart design'),
          'تصميم المخطط',
        ),
        children: <Widget>[
          _cmd(
            Icons.bar_chart,
            _t('Column', StudioStrings.de('Column'), 'أعمدة'),
            _canMutate
                ? () => _setChartKind(
                    OfficeVisualKind.chartColumn,
                    SheetChartShape.columns,
                  )
                : null,
            selected: SheetChartShape.of(visual) == SheetChartShape.columns,
          ),
          _cmd(
            Icons.stacked_bar_chart,
            _t('Bar', StudioStrings.de('Bar'), 'شريطي'),
            _canMutate
                ? () => _setChartKind(
                    OfficeVisualKind.chartBar,
                    SheetChartShape.bars,
                  )
                : null,
            selected: SheetChartShape.of(visual) == SheetChartShape.bars,
          ),
          _cmd(
            Icons.pie_chart,
            _t('Pie', StudioStrings.de('Pie'), 'دائري'),
            _canMutate
                ? () => _setChartKind(
                    OfficeVisualKind.chartPie,
                    SheetChartShape.pie,
                  )
                : null,
            selected: SheetChartShape.of(visual) == SheetChartShape.pie,
          ),
          _cmd(
            Icons.show_chart,
            _t('Line', StudioStrings.de('Line'), 'خطي'),
            _canMutate
                ? () => _setChartKind(
                    OfficeVisualKind.chartLine,
                    SheetChartShape.lines,
                  )
                : null,
            selected: SheetChartShape.of(visual) == SheetChartShape.lines,
          ),
          if (_app == SuiteApp.excel) _chartShapes(change: true),
          _cmd(
            Icons.title,
            _t('Title', StudioStrings.de('Title'), 'عنوان'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) => v.cycleTitle(arabic: _arabic),
                  )
                : null,
          ),
          _cmd(
            Icons.add,
            _t('Point', StudioStrings.de('Point'), 'نقطة'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) => v.addSamplePoint(arabic: _arabic),
                  )
                : null,
          ),
          _cmd(
            Icons.remove,
            _t('Remove', StudioStrings.de('Remove'), 'حذف نقطة'),
            _canMutate && visual.points.length > 1
                ? () => _mutateVisual((OfficeVisual v) => v.removeLastPoint())
                : null,
          ),
          _cmd(
            Icons.legend_toggle,
            _t('Legend', StudioStrings.de('Legend'), 'وسيلة إيضاح'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) =>
                        v.chart.showLegend = !v.chart.showLegend,
                  )
                : null,
            selected: visual.chart.showLegend,
          ),
          _cmd(
            Icons.label_outline,
            _t('Labels', StudioStrings.de('Labels'), 'تسميات'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) =>
                        v.chart.showDataLabels = !v.chart.showDataLabels,
                  )
                : null,
            selected: visual.chart.showDataLabels,
          ),
          _cmd(
            Icons.grid_4x4,
            _t('Axes', StudioStrings.de('Axes'), 'محاور'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) => v.chart.showAxes = !v.chart.showAxes,
                  )
                : null,
            selected: visual.chart.showAxes,
          ),
          _cmd(
            Icons.grid_on,
            _t('Grid', StudioStrings.de('Grid'), 'خطوط شبكة'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) =>
                        v.chart.showGridlines = !v.chart.showGridlines,
                  )
                : null,
            selected: visual.chart.showGridlines,
          ),
          _cmd(
            Icons.place,
            _t('Legend pos', StudioStrings.de('Legend pos'), 'موضع الإيضاح'),
            _canMutate
                ? () => _mutateVisual((OfficeVisual v) => v.cycleLegendPos())
                : null,
          ),
          _cmd(
            Icons.title,
            _t('Show title', StudioStrings.de('Show title'), 'إظهار العنوان'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) => v.chart.showTitle = !v.chart.showTitle,
                  )
                : null,
            selected: visual.chart.showTitle,
          ),
          _cmd(
            Icons.percent,
            _t('Percent', StudioStrings.de('Percent'), 'نسب'),
            _canMutate
                ? () => _mutateVisual(
                    (OfficeVisual v) =>
                        v.chart.showPercent = !v.chart.showPercent,
                  )
                : null,
            selected: visual.chart.showPercent,
          ),
          _cmd(
            Icons.delete_outline,
            _t('Delete', StudioStrings.de('Delete'), 'حذف'),
            _canMutate ? _deleteSelectedVisual : null,
          ),
        ],
      ),
    ];
  }

  void _toggleWordPictureCrop() {
    if (_app == SuiteApp.word) {
      _word.togglePictureCropMode();
      return;
    }
    _mutateVisual((OfficeVisual v) => v.cropBy(0.06));
  }

  Future<void> _replaceSelectedPicture() async {
    final Uint8List? bytes = await StudioFiles.pickImage();
    if (bytes == null) {
      return;
    }
    _mutateVisual((OfficeVisual v) {
      v
        ..kind = OfficeVisualKind.picture
        ..imageBytes = bytes
        ..resetPicture();
    });
  }

  Widget _visualPane(bool dark, double width) {
    final OfficeVisual? visual = _selectedOfficeVisual;
    if (visual == null) {
      return const SizedBox.shrink();
    }
    return Material(
      color: dark ? const Color(0xFF242424) : const Color(0xFFF3F3F3),
      child: SizedBox(
        width: width,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 12),
          children: <Widget>[
            StudioPaneTitle(
              text: visual.isPicture
                  ? (_t(
                      'Picture format',
                      StudioStrings.de('Picture format'),
                      'تنسيق الصورة',
                    ))
                  : (_t(
                      'Chart editor',
                      StudioStrings.de('Chart editor'),
                      'تحرير المخطط',
                    )),
              accent: _accent,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Text(
                visual.title.isEmpty ? _visualTitle(visual.kind) : visual.title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _officeTheme.chromeText,
                ),
              ),
            ),
            if (visual.isPicture) ...<Widget>[
              _visualFact(
                _t('Alt text', StudioStrings.de('Alt text'), 'نص بديل'),
                visual.picture.altDescription.isEmpty
                    ? visual.title
                    : visual.picture.altDescription,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: StudioPictureWrap(
                  value: visual.picture.wrap,
                  language: _language,
                  onChanged: _canMutate ? _setPictureWrap : null,
                  side: _app == SuiteApp.word ? visual.picture.wrapSide : null,
                  onSideChanged: _canMutate && _app == SuiteApp.word
                      ? (side) => _mutateVisual(
                          (visual) => visual.picture.wrapSide = side,
                        )
                      : null,
                  onTraceOutline:
                      _canMutate &&
                          _app == SuiteApp.word &&
                          _word.canTraceSelectedPictureOutline
                      ? () => unawaited(_tracePictureOutline(visual))
                      : null,
                  onEditOutline: _canMutate && _app == SuiteApp.word
                      ? () => unawaited(_editPictureOutline(visual))
                      : null,
                ),
              ),
              _visualSlider(
                _t('Rotation', StudioStrings.de('Rotation'), 'دوران'),
                visual.picture.rotationDeg,
                0,
                359,
                '${visual.picture.rotationDeg.round()}°',
                (double v) => _mutateVisual(
                  (OfficeVisual vis) => vis.picture.rotationDeg = v,
                ),
              ),
              _visualSlider(
                _t('Brightness', StudioStrings.de('Brightness'), 'إضاءة'),
                visual.picture.brightness,
                -0.5,
                0.5,
                visual.picture.brightness.toStringAsFixed(2),
                (double v) => _mutateVisual(
                  (OfficeVisual vis) => vis.picture.brightness = v,
                ),
              ),
              _visualSlider(
                _t('Contrast', StudioStrings.de('Contrast'), 'تباين'),
                visual.picture.contrast,
                0.5,
                1.8,
                visual.picture.contrast.toStringAsFixed(2),
                (double v) => _mutateVisual(
                  (OfficeVisual vis) => vis.picture.contrast = v,
                ),
              ),
              _visualSlider(
                _t('Transparency', StudioStrings.de('Transparency'), 'شفافية'),
                visual.picture.transparency,
                0,
                1,
                '${(visual.picture.transparency * 100).round()}%',
                (double v) => _mutateVisual(
                  (OfficeVisual vis) => vis.picture.transparency = v,
                ),
              ),
              _visualSlider(
                _t('Crop', StudioStrings.de('Crop'), 'قص'),
                visual.picture.cropLeft,
                0,
                0.4,
                '${(visual.picture.cropLeft * 100).round()}%',
                (double v) => _mutateVisual((OfficeVisual vis) {
                  vis.picture
                    ..cropLeft = v
                    ..cropTop = v
                    ..cropRight = v
                    ..cropBottom = v;
                }),
              ),
              _visualSlider(
                _t(
                  'Border width',
                  StudioStrings.de('Border width'),
                  'عرض الإطار',
                ),
                visual.picture.borderWidth,
                0,
                12,
                visual.picture.borderWidth.toStringAsFixed(1),
                (double v) => _mutateVisual((OfficeVisual vis) {
                  vis.picture.borderWidth = v;
                  if (v > 0 && vis.picture.borderColor.isEmpty) {
                    vis.picture.borderColor = '2B579A';
                  }
                }),
              ),
            ] else ...<Widget>[
              SwitchListTile(
                dense: true,
                title: Text(
                  _t('Legend', StudioStrings.de('Legend'), 'وسيلة إيضاح'),
                  style: TextStyle(
                    fontSize: 12,
                    color: _officeTheme.chromeText,
                  ),
                ),
                value: visual.chart.showLegend,
                onChanged: _canMutate
                    ? (bool v) => _mutateVisual(
                        (OfficeVisual vis) => vis.chart.showLegend = v,
                      )
                    : null,
              ),
              SwitchListTile(
                dense: true,
                title: Text(
                  _t(
                    'Data labels',
                    StudioStrings.de('Data labels'),
                    'تسميات البيانات',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: _officeTheme.chromeText,
                  ),
                ),
                value: visual.chart.showDataLabels,
                onChanged: _canMutate
                    ? (bool v) => _mutateVisual(
                        (OfficeVisual vis) => vis.chart.showDataLabels = v,
                      )
                    : null,
              ),
              SwitchListTile(
                dense: true,
                title: Text(
                  _t('Axes', StudioStrings.de('Axes'), 'محاور'),
                  style: TextStyle(
                    fontSize: 12,
                    color: _officeTheme.chromeText,
                  ),
                ),
                value: visual.chart.showAxes,
                onChanged: _canMutate
                    ? (bool v) => _mutateVisual(
                        (OfficeVisual vis) => vis.chart.showAxes = v,
                      )
                    : null,
              ),
              SwitchListTile(
                dense: true,
                title: Text(
                  _t('Gridlines', StudioStrings.de('Gridlines'), 'خطوط الشبكة'),
                  style: TextStyle(
                    fontSize: 12,
                    color: _officeTheme.chromeText,
                  ),
                ),
                value: visual.chart.showGridlines,
                onChanged: _canMutate
                    ? (bool v) => _mutateVisual(
                        (OfficeVisual vis) => vis.chart.showGridlines = v,
                      )
                    : null,
              ),
              _visualFact(
                _t(
                  'Legend position',
                  StudioStrings.de('Legend position'),
                  'موضع الإيضاح',
                ),
                visual.chart.legendPos.name,
              ),
              _visualSlider(
                _t('Gap width', StudioStrings.de('Gap width'), 'فجوة الأعمدة'),
                visual.chart.gapWidth.toDouble(),
                0,
                400,
                '${visual.chart.gapWidth}',
                (double v) => _mutateVisual(
                  (OfficeVisual vis) => vis.chart.gapWidth = v.round(),
                ),
              ),
              for (int i = 0; i < visual.points.length; i++)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 8,
                    backgroundColor: Color(
                      0xFF000000 |
                          (int.tryParse(visual.points[i].color, radix: 16) ??
                              0x4472C4),
                    ),
                  ),
                  title: Text(
                    '${visual.points[i].label}  ${visual.points[i].value.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: _officeTheme.chromeText,
                    ),
                  ),
                  onTap: _canMutate
                      ? () => _mutateVisual(
                          (OfficeVisual v) => v.cyclePointColor(i),
                        )
                      : null,
                  trailing: SizedBox(
                    width: 72,
                    child: Row(
                      children: <Widget>[
                        InkWell(
                          onTap: _canMutate
                              ? () => _mutateVisual(
                                  (OfficeVisual v) => v.bumpPointValue(i, -5),
                                )
                              : null,
                          child: const Icon(Icons.remove, size: 16),
                        ),
                        InkWell(
                          onTap: _canMutate
                              ? () => _mutateVisual(
                                  (OfficeVisual v) => v.bumpPointValue(i, 5),
                                )
                              : null,
                          child: const Icon(Icons.add, size: 16),
                        ),
                        InkWell(
                          onTap: _canMutate
                              ? () => _mutateVisual(
                                  (OfficeVisual v) =>
                                      v.cyclePointLabel(i, arabic: _arabic),
                                )
                              : null,
                          child: const Icon(Icons.text_fields, size: 16),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _visualFact(String label, String value) {
    return ListTile(
      dense: true,
      title: Text(
        label,
        style: TextStyle(fontSize: 11, color: _officeTheme.chromeText),
      ),
      trailing: Text(
        value,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: _accent,
        ),
      ),
    );
  }

  Widget _visualSlider(
    String label,
    double value,
    double min,
    double max,
    String display,
    void Function(double value) onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: _officeTheme.chromeText,
                  ),
                ),
              ),
              Text(
                display,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _accent,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              activeTrackColor: _accent,
              thumbColor: _accent,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: _canMutate ? onChanged : null,
            ),
          ),
        ],
      ),
    );
  }

  bool get _animationPaneShown => _narrow ? _showNarrowAnimPane : _showAnimPane;

  void _toggleAnimationPane() => setState(() {
    if (_narrow) {
      _showNarrowAnimPane = !_showNarrowAnimPane;
    } else {
      _showAnimPane = !_showAnimPane;
    }
  });

  Widget _animationPane(bool dark) {
    final List<PmlShapeAnimation> anims = _slides.slide.animations;
    var clickNo = 0;
    return Material(
      color: dark ? const Color(0xFF242424) : const Color(0xFFF3F3F3),
      child: SizedBox(
        width: 280,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            StudioPaneTitle(
              text: _t(
                'Animation pane',
                StudioStrings.de('Animation pane'),
                'جزء الحركة',
              ),
              accent: _accent,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Text(
                anims.isEmpty
                    ? _t(
                        'Select a shape, then add an effect.',
                        'Form auswählen, dann einen Effekt hinzufügen.',
                        'حدد شكلاً ثم اختر حركة من الشريط.',
                      )
                    : '${anims.length} ${_t('effects', StudioStrings.de('effects'), 'حركة')}',
                style: TextStyle(
                  fontSize: 11,
                  color: _officeTheme.chromeText.withValues(alpha: 0.7),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: anims.length,
                itemBuilder: (BuildContext context, int i) {
                  final PmlShapeAnimation anim = anims[i];
                  if (i == 0 || anim.trigger == PmlAnimTrigger.onClick) {
                    clickNo++;
                  }
                  final bool on = _slides.selectedAnimationIndex == i;
                  final String shapeName = _slides.slide.shapes
                      .firstWhere(
                        (PmlShape s) => s.id == anim.shapeId,
                        orElse: () => PmlShape(
                          id: anim.shapeId,
                          name: '#${anim.shapeId}',
                        ),
                      )
                      .name;
                  final Color tone = switch (anim.category) {
                    PmlAnimClass.entrance => const Color(0xFF217346),
                    PmlAnimClass.emphasis => const Color(0xFFC9A227),
                    PmlAnimClass.exit => const Color(0xFFB7472A),
                    PmlAnimClass.motion => const Color(0xFF2B579A),
                  };
                  return ListTile(
                    dense: true,
                    selected: on,
                    selectedTileColor: _accent.withValues(alpha: 0.12),
                    leading: CircleAvatar(
                      radius: 12,
                      backgroundColor: tone,
                      child: Text(
                        '$clickNo',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    title: Text(
                      _animationLabel(anim.preset),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _officeTheme.chromeText,
                      ),
                    ),
                    subtitle: Text(
                      '$shapeName · ${_triggerLabel(anim.trigger)}'
                      '${anim.delayMs > 0 ? ' · ${anim.delayMs}ms' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: _officeTheme.chromeText.withValues(alpha: 0.7),
                      ),
                    ),
                    onTap: () => _slides.selectAnimation(i),
                  );
                },
              ),
            ),
            if (anims.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Wrap(
                  spacing: 4,
                  children: <Widget>[
                    _icon(
                      Icons.keyboard_arrow_up,
                      _t('Up', StudioStrings.de('Up'), 'أعلى'),
                      _slides.selectedAnimationIndex == null
                          ? null
                          : () => _slides.moveShapeAnimation(
                              _slides.selectedAnimationIndex!,
                              -1,
                            ),
                    ),
                    _icon(
                      Icons.keyboard_arrow_down,
                      _t('Down', StudioStrings.de('Down'), 'أسفل'),
                      _slides.selectedAnimationIndex == null
                          ? null
                          : () => _slides.moveShapeAnimation(
                              _slides.selectedAnimationIndex!,
                              1,
                            ),
                    ),
                    _icon(
                      Icons.delete_outline,
                      _t('Remove', StudioStrings.de('Remove'), 'حذف'),
                      _slides.selectedAnimationIndex == null
                          ? null
                          : () => _slides.removeShapeAnimation(
                              _slides.selectedAnimationIndex!,
                            ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _presenterPane() {
    final Duration elapsed = _slides.presenterElapsed;
    final String clock =
        '${elapsed.inMinutes.toString().padLeft(2, '0')}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    final int? next = _slides.nextVisibleSlide;
    final String nextText = next == null
        ? (_t('End', StudioStrings.de('End'), 'النهاية'))
        : _slides.presentation.slides[next].notes.isEmpty
        ? '${_t('Slide', StudioStrings.de('Slide'), 'الشريحة')} ${next + 1}'
        : _slides.presentation.slides[next].notes;
    return ColoredBox(
      color: const Color(0xFF1A1A1A),
      // Long notes and low windows need more room than there is.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _t(
                      'Presenter',
                      StudioStrings.de('Presenter'),
                      'عرض المقدّم',
                    ),
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _slides.pausePresenter,
                  icon: Icon(
                    _slides.presenterPaused ? Icons.play_arrow : Icons.pause,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ],
            ),
            Text(
              clock,
              style: const TextStyle(color: Color(0xFF8CD3FF), fontSize: 28),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 72,
              child: IgnorePointer(
                child: SlideStage(
                  slide: _slides.slide,
                  master: _slides.presentation.master,
                  preview: true,
                  config: _config.copyWith(
                    mode: OfficeInteractionMode.viewing,
                    showSlideHandles: false,
                    showRulers: false,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _slides.presentation.slides.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(width: 6),
                itemBuilder: (BuildContext context, int i) {
                  final bool on = i == _slides.activeSlideIndex;
                  return GestureDetector(
                    onTap: () => _slides.setActiveSlide(i),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: on ? _accent : const Color(0xFF555555),
                          width: on ? 2 : 1,
                        ),
                      ),
                      child: SizedBox(
                        width: 72,
                        child: IgnorePointer(
                          child: SlideStage(
                            slide: _slides.presentation.slides[i],
                            master: _slides.presentation.master,
                            preview: true,
                            config: _config.copyWith(
                              mode: OfficeInteractionMode.viewing,
                              showSlideHandles: false,
                              showRulers: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _t(
                'This slide',
                StudioStrings.de('This slide'),
                'ملاحظات هذه الشريحة',
              ),
              style: const TextStyle(color: Color(0xFFBBBBBB), fontSize: 11),
            ),
            Text(
              _slides.slide.notes.isEmpty
                  ? (_t('No notes', StudioStrings.de('No notes'), 'لا ملاحظات'))
                  : _slides.slide.notes,
              style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 13),
            ),
            const SizedBox(height: 12),
            Text(
              _t('Next', StudioStrings.de('Next'), 'التالي'),
              style: const TextStyle(color: Color(0xFFBBBBBB), fontSize: 11),
            ),
            Text(
              nextText,
              style: const TextStyle(color: Color(0xFFE0E0E0), fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  void _syncSlideNotesField() {
    if (_notesSlideIndex == _slides.activeSlideIndex &&
        _slideNotesEdit.text == _slides.slide.notes) {
      return;
    }
    _notesSlideIndex = _slides.activeSlideIndex;
    if (_slideNotesEdit.text != _slides.slide.notes) {
      _slideNotesEdit.value = TextEditingValue(
        text: _slides.slide.notes,
        selection: TextSelection.collapsed(offset: _slides.slide.notes.length),
      );
    }
  }

  Widget _slideNotes(bool dark) {
    _syncSlideNotesField();
    return Material(
      color: dark ? const Color(0xFF242424) : const Color(0xFFF7F7F7),
      child: SizedBox(
        height: 88,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                _t(
                  'Presenter notes',
                  StudioStrings.de('Presenter notes'),
                  'ملاحظات المحاضر',
                ),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: _accent,
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: TextField(
                  controller: _slideNotesEdit,
                  enabled: _canMutate,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 12,
                    color: _officeTheme.chromeText,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: _t(
                      'Type speaker notes…',
                      'Sprechernotizen eingeben…',
                      'اكتب ملاحظات المتحدث…',
                    ),
                  ),
                  onChanged: _slides.setSpeakerNotes,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sidePane(bool dark) {
    final Color bg = dark ? const Color(0xFF242424) : const Color(0xFFF3F3F3);
    return Material(
      color: bg,
      child: SizedBox(
        width: 268,
        child: switch (_app) {
          SuiteApp.word => _wordNav(),
          SuiteApp.excel => _sheetNav(),
          SuiteApp.powerpoint => _slideNav(),
          SuiteApp.pdf => _pdfNav(),
        },
      ),
    );
  }

  Widget _wordNav() {
    final List<WmlHeadingRef> headings = WordToc.headings(_word.document);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StudioPaneTitle(
          text: _t('Outline', StudioStrings.de('Outline'), 'المخطط'),
          accent: _accent,
        ),
        Expanded(
          child: ListView(
            children: <Widget>[
              for (final WmlHeadingRef heading in headings)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsetsDirectional.only(
                    start: 12 + (heading.level - 1) * 12,
                    end: 8,
                  ),
                  selected: _word.documentCaret.paragraphIndex == heading.index,
                  selectedTileColor: _accent.withValues(alpha: 0.12),
                  title: Text(
                    heading.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: heading.level == 1 ? 13 : 12,
                      fontWeight: heading.level == 1
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: _officeTheme.chromeText,
                    ),
                  ),
                  onTap: () => _word.jumpToParagraph(heading.index),
                ),
              const Divider(height: 1),
              StudioPaneTitle(
                text: _t(
                  'Properties',
                  StudioStrings.de('Properties'),
                  'الخصائص',
                ),
                accent: _accent,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Text(
                  _t(
                    'Try from the ribbon',
                    StudioStrings.de('Try from the ribbon'),
                    'جرّب من الشريط',
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    color: _officeTheme.chromeText.withValues(alpha: 0.7),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  children: <Widget>[
                    StudioMetaChip(
                      label: _t(
                        'Bold / Italic',
                        StudioStrings.de('Bold / Italic'),
                        'عريض / مائل',
                      ),
                      accent: _accent,
                    ),
                    StudioMetaChip(
                      label: _t(
                        '3×3 table',
                        StudioStrings.de('3×3 table'),
                        'جدول ٣×٣',
                      ),
                      accent: _accent,
                    ),
                    StudioMetaChip(
                      label: _t(
                        'Page break',
                        StudioStrings.de('Page break'),
                        'فاصل صفحة',
                      ),
                      accent: _accent,
                    ),
                    StudioMetaChip(
                      label: 'RTL / LTR',
                      accent: const Color(0xFF217346),
                    ),
                    StudioMetaChip(
                      label: 'Ctrl+Z',
                      accent: const Color(0xFFB7472A),
                      tone: const Color(0xFFB7472A),
                    ),
                    StudioMetaChip(
                      label: _t(
                        'Select word',
                        StudioStrings.de('Select word'),
                        'تحديد كلمة',
                      ),
                      accent: const Color(0xFFC9A227),
                      tone: const Color(0xFFC9A227),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sheetNav() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StudioPaneTitle(
          text: _t('Sheets', StudioStrings.de('Sheets'), 'الأوراق'),
          accent: _accent,
        ),
        for (int i = 0; i < _sheet.workbook.sheets.length; i++)
          if (!_sheet.workbook.sheets[i].hidden)
            ListTile(
              dense: true,
              leading: Icon(
                Icons.table_chart_outlined,
                color: _accent,
                size: 18,
              ),
              selected: i == _sheet.activeSheetIndex,
              selectedTileColor: _accent.withValues(alpha: 0.12),
              title: Text(_sheet.workbook.sheets[i].name),
              subtitle: Text(
                studioCells(
                  _language,
                  _sheet.workbook.sheets[i].allCells.length,
                ),
              ),
              onTap: () =>
                  _navigateOffice(_sheet, () => _sheet.setActiveSheet(i)),
            ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            '${_t('Cell', StudioStrings.de('Cell'), 'الخلية')} ${_sheet.selectionAddress}\n'
            '${_sheet.formulaBarText}',
            style: TextStyle(fontSize: 12, color: _officeTheme.chromeText),
          ),
        ),
      ],
    );
  }

  Widget _pdfNav() {
    final file = _pdf.file;
    final PdfOutlineNode? outline = file?.outline;
    _pdfOutline.attach(file, outline);
    final bool hasOutline = outline != null && outline.children.isNotEmpty;
    final bool showOutlineTab = hasOutline || _canEditPdfNavigation;
    final bool showReading = file != null && file.pageCount > 0;
    final int tab = switch (_pdfSideTab) {
      1 when showOutlineTab => 1,
      2 when showReading => 2,
      _ => 0,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: switch (tab) {
            1 => _pdfOutlinePane(outline),
            2 => StudioPdfReadingPane(
              key: ObjectKey(file),
              controller: _pdf,
              t: _t,
              onOpenStandards: () =>
                  _openPdfProperties(standards: true, fromNavigation: true),
            ),
            _ => _pdfThumbsPane(),
          },
        ),
        if (showOutlineTab || showReading)
          _pdfSideTabBar(
            tab,
            showOutlineTab: showOutlineTab,
            showReading: showReading,
          ),
      ],
    );
  }

  Widget _pdfSideTabBar(
    int tab, {
    required bool showOutlineTab,
    required bool showReading,
  }) {
    Widget iconTab({
      required IconData icon,
      required int index,
      required String tip,
    }) {
      final bool selected = tab == index;
      return Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _updateNavigationState(() => _pdfSideTab = index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 40,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? _accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              icon,
              size: 20,
              color: selected
                  ? _accent
                  : _officeTheme.chromeText.withValues(alpha: 0.55),
            ),
          ),
        ),
      );
    }

    return Material(
      color: _officeTheme.chromeFill,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: _officeTheme.chromeText.withValues(alpha: 0.12),
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            iconTab(
              icon: Icons.grid_view_rounded,
              index: 0,
              tip: _t(
                'Page previews',
                StudioStrings.de('Page previews'),
                'معاينة الصفحات',
              ),
            ),
            if (showOutlineTab)
              iconTab(
                icon: Icons.format_list_bulleted_rounded,
                index: 1,
                tip: _t('Outline', StudioStrings.de('Outline'), 'المخطط'),
              ),
            if (showReading)
              iconTab(
                icon: Icons.menu_book_outlined,
                index: 2,
                tip: _pdfReadingOrderLabel,
              ),
          ],
        ),
      ),
    );
  }

  void _dismissPdfNavigationMenu() {
    OfficeContextMenu.dismiss(_pdfNavigationMenu);
    _pdfNavigationMenu = null;
    _pdfNavigationMenuFile = null;
  }

  void _showPdfNavigationMenu(
    BuildContext sourceContext,
    Offset globalPosition, {
    int? page,
    VoidCallback? onGoTo,
    bool bookmark = false,
    String? bookmarkTitle,
    String? bookmarkLocation,
    bool branchExpanded = false,
    VoidCallback? onToggleBranch,
    List<StudioMenuAction> editActions = const [],
  }) {
    _dismissPdfNavigationMenu();
    final file = _pdf.file;
    _pdfNavigationMenu = showStudioPdfNavigationMenu(
      context: sourceContext,
      globalPosition: globalPosition,
      t: _t,
      pageIndex: page,
      pageLabel: page == null ? null : file?.pageAt(page).label,
      onGoTo: onGoTo,
      bookmark: bookmark,
      bookmarkTitle: bookmarkTitle,
      bookmarkLocation: bookmarkLocation,
      branchExpanded: branchExpanded,
      onToggleBranch: onToggleBranch,
      editActions: editActions,
      onDismiss: () {
        _pdfNavigationMenu = null;
        _pdfNavigationMenuFile = null;
      },
    );
    if (_pdfNavigationMenu != null) _pdfNavigationMenuFile = file;
  }

  Widget _pdfThumbsPane() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioPaneTitle(
          text: _t(
            'Page previews',
            StudioStrings.de('Page previews'),
            'معاينة الصفحات',
          ),
          accent: _accent,
        ),
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: _pdfViewportPage,
            builder: (context, _, _) => StudioPdfThumbnails(
              lists: _pdf.lists,
              currentPage: _pdf.pageIndex,
              accent: _accent,
              textColor: _officeTheme.chromeText.withValues(alpha: 0.7),
              label: (index, selected) =>
                  '${_t('Page', StudioStrings.de('Page'), 'صفحة')} ${index + 1}'
                  '${_pdfPageLabelSuffix(index)}'
                  '${selected ? _t('  ·  current', StudioStrings.de('  ·  current'), '  ·  الحالية') : ''}',
              annotations: (index) => _pdf.file?.annotsOn(index) ?? const [],
              onGoTo: _pdf.goToPage,
              onContextMenu: (context, position, index) =>
                  _showPdfNavigationMenu(
                    context,
                    position,
                    page: index,
                    onGoTo: () => _pdf.goToPage(index),
                    editActions: _pdfThumbnailEditActions(index),
                  ),
            ),
          ),
        ),
      ],
    );
  }

  List<StudioMenuAction> _pdfThumbnailEditActions(int index) {
    return [
      _pdfOrganizeAction(page: index),
      if (_canEditPdfNavigation)
        StudioMenuAction(
          id: 'pdf-add-bookmark',
          label: _pdfAddBookmarkLabel,
          icon: Icons.bookmark_add_outlined,
          onSelected: () => _editPdfBookmark(page: index),
        ),
      if (_canEditPdfNavigation)
        StudioMenuAction(
          id: 'pdf-page-numbering',
          label: _pdfPageNumberingLabel,
          icon: Icons.format_list_numbered,
          onSelected: () => _editPdfPageLabels(page: index),
        ),
    ];
  }

  List<StudioMenuAction> _pdfBookmarkEditActions(PdfOutlineNode node) {
    if (!_canEditPdfNavigation) return const [];
    final controller = _pdf;
    final file = controller.file;
    final moves = [
      (
        move: PdfBookmarkMove.up,
        label: _t(
          'Move bookmark up',
          'Lesezeichen nach oben',
          'نقل الإشارة لأعلى',
        ),
        icon: Icons.arrow_upward,
      ),
      (
        move: PdfBookmarkMove.down,
        label: _t(
          'Move bookmark down',
          'Lesezeichen nach unten',
          'نقل الإشارة لأسفل',
        ),
        icon: Icons.arrow_downward,
      ),
      (
        move: PdfBookmarkMove.indent,
        label: _t(
          'Nest under previous bookmark',
          'Unter vorheriges Lesezeichen einordnen',
          'وضع تحت الإشارة السابقة',
        ),
        icon: Icons.format_indent_increase,
      ),
      (
        move: PdfBookmarkMove.outdent,
        label: _t(
          'Move bookmark out one level',
          'Lesezeichen eine Ebene höher',
          'رفع الإشارة مستوى واحدًا',
        ),
        icon: Icons.format_indent_decrease,
      ),
    ];
    bool current() => _canEditPdfNavigation && identical(file, _pdf.file);
    return [
      StudioMenuAction(
        id: 'edit-bookmark',
        label: _t(
          'Edit bookmark…',
          'Lesezeichen bearbeiten…',
          'تحرير الإشارة المرجعية…',
        ),
        icon: Icons.edit_outlined,
        onSelected: () {
          if (current()) unawaited(_editPdfBookmark(node: node));
        },
      ),
      StudioMenuAction(
        id: 'add-child',
        label: _t(
          'Add child bookmark…',
          'Untergeordnetes Lesezeichen hinzufügen…',
          'إضافة إشارة فرعية…',
        ),
        icon: Icons.playlist_add,
        onSelected: () {
          if (current()) unawaited(_editPdfBookmark(parent: node));
        },
      ),
      StudioMenuAction(
        id: 'retarget-bookmark',
        label: _t(
          'Set to current view',
          'Auf aktuelle Ansicht setzen',
          'تعيين إلى العرض الحالي',
        ),
        icon: Icons.center_focus_strong,
        onSelected: () {
          if (!current()) return;
          final saved = controller.setBookmarkToCurrentView(node);
          if (saved != null) _revealPdfBookmark(saved);
        },
      ),
      for (final item in moves)
        if (controller.canMoveBookmark(node, item.move))
          StudioMenuAction(
            id: 'move-bookmark-${item.move.name}',
            label: item.label,
            icon: item.icon,
            onSelected: () {
              if (!current()) return;
              final moved = controller.moveBookmark(node, item.move);
              if (moved != null) _revealPdfBookmark(moved);
            },
          ),
      StudioMenuAction(
        id: 'delete-bookmark',
        label: node.children.isEmpty
            ? _t(
                'Delete bookmark',
                'Lesezeichen löschen',
                'حذف الإشارة المرجعية',
              )
            : _t(
                'Delete bookmark and children',
                'Lesezeichen mit Untereinträgen löschen',
                'حذف الإشارة وفروعها',
              ),
        icon: Icons.delete_outline,
        onSelected: () {
          if (current() && controller.deleteBookmark(node)) {
            _updateNavigationState(() {});
          }
        },
      ),
    ];
  }

  Widget _pdfOutlinePane(PdfOutlineNode? root) {
    final rows = _pdfOutline.rows;
    final hasBranches =
        root?.children.any((node) => node.children.isNotEmpty) ?? false;
    final hasBookmarks = root?.children.isNotEmpty ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: StudioPaneTitle(
                text: _t('Outline', StudioStrings.de('Outline'), 'المخطط'),
                accent: _accent,
              ),
            ),
            if (_canEditPdfNavigation)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _pdfAddBookmarkLabel,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                onPressed: _editPdfBookmark,
              ),
            if (hasBookmarks)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _t(
                  'Find bookmarks',
                  'Lesezeichen suchen',
                  'بحث في الإشارات المرجعية',
                ),
                icon: Icon(
                  _pdfOutline.searchOpen ? Icons.search_off : Icons.search,
                  size: 18,
                ),
                selectedIcon: const Icon(Icons.search_off, size: 18),
                isSelected: _pdfOutline.searchOpen,
                onPressed: () => _updateNavigationState(
                  () => _pdfOutline.setSearchOpen(!_pdfOutline.searchOpen),
                ),
              ),
            if (hasBranches && !_pdfOutline.filtering) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _t(
                  'Expand all bookmarks',
                  'Alle Lesezeichen ausklappen',
                  'توسيع كل الإشارات المرجعية',
                ),
                icon: const Icon(Icons.unfold_more, size: 18),
                onPressed: () =>
                    _updateNavigationState(() => _pdfOutline.setAllOpen(true)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _t(
                  'Collapse all bookmarks',
                  'Alle Lesezeichen einklappen',
                  'طي كل الإشارات المرجعية',
                ),
                icon: const Icon(Icons.unfold_less, size: 18),
                onPressed: () =>
                    _updateNavigationState(() => _pdfOutline.setAllOpen(false)),
              ),
            ],
          ],
        ),
        if (_pdfOutline.searchOpen && hasBookmarks)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: TextFormField(
              key: ObjectKey(_pdf.file),
              autofocus: true,
              initialValue: _pdfOutline.query,
              decoration: InputDecoration(
                isDense: true,
                labelText: _t(
                  'Search bookmarks',
                  'Lesezeichen durchsuchen',
                  'البحث في الإشارات المرجعية',
                ),
              ),
              onChanged: (value) =>
                  _updateNavigationState(() => _pdfOutline.setQuery(value)),
              onFieldSubmitted: (_) {
                if (_pdfOutline.singleMatchingTarget case final bookmark?) {
                  _pdf.goToOutline(bookmark);
                }
              },
            ),
          ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _pdfOutline.filtering
                  ? _t(
                      'No matching bookmarks',
                      'Keine passenden Lesezeichen',
                      'لا توجد إشارات مرجعية مطابقة',
                    )
                  : _t(
                      'No bookmarks',
                      'Keine Lesezeichen',
                      'لا توجد إشارات مرجعية',
                    ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 16),
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                return _pdfOutlineTile(context, row.node, row.depth);
              },
            ),
          ),
      ],
    );
  }

  Widget _pdfOutlineTile(BuildContext context, PdfOutlineNode node, int depth) {
    final hasChildren = node.children.isNotEmpty;
    final filtering = _pdfOutline.filtering;
    final open = filtering || _pdfOutline.isOpen(node);
    final file = _pdf.file;
    final targetPage = node.destination?.pageIndex ?? node.pageIndex;
    final page =
        targetPage != null &&
            targetPage >= 0 &&
            targetPage < (file?.pageCount ?? 0)
        ? targetPage
        : null;
    final title = node.title.trim().isEmpty
        ? _t('(Untitled)', StudioStrings.de('(Untitled)'), '(بدون عنوان)')
        : node.title.trim();

    void toggle() => _updateNavigationState(() => _pdfOutline.toggle(node));

    final VoidCallback? goTo = page != null || node.uri != null
        ? () => _pdf.goToOutline(node)
        : null;
    void menu(Offset position) => _showPdfNavigationMenu(
      context,
      position,
      page: page,
      onGoTo: goTo,
      bookmarkTitle: _pdf.canCopyText ? node.title : null,
      bookmarkLocation: page != null && node.destination != null
          ? studioBookmarkLocation(file!.pageAt(page), node.destination!)
          : null,
      bookmark: true,
      branchExpanded: open,
      onToggleBranch: hasChildren && !filtering ? toggle : null,
      editActions: _pdfBookmarkEditActions(node),
    );

    return ValueListenableBuilder<int>(
      key: ObjectKey(node),
      valueListenable: _pdfViewportPage,
      builder: (context, _, child) => Material(
        color: page != null && page == _pdf.pageIndex
            ? _accent.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: child,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: goTo ?? (hasChildren && !filtering ? toggle : null),
        onSecondaryTapDown: (details) => menu(details.globalPosition),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: 4.0 + math.min(depth, 10) * 12.0,
            end: 4,
            top: 4,
            bottom: 4,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: hasChildren && !filtering
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        tooltip: open
                            ? _t(
                                'Collapse branch',
                                'Zweig einklappen',
                                'طي الفرع',
                              )
                            : _t(
                                'Expand branch',
                                'Zweig ausklappen',
                                'توسيع الفرع',
                              ),
                        onPressed: toggle,
                        icon: Icon(
                          open ? Icons.expand_more : Icons.chevron_right,
                          color: _officeTheme.chromeText.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(
                child: Tooltip(
                  message: title,
                  excludeFromSemantics: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: depth == 0 ? 13 : 12,
                      fontWeight: depth == 0
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _officeTheme.chromeText,
                    ),
                  ),
                ),
              ),
              if (page != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 74),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 6),
                    child: Text(
                      '${page + 1}${_pdfPageLabelSuffix(page)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: _officeTheme.chromeText.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                ),
              if (_canEditPdfNavigation ||
                  goTo != null ||
                  (hasChildren && !filtering) ||
                  (_pdf.canCopyText && node.title.trim().isNotEmpty))
                SizedBox(
                  width: 30,
                  height: 28,
                  child: Builder(
                    builder: (buttonContext) => IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 17,
                      tooltip: _t(
                        'Bookmark actions',
                        'Lesezeichenaktionen',
                        'إجراءات الإشارة المرجعية',
                      ),
                      icon: const Icon(Icons.more_horiz),
                      onPressed: () {
                        final box = buttonContext.findRenderObject();
                        if (box is RenderBox && box.hasSize) {
                          menu(
                            box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                          );
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slideNav() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StudioPaneTitle(
          text: _t(
            'Slide sorter',
            StudioStrings.de('Slide sorter'),
            'فارز الشرائح',
          ),
          accent: _accent,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double cardW = math.max(80, constraints.maxWidth - 16);
              final double previewH = cardW * 405 / 720;
              return ReorderableListView.builder(
                padding: const EdgeInsets.all(8),
                buildDefaultDragHandles: false,
                itemCount: _slides.presentation.slides.length,
                proxyDecorator:
                    (Widget child, int index, Animation<double> anim) {
                      return Material(
                        elevation: 6,
                        color: Colors.transparent,
                        child: child,
                      );
                    },
                onReorderItem: (int from, int to) {
                  if (!_canMutate) {
                    return;
                  }
                  _slides.reorderSlide(from, to);
                },
                itemBuilder: (BuildContext context, int i) {
                  return _slideSorterCard(
                    key: ObjectKey(_slides.presentation.slides[i]),
                    index: i,
                    previewHeight: previewH,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _slideSorterCard({
    required Key key,
    required int index,
    required double previewHeight,
  }) {
    final PmlSlide slide = _slides.presentation.slides[index];
    final bool on = index == _slides.activeSlideIndex;
    final bool hidden = slide.hidden;
    final bool dark = _look != SuiteLook.light;
    final Color card = dark ? const Color(0xFF2A2A2A) : const Color(0xFFFFFFFF);
    final Color mat = dark ? const Color(0xFF1A1A1A) : const Color(0xFFB8B8B8);
    final Color frame = on
        ? _accent
        : (hidden
              ? (dark ? const Color(0xFF7A7A7A) : const Color(0xFF6A6A6A))
              : (dark ? const Color(0xFFD0D0D0) : const Color(0xFF1F1F1F)));
    final Color slideStroke = dark
        ? const Color(0xFF000000)
        : const Color(0xFF111111);
    return ReorderableDragStartListener(
      key: key,
      index: index,
      enabled: _canMutate,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: card,
          elevation: on ? 5 : 2,
          shadowColor: const Color(0x88000000),
          child: InkWell(
            onTap: () => _slides.setActiveSlide(index),
            onSecondaryTapDown: (TapDownDetails details) {
              _slides.setActiveSlide(index);
              _showSlideSorterMenu(details.globalPosition, index);
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: frame, width: on ? 3 : 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 6, 2),
                    child: Row(
                      children: <Widget>[
                        Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 10,
                            color: hidden ? const Color(0xFF777777) : _accent,
                            fontWeight: FontWeight.bold,
                            decoration: hidden
                                ? TextDecoration.lineThrough
                                : TextDecoration.none,
                          ),
                        ),
                        if (hidden)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 4),
                            child: Icon(
                              Icons.visibility_off,
                              size: 12,
                              color: _accent,
                            ),
                          ),
                        const Spacer(),
                        if (!slide.transition.isNone)
                          Icon(Icons.animation, size: 12, color: _accent),
                        if (slide.animations.isNotEmpty)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 4),
                            child: Text(
                              '${slide.animations.length}',
                              style: TextStyle(
                                fontSize: 10,
                                color: _accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(5, 0, 5, 5),
                    child: ColoredBox(
                      color: mat,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: slideStroke, width: 1.5),
                          ),
                          child: SizedBox(
                            height: previewHeight,
                            child: Stack(
                              fit: StackFit.expand,
                              children: <Widget>[
                                Opacity(
                                  opacity: hidden ? 0.42 : 1,
                                  child: IgnorePointer(
                                    child: SlideStage(
                                      slide: slide,
                                      master: _slides.presentation.master,
                                      preview: true,
                                      config: _config.copyWith(
                                        mode: OfficeInteractionMode.viewing,
                                        showSlideHandles: false,
                                        showRulers: false,
                                      ),
                                    ),
                                  ),
                                ),
                                if (hidden)
                                  const ColoredBox(
                                    color: Color(0x33000000),
                                    child: Align(
                                      alignment: Alignment.bottomLeft,
                                      child: Padding(
                                        padding: EdgeInsets.all(4),
                                        child: Icon(
                                          Icons.visibility_off,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showSlideSorterMenu(Offset globalPosition, int index) {
    OfficeContextMenu.dismiss(_slideSorterMenu);
    _slideSorterMenu = OfficeContextMenu.show(
      context: _themedContext,
      globalPosition: globalPosition,
      actions: OfficeContextMenu.slideSorter(controller: _slides, index: index),
      onSelect: (String id) {
        _slideSorterMenu = null;
        switch (id) {
          case 'copySlide':
            _slides.copySlide(index);
          case 'pasteSlide':
            _slides.pasteSlide(afterIndex: index);
          case 'duplicateSlide':
            _slides.duplicateSlide(index);
          case 'hideSlide':
            _slides.setSlideHidden(index, true);
          case 'showSlide':
            _slides.setSlideHidden(index, false);
        }
      },
    );
  }

  StudioReviewStrip? _reviewStripWidget;

  /// One strip instance per controller, language and layout: workspace
  /// rebuilds (every keystroke) then skip it; it listens for its own changes.
  Widget _reviewStrip() {
    final compact = MediaQuery.sizeOf(context).width < 820;
    final cached = _reviewStripWidget;
    if (cached != null &&
        identical(cached.controller, _word) &&
        cached.language == _language &&
        cached.compact == compact) {
      return cached;
    }
    return _reviewStripWidget = StudioReviewStrip(
      controller: _word,
      language: _language,
      compact: compact,
    );
  }

  ({int words, int paragraphs, int comments})? _wordFooterCounts;
  WmlDocument? _wordFooterDocument;
  int _wordFooterRevision = -1;
  Timer? _wordFooterTimer;

  /// Footer word, paragraph and comment counts walk the whole document.
  /// Typing reuses the last counts and refreshes them after a pause.
  ({int words, int paragraphs, int comments}) get _wordCounts {
    ({int words, int paragraphs, int comments}) count() {
      _wordFooterDocument = _word.document;
      _wordFooterRevision = _word.contentRevision;
      return _wordFooterCounts = (
        words: OfficeTextStats.ofWord(_word.document).words,
        paragraphs: _word.document.paragraphs.length,
        comments: WordComment.roots(_word.document).length,
      );
    }

    final cached = _wordFooterCounts;
    if (cached == null || !identical(_wordFooterDocument, _word.document)) {
      return count();
    }
    if (_wordFooterRevision != _word.contentRevision) {
      _wordFooterTimer?.cancel();
      _wordFooterTimer = Timer(_wordFooterDelay, () {
        _wordFooterTimer = null;
        if (mounted) setState(count);
      });
    }
    return cached;
  }

  static const Duration _wordFooterDelay = Duration(milliseconds: 700);

  String _pdfPageLabelSuffix(int index) {
    final file = _pdf.file;
    if (file == null || index < 0 || index >= file.pageCount) return '';
    final label = file.pageAt(index).label;
    return label.isEmpty || label == '${index + 1}' ? '' : ' ($label)';
  }

  String _statusDetail() => switch (_app) {
    SuiteApp.word =>
      // Text wrapped to the window is not on the pages of the document.
      '${_wordWraps && !_word.isEditingHeaderFooter ? '' : '${_t('Page', StudioStrings.de('Page'), 'صفحة')} ${_word.visiblePageIndex + 1}'
                    ' ${_t('of', StudioStrings.de('of'), 'من')} ${_word.pageCount} · '}'
          '${_t('Paragraph', StudioStrings.de('Paragraph'), 'فقرة')} ${_word.documentCaret.paragraphIndex + 1}'
          ' · ${studioParagraphs(_language, _wordCounts.paragraphs)}'
          ' · ${studioWords(_language, _wordCounts.words)}'
          '${_word.selectedVisual != null ? ' · ${_word.selectedVisual!.visual.title}' : ''}'
          '${_wordCounts.comments == 0 ? '' : ' · ${studioComments(_language, _wordCounts.comments)}'}'
          '${_word.isDirty ? ' · •' : ''}',
    SuiteApp.excel =>
      '${_sheet.sheet.name}!${_sheet.selectionAddress}'
          '${_sheetSummary()}'
          '${_sheet.cellEditor.editing ? (_t(' · editing cell', StudioStrings.de(' · editing cell'), ' · تحرير الخلية')) : ''}'
          ' · ${studioSheets(_language, _sheet.workbook.sheets.length)}'
          '${_sheet.selectedDrawing != null ? ' · ${_sheet.selectedDrawing!.visual.title}' : ''}'
          '${_sheet.isDirty ? ' · •' : ''}',
    SuiteApp.powerpoint =>
      '${_t('Slide', StudioStrings.de('Slide'), 'شريحة')} ${_slides.activeSlideIndex + 1}'
          '/${_slides.presentation.slides.length}'
          '${_slides.isPresenting ? (_t(' · slideshow · Esc to exit', StudioStrings.de(' · slideshow · Esc to exit'), ' · عرض الشرائح · Esc للخروج')) : ''}'
          '${!_slides.slide.transition.isNone ? ' · ${_transitionLabel(_slides.slide.transition.kind)}' : ''}'
          '${_slides.slide.animations.isNotEmpty ? ' · ${_slides.slide.animations.length} ${_t('fx', StudioStrings.de('fx'), 'حركة')}' : ''}'
          '${_slides.selected != null ? ' · ${_slides.selected!.name}' : ''}'
          '${_slides.editingText ? (_t(' · editing text', StudioStrings.de(' · editing text'), ' · تحرير النص')) : ''}'
          '${_slides.slide.hidden ? (_t(' · hidden', StudioStrings.de(' · hidden'), ' · مخفية')) : ''}'
          '${_slides.isDirty ? ' · •' : ''}',
    SuiteApp.pdf =>
      '${_t('Page', StudioStrings.de('Page'), 'صفحة')} ${_pdf.pageIndex + 1}/${_pdf.pageCount}'
          '${_pdfPageLabelSuffix(_pdf.pageIndex)}'
          '${_pdfNightMode ? (_t(' · night', StudioStrings.de(' · night'), ' · ليلي')) : ''}'
          '${_pdfSwipeHorizontal ? (_t(' · horizontal', StudioStrings.de(' · horizontal'), ' · أفقي')) : ''}'
          '${_pdfPageSnap ? (_t(' · snap', StudioStrings.de(' · snap'), ' · محاذاة')) : ''}'
          '${_pdfEvents.last.isEmpty ? '' : ' · ${_pdfEvents.last}'}'
          '${_pdf.isDirty ? ' · •' : ''}',
  };

  /// The note of the selected cell, or the sum, average and count of several.
  String _sheetSummary() {
    final prompt = _sheet.validationAt(_sheet.activeCell);
    if (prompt != null &&
        prompt.prompt.isNotEmpty &&
        prompt.showInputMessage != false &&
        _sheet.selection.range.isSingleCell) {
      return ' · ${prompt.prompt}';
    }
    final summary = _sheet.selectionSummary;
    if (summary == null || summary.filled < 2) return '';
    final (:filled, :numbers, :sum) = summary;
    return [
      if (numbers > 0) ...[
        '${_t('Sum', StudioStrings.de('Sum'), 'المجموع')}: ${_sheet.formatLikeActiveCell(sum)}',
        '${_t('Average', StudioStrings.de('Average'), 'المتوسط')}: ${_sheet.formatLikeActiveCell(sum / numbers)}',
      ],
      '${_t('Count', StudioStrings.de('Count'), 'العدد')}: $filled',
    ].map((part) => ' · $part').join();
  }

  Widget _statusBar() {
    final bool touch = _usesTouchChrome;
    final EdgeInsets safe = touch
        ? MediaQuery.paddingOf(context)
        : EdgeInsets.zero;
    return Material(
      color: _appAccent,
      child: Padding(
        padding: EdgeInsets.only(bottom: safe.bottom),
        child: SizedBox(
          height:
              (_savePhase == _SavePhase.saving || _opening ? 34 : 26) +
              _extraChromeTextHeight(11) +
              (touch ? 4 : 0),
          child: Column(
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 12 + safe.left,
                    right: 12 + safe.right,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        // The detail text gets the larger share: loose Flexible
                        // siblings never return their unused space to it.
                        flex: 5,
                        child: _ThrottledStatusText(
                          listenable: _app == SuiteApp.pdf
                              ? _pdfStatusRevision
                              : _wordStatusChanges,
                          label: () => _opening
                              ? _openStatusLabel
                              : (_isSaving
                                    ? _saveStatusLabel
                                    : '$_modeLabel · ${_statusDetail()}'),
                        ),
                      ),
                      if (_scriptKeyboard.usesHardwareKeys &&
                          _app != SuiteApp.pdf)
                        _scriptKeyboardStatus(),
                      if (_app == SuiteApp.word)
                        Flexible(flex: 4, child: _reviewStrip()),
                      if (_app == SuiteApp.word && _narrow) _wordWrapsStatus(),
                      InkWell(
                        onTap: () => _setZoom(_viewScale - 0.1),
                        child: const Icon(
                          Icons.remove,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                      _zoomStatus(),
                      InkWell(
                        onTap: () => _setZoom(_viewScale + 0.1),
                        child: const Icon(
                          Icons.add,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Flexible(
                        child: Text(
                          _app == SuiteApp.pdf
                              ? _t(
                                  'PDF document',
                                  StudioStrings.de('PDF document'),
                                  'مستند PDF',
                                )
                              : _app == SuiteApp.word
                              ? _t('Document', 'Dokument', 'مستند')
                              : _app == SuiteApp.excel
                              ? _t('Spreadsheet', 'Tabelle', 'جدول بيانات')
                              : _t(
                                  'Presentation',
                                  'Präsentation',
                                  'عرض تقديمي',
                                ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_savePhase == _SavePhase.saving || _opening)
                LinearProgressIndicator(
                  value: (_opening ? _openProgress : _saveProgress).clamp(
                    0.0,
                    1.0,
                  ),
                  minHeight: 4,
                  backgroundColor: const Color(0x33FFFFFF),
                  color: Colors.white,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Draft identity includes the thread object, because IDs can be reused after
/// a deletion or when another document is opened.
class _CommentReplyDraft {
  _CommentReplyDraft(this.root);

  final WmlComment root;
  final GlobalKey<_CommentReplyComposerState> key =
      GlobalKey<_CommentReplyComposerState>();
  String text = '';
}

class _CommentReplyComposer extends StatefulWidget {
  const _CommentReplyComposer({
    super.key,
    required this.draft,
    required this.proofing,
    required this.isCurrent,
    required this.strings,
    required this.dark,
    required this.textColor,
    required this.accent,
    required this.onPost,
  });

  final _CommentReplyDraft draft;
  final WordProofingSession proofing;
  final bool Function() isCurrent;
  final StudioStrings strings;
  final bool dark;
  final Color textColor;
  final Color accent;
  final bool Function() onPost;

  @override
  State<_CommentReplyComposer> createState() => _CommentReplyComposerState();
}

class _CommentReplyComposerState extends State<_CommentReplyComposer> {
  late final _DraftProofingTextController _text;
  final FocusNode _focus = FocusNode(debugLabel: 'studio-comment-reply');
  late TextEditingValue _observedValue;
  late Object _configuration;
  Timer? _checkTimer;
  WordDraftProofingResult? _result;
  int _generation = 0;
  int _findingIndex = 0;
  bool _checking = false;
  bool _checkError = false;
  bool _wasCurrent = false;
  bool _requestActive = false;
  bool _pendingCheck = false;

  bool get _composing =>
      _text.value.composing.isValid && !_text.value.composing.isCollapsed;

  bool get _canCheck =>
      mounted &&
      widget.isCurrent() &&
      widget.proofing.enabled &&
      !_composing &&
      _text.text.trim().isNotEmpty;

  List<OfficeProofingFinding> get _findings =>
      _result?.report.findings ?? const <OfficeProofingFinding>[];

  String _t(String en, String de, String ar) =>
      widget.strings.choose(en, de, ar);

  @override
  void initState() {
    super.initState();
    _text = _DraftProofingTextController(text: widget.draft.text);
    _observedValue = _text.value;
    _configuration = widget.proofing.draftConfigurationKey;
    _text.addListener(_onTextChanged);
    _focus.addListener(_onFocusChanged);
    widget.proofing.addListener(_onProofingChanged);
    _scheduleCheck(rebuild: false);
  }

  @override
  void didUpdateWidget(covariant _CommentReplyComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.proofing, widget.proofing)) {
      oldWidget.proofing.removeListener(_onProofingChanged);
      widget.proofing.addListener(_onProofingChanged);
    }
    final configuration = widget.proofing.draftConfigurationKey;
    if (configuration != _configuration || _wasCurrent != widget.isCurrent()) {
      _configuration = configuration;
      _scheduleCheck(rebuild: false);
    }
  }

  void _onTextChanged() {
    final previous = _observedValue;
    _observedValue = _text.value;
    widget.draft.text = _text.text;
    if (previous.text != _text.text ||
        previous.composing != _text.value.composing) {
      _scheduleCheck();
      return;
    }
    if (previous.selection != _text.selection && _findings.isNotEmpty) {
      final index = _findingAtCaret(_findings);
      if (index != null && index != _findingIndex) {
        setState(() => _findingIndex = index);
      }
    }
  }

  int? _findingAtCaret(List<OfficeProofingFinding> findings) {
    final offset = _text.selection.extentOffset;
    if (offset < 0) return null;
    final index = findings.indexWhere(
      (finding) => offset >= finding.start && offset <= finding.end,
    );
    return index < 0 ? null : index;
  }

  void _onFocusChanged() {
    if (_focus.hasFocus &&
        _result == null &&
        !_checking &&
        _checkTimer == null &&
        _canCheck) {
      _scheduleCheck();
    }
  }

  void _onProofingChanged() {
    final configuration = widget.proofing.draftConfigurationKey;
    if (configuration == _configuration) return;
    _configuration = configuration;
    _scheduleCheck();
  }

  void _scheduleCheck({bool rebuild = true}) {
    void update() {
      _checkTimer?.cancel();
      _checkTimer = null;
      _generation++;
      _checking = false;
      _checkError = false;
      _pendingCheck = false;
      _result = null;
      _findingIndex = 0;
      _text.findings = const [];
      _wasCurrent = widget.isCurrent();
      if (_canCheck) {
        _checkTimer = Timer(widget.proofing.debounce, _checkDraft);
      }
    }

    if (rebuild) {
      setState(update);
    } else {
      update();
    }
  }

  Future<void> _checkDraft() async {
    if (!_canCheck) {
      _scheduleCheck();
      return;
    }
    // Configured native providers are also serving the document. Keep only
    // one request in flight and check the latest debounced draft afterward.
    if (_requestActive) {
      setState(() {
        _checkTimer?.cancel();
        _checkTimer = null;
        _pendingCheck = true;
      });
      return;
    }
    _requestActive = true;
    _pendingCheck = false;
    final generation = ++_generation;
    final source = _text.text;
    final proofing = widget.proofing;
    final configuration = proofing.draftConfigurationKey;
    final draft = widget.draft;
    setState(() {
      _checkTimer?.cancel();
      _checkTimer = null;
      _checking = true;
      _checkError = false;
    });
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(proofing, widget.proofing) &&
        identical(draft, widget.draft) &&
        source == _text.text &&
        configuration == proofing.draftConfigurationKey;
    try {
      final result = await proofing.checkDraft(source);
      if (!current()) return;
      if (!_canCheck) {
        _scheduleCheck();
        return;
      }
      setState(() {
        _checking = false;
        _checkError = result == null;
        if (result != null &&
            proofing.isDraftResultCurrent(result, text: source)) {
          _result = result;
          _text.findings = result.report.findings;
          _findingIndex = _findingAtCaret(result.report.findings) ?? 0;
        }
      });
    } on Object {
      if (!current()) return;
      setState(() {
        _checking = false;
        _checkError = true;
      });
    } finally {
      _requestActive = false;
      if (mounted && _pendingCheck) {
        _pendingCheck = false;
        unawaited(_checkDraft());
      }
    }
  }

  void _applySuggestion(
    WordDraftProofingResult result,
    OfficeProofingFinding finding,
    String replacement,
  ) {
    if (!_canCheck ||
        !identical(result, _result) ||
        !result.report.findings.contains(finding) ||
        !finding.replacements.contains(replacement) ||
        !widget.proofing.isDraftResultCurrent(result, text: _text.text) ||
        finding.start < 0 ||
        finding.end < finding.start ||
        finding.end > _text.text.length ||
        _text.text.substring(finding.start, finding.end) !=
            finding.originalText) {
      return;
    }
    _text.value = TextEditingValue(
      text: _text.text.replaceRange(finding.start, finding.end, replacement),
      selection: TextSelection.collapsed(
        offset: finding.start + replacement.length,
      ),
    );
    _focus.requestFocus();
  }

  void _stepFinding(int delta) {
    if (!mounted || _findings.isEmpty || !widget.isCurrent() || _composing) {
      return;
    }
    setState(() {
      _findingIndex = (_findingIndex + delta) % _findings.length;
    });
  }

  String get _checkStatus {
    if (!widget.proofing.enabled) {
      return _t(
        'Reply checking paused.',
        'Die Prüfung der Antwort ist angehalten.',
        'تدقيق الرد متوقف مؤقتًا.',
      );
    }
    if (_composing) {
      return _t(
        'Finish typing to check this reply.',
        'Schreiben Sie zu Ende, um diese Antwort zu prüfen.',
        'أكمل الكتابة لتدقيق الرد.',
      );
    }
    if (_checkTimer != null) {
      return _t(
        'Waiting for a pause…',
        'Wartet auf eine Schreibpause…',
        'بانتظار توقف الكتابة…',
      );
    }
    if (_checking) {
      return _t('Checking reply…', 'Antwort wird geprüft…', 'جارٍ تدقيق الرد…');
    }
    if (_pendingCheck) {
      return _t(
        'Waiting to check reply…',
        'Antwort wartet auf die Prüfung…',
        'بانتظار تدقيق الرد…',
      );
    }
    if (_checkError) {
      return _t(
        'The reply check could not finish. Try again.',
        'Die Antwort konnte nicht vollständig geprüft werden. Versuchen Sie es erneut.',
        'تعذر إكمال تدقيق الرد. حاول مجددًا.',
      );
    }
    final report = _result?.report;
    if (report == null) {
      return _t(
        'Reply has not been checked.',
        'Die Antwort wurde noch nicht geprüft.',
        'لم يُدقّق الرد بعد.',
      );
    }
    if (!report.complete) {
      return _t(
        '${_findings.length} suggestions; reply check incomplete.',
        '${_findings.length} Vorschläge; Prüfung der Antwort unvollständig.',
        '${_findings.length} اقتراحات؛ تدقيق الرد غير مكتمل.',
      );
    }
    if (_findings.isEmpty) {
      return _t(
        'No issues found in this reply.',
        'In dieser Antwort wurden keine Fehler gefunden.',
        'لم يُعثر على أخطاء في الرد.',
      );
    }
    return _t(
      '${_findings.length} ${_findings.length == 1 ? 'suggestion' : 'suggestions'} in reply.',
      '${_findings.length} ${_findings.length == 1 ? 'Vorschlag' : 'Vorschläge'} in dieser Antwort.',
      '${_findings.length} اقتراحات في الرد.',
    );
  }

  Widget _proofingStatus() {
    final result = _result;
    final findings = _findings;
    final finding = findings.isEmpty
        ? null
        : findings[_findingIndex.clamp(0, findings.length - 1)];
    final overLimit = _text.text.length > WordProofingSession.maxDraftLength;
    final problems = overLimit
        ? (_t(
            'This reply exceeds the live checking limit (${WordProofingSession.maxDraftLength}). Check it after posting.',
            'Diese Antwort ist für die Prüfung beim Schreiben zu lang (höchstens ${WordProofingSession.maxDraftLength} Zeichen). Prüfen Sie sie nach dem Senden.',
            'يتجاوز هذا الرد حد التدقيق المباشر (${WordProofingSession.maxDraftLength}). يمكن تدقيقه بعد النشر.',
          ))
        : result?.report.results
              .where(
                (provider) => provider.status != OfficeProofingStatus.success,
              )
              .map((provider) => provider.message ?? provider.status.name)
              .toSet()
              .join(' ');
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _checkStatus,
                    key: ValueKey<String>(
                      'studio-comment-draft-status-${widget.draft.root.id}',
                    ),
                    style: TextStyle(fontSize: 11, color: widget.textColor),
                  ),
                ),
              ),
              if (_checkError || (result != null && !result.report.complete))
                IconButton(
                  tooltip: _t('Check reply', 'Antwort prüfen', 'تدقيق الرد'),
                  onPressed: _canCheck ? _checkDraft : null,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh, size: 16),
                ),
            ],
          ),
          if (result != null &&
              !result.report.complete &&
              problems != null &&
              problems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                problems,
                style: TextStyle(
                  fontSize: 10,
                  color: widget.textColor.withValues(alpha: 0.75),
                ),
              ),
            ),
          if (result != null && finding != null)
            Container(
              key: ValueKey<String>(
                'studio-comment-draft-suggestions-${widget.draft.root.id}',
              ),
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: widget.accent.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          finding.message,
                          style: TextStyle(
                            fontSize: 11,
                            color: widget.textColor,
                          ),
                        ),
                      ),
                      if (findings.length > 1) ...[
                        IconButton(
                          key: ValueKey<String>(
                            'studio-comment-draft-previous-${widget.draft.root.id}',
                          ),
                          tooltip: _t(
                            'Previous reply suggestion',
                            'Vorheriger Vorschlag',
                            'الاقتراح السابق',
                          ),
                          onPressed: () => _stepFinding(-1),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_left, size: 16),
                        ),
                        Text(
                          '${_findingIndex + 1}/${findings.length}',
                          style: TextStyle(
                            fontSize: 10,
                            color: widget.textColor,
                          ),
                        ),
                        IconButton(
                          key: ValueKey<String>(
                            'studio-comment-draft-next-${widget.draft.root.id}',
                          ),
                          tooltip: _t(
                            'Next reply suggestion',
                            'Nächster Vorschlag',
                            'الاقتراح التالي',
                          ),
                          onPressed: () => _stepFinding(1),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_right, size: 16),
                        ),
                      ],
                    ],
                  ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      for (
                        var index = 0;
                        index < finding.replacements.length && index < 5;
                        index++
                      )
                        ActionChip(
                          key: ValueKey<String>(
                            'studio-comment-draft-replace-${widget.draft.root.id}-$index',
                          ),
                          tooltip: finding.replacements[index].isEmpty
                              ? (_t('Delete', 'Löschen', 'حذف'))
                              : finding.replacements[index],
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 170),
                            child: Text(
                              finding.replacements[index].isEmpty
                                  ? (_t('Delete', 'Löschen', 'حذف'))
                                  : finding.replacements[index],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _applySuggestion(
                            result,
                            finding,
                            finding.replacements[index],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void focusReply() {
    Scrollable.ensureVisible(
      context,
      alignment: 1,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    _focus.requestFocus();
  }

  void _post() {
    if (!mounted || !widget.isCurrent() || _composing) {
      return;
    }
    widget.draft.text = _text.text;
    if (widget.onPost()) {
      _text.clear();
      setState(() {});
    }
  }

  @override
  void dispose() {
    _generation++;
    _checkTimer?.cancel();
    widget.proofing.removeListener(_onProofingChanged);
    _text.removeListener(_onTextChanged);
    _focus.removeListener(_onFocusChanged);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.enter, control: true): _post,
      const SingleActivator(LogicalKeyboardKey.enter, meta: true): _post,
    },
    child: Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _t(
              'Reply to ${widget.draft.root.author}',
              'Antwort an ${widget.draft.root.author}',
              'رد على ${widget.draft.root.author}',
            ),
            style: TextStyle(fontSize: 11, color: widget.textColor),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: ValueKey<String>(
                    'studio-comment-reply-${widget.draft.root.id}',
                  ),
                  controller: _text,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.newline,
                  style: TextStyle(fontSize: 12, color: widget.textColor),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: _t(
                      'Write a reply…',
                      'Antwort schreiben…',
                      'كتابة رد…',
                    ),
                    filled: true,
                    fillColor: widget.dark
                        ? const Color(0xFF1E1E1E)
                        : Colors.white,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              IconButton(
                key: ValueKey<String>(
                  'studio-comment-post-${widget.draft.root.id}',
                ),
                tooltip: _t(
                  'Post reply (Ctrl+Enter)',
                  'Antwort senden (Strg+Eingabe)',
                  'نشر الرد (Ctrl+Enter)',
                ),
                onPressed: _text.text.trim().isEmpty ? null : _post,
                icon: Icon(Icons.send, size: 16, color: widget.accent),
              ),
            ],
          ),
          if (_text.text.trim().isNotEmpty) _proofingStatus(),
        ],
      ),
    ),
  );
}

/// Presents validated draft findings without changing the TextField's text,
/// selection, composition, or undo history.
class _DraftProofingTextController extends TextEditingController {
  _DraftProofingTextController({super.text});

  List<OfficeProofingFinding> findings = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (findings.isEmpty ||
        (value.composing.isValid && !value.composing.isCollapsed)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final valid = findings
        .where(
          (finding) =>
              finding.start >= 0 &&
              finding.end > finding.start &&
              finding.end <= text.length &&
              text.substring(finding.start, finding.end) ==
                  finding.originalText,
        )
        .toList();
    final boundaries = <int>{0, text.length};
    for (final finding in valid) {
      boundaries.addAll([finding.start, finding.end]);
    }
    final sorted = boundaries.toList()..sort();
    return TextSpan(
      style: style,
      children: [
        for (var index = 0; index < sorted.length - 1; index++)
          TextSpan(
            text: text.substring(sorted[index], sorted[index + 1]),
            style: _findingStyle(
              valid
                  .where(
                    (finding) =>
                        finding.start <= sorted[index] &&
                        finding.end >= sorted[index + 1],
                  )
                  .firstOrNull,
            ),
          ),
      ],
    );
  }

  TextStyle? _findingStyle(OfficeProofingFinding? finding) => finding == null
      ? null
      : TextStyle(
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.wavy,
          decorationColor: switch (finding.category) {
            OfficeProofingCategory.spelling => const Color(0xFFC62828),
            OfficeProofingCategory.grammar => const Color(0xFF1565C0),
            OfficeProofingCategory.style => const Color(0xFFAD6800),
          },
        );
}

/// The footer's caret/page/word detail is allowed to trail typing by a frame.
/// Rebuilding it on every controller notification made the status row one of
/// the highest-frequency widget rebuilds in the Studio.
class _ThrottledStatusText extends StatefulWidget {
  const _ThrottledStatusText({required this.listenable, required this.label});

  final Listenable listenable;
  final String Function() label;

  @override
  State<_ThrottledStatusText> createState() => _ThrottledStatusTextState();
}

class _ThrottledStatusTextState extends State<_ThrottledStatusText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_schedule);
  }

  @override
  void didUpdateWidget(_ThrottledStatusText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.listenable, widget.listenable)) {
      oldWidget.listenable.removeListener(_schedule);
      widget.listenable.addListener(_schedule);
    }
  }

  void _schedule() {
    if (_timer != null || !mounted) return;
    _timer = Timer(const Duration(milliseconds: 90), () {
      _timer = null;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_schedule);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    widget.label(),
    key: const ValueKey<String>('studio-word-status-text'),
    style: const TextStyle(color: Colors.white, fontSize: 11),
    overflow: TextOverflow.ellipsis,
    maxLines: 1,
  );
}

class _ShortcutRecorderDialog extends StatefulWidget {
  const _ShortcutRecorderDialog({
    required this.action,
    required this.current,
    required this.validate,
  });

  final StudioShortcutAction action;
  final StudioShortcutBinding? current;
  final String? Function(StudioShortcutBinding) validate;

  @override
  State<_ShortcutRecorderDialog> createState() =>
      _ShortcutRecorderDialogState();
}

class _ShortcutRecorderDialogState extends State<_ShortcutRecorderDialog> {
  String? _notice;

  String _text(String text) => StudioStrings.of(context).productivity(text);

  String _filled(String text, List<Object> values) =>
      StudioStrings.of(context).filled(text, values);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    if (_isModifier(key)) return KeyEventResult.handled;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final alt = HardwareKeyboard.instance.isAltPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final meta = HardwareKeyboard.instance.isMetaPressed;
    final candidate = StudioShortcutBinding(
      keyId: key.keyId,
      control: ctrl,
      alt: alt,
      shift: shift,
      meta: meta,
    );
    if (StudioShortcutBinding.tryParse(candidate.encode()) == null) {
      setState(
        () => _notice = _text('Use a modifier (Ctrl, Alt, Shift or Command).'),
      );
      return KeyEventResult.handled;
    }
    final problem = widget.validate(candidate);
    if (problem != null) {
      setState(() => _notice = problem);
      return KeyEventResult.handled;
    }
    Navigator.pop(context, candidate);
    return KeyEventResult.handled;
  }

  static bool _isModifier(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_filled('Record shortcut: {}', [_text(widget.action.label)])),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _filled('Current: {}', [
                widget.current?.label ?? _text('Not assigned'),
              ]),
            ),
            const SizedBox(height: 12),
            Text(
              _text(
                'Press the new key combination now. Escape cancels. Function keys may be used without a modifier.',
              ),
            ),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(
                _notice!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_text('Cancel')),
      ),
    ],
  );
}
