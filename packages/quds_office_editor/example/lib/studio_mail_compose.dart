import 'dart:async';
import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart'
    show MailProtectionException, MailProtectionProblem;
import 'package:quds_mail_store/quds_mail_store.dart'
    show MailCacheCleanupReport;
import 'package:quds_mail_ui/quds_mail_ui.dart'
    show MailHtmlMessageBody, buildMailPresentation;
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_mail_attachment_loader.dart';
import 'studio_mail_cached_strings.dart';
import 'studio_mail_recipient_field.dart';
import 'studio_mail_mailbox_store.dart';
import 'studio_mail_compose_tools.dart';
import 'studio_mail_compose_tools_dialog.dart';
import 'studio_mail_compose_tools_strings.dart';
import 'studio_mail_crypto_keyring.dart';
import 'studio_mail_draft.dart';
import 'studio_mail_drafts_strings.dart';
import 'studio_mail_identity_strings.dart';
import 'studio_mail_identity_templates.dart';
import 'studio_mail_outbox_strings.dart';
import 'studio_mail_pasteboard.dart';
import 'studio_mail_rich_body.dart';
import 'studio_mail_rich_strings.dart';
import 'studio_mail_rtf.dart';
import 'studio_mail_reader_labels.dart';
import 'studio_mail_strings.dart';
import 'studio_mail_threading.dart';
import 'studio_script_keyboard_host.dart';
import 'studio_script_keyboard_pane.dart';
import 'studio_strings.dart';

export 'studio_mail_draft.dart';

const _draftAutosaveInterval = Duration(seconds: 20);

typedef _MailToolbarState = ({
  bool bold,
  bool italic,
  bool underline,
  bool strike,
  String color,
  int fontSize,
  WmlJustification alignment,
  bool? rightToLeft,
  bool canUndo,
  bool canRedo,
});

typedef _MailEditState = ({
  int body,
  MailComposeFormat? format,
  StudioMailCryptoMode sign,
  StudioMailCryptoMode encrypt,
  String to,
  String cc,
  String bcc,
  String subject,
  StudioMailSender? sender,
  StudioMailThread thread,
  StudioMailAttachments attachments,
});

/// Recipient/subject fields are host chrome. The body uses the shared Word
/// RenderBox surface, including its IME, selection, accessibility and undo.
class StudioMailComposeDialog extends StatefulWidget {
  const StudioMailComposeDialog({
    super.key,
    required this.strings,
    required this.from,
    this.initialDraft,
    this.originalMessage,
    this.previousSubmissionUncertain = false,
    this.onSaveDraft,
    this.onReady,
    this.onDiscardDraft,
    this.onQueueDraft,
    this.onClearMailCache,
    this.canSend = true,
    this.allowSenderAliases = false,
    this.loadRecentRecipients,
    this.searchDirectory,
    this.composeToolsStore,
    this.isComposeToolsCurrent,
    this.maxAttachmentBytes = StudioMailAttachments.defaultMaxTotalBytes,
  });

  final StudioStrings strings;
  final String from;
  final StudioMailDraft? initialDraft;

  /// The message that started this reply or forward. Kept only for this
  /// compose route so the original body can be read separately.
  final MailParseResult? originalMessage;
  final bool previousSubmissionUncertain;

  /// Local-only workspaces save drafts without producing a transport request.
  /// The finish handler also checks this, so a retained callback cannot send
  /// after the host has disabled submission.
  final bool canSend;

  /// Qualified native SMTP hosts may submit user-selected From addresses.
  /// Other adapters retain the authored sender but require the account address.
  final bool allowSenderAliases;

  final StudioMailRecentRecipientLoader? loadRecentRecipients;

  /// Finds people in the organization's directory by name or address.
  final Future<List<MailAddress>> Function(String query)? searchDirectory;

  /// Account-owned writing tools, independent of the draft's immutable text.
  final StudioMailComposeToolsStore? composeToolsStore;
  final bool Function()? isComposeToolsCurrent;

  /// Per-account attachment payload bound. The default is 20 MiB; a host may
  /// pass a larger verified provider claim (mailbox.org currently 100 MiB).
  final int maxAttachmentBytes;

  /// Persists an immutable editor snapshot, including unfinished recipients.
  /// A failed save keeps the composer open and prevents submission.
  final Future<void> Function(StudioMailDraft draft)? onSaveDraft;

  /// Reports the content as the editor shows it before the first user edit.
  /// Saved snapshots can be compared with it to see whether anything changed.
  final ValueChanged<StudioMailDraft>? onReady;

  /// Clears only the draft owned by this composer, including autosaved edits.
  final Future<void> Function()? onDiscardDraft;

  /// Atomically transfers the saved draft to the account's local Outbox.
  final Future<void> Function(StudioMailDraft draft)? onQueueDraft;

  /// Releases one bounded batch of expendable account cache after confirmation.
  /// Offered only after a failed save; the live draft stays open and is retried
  /// after cleanup. This callback must never submit or queue outgoing mail.
  final Future<MailCacheCleanupReport> Function()? onClearMailCache;

  @override
  State<StudioMailComposeDialog> createState() =>
      _StudioMailComposeDialogState();
}

class _StudioMailComposeDialogState extends State<StudioMailComposeDialog> {
  Future<List<MailAddress>>? _recentRecipients;

  Future<List<MailAddress>> _loadRecentRecipients() =>
      _recentRecipients ??= _readRecentRecipients();

  Future<List<MailAddress>> _readRecentRecipients() async =>
      studioComposeRecentAddresses(
        await widget.loadRecentRecipients?.call() ?? const [],
        widget.from,
      );

  late final TextEditingController _to;
  late final TextEditingController _cc;
  late final TextEditingController _bcc;
  late final TextEditingController _subject;
  late final WordEditorController _body;
  final _bodyFocus = FocusNode();
  bool _retryAcknowledged = false;
  late bool _showCopies;
  late StudioMailAttachments _attachments;
  StudioMailSender? _sender;
  late StudioMailThread _thread;
  bool _replacingTemplate = false;
  String? _templateError;
  StudioMailAttachmentLoader? _attachmentLoader;
  bool _pickingAttachments = false;
  bool _attachmentFailed = false;
  bool _dragActive = false;
  bool _finishAborted = false;
  StudioMailDraftProblem? _problem;
  Timer? _autosave;
  Future<bool>? _pendingSave;
  late _MailEditState _lastObserved;
  int _editRevision = 0;
  int _savedRevision = 0;
  bool _saveFailed = false;
  bool _queueFailed = false;
  MailProtectionProblem? _protectionProblem;
  bool _recoveringCache = false;
  bool _cacheClearFailed = false;
  MailCacheCleanupReport? _cacheCleanupReport;
  bool _finishing = false;
  bool _discarding = false;
  bool _discardFailed = false;
  bool _allowPop = false;
  StudioMailComposeToolsStore? _toolsOwner;
  MailAccountId? _toolsAccount;
  MailComposeSettings? _composeSettings;
  int _toolsEpoch = 0;
  bool _loadingTools = false;
  bool _initialToolsPending = false;
  bool _editingTools = false;
  bool _toolsLoadFailed = false;
  bool _toolsInsertionFailed = false;
  bool _toolsSelectionFailed = false;
  bool _bodyUnsupported = false;
  bool _initialBodyConflict = false;
  bool _editingLink = false;
  bool _changingFormat = false;
  MailComposeFormat? _format;
  late StudioMailCryptoMode _signMode =
      widget.initialDraft?.signMode ?? StudioMailCryptoMode.none;
  late StudioMailCryptoMode _encryptMode =
      widget.initialDraft?.encryptMode ?? StudioMailCryptoMode.none;
  String? _richFeedback;
  _MailToolbarState? _lastToolbarState;
  bool _toolbarRefreshPending = false;

  @override
  void initState() {
    super.initState();
    _to = StudioMailRecipientController(text: widget.initialDraft?.to ?? '');
    _cc = StudioMailRecipientController(text: widget.initialDraft?.cc ?? '');
    _bcc = StudioMailRecipientController(text: widget.initialDraft?.bcc ?? '');
    _showCopies = _cc.text.isNotEmpty || _bcc.text.isNotEmpty;
    _attachments =
        widget.initialDraft?.attachments ?? const StudioMailAttachments.empty();
    _sender = widget.initialDraft?.sender;
    _thread = widget.initialDraft?.thread ?? const StudioMailThread.empty();
    _subject = TextEditingController(text: widget.initialDraft?.subject ?? '');
    _format = widget.initialDraft?.format;
    final richBody = widget.initialDraft?.richBody;
    _initialBodyConflict =
        richBody != null && richBody.plainText != widget.initialDraft!.body;
    final document =
        richBody == null ||
            _initialBodyConflict ||
            _format == MailComposeFormat.plain
        ? studioMailPlainDocument(widget.initialDraft?.body ?? '')
        : studioMailDocumentFromRichBody(richBody);
    for (final section in document.sections) {
      section.margins = const WmlPageMargins(
        top: 12,
        bottom: 12,
        left: 12,
        right: 12,
        header: 0,
        footer: 0,
      );
    }
    final arabic = widget.strings.language == StudioLanguage.ar;
    _body = WordEditorController(
      document: document,
      lineHomeEnd: true,
      config: OfficeSurfaceConfig(
        autofocus: true,
        showRulers: false,
        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
        strings: switch (widget.strings.language) {
          StudioLanguage.en => OfficeStrings.english,
          StudioLanguage.de => OfficeStrings.german,
          StudioLanguage.ar => OfficeStrings.arabic,
        },
      ),
      proofingService: OfficeProofingService(providers: const []),
    );
    _body.proofing.enabled = false;
    try {
      _bodyUnsupported = !_snapshot().hasConsistentBody;
    } on Object {
      _bodyUnsupported = true;
    }
    if (_bodyUnsupported) {
      _problem = StudioMailDraftProblem.body;
      _saveFailed = widget.onSaveDraft != null;
    }
    _lastObserved = _editState;
    for (final controller in [_to, _cc, _bcc, _subject, _body]) {
      controller.addListener(_edited);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusBody(atStart: widget.originalMessage != null);
    });
    _bodyFocus.addListener(_bodyFocusChanged);
    _toolsOwner = widget.composeToolsStore;
    _toolsAccount = _toolsOwner?.account;
    _initialToolsPending = _toolsOwner != null && widget.initialDraft == null;
    if (!_initialToolsPending) _reportReady();
    if (_toolsOwner != null) unawaited(_loadComposeTools());
    // A new reply/forward is already meaningful work before the first edit.
    if (widget.onSaveDraft != null && widget.initialDraft != null) {
      _editRevision++;
      _scheduleAutosave();
    }
  }

  @override
  void dispose() {
    _toolsEpoch++;
    _cancelAutosave();
    _attachmentLoader?.cancel();
    for (final controller in [_to, _cc, _bcc, _subject, _body]) {
      controller.removeListener(_edited);
    }
    _to.dispose();
    _cc.dispose();
    _bcc.dispose();
    _subject.dispose();
    _bodyFocus.dispose();
    _body.dispose();
    super.dispose();
  }

  void _bodyFocusChanged() {
    if (mounted && _phone) setState(() {});
  }

  StudioMailDraft _snapshot() {
    if (_initialBodyConflict) throw const FormatException();
    // Validate the Word structure before taking its text. The optional
    // converter keeps legacy plain drafts outside rich-only HTML/run limits.
    final body = _format == MailComposeFormat.plain
        ? null
        : studioMailOptionalRichBodyFromDocument(_body.document);
    final plainText =
        body?.plainText ??
        _body.document.paragraphs.map((paragraph) => paragraph.text).join('\n');
    return StudioMailDraft(
      to: _to.text,
      cc: _cc.text,
      bcc: _bcc.text,
      subject: _subject.text,
      body: plainText,
      richBody: body,
      format: _format,
      sender: _sender,
      thread: _thread,
      attachments: _attachments,
      signMode: _signMode,
      encryptMode: _encryptMode,
    );
  }

  void _reportReady() {
    if (widget.onReady == null || _bodyUnsupported) return;
    try {
      widget.onReady!(_snapshot());
    } on Object {
      // Without a starting point, the content counts as changed.
    }
  }

  StudioMailDraft? _snapshotOrReport({bool validateTransport = false}) {
    try {
      final draft = _snapshot();
      if (!draft.hasConsistentBody) throw const FormatException();
      if (validateTransport && draft.format == MailComposeFormat.rtf) {
        writeStudioMailRtf(draft.body, draft.richBody);
      }
      if (_bodyUnsupported) {
        setState(() {
          _bodyUnsupported = false;
          if (_problem == StudioMailDraftProblem.body) _problem = null;
        });
      }
      return draft;
    } on Object {
      if (mounted) {
        setState(() {
          _bodyUnsupported = true;
          _problem = StudioMailDraftProblem.body;
          _saveFailed = widget.onSaveDraft != null;
        });
      }
      return null;
    }
  }

  _MailEditState get _editState => (
    body: _body.contentRevision,
    format: _format,
    sign: _signMode,
    encrypt: _encryptMode,
    to: _to.text,
    cc: _cc.text,
    bcc: _bcc.text,
    subject: _subject.text,
    sender: _sender,
    thread: _thread,
    attachments: _attachments,
  );

  void _edited() {
    if (!mounted || _replacingTemplate) return;
    _refreshToolbar();
    final next = _editState;
    if (next == _lastObserved) return;
    final wasSaved = _savedRevision == _editRevision;
    _lastObserved = next;
    _editRevision++;
    // Typing, selection and viewport notifications must not traverse the
    // document or rebuild dialog chrome for every keystroke.
    if (_richFeedback != null ||
        _saveFailed ||
        (wasSaved && widget.onSaveDraft != null)) {
      setState(() {
        _richFeedback = null;
        _saveFailed = false;
      });
    }
    _scheduleAutosave();
  }

  void _scheduleAutosave() {
    if (widget.onSaveDraft == null ||
        _autosave != null ||
        _pendingSave != null ||
        _savedRevision == _editRevision ||
        _saveFailed ||
        _recoveringCache ||
        _discarding ||
        _finishing ||
        _allowPop) {
      return;
    }
    // Start the interval on the first unsaved edit. Continued typing keeps
    // this deadline, so we save even during a long uninterrupted session.
    _autosave = Timer(
      _draftAutosaveInterval,
      () => unawaited(_save(background: true)),
    );
  }

  void _cancelAutosave() {
    _autosave?.cancel();
    _autosave = null;
  }

  Future<bool> _save({
    bool background = false,
    bool fromCacheRecovery = false,
  }) async {
    if (_discarding) return false;
    _cancelAutosave();
    if (_recoveringCache && !fromCacheRecovery) {
      return await _pendingSave ?? false;
    }
    final save = widget.onSaveDraft;
    if (save == null) return true;
    final pending = _pendingSave;
    if (pending != null) {
      if (!await pending || !mounted) return false;
      // An explicit save may join a background write that captured an older
      // revision. Flush any remaining edits before returning to the caller.
      if (background) return true;
      return _save(fromCacheRecovery: fromCacheRecovery);
    }
    if (_savedRevision == _editRevision) return !_bodyUnsupported;
    final future = _saveLatest(save, background: background);
    _pendingSave = future;
    if (mounted) setState(() {});
    return future;
  }

  Future<bool> _saveLatest(
    Future<void> Function(StudioMailDraft) save, {
    required bool background,
  }) async {
    try {
      // Install _pendingSave before an injected saver can throw synchronously.
      await Future<void>.value();
      while (mounted && _savedRevision != _editRevision) {
        _body.commitPendingEdits();
        final revision = _editRevision;
        final snapshot = _snapshotOrReport();
        if (snapshot == null) return false;
        await save(snapshot);
        _savedRevision = revision;
        // A background write captures one snapshot. Edits arriving during it
        // get another interval. Explicit saves drain the remaining revisions.
        if (background) break;
      }
      if (!mounted) return false;
      _saveFailed = false;
      return true;
    } on Object {
      _saveFailed = true;
      return false;
    } finally {
      _pendingSave = null;
      if (mounted) {
        setState(() {});
        _scheduleAutosave();
      }
    }
  }

  Future<void> _finish({required bool send, bool queue = false}) async {
    if ((send || queue) && !widget.canSend) return;
    if ((send || queue) && !_senderAllowed) {
      setState(() => _problem = StudioMailDraftProblem.sender);
      return;
    }
    if (_finishing ||
        _discarding ||
        _recoveringCache ||
        _initialToolsPending ||
        _editingTools ||
        _editingLink ||
        (send && _pickingAttachments)) {
      return;
    }
    if (send && widget.previousSubmissionUncertain && !_retryAcknowledged) {
      return;
    }
    if (!send && !queue && widget.onSaveDraft == null) {
      _attachmentLoader?.cancel();
      Navigator.pop(context);
      return;
    }
    if (!send) _attachmentLoader?.cancel();
    _body.commitPendingEdits();
    _edited();
    FocusScope.of(context).unfocus();
    final snapshot = _snapshotOrReport(validateTransport: send);
    if (snapshot == null) return;
    if (send) {
      final problem = snapshot.problem;
      if (problem != null) {
        setState(() => _problem = problem);
        return;
      }
    }
    if (widget.onSaveDraft == null && !queue) {
      Navigator.pop(context, send ? snapshot : null);
      return;
    }
    setState(() {
      _finishing = true;
      _finishAborted = false;
      _queueFailed = false;
      _protectionProblem = null;
    });
    final saved = await _save();
    if (!mounted) return;
    if (_finishAborted) {
      setState(() => _finishing = false);
      return;
    }
    if (!saved) {
      setState(() => _finishing = false);
      return;
    }
    if ((send || queue) && (!widget.canSend || !_senderAllowed)) {
      setState(() => _finishing = false);
      return;
    }
    final finalSnapshot = _snapshotOrReport(validateTransport: send);
    if (finalSnapshot == null) {
      setState(() => _finishing = false);
      return;
    }
    if (send && finalSnapshot.problem != null) {
      setState(() {
        _problem = finalSnapshot.problem;
        _finishing = false;
      });
      return;
    }
    if (queue) {
      try {
        await widget.onQueueDraft!(finalSnapshot);
      } on MailProtectionException catch (error) {
        if (mounted) {
          setState(() {
            _finishing = false;
            _protectionProblem = error.problem;
          });
        }
        return;
      } on Object {
        if (mounted) {
          setState(() {
            _finishing = false;
            _queueFailed = true;
          });
        }
        return;
      }
      if (!mounted) return;
    }
    setState(() => _allowPop = true);
    // An explicit pop follows the completed save; only a send returns a draft.
    Navigator.pop(context, send && !queue ? finalSnapshot : null);
  }

  bool get _preserveSavedDraft =>
      widget.previousSubmissionUncertain ||
      (widget.onSaveDraft != null && widget.onDiscardDraft == null);

  Future<void> _discardDraft() async {
    if (_finishing ||
        _discarding ||
        _recoveringCache ||
        _editingTools ||
        _editingLink ||
        _allowPop) {
      return;
    }
    final hasContent = widget.initialDraft != null || _editRevision != 0;
    final preserve = _preserveSavedDraft;
    final strings = widget.strings;
    final label = preserve
        ? strings.mailDraftCloseUnsaved
        : strings.mailComposeDiscard;
    setState(() {
      _discarding = true;
      _discardFailed = false;
    });
    _cancelAutosave();
    try {
      if (hasContent) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(label),
            content: Text(
              preserve
                  ? strings.mailDraftCloseUnsavedExplanation
                  : strings.mailComposeDiscardExplanation,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.cancel),
              ),
              FilledButton(
                key: const ValueKey('studio-mail-compose-confirm-discard'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(label),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      FocusScope.of(context).unfocus();
      _attachmentLoader?.cancel();
      // A completed autosave must never recreate a draft after it is cleared.
      await _pendingSave;
      if (!mounted) return;
      if (hasContent && !preserve) await widget.onDiscardDraft?.call();
      if (!mounted) return;
      setState(() => _allowPop = true);
      Navigator.pop(context);
    } on Object {
      if (mounted) setState(() => _discardFailed = true);
    } finally {
      if (mounted && !_allowPop) {
        setState(() => _discarding = false);
        _scheduleAutosave();
      }
    }
  }

  Future<void> _closeWithoutSaving() async {
    if (_finishing || _discarding || _recoveringCache || _pendingSave != null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.strings.mailDraftCloseUnsaved),
        content: Text(widget.strings.mailDraftCloseUnsavedExplanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(widget.strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(widget.strings.mailDraftCloseUnsaved),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    _cancelAutosave();
    _attachmentLoader?.cancel();
    setState(() => _allowPop = true);
    Navigator.pop(context);
  }

  Future<void> _clearMailCache() async {
    if (!mounted ||
        !_saveFailed ||
        _finishing ||
        _discarding ||
        _recoveringCache ||
        widget.onSaveDraft == null ||
        widget.onClearMailCache == null) {
      return;
    }
    setState(() => _recoveringCache = true);
    _cancelAutosave();
    _body.commitPendingEdits();
    _edited();
    FocusScope.of(context).unfocus();
    final direction = Directionality.of(context);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => Directionality(
          textDirection: direction,
          child: AlertDialog(
            title: Text(widget.strings.mailCacheClear),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.strings.mailCacheClearHelp),
                  const SizedBox(height: 12),
                  Text(widget.strings.mailCacheDraftClearHelp),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(widget.strings.cancel),
              ),
              FilledButton(
                key: const ValueKey('studio-mail-compose-clear-cache-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(widget.strings.mailCacheClear),
              ),
            ],
          ),
        ),
      );
      if (!mounted || confirmed != true) return;
      // A retry that began before confirmation owns its existing write. Never
      // run cleanup concurrently with it, or clear after it already saved all
      // current edits successfully.
      await _pendingSave;
      if (!mounted || (!_saveFailed && _savedRevision == _editRevision)) return;
      final clear = widget.onClearMailCache;
      if (clear == null) return;
      setState(() => _cacheClearFailed = false);
      final report = await clear();
      if (!mounted) return;
      setState(() => _cacheCleanupReport = report);
      // Exactly one cleanup step, then a local save of the latest live edits.
      // A previous Send/Queue/Close failure does not retain its finish intent.
      await _save(fromCacheRecovery: true);
    } on Object {
      if (mounted) setState(() => _cacheClearFailed = true);
    } finally {
      if (mounted) {
        setState(() => _recoveringCache = false);
        _scheduleAutosave();
      }
    }
  }

  Future<void> _pickAttachments() async {
    await _readAttachmentFiles(() async {
      final selection = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: false,
        withReadStream: true,
      );
      return selection?.files;
    });
  }

  Future<void> _addDroppedFiles(List<XFile> files) async {
    await _readAttachmentFiles(() async {
      final platformFiles = <PlatformFile>[];
      for (final file in files.take(8)) {
        final length = await file.length();
        platformFiles.add(
          PlatformFile(
            name: file.name.isNotEmpty
                ? file.name
                : file.path.split(RegExp(r'[/\\]')).last,
            size: length,
            readStream: file.openRead(),
          ),
        );
      }
      return platformFiles;
    });
  }

  Future<void> _pasteAttachment() async {
    if (_pickingAttachments || _finishing || _recoveringCache) return;
    try {
      final items = await const StudioMailPasteboard().read();
      if (!mounted || items.isEmpty) return;
      await _readAttachmentFiles(
        () async => <PlatformFile>[
          for (final item in items)
            PlatformFile(
              name: item.name,
              size: item.bytes.length,
              bytes: item.bytes,
            ),
        ],
      );
    } on Object {
      if (mounted) setState(() => _attachmentFailed = true);
    }
  }

  Future<void> _readAttachmentFiles(
    Future<List<PlatformFile>?> Function() select,
  ) async {
    if (_pickingAttachments ||
        _recoveringCache ||
        _editingTools ||
        _finishing) {
      return;
    }
    final loader = StudioMailAttachmentLoader();
    setState(() {
      _attachmentLoader = loader;
      _pickingAttachments = true;
      _attachmentFailed = false;
    });
    try {
      final files = await select();
      if (!mounted || files == null) return;
      final next = await loader.read(
        files,
        existing: _attachments,
        maxTotalBytes: widget.maxAttachmentBytes,
      );
      if (!mounted || !identical(_attachmentLoader, loader)) return;
      setState(() => _attachments = next);
      _edited();
    } on StudioMailAttachmentReadCancelled {
      // Closing the dialog invalidates its outstanding selection.
    } on Object {
      if (mounted && identical(_attachmentLoader, loader)) {
        setState(() => _attachmentFailed = true);
      }
    } finally {
      loader.cancel();
      if (mounted && identical(_attachmentLoader, loader)) {
        setState(() {
          _attachmentLoader = null;
          _pickingAttachments = false;
        });
      }
    }
  }

  void _abortFinish() {
    if (!_finishing) return;
    setState(() => _finishAborted = true);
  }

  void _removeAttachment(int index) {
    if (_pickingAttachments || _recoveringCache) return;
    setState(() {
      _attachments = StudioMailAttachments.from([
        for (var i = 0; i < _attachments.items.length; i++)
          if (i != index) _attachments.items[i],
      ], maxTotalBytes: widget.maxAttachmentBytes);
      _attachmentFailed = false;
    });
    _edited();
  }

  bool get _toolsCurrent =>
      mounted &&
      identical(_toolsOwner, widget.composeToolsStore) &&
      _toolsOwner != null &&
      _toolsOwner!.account == _toolsAccount &&
      (widget.isComposeToolsCurrent?.call() ?? true);

  bool get _canUseTools =>
      _toolsCurrent &&
      !_loadingTools &&
      !_editingTools &&
      !_editingLink &&
      !_pickingAttachments &&
      !_finishing &&
      !_recoveringCache;

  Future<void> _loadComposeTools() async {
    final owner = _toolsOwner;
    if (!_toolsCurrent || owner == null) {
      if (mounted) {
        setState(() {
          _initialToolsPending = false;
          _loadingTools = false;
          _toolsLoadFailed = true;
        });
      }
      return;
    }
    final epoch = ++_toolsEpoch;
    setState(() {
      _loadingTools = true;
      _toolsLoadFailed = false;
      _composeSettings = null;
    });
    try {
      final settings = await owner.loadComposeSettings();
      if (!_toolsCurrent || epoch != _toolsEpoch) return;
      if (settings.account != _toolsAccount || !settings.isValid) {
        throw const StudioMailComposeToolsException();
      }
      setState(() {
        _composeSettings = settings;
        _loadingTools = false;
      });
      // The primary Compose route initially has no saved draft. Catalog-created
      // messages and replies already received defaults before being persisted.
      // Resuming a draft, editing an Outbox copy, or reloading tools never
      // changes saved text or adds another automatic signature.
      if (_initialToolsPending && _editRevision == 0) {
        final prepared = applyStudioMailDefaultSignature(
          _snapshot(),
          settings,
          replyOrForward: false,
        );
        _sender = prepared.sender;
        if (prepared.body != _snapshot().body) {
          _insertComposeText(prepared.body, requestFocus: false);
          _body.jumpToParagraph(0);
        }
        _edited();
        _reportReady();
      }
    } on Object {
      if (_toolsCurrent && epoch == _toolsEpoch) {
        setState(() {
          _composeSettings = null;
          _toolsLoadFailed = true;
        });
      }
    } finally {
      if (mounted && epoch == _toolsEpoch) {
        setState(() {
          _loadingTools = false;
          _initialToolsPending = false;
        });
      }
    }
  }

  Future<void> _manageComposeTools() async {
    final settings = _composeSettings;
    final owner = _toolsOwner;
    if (!_canUseTools || settings == null || owner == null) return;
    final epoch = _toolsEpoch;
    _body.commitPendingEdits();
    _edited();
    FocusScope.of(context).unfocus();
    setState(() => _editingTools = true);
    bool current() =>
        _toolsCurrent &&
        epoch == _toolsEpoch &&
        identical(owner, _toolsOwner) &&
        settings.account == _toolsAccount;
    try {
      await showDialog<MailComposeSettings>(
        context: context,
        barrierDismissible: false,
        builder: (context) => Directionality(
          textDirection: widget.strings.language == StudioLanguage.ar
              ? TextDirection.rtl
              : TextDirection.ltr,
          child: StudioMailComposeToolsDialog(
            strings: widget.strings,
            initialSettings: settings,
            isCurrent: current,
            onSave: (next) async {
              if (!current() || next.account != _toolsAccount) {
                throw const StudioMailComposeToolsException();
              }
              return owner.saveComposeSettings(next);
            },
          ),
        ),
      );
      // A failed/uncertain write must be read back before another edit. Settings
      // only affect later drafts; this draft changes through explicit insertion.
      if (current()) await _loadComposeTools();
    } finally {
      if (mounted) setState(() => _editingTools = false);
    }
  }

  void _insertComposeText(String value, {bool requestFocus = true}) {
    if (!_canUseTools) return;
    final text = studioMailComposeText(value);
    if (text.isEmpty) return;
    _body.commitPendingEdits();
    final paragraphs = _body.document.paragraphs.toList();
    final range = _body.caret.normalizedRange;
    if (range.startPara < 0 ||
        range.endPara >= paragraphs.length ||
        range.startIdx < 0 ||
        range.endIdx < 0 ||
        range.startIdx > paragraphs[range.startPara].text.length ||
        range.endIdx > paragraphs[range.endPara].text.length) {
      return;
    }
    final wholeMessage =
        range.startPara == 0 &&
        range.startIdx == 0 &&
        range.endPara == paragraphs.length - 1 &&
        range.endIdx == paragraphs.last.text.length;
    if (range.startPara != range.endPara && !wholeMessage) {
      setState(() {
        _toolsInsertionFailed = false;
        _toolsSelectionFailed = true;
      });
      return;
    }
    var start = range.startIdx;
    var end = range.endIdx;
    for (var i = 0; i < range.endPara; i++) {
      final length = paragraphs[i].text.length + 1;
      end += length;
      if (i < range.startPara) start += length;
    }
    final snapshot = _snapshotOrReport();
    if (snapshot == null) return;
    // Caret offsets belong to the live Word strings. A newly formatted legacy
    // draft may still contain CRLF there, while its immutable rich alternative
    // is already normalized to LF; do not apply live offsets to that projection.
    final body = paragraphs.map((paragraph) => paragraph.text).join('\n');
    // These supported selection shapes match the Word insertion contract.
    // Partial cross-paragraph ranges were refused above without changing text.
    final next = body.replaceRange(start, end, text);
    if (next.length > StudioMailDraft.maxBodyBytes ||
        utf8.encode(next).length > StudioMailDraft.maxBodyBytes) {
      setState(() {
        _toolsInsertionFailed = true;
        _toolsSelectionFailed = false;
      });
      return;
    }
    try {
      if (!_body.insertPlainText(text)) {
        setState(() {
          _toolsInsertionFailed = false;
          _toolsSelectionFailed = true;
        });
        return;
      }
    } on Object {
      setState(() {
        _toolsInsertionFailed = false;
        _toolsSelectionFailed = true;
      });
      return;
    }
    _edited();
    setState(() {
      _toolsInsertionFailed = false;
      _toolsSelectionFailed = false;
    });
    if (requestFocus) _bodyFocus.requestFocus();
  }

  bool get _canFormatBody =>
      mounted &&
      !_finishing &&
      !_recoveringCache &&
      !_initialToolsPending &&
      !_editingTools &&
      !_editingLink &&
      !_changingFormat;

  _MailToolbarState get _toolbarState {
    final run = _body.activeRunProps;
    final paragraph = _body.activeParagraphProperties;
    return (
      bold: run.bold,
      italic: run.italic,
      underline: run.underline != WmlUnderline.none,
      strike: run.strike,
      color: run.color,
      fontSize: run.fontSizeHalfPoints,
      alignment: paragraph.justification,
      rightToLeft: paragraph.rightToLeft,
      canUndo: _body.canUndo,
      canRedo: _body.canRedo,
    );
  }

  void _refreshToolbar() {
    if (_toolbarRefreshPending) return;
    _toolbarRefreshPending = true;
    // Controller focus/layout notifications may arrive while a child builds.
    // Defer chrome updates and avoid rebuilding for unchanged caret formatting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _toolbarRefreshPending = false;
      if (mounted && _lastToolbarState != _toolbarState) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _formatBody(void Function() action) {
    if (!_canFormatBody) return;
    _body.commitPendingEdits();
    try {
      action();
      _edited();
    } on Object {
      setState(() => _richFeedback = widget.strings.mailRichUnsupported);
    }
    _bodyFocus.requestFocus();
  }

  void _formatRun(void Function(WmlRunProps props) update) {
    final paragraph = _body.document.paragraphs.elementAt(
      _body.caret.paragraphIndex,
    );
    if (_body.caret.isCollapsed && paragraph.text.isEmpty) {
      // An empty paragraph takes future typing from its paragraph mark. Use
      // the existing paragraph command so the intent also survives Undo,
      // autosave and reopening before any visible character is entered.
      final mark = _body.activeRunProps.copy();
      update(mark);
      _body.applyParagraphFormat(
        (props) => props.importedParagraphMark = mark.copy(),
      );
      return;
    }
    _body.applyRunFormat(update);
  }

  Future<void> _addLink() async {
    if (!_canFormatBody) return;
    _body.commitPendingEdits();
    _edited();
    if (_bodyUnsupported) return;
    final revision = _editRevision;
    final range = _body.caret.normalizedRange;
    final collapsed = _body.caret.isCollapsed;
    final owner = widget.from;
    final initialDraft = widget.initialDraft;
    FocusScope.of(context).unfocus();
    setState(() => _editingLink = true);
    try {
      final value = await showDialog<({String address, String label})>(
        context: context,
        builder: (_) => _StudioMailLinkDialog(
          strings: widget.strings,
          needsLabel: collapsed,
        ),
      );
      if (!mounted || value == null) return;
      if (owner != widget.from ||
          !identical(initialDraft, widget.initialDraft) ||
          revision != _editRevision ||
          range != _body.caret.normalizedRange ||
          collapsed != _body.caret.isCollapsed) {
        setState(() => _richFeedback = widget.strings.mailRichChanged);
        return;
      }
      _body.insertHyperlink(
        text: value.label,
        link: WmlHyperlink(url: value.address),
      );
      _edited();
    } on Object {
      if (mounted) {
        setState(() => _richFeedback = widget.strings.mailRichUnsupported);
      }
    } finally {
      if (mounted) {
        setState(() => _editingLink = false);
        _bodyFocus.requestFocus();
      }
    }
  }

  Future<void> _pasteBody({required bool keepTextOnly}) async {
    if (!_canFormatBody || _pickingAttachments) return;
    _body.commitPendingEdits();
    _edited();
    final revision = _editRevision;
    final range = _body.caret.normalizedRange;
    final owner = widget.from;
    final initialDraft = widget.initialDraft;
    bool current() =>
        mounted &&
        _canFormatBody &&
        !_pickingAttachments &&
        widget.from == owner &&
        identical(widget.initialDraft, initialDraft) &&
        revision == _editRevision &&
        range == _body.caret.normalizedRange;
    try {
      final items = await const StudioMailPasteboard().read();
      if (!current()) return;
      if (items.isEmpty) {
        await _body.pasteFromClipboard(
          mode: keepTextOnly || _format == MailComposeFormat.plain
              ? OfficePasteMode.keepTextOnly
              : OfficePasteMode.keepSource,
          isCurrent: current,
          preparePayload: studioMailClipboardPayload,
        );
        return;
      }
      await _readAttachmentFiles(
        () async => <PlatformFile>[
          for (final item in items)
            PlatformFile(
              name: item.name,
              size: item.bytes.length,
              bytes: item.bytes,
            ),
        ],
      );
    } on Object {
      if (mounted && widget.from == owner) {
        setState(() => _richFeedback = widget.strings.mailRichUnsupported);
      }
    }
  }

  String _formatLabel(MailComposeFormat format) => switch (format) {
    MailComposeFormat.plain => widget.strings.mailFormatPlain,
    MailComposeFormat.rtf => widget.strings.mailFormatRtf,
    MailComposeFormat.html => 'HTML',
  };

  Future<void> _selectFormat(MailComposeFormat format) async {
    if (!_canFormatBody || _format == format) return;
    if (format != MailComposeFormat.plain) {
      setState(() => _format = format);
      _edited();
      _bodyFocus.requestFocus();
      return;
    }

    _body.commitPendingEdits();
    final WmlDocument document = _body.document;
    try {
      if (studioMailOptionalRichBodyFromDocument(document) == null) {
        setState(() => _format = format);
        _edited();
        _bodyFocus.requestFocus();
        return;
      }
    } on FormatException {
      // Switching to a text-only body can also recover unsupported styling.
    }
    final strings = widget.strings;
    setState(() => _changingFormat = true);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(strings.mailFormatToPlain),
          content: Text(strings.mailFormatToPlainDetails),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(strings.mailFormatPlain),
            ),
          ],
        ),
      );
      if (!mounted ||
          accepted != true ||
          !identical(document, _body.document)) {
        return;
      }
      final plain = document.paragraphs
          .map((paragraph) => paragraph.text)
          .join('\n');
      final replacement = studioMailPlainDocument(plain);
      replacement.sections.single.margins = document.sections.first.margins;
      setState(() {
        _format = format;
        _bodyUnsupported = false;
        if (_problem == StudioMailDraftProblem.body) _problem = null;
      });
      _body.document = replacement;
      _body.commands.clear();
      _body.relayout();
      _focusBody();
      _edited();
    } finally {
      if (mounted) {
        setState(() => _changingFormat = false);
        _bodyFocus.requestFocus();
      }
    }
  }

  List<Widget> _richTools() {
    final strings = widget.strings;
    final run = _body.activeRunProps;
    final paragraph = _body.activeParagraphProperties;
    _lastToolbarState = _toolbarState;
    Widget button(
      String key,
      String tooltip,
      IconData icon,
      void Function() action, {
      bool selected = false,
      bool enabled = true,
    }) => IconButton(
      key: ValueKey(key),
      tooltip: tooltip,
      icon: Icon(icon),
      isSelected: selected,
      onPressed: _canFormatBody && enabled ? () => _formatBody(action) : null,
    );
    final alignments = <WmlJustification, String>{
      WmlJustification.left: strings.mailRichLeft,
      WmlJustification.center: strings.mailRichCenter,
      WmlJustification.right: strings.mailRichRight,
      WmlJustification.justify: strings.mailRichJustify,
    };
    return [
      PopupMenuButton<MailComposeFormat>(
        key: const ValueKey('studio-mail-body-format'),
        tooltip: strings.mailComposeFormat,
        style: _compactButtonStyle,
        initialValue: _format ?? MailComposeFormat.html,
        enabled: _canFormatBody,
        onSelected: _selectFormat,
        itemBuilder: (_) => [
          for (final format in MailComposeFormat.values)
            CheckedPopupMenuItem(
              value: format,
              checked: format == (_format ?? MailComposeFormat.html),
              child: Text(_formatLabel(format)),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(switch (_format) {
                MailComposeFormat.plain => strings.mailFormatPlain,
                MailComposeFormat.rtf => 'RTF',
                MailComposeFormat.html || null => 'HTML',
              }),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        ),
      ),
      if (_format != MailComposeFormat.plain) ...[
        button(
          'studio-mail-bold',
          strings.mailRichBold,
          Icons.format_bold,
          () => _formatRun((props) => props.bold = !run.bold),
          selected: run.bold,
        ),
        button(
          'studio-mail-italic',
          strings.mailRichItalic,
          Icons.format_italic,
          () => _formatRun((props) => props.italic = !run.italic),
          selected: run.italic,
        ),
        button(
          'studio-mail-underline',
          strings.mailRichUnderline,
          Icons.format_underline,
          () => _formatRun(
            (props) => props.underline = run.underline == WmlUnderline.none
                ? WmlUnderline.single
                : WmlUnderline.none,
          ),
          selected: run.underline != WmlUnderline.none,
        ),
        button(
          'studio-mail-strike',
          strings.mailRichStrike,
          Icons.format_strikethrough,
          () => _formatRun((props) => props.strike = !run.strike),
          selected: run.strike,
        ),
        PopupMenuButton<int>(
          key: const ValueKey('studio-mail-font-color'),
          tooltip: strings.mailRichColor,
          style: _compactButtonStyle,
          enabled: _canFormatBody,
          icon: Icon(
            Icons.format_color_text,
            color: run.color == '000000'
                ? null
                : Color(0xff000000 | (int.tryParse(run.color, radix: 16) ?? 0)),
          ),
          onSelected: (color) => _formatBody(
            () =>
                _formatRun((props) => props.color = studioMailHexColor(color)),
          ),
          itemBuilder: (_) => [
            for (final rgb in const [
              0x000000,
              0x0563c1,
              0xa22523,
              0x226433,
              0x694098,
              0xba5000,
              0x287a83,
              0x666666,
            ])
              CheckedPopupMenuItem(
                value: rgb,
                checked: run.color == studioMailHexColor(rgb),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 14,
                      color: Color(0xff000000 | rgb),
                    ),
                    const SizedBox(width: 8),
                    Text('#${studioMailHexColor(rgb)}'),
                  ],
                ),
              ),
          ],
        ),
        PopupMenuButton<int>(
          key: const ValueKey('studio-mail-font-size'),
          tooltip: strings.mailRichFontSize,
          style: _compactButtonStyle,
          enabled: _canFormatBody,
          onSelected: (size) => _formatBody(
            () => _formatRun((props) => props.fontSizeHalfPoints = size),
          ),
          itemBuilder: (_) => [
            for (final size in const [8, 9, 10, 11, 12, 14, 16, 18, 24, 36])
              CheckedPopupMenuItem(
                value: size * 2,
                checked: run.fontSizeHalfPoints == size * 2,
                child: Text('$size pt'),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '${run.fontSizeHalfPoints ~/ 2}${run.fontSizeHalfPoints.isOdd ? '.5' : ''} pt',
            ),
          ),
        ),
        PopupMenuButton<WmlJustification>(
          key: const ValueKey('studio-mail-alignment'),
          style: _compactButtonStyle,
          tooltip: strings.mailRichAlignment,
          enabled: _canFormatBody,
          icon: Icon(switch (paragraph.justification) {
            WmlJustification.center => Icons.format_align_center,
            WmlJustification.right => Icons.format_align_right,
            WmlJustification.justify => Icons.format_align_justify,
            _ => Icons.format_align_left,
          }),
          onSelected: (alignment) => _formatBody(
            () => _body.applyParagraphFormat((props) {
              props.justification = alignment;
              props.explicitJustification = true;
            }),
          ),
          itemBuilder: (_) => [
            for (final entry in alignments.entries)
              CheckedPopupMenuItem(
                value: entry.key,
                checked: paragraph.justification == entry.key,
                child: Text(entry.value),
              ),
          ],
        ),
        button(
          'studio-mail-paragraph-direction',
          paragraph.rightToLeft == true
              ? strings.mailRichLtr
              : strings.mailRichRtl,
          paragraph.rightToLeft == true
              ? Icons.format_textdirection_r_to_l
              : Icons.format_textdirection_l_to_r,
          () => _body.applyParagraphFormat((props) {
            final rtl = paragraph.rightToLeft != true;
            props.rightToLeft = rtl;
            props.explicitJustification = true;
            if (rtl && props.justification == WmlJustification.left) {
              props.justification = WmlJustification.right;
            } else if (!rtl && props.justification == WmlJustification.right) {
              props.justification = WmlJustification.left;
            }
          }),
          selected: paragraph.rightToLeft == true,
        ),
        IconButton(
          key: const ValueKey('studio-mail-add-link'),
          tooltip: strings.mailRichLink,
          icon: const Icon(Icons.link),
          onPressed: _canFormatBody ? _addLink : null,
        ),
      ],
      button(
        'studio-mail-undo',
        strings.mailRichUndo,
        Icons.undo,
        _body.undo,
        enabled: _body.canUndo,
      ),
      button(
        'studio-mail-redo',
        strings.mailRichRedo,
        Icons.redo,
        _body.redo,
        enabled: _body.canRedo,
      ),
    ];
  }

  List<Widget> _richWarnings() {
    final strings = widget.strings;
    return [
      if (_bodyUnsupported)
        Semantics(
          liveRegion: true,
          child: Text(
            _initialBodyConflict
                ? strings.mailRichConflict
                : strings.mailRichUnsupported,
            key: const ValueKey('studio-mail-rich-unsupported'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      if (_richFeedback case final feedback?)
        Text(
          feedback,
          key: const ValueKey('studio-mail-rich-feedback'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ];
  }

  bool get _senderAllowed =>
      _sender == null ||
      _sender!.isValid &&
          (widget.allowSenderAliases || _sender!.address == widget.from);

  Widget _senderControl() {
    final settings = _composeSettings;
    final strings = widget.strings;
    final sender = _sender;
    if (settings == null || _toolsOwner == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            sender == null
                ? widget.from
                : '${sender.displayName} <${sender.address}>',
            maxLines: 2,
          ),
          if (!_senderAllowed) Text(strings.mailSenderRestricted),
        ],
      );
    }
    final index = sender == null
        ? -1
        : settings.senderIdentities.indexWhere(
            (identity) => StudioMailSender.fromIdentity(identity) == sender,
          );
    final selected = sender != null && index == -1 ? -2 : index;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey((sender, settings.revision)),
          initialValue: selected,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          ),
          items: [
            DropdownMenuItem(
              value: -1,
              child: Text(
                '${strings.mailSenderPrimary} · ${widget.from}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected == -2)
              DropdownMenuItem(
                value: -2,
                enabled: false,
                child: Text(
                  '${strings.mailSenderSaved} · ${sender!.address}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (var i = 0; i < settings.senderIdentities.length; i++)
              DropdownMenuItem(
                value: i,
                child: Text(
                  '${settings.senderIdentities[i].name} · ${settings.senderIdentities[i].address}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _canUseTools
              ? (value) {
                  if (!_canUseTools ||
                      !identical(settings, _composeSettings) ||
                      value == null ||
                      value < -1 ||
                      value >= settings.senderIdentities.length) {
                    return;
                  }
                  setState(() {
                    _sender = value == -1
                        ? null
                        : StudioMailSender.fromIdentity(
                            settings.senderIdentities[value],
                          );
                    _problem = null;
                  });
                  _edited();
                }
              : null,
        ),
        if (sender != null && sender.replyTo.isNotEmpty)
          Text('${strings.mailSenderReplyTo}: ${sender.replyTo}'),
        if (!_senderAllowed)
          Text(
            strings.mailSenderRestricted,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Future<void> _applyTemplate(
    MailMessageTemplate template,
    MailComposeSettings settings,
  ) async {
    if (!_canUseTools || !identical(settings, _composeSettings)) return;
    _body.commitPendingEdits();
    _edited();
    final revision = _editRevision;
    final epoch = _toolsEpoch;
    FocusScope.of(context).unfocus();
    setState(() => _editingTools = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(widget.strings.mailMessageTemplateReplace),
          content: Text(widget.strings.mailMessageTemplateReplaceHelp),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(widget.strings.cancel),
            ),
            FilledButton(
              key: const ValueKey('studio-mail-template-replace-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(widget.strings.mailMessageTemplateUse),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      if (!_toolsCurrent ||
          epoch != _toolsEpoch ||
          revision != _editRevision ||
          !identical(settings, _composeSettings)) {
        setState(
          () => _templateError = widget.strings.mailMessageTemplateChanged,
        );
        return;
      }
      final prepared = applyStudioMailTemplate(template, settings);
      _replacingTemplate = true;
      try {
        // Replace the complete document so only the selected template's
        // supported formatting survives, without old links or undo history.
        final document =
            prepared.richBody == null || _format == MailComposeFormat.plain
            ? studioMailPlainDocument(prepared.body)
            : studioMailDocumentFromRichBody(prepared.richBody!);
        for (final section in document.sections) {
          section.margins = const WmlPageMargins(
            top: 12,
            bottom: 12,
            left: 12,
            right: 12,
            header: 0,
            footer: 0,
          );
        }
        _body.document = document;
        _body.commands.clear();
        _body.documentCaret
          ..paragraphIndex = 0
          ..logicalIndex = 0
          ..collapseSelection();
        _body.relayout();
        _to.text = prepared.to;
        _cc.text = prepared.cc;
        _bcc.text = prepared.bcc;
        _subject.text = prepared.subject;
        _sender = prepared.sender;
        _thread = prepared.thread;
        _attachments = prepared.attachments;
        _showCopies = prepared.cc.isNotEmpty || prepared.bcc.isNotEmpty;
        _problem = null;
        _bodyUnsupported = false;
        _initialBodyConflict = false;
        _richFeedback = null;
        _templateError = null;
      } finally {
        _replacingTemplate = false;
      }
      _edited();
      _focusBody();
    } on Object {
      if (mounted) {
        setState(
          () => _templateError = widget.strings.mailMessageTemplateInvalid,
        );
      }
    } finally {
      if (mounted) setState(() => _editingTools = false);
    }
  }

  Future<void> _saveTemplate() async {
    final settings = _composeSettings;
    final owner = _toolsOwner;
    if (!_canUseTools || settings == null || owner == null) return;
    _body.commitPendingEdits();
    _edited();
    final snapshot = _snapshotOrReport();
    if (snapshot == null) return;
    final revision = _editRevision;
    final epoch = _toolsEpoch;
    final sender = snapshot.sender;
    final identity = sender == null
        ? null
        : settings.senderIdentities
              .where((item) => StudioMailSender.fromIdentity(item) == sender)
              .firstOrNull;
    // An unregistered saved sender must not silently become the account sender
    // when this draft is converted into a reusable template.
    if (sender != null && identity == null) {
      setState(() => _templateError = widget.strings.mailSenderInvalid);
      return;
    }
    final candidate = MailMessageTemplate(
      id: 'new-template',
      name: '',
      to: snapshot.to,
      cc: snapshot.cc,
      bcc: snapshot.bcc,
      subject: snapshot.subject,
      body: snapshot.body,
      richBody: snapshot.richBody,
      senderIdentityId: identity?.id,
    );
    bool current() =>
        _toolsCurrent &&
        epoch == _toolsEpoch &&
        revision == _editRevision &&
        identical(settings, _composeSettings);
    setState(() => _editingTools = true);
    try {
      final template = await showStudioMailTemplateEditor(
        context,
        strings: widget.strings,
        settings: settings,
        initial: candidate,
        createFromSnapshot: true,
        isCurrent: current,
      );
      if (!current() || template == null) return;
      final saved = await owner.saveComposeSettings(
        settings.copyWith(templates: [...settings.templates, template]),
      );
      if (!current()) return;
      if (!saved.isValid ||
          saved.account != settings.account ||
          saved.revision != settings.revision + 1) {
        throw const StudioMailComposeToolsException();
      }
      setState(() {
        _composeSettings = saved;
        _templateError = null;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _templateError = widget.strings.mailComposeToolsSaveUnconfirmed;
        });
        if (current()) await _loadComposeTools();
      }
    } finally {
      if (mounted) setState(() => _editingTools = false);
    }
  }

  List<Widget> _composeTools() {
    final strings = widget.strings;
    final settings = _composeSettings;
    final epoch = _toolsEpoch;
    final available = _canUseTools && settings != null;
    bool currentMenu() =>
        _canUseTools &&
        epoch == _toolsEpoch &&
        identical(settings, _composeSettings);
    return [
      IconButton(
        key: const ValueKey('studio-mail-compose-tools'),
        onPressed: available ? _manageComposeTools : null,
        icon: const Icon(Icons.edit_note),
        tooltip: strings.mailComposeTools,
      ),
      IconButton(
        key: const ValueKey('studio-mail-insert-signature'),
        onPressed: available && settings.signature.isNotEmpty
            ? () {
                if (currentMenu()) {
                  _insertComposeText(
                    studioMailSignatureText(settings.signature),
                  );
                }
              }
            : null,
        icon: const Icon(Icons.draw_outlined),
        tooltip: strings.mailComposeInsertSignature,
      ),
      PopupMenuButton<MailQuickText>(
        key: const ValueKey('studio-mail-insert-quick-text'),
        style: _compactButtonStyle,
        enabled: available && settings.quickTexts.isNotEmpty,
        tooltip: strings.mailComposeInsertQuickText,
        onSelected: (item) {
          if (settings != null &&
              currentMenu() &&
              settings.quickTexts.contains(item)) {
            _insertComposeText(item.text);
          }
        },
        itemBuilder: (_) => [
          for (final item in settings?.quickTexts ?? <MailQuickText>[])
            PopupMenuItem(value: item, child: Text(item.name, maxLines: 2)),
        ],
        icon: const Icon(Icons.short_text),
      ),
      PopupMenuButton<MailMessageTemplate>(
        key: const ValueKey('studio-mail-use-template'),
        style: _compactButtonStyle,
        enabled: available && settings.templates.isNotEmpty,
        tooltip: strings.mailMessageTemplateUse,
        onSelected: (item) {
          if (settings != null &&
              currentMenu() &&
              settings.templates.contains(item)) {
            unawaited(_applyTemplate(item, settings));
          }
        },
        itemBuilder: (_) => [
          for (final item in settings?.templates ?? <MailMessageTemplate>[])
            PopupMenuItem(value: item, child: Text(item.name, maxLines: 2)),
        ],
        icon: const Icon(Icons.description_outlined),
      ),
      IconButton(
        key: const ValueKey('studio-mail-save-template'),
        onPressed:
            available &&
                settings.templates.length < MailComposeSettings.maxTemplates
            ? _saveTemplate
            : null,
        icon: const Icon(Icons.post_add),
        tooltip: strings.mailMessageTemplateSave,
      ),
    ];
  }

  List<Widget> _composeToolWarnings() {
    final strings = widget.strings;
    return [
      if (_loadingTools)
        Semantics(
          liveRegion: true,
          child: Text(strings.mailComposeToolsLoading),
        ),
      if (_toolsLoadFailed) ...[
        Text(
          strings.mailComposeToolsLoadFailed,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const ValueKey('studio-mail-reload-compose-tools'),
            onPressed: _canUseTools ? _loadComposeTools : null,
            child: Text(strings.mailComposeToolsReload),
          ),
        ),
      ],
      if (_toolsSelectionFailed)
        Text(
          strings.mailComposeToolsSelectionFailed,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_toolsInsertionFailed)
        Text(
          strings.mailComposeToolsInsertionFailed,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_templateError case final error?)
        Text(
          error,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ];
  }

  void _focusBody({bool atStart = false}) {
    final paragraphs = _body.document.paragraphs.toList();
    if (paragraphs.isNotEmpty) {
      final target = atStart ? 0 : paragraphs.length - 1;
      final offset = atStart ? 0 : paragraphs[target].text.length;
      _body.documentCaret
        ..paragraphIndex = target
        ..logicalIndex = offset
        ..selectionAnchorParagraph = target
        ..selectionAnchor = offset
        ..collapseSelection()
        ..resetBlink();
      _body.notifyListeners();
    }
    _bodyFocus.requestFocus();
  }

  void _fitBodyToWidth(double width) {
    // The shared Word canvas reserves 64 logical pixels on each side and a
    // 14-pixel scrollbar. Reflow this disposable mail document at
    // normal zoom instead of shrinking a full paper page (or hiding RTL text
    // beyond the viewport). Resizing must not replace the controller, source
    // paragraphs, input connection, selection or undo history.
    const pointsToPixels = 96 / 72;
    final pageWidth = ((width - 2 * 64 - 14) / pointsToPixels).clamp(
      48.0,
      double.infinity,
    );
    var changed = false;
    for (final section in _body.document.sections) {
      if (section.pageSize.width != pageWidth) {
        section.pageSize = section.pageSize.copyWith(width: pageWidth);
        changed = true;
      }
    }
    // relayout does not notify during layout or create an editing command.
    if (changed) _body.relayout();
  }

  /// Whether the window is as narrow as a phone's. The message then fills it.
  bool _phone = false;

  static final _smallButtonStyle = _toolButtonStyle(32);
  static final _fingerButtonStyle = _toolButtonStyle(40);

  ButtonStyle get _compactButtonStyle =>
      _phone ? _fingerButtonStyle : _smallButtonStyle;

  static ButtonStyle _toolButtonStyle(double size) => IconButton.styleFrom(
    fixedSize: Size.square(size),
    minimumSize: Size.square(size),
    padding: EdgeInsets.zero,
    iconSize: size == 32 ? 19 : 22,
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  void _showOriginalMessage() {
    final original = widget.originalMessage;
    if (original == null ||
        !_canFormatBody ||
        _discarding ||
        widget.isComposeToolsCurrent?.call() == false ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final strings = widget.strings;
    final labels = StudioMailReaderLabels(strings.language);
    // Build the bounded reader projection only when requested. Use the
    // body projection so recipients and attachment metadata stay out of the preview.
    final presentation = buildMailPresentation(
      original,
      includeHeaders: false,
      labels: labels,
    );
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          key: const ValueKey('studio-mail-compose-original-dialog'),
          child: SizedBox(
            width: 720,
            height: 600,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          strings.mailComposeOriginalTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey(
                          'studio-mail-compose-original-close',
                        ),
                        icon: const Icon(Icons.close),
                        tooltip: strings.close,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SelectionArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (original.status != MailParseStatus.complete)
                            Text(labels.status(original.status)),
                          if (presentation.rejected)
                            Text(labels.displayUnavailable)
                          else if (presentation.safeHtml == null)
                            Text(presentation.bodyText)
                          else
                            MailHtmlMessageBody(
                              presentation: presentation,
                              selectionProvidedByAncestor: true,
                              textStyle: Theme.of(context).textTheme.bodyLarge,
                              labels: labels,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _composeHeader() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _composeTitle(),
      _composeFields(),
      _composeToolbar(),
      _composeNotices(),
    ],
  );

  Widget _composeTitle() {
    final strings = widget.strings;
    final info = '${strings.mailRecipientListHint}\n\n${strings.mailRichHelp}';
    // Not next to the button that sends the message.
    final discard = IconButton(
      key: const ValueKey('studio-mail-compose-discard'),
      tooltip: _preserveSavedDraft
          ? strings.mailDraftCloseUnsaved
          : strings.mailComposeDiscard,
      style: _compactButtonStyle,
      icon: const Icon(Icons.close, size: 19),
      onPressed: _discardDraft,
    );
    return Row(
      children: [
        if (_phone) ...[discard, const SizedBox(width: 4)],
        Expanded(
          child: Text(
            strings.compose,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (widget.originalMessage != null)
          IconButton(
            key: const ValueKey('studio-mail-compose-view-original'),
            tooltip: strings.mailComposeViewOriginal,
            style: _compactButtonStyle,
            icon: const Icon(Icons.mark_email_read_outlined, size: 19),
            onPressed: _showOriginalMessage,
          ),
        IconButton(
          key: const ValueKey('studio-mail-compose-help'),
          tooltip: strings.mailComposeHelp,
          style: _compactButtonStyle,
          icon: const Icon(Icons.help_outline, size: 19),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(strings.mailComposeHelp),
              content: Text(info),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    MaterialLocalizations.of(context).closeButtonLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_phone) discard,
        if (_phone) ...[const SizedBox(width: 6), _sendButton()],
      ],
    );
  }

  /// Larger letters need more room for the names of the fields.
  double _labelWidth() =>
      MediaQuery.textScalerOf(context).scale(68).clamp(68, 104);

  Widget _composeFields() {
    final strings = widget.strings;
    Widget row(String label, Widget field) => Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        children: [
          SizedBox(
            width: _labelWidth(),
            child: Text(
              '$label:',
              maxLines: 2,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(child: field),
        ],
      ),
    );
    Widget field(
      String label,
      TextEditingController controller, {
      TextInputType? keyboardType,
      Widget? suffix,
    }) {
      final decoration = InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.transparent),
        floatingLabelBehavior: FloatingLabelBehavior.never,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        suffixIcon: suffix,
        suffixIconConstraints: const BoxConstraints(
          minHeight: 30,
          minWidth: 42,
        ),
      );
      return row(
        label,
        keyboardType == TextInputType.emailAddress
            ? StudioMailRecipientField(
                controller: controller,
                decoration: decoration,
                loadRecent: _loadRecentRecipients,
                searchDirectory: widget.searchDirectory,
              )
            : TextField(
                controller: controller,
                keyboardType: keyboardType,
                decoration: decoration,
              ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(StudioMailReaderLabels(strings.language).from, _senderControl()),
        field(
          strings.to,
          _to,
          keyboardType: TextInputType.emailAddress,
          suffix: _showCopies
              ? null
              : TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => setState(() => _showCopies = true),
                  child: Text(strings.mailCopyRecipients),
                ),
        ),
        if (_showCopies) ...[
          field(strings.mailCc, _cc, keyboardType: TextInputType.emailAddress),
          field(
            strings.mailBcc,
            _bcc,
            keyboardType: TextInputType.emailAddress,
          ),
        ],
        field(strings.subject, _subject),
      ],
    );
  }

  /// The tools in as many rows as they need; on a phone in one that scrolls.
  Widget _composeToolbar() {
    final strings = widget.strings;
    final tools = <Widget>[
      IconButton(
        key: const ValueKey('studio-mail-add-attachments'),
        onPressed: _pickingAttachments ? null : _pickAttachments,
        icon: _pickingAttachments
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.attach_file),
        tooltip: _pickingAttachments
            ? strings.mailReadingAttachments
            : strings.mailAddAttachments,
      ),
      IconButton(
        key: const ValueKey('studio-mail-paste-attachment'),
        tooltip: strings.mailPasteAttachment,
        onPressed: _pickingAttachments || _finishing || _recoveringCache
            ? null
            : _pasteAttachment,
        icon: const Icon(Icons.content_paste),
      ),
      if (_pickingAttachments)
        IconButton(
          key: const ValueKey('studio-mail-abort-attachments'),
          tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => _attachmentLoader?.cancel(),
          icon: const Icon(Icons.stop_circle_outlined),
        ),
      ..._richTools(),
      if (_toolsOwner != null) ..._composeTools(),
      if (StudioScriptKeyboardHost.maybeOf(context)?.toggle case final toggle?)
        IconButton(
          key: const ValueKey('studio-mail-script-keyboard'),
          tooltip: StudioScriptStrings(strings.language).keyboard,
          onPressed: toggle,
          icon: const Icon(Icons.keyboard_outlined),
        ),
      _cryptoTool(
        key: 'studio-compose-sign-mode',
        name: strings.mailCryptoSign,
        off: Icons.verified_user_outlined,
        on: Icons.verified_user,
        mode: _signMode,
        onSelected: (mode) {
          setState(() => _signMode = mode);
          _edited();
        },
      ),
      _cryptoTool(
        key: 'studio-compose-encrypt-mode',
        name: strings.mailCryptoEncrypt,
        off: Icons.lock_open_outlined,
        on: Icons.lock_outline,
        mode: _encryptMode,
        onSelected: (mode) {
          setState(() => _encryptMode = mode);
          _edited();
        },
      ),
    ];
    return IconButtonTheme(
      data: IconButtonThemeData(style: _compactButtonStyle),
      child: _phone
          ? SingleChildScrollView(
              key: const ValueKey('studio-mail-compose-strip'),
              scrollDirection: Axis.horizontal,
              child: Row(children: tools),
            )
          : Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: tools,
            ),
    );
  }

  Widget _composeNotices() {
    final strings = widget.strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_attachments.items.isNotEmpty)
          Wrap(
            spacing: 4,
            children: [
              for (final (index, item) in _attachments.items.indexed)
                Tooltip(
                  message:
                      '${item.name} · ${strings.mailAttachmentSize(item.length)}',
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: InputChip(
                      visualDensity: VisualDensity.compact,
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              item.name,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            strings.mailAttachmentSize(item.length),
                            textDirection: TextDirection.ltr,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      onDeleted: _pickingAttachments
                          ? null
                          : () => _removeAttachment(index),
                      deleteIcon: Icon(
                        Icons.close,
                        key: ValueKey('studio-mail-remove-attachment-$index'),
                      ),
                      deleteButtonTooltipMessage: strings.mailRemoveAttachment(
                        item.name,
                      ),
                    ),
                  ),
                ),
              Text(
                strings.mailAttachmentSummary(
                  _attachments.items.length,
                  _attachments.totalBytes,
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        if (_attachmentFailed)
          Text(
            strings.mailAttachmentFailedFor(
              StudioMailAttachments.maxTotalBytes,
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_toolsOwner != null) ..._composeToolWarnings(),
        ..._richWarnings(),
      ],
    );
  }

  /// One of the tools that protect the message. It says in words what is on.
  Widget _cryptoTool({
    required String key,
    required String name,
    required IconData off,
    required IconData on,
    required StudioMailCryptoMode mode,
    required ValueChanged<StudioMailCryptoMode> onSelected,
  }) {
    String label(StudioMailCryptoMode mode) => switch (mode) {
      StudioMailCryptoMode.none => '$name: ${widget.strings.mailCryptoOff}',
      StudioMailCryptoMode.smime => '$name: S/MIME',
      StudioMailCryptoMode.pgp => '$name: OpenPGP',
    };
    final active = mode != StudioMailCryptoMode.none;
    return PopupMenuButton<StudioMailCryptoMode>(
      key: ValueKey(key),
      tooltip: '$name (S/MIME, OpenPGP)',
      initialValue: mode,
      style: _compactButtonStyle,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final mode in StudioMailCryptoMode.values)
          PopupMenuItem(value: mode, child: Text(label(mode))),
      ],
      icon: active ? null : Icon(off),
      child: active
          ? Chip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(on, size: 16),
              label: Text(label(mode)),
            )
          : null,
    );
  }

  Widget _sendButton() => FilledButton.icon(
    onPressed:
        !widget.canSend ||
            !_senderAllowed ||
            _finishing ||
            _recoveringCache ||
            _pickingAttachments ||
            (widget.previousSubmissionUncertain && !_retryAcknowledged)
        ? null
        : () => _finish(send: true),
    icon: const Icon(Icons.send),
    label: Text(widget.strings.send),
  );

  Widget _composeFooter() {
    final strings = widget.strings;
    Widget? status;
    if (widget.onSaveDraft != null) {
      final label = _recoveringCache
          ? strings.mailCacheClearing
          : _saveFailed
          ? strings.mailDraftSaveFailed
          : _pendingSave != null
          ? strings.mailDraftSaving
          : _savedRevision != _editRevision
          ? strings.mailDraftPending
          : _savedRevision == 0 && widget.initialDraft == null
          ? strings.mailDraftAutosave
          : strings.mailDraftSaved;
      status = Semantics(
        liveRegion: true,
        child: Text(
          label,
          key: const ValueKey('studio-mail-draft-status'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: _saveFailed ? Theme.of(context).colorScheme.error : null,
          ),
        ),
      );
    }
    final actions = OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      children: <Widget>[
        if (_saveFailed)
          TextButton(
            onPressed: _finishing || _recoveringCache || _pendingSave != null
                ? null
                : _closeWithoutSaving,
            child: Text(strings.mailDraftCloseUnsaved),
          ),
        TextButton(
          onPressed: _finishing || _recoveringCache
              ? null
              : () => _finish(send: false),
          child: Text(
            widget.onSaveDraft == null
                ? strings.cancel
                : strings.mailDraftSaveClose,
          ),
        ),
        if (widget.onQueueDraft != null)
          TextButton.icon(
            key: const ValueKey('studio-mail-queue'),
            onPressed:
                !widget.canSend ||
                    !_senderAllowed ||
                    _finishing ||
                    _recoveringCache ||
                    _pickingAttachments ||
                    (widget.previousSubmissionUncertain && !_retryAcknowledged)
                ? null
                : () => _finish(send: true, queue: true),
            icon: const Icon(Icons.outbox_outlined),
            label: Text(strings.mailQueue),
          ),
        if (!_phone) _sendButton(),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: status == null
          ? actions
          : Row(
              children: [
                Expanded(child: status),
                Flexible(flex: 3, child: actions),
              ],
            ),
    );
  }

  Widget _limited(Widget child, double height) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: height),
    child: SingleChildScrollView(child: child),
  );

  /// On a phone the text gets what the rest leaves. While it is written with
  /// the keyboard on the screen, that is most of the window. In a window too
  /// low for that, all below the title scrolls.
  Widget _composePhoneLayout(String? feedback) {
    final keyboard =
        MediaQuery.viewInsetsOf(context).bottom > 0 ||
        (StudioScriptKeyboardHost.maybeOf(context)?.isShown ?? false);
    final folded = keyboard && _bodyFocus.hasFocus;
    final least = folded
        ? 230
        : keyboard
        ? 300
        : 420;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _composeTitle(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, room) {
              final height = room.maxHeight < least ? 640.0 : room.maxHeight;
              return SingleChildScrollView(
                child: SizedBox(
                  height: height,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (folded)
                        _foldedFields()
                      else
                        _limited(_composeFields(), height * .42),
                      const SizedBox(height: 4),
                      Expanded(child: _composeEditor()),
                      _limited(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _composeNotices(),
                            _composeWarnings(feedback),
                          ],
                        ),
                        height * .2,
                      ),
                      _composeToolbar(),
                      if (!keyboard) _composeFooter(),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _foldedFields() => InkWell(
    key: const ValueKey('studio-mail-compose-fields'),
    onTap: _bodyFocus.unfocus,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                for (final text in [_to.text, _subject.text])
                  if (text.trim().isNotEmpty) text.trim(),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Icon(Icons.expand_more, size: 20),
        ],
      ),
    ),
  );

  Widget _composeLayout(double height, String? feedback) {
    if (_phone) return _composePhoneLayout(feedback);
    final header = _composeHeader();
    final body = _composeEditor();
    final warnings = _composeWarnings(feedback);
    final footer = _composeFooter();
    if (height < 440) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 4),
            SizedBox(height: 180, child: body),
            warnings,
            footer,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _limited(header, height * .48),
        const SizedBox(height: 4),
        Expanded(child: body),
        _limited(warnings, height * .25),
        footer,
      ],
    );
  }

  static void _viewportChanged() {}

  Widget _composeEditor() => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).dividerColor),
    ),
    child: LayoutBuilder(
      builder: (context, bodyConstraints) {
        if (!_phone) _fitBodyToWidth(bodyConstraints.maxWidth);
        return QudsWordEditor(
          key: const ValueKey<String>('studio-mail-compose-body'),
          controller: _body,
          focusNode: _bodyFocus,
          enableLiveProofing: false,
          showReviewStatus: false,
          trimTrailingPageWhitespace: true,
          wrapsToWindow: _phone,
          // Word's viewport changes repaint the canvas. Mail has no page or
          // zoom chrome to rebuild in response.
          onViewportChanged: _viewportChanged,
          onPasteOverride: _pasteBody,
          toolbarBuilder: (_, _) => const SizedBox.shrink(),
          statusBarBuilder: (_, _) => const SizedBox.shrink(),
        );
      },
    ),
  );

  Widget _composeWarnings(String? feedback) {
    final strings = widget.strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (feedback != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              feedback,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (widget.previousSubmissionUncertain)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(strings.mailRetryAcknowledgement),
            value: _retryAcknowledged,
            onChanged: (value) =>
                setState(() => _retryAcknowledged = value ?? false),
          ),
        if (_recoveringCache) const LinearProgressIndicator(),
        if (_saveFailed && widget.onClearMailCache != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('studio-mail-compose-clear-cache'),
              onPressed: _finishing || _recoveringCache
                  ? null
                  : _clearMailCache,
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(strings.mailCacheClear),
            ),
          ),
        if (_cacheClearFailed)
          Text(
            strings.mailCacheDraftClearFailed,
            key: const ValueKey('studio-mail-compose-cache-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_cacheCleanupReport case final report?)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.mailCacheCleared(
                  report.removedViews,
                  report.evictedBodies,
                  report.removedHeaders,
                ),
                key: const ValueKey('studio-mail-compose-cache-cleared'),
              ),
              if (report.hasMore) Text(strings.mailCacheDraftClearMore),
              if (report.retainedBodies > 0)
                Text(strings.mailCacheProtected(report.retainedBodies)),
            ],
          ),
        if (_discardFailed)
          Text(
            strings.mailComposeDiscardFailed,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_protectionProblem case final problem?)
          Text(
            strings.mailProtectionProblem(problem),
            key: const ValueKey('studio-mail-protection-problem'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_queueFailed)
          Text(
            strings.mailQueueFailed,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!widget.canSend)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(strings.mailDraftConnectToSend),
          ),

        if (_saveFailed)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _finishing || _recoveringCache
                  ? null
                  : () => unawaited(_save()),
              child: Text(strings.mailDraftRetrySave),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    _phone = MediaQuery.sizeOf(context).width < 600;
    final feedback = switch (_problem) {
      StudioMailDraftProblem.recipient => strings.mailInvalidRecipient,
      StudioMailDraftProblem.subject => strings.mailInvalidSubject,
      StudioMailDraftProblem.body => strings.mailInvalidBody,
      StudioMailDraftProblem.sender =>
        _senderAllowed
            ? strings.mailSenderInvalid
            : strings.mailSenderRestricted,
      null => null,
    };
    return Stack(
      children: [
        PopScope<StudioMailDraft>(
          canPop:
              !_discarding &&
              !_recoveringCache &&
              !_initialToolsPending &&
              !_editingTools &&
              !_editingLink &&
              (widget.onSaveDraft == null || _allowPop),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_finish(send: false));
          },
          child: Dialog(
            insetPadding: _phone ? EdgeInsets.zero : const EdgeInsets.all(12),
            shape: _phone ? const RoundedRectangleBorder() : null,
            child: DropTarget(
              onDragEntered: (_) {
                if (_finishing ||
                    _discarding ||
                    _recoveringCache ||
                    _initialToolsPending) {
                  return;
                }
                if (mounted) setState(() => _dragActive = true);
              },
              onDragExited: (_) {
                if (mounted && _dragActive) setState(() => _dragActive = false);
              },
              onDragDone: (details) {
                if (mounted && _dragActive) setState(() => _dragActive = false);
                if (_finishing ||
                    _discarding ||
                    _recoveringCache ||
                    _initialToolsPending) {
                  return;
                }
                unawaited(_addDroppedFiles(details.files));
              },
              child: AbsorbPointer(
                absorbing:
                    _finishing ||
                    _discarding ||
                    _recoveringCache ||
                    _initialToolsPending,
                child: SizedBox(
                  width: _phone ? double.infinity : 720,
                  height: _phone ? double.infinity : 760,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: LayoutBuilder(
                      builder: (context, constraints) =>
                          _composeLayout(constraints.maxHeight, feedback),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_finishing)
          PositionedDirectional(
            top: 8,
            end: 8,
            child: TextButton(
              key: const ValueKey('studio-mail-abort'),
              onPressed: _abortFinish,
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
          ),
      ],
    );
  }
}

class _StudioMailLinkDialog extends StatefulWidget {
  const _StudioMailLinkDialog({
    required this.strings,
    required this.needsLabel,
  });

  final StudioStrings strings;
  final bool needsLabel;

  @override
  State<_StudioMailLinkDialog> createState() => _StudioMailLinkDialogState();
}

class _StudioMailLinkDialogState extends State<_StudioMailLinkDialog> {
  final _address = TextEditingController();
  final _label = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _address.dispose();
    _label.dispose();
    super.dispose();
  }

  void _confirm() {
    final address = _address.text.trim();
    if (!MailComposeRun.isSupportedLink(address) ||
        (widget.needsLabel && _label.text.trim().isEmpty) ||
        _label.text.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop(context, (address: address, label: _label.text));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: widget.strings.language == StudioLanguage.ar
        ? TextDirection.rtl
        : TextDirection.ltr,
    child: AlertDialog(
      title: Text(widget.strings.mailRichLink),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.strings.mailRichLinkHelp),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('studio-mail-link-address'),
                controller: _address,
                autofocus: true,
                maxLength: 2048,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: widget.strings.mailRichLinkAddress,
                ),
              ),
              if (widget.needsLabel)
                TextField(
                  key: const ValueKey('studio-mail-link-label'),
                  controller: _label,
                  maxLength: 2048,
                  decoration: InputDecoration(
                    labelText: widget.strings.mailRichLinkLabel,
                  ),
                ),
              if (_invalid)
                Text(
                  widget.strings.mailRichLinkInvalid,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('studio-mail-link-confirm'),
          onPressed: _confirm,
          child: Text(widget.strings.mailRichLink),
        ),
      ],
    ),
  );
}
