import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import 'controller.dart';
import 'html_body.dart';
import 'labels.dart';
import 'presentation.dart';
import 'selection_surface.dart';

enum MailSourceView { source, hex }

typedef MailReadOnlyAttachmentAction =
    Future<void> Function(MailAttachment attachment);
typedef MailAttachmentBatchAction =
    Future<void> Function(List<MailAttachment> attachments);
typedef MailSourceAction =
    Future<void> Function(MailBytes bytes, MailSourceView view);
typedef MailApprovedLinkAction = Future<void> Function(Uri target);
typedef MailCopyAction = Future<void> Function(String decodedText);

/// The same account-free reader can be embedded in a full or compact host.
///
/// The host supplies explicit source, attachment and approved-link actions.
/// There is no automatic external-resource loading. Source/attachment callbacks
/// receive immutable snapshots, never a writable path or a reconstructed MIME.
class MailMessageView extends StatefulWidget {
  const MailMessageView({
    super.key,
    required this.controller,
    this.compact = false,
    this.textDirection,
    this.externalResources = const MailDenyExternalResources(),
    this.onOpenApprovedLink,
    this.reviewLink,
    this.onOpenAttachmentReadOnly,
    this.onOpenAttachment,
    this.canOpenAttachment,
    this.onSaveAttachment,
    this.onSaveAllAttachments,
    this.onOpenSource,
    this.onCopy,
    this.onFindRequested,
    this.onLoadRemoteImages,
    this.onLoadRemoteImage,
    this.showLoadAllImages = false,
    this.remoteImagesLoading = false,
    this.loadingRemoteImage,
    this.richHtml = false,
    this.messageActions = const [],
    this.messageSubject,
  });
  final MailReaderController controller;
  final bool compact;
  final TextDirection? textDirection;
  final MailExternalResourcePolicy externalResources;
  final MailApprovedLinkAction? onOpenApprovedLink;

  /// Optional host review after resource policy approval and before launching.
  /// Return the checked destination, or null when the user cancels.
  final Future<Uri?> Function(Uri target, String? displayedText)? reviewLink;
  final MailReadOnlyAttachmentAction? onOpenAttachmentReadOnly;
  final MailReadOnlyAttachmentAction? onOpenAttachment;
  final bool Function(MailAttachment)? canOpenAttachment;
  final MailReadOnlyAttachmentAction? onSaveAttachment;
  final MailAttachmentBatchAction? onSaveAllAttachments;
  final MailSourceAction? onOpenSource;
  final MailCopyAction? onCopy;
  final ValueChanged<MailReaderController>? onFindRequested;

  /// Explicit host action that may load remote images into this controller.
  final VoidCallback? onLoadRemoteImages;
  final ValueChanged<Uri>? onLoadRemoteImage;
  final bool showLoadAllImages;
  final bool remoteImagesLoading;
  final Uri? loadingRemoteImage;

  /// Render the sanitized HTML body with the bounded rich renderer. Hosts opt
  /// in explicitly; the default text surface remains available for find/copy.
  final bool richHtml;

  /// Account commands shown alongside the shared reader controls.
  final List<MailReaderAction> messageActions;

  /// Subject from the selected mailbox header when it is available.
  final String? messageSubject;

  @override
  State<MailMessageView> createState() => _MailMessageViewState();
}

class _MailMessageViewState extends State<MailMessageView> {
  final FocusNode _focus = FocusNode(debugLabel: 'Decoded mail selection');
  final TextEditingController _findInput = TextEditingController();
  final FocusNode _findFocus = FocusNode(debugLabel: 'Find decoded mail');
  final ScrollController _scroll = ScrollController();
  final GlobalKey _surfaceKey = GlobalKey(debugLabel: 'Decoded mail body');
  final _attachmentResultKey = GlobalKey(debugLabel: 'Mail attachment match');
  bool _findVisible = false;
  String? _notice;
  int _action = 0;
  String _richSelection = '';
  int _richSelectionRevision = -1;

  @override
  void didUpdateWidget(MailMessageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _action++;
      _notice = null;
      _richSelection = '';
      _richSelectionRevision = -1;
    }
  }

  @override
  void dispose() {
    _action++;
    _focus.dispose();
    _findInput.dispose();
    _findFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _current(MailReaderController controller, int revision, int action) =>
      mounted &&
      !controller.isDisposed &&
      identical(controller, widget.controller) &&
      controller.revision == revision &&
      action == _action;

  Future<void> _hostAction(Future<void> Function() callback) async {
    final controller = widget.controller;
    final revision = controller.revision, action = ++_action;
    try {
      await callback();
      if (_current(controller, revision, action)) {
        setState(() => _notice = null);
      }
    } on Object {
      if (_current(controller, revision, action)) {
        setState(() => _notice = controller.labels.hostActionFailed);
      }
    }
  }

  // The text surface places the caret on the clicked span before invoking us.
  // A formatted anchor may span several adjacent runs.
  String? _selectionLinkLabel(Uri target) {
    final controller = widget.controller;
    final presentation = controller.presentation;
    final runs = presentation.runs;
    final offset = controller.selection.extentOffset;
    final index = runs.indexWhere(
      (run) => offset >= run.start && offset < run.end && run.link == target,
    );
    if (index < 0) return null;
    var first = index, last = index;
    while (first > 0 && runs[first - 1].link == target) {
      first--;
    }
    while (last + 1 < runs.length && runs[last + 1].link == target) {
      last++;
    }
    return presentation.text.substring(runs[first].start, runs[last].end);
  }

  Future<void> _openLink(Uri target, [String? displayedText]) async {
    final callback = widget.onOpenApprovedLink;
    if (callback == null || approvedMailLink(target.toString()) == null) return;
    final controller = widget.controller;
    final revision = controller.revision, action = ++_action;
    try {
      final decision = await widget.externalResources.openLink(target);
      if (!_current(controller, revision, action)) return;
      if (decision == MailResourceDecision.deny) {
        setState(() => _notice = controller.labels.linkDenied);
        return;
      }
      final review = widget.reviewLink;
      final checked = review == null
          ? target
          : await review(target, displayedText);
      if (!_current(controller, revision, action) ||
          checked == null ||
          checked != target) {
        return;
      }
      await callback(checked);
      if (_current(controller, revision, action)) {
        setState(() => _notice = null);
      }
    } on Object {
      if (_current(controller, revision, action)) {
        setState(() => _notice = controller.labels.linkOpenFailed);
      }
    }
  }

  String get _selectedText {
    final controller = widget.controller;
    if (!_isRich(controller.presentation) ||
        controller.activeSearchAttachment != null) {
      return controller.selectedText;
    }
    return _richSelectionRevision == controller.revision ? _richSelection : '';
  }

  Future<void> _copy() async {
    final text = _selectedText;
    if (text.isEmpty) return;
    await _hostAction(
      () =>
          widget.onCopy?.call(text) ??
          Clipboard.setData(ClipboardData(text: text)),
    );
  }

  void _showFind() {
    widget.onFindRequested?.call(widget.controller);
    // Matches can only be marked in the text view.
    if (_isRich(widget.controller.presentation)) {
      widget.controller.setContentMode(MailReaderContentMode.plain);
    }
    _findInput.text = widget.controller.searchQuery;
    setState(() => _findVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _next({bool backwards = false}) {
    final controller = widget.controller;
    final textMatch = controller.nextSearchMatch(backwards: backwards);
    final attachment = controller.activeSearchAttachment;
    if (textMatch == null && attachment == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          !identical(widget.controller, controller)) {
        return;
      }
      if (attachment != null) {
        final tile = _attachmentResultKey.currentContext;
        if (tile != null && controller.activeSearchAttachment == attachment) {
          unawaited(Scrollable.ensureVisible(tile, alignment: .3));
        }
        return;
      }
      final render = _surfaceKey.currentContext?.findRenderObject();
      if (render is! RenderMailSelectionSurface ||
          render.selectionRect == null) {
        return;
      }
      final viewport = RenderAbstractViewport.of(render);
      final target = viewport
          .getOffsetToReveal(render, .3, rect: render.selectionRect)
          .offset;
      _scroll.jumpTo(
        target.clamp(
          _scroll.position.minScrollExtent,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  bool _isRich(MailReaderPresentation presentation) =>
      widget.richHtml &&
      widget.controller.contentMode != MailReaderContentMode.plain &&
      presentation.usedHtml &&
      presentation.safeHtml != null;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final control =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final controller = widget.controller;
    final rich = _isRich(controller.presentation);
    if (!rich && control && event.logicalKey == LogicalKeyboardKey.keyA) {
      controller.selectAll();
      return KeyEventResult.handled;
    }
    if ((!rich || controller.activeSearchAttachment != null) &&
        control &&
        event.logicalKey == LogicalKeyboardKey.keyC) {
      unawaited(_copy());
      return KeyEventResult.handled;
    }
    if (control && event.logicalKey == LogicalKeyboardKey.keyF) {
      _showFind();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f3) {
      _next(backwards: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _findFocus.hasFocus) {
      setState(() => _findVisible = false);
      _focus.requestFocus();
      return KeyEventResult.handled;
    }
    if (!rich && event.logicalKey == LogicalKeyboardKey.escape) {
      controller.select(
        TextSelection.collapsed(offset: controller.selection.extentOffset),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _rawHeaders() {
    final bytes =
        widget.controller.result.original?.bytes ??
        widget.controller.result.message?.raw.bytes;
    if (bytes == null) return widget.controller.labels.headersUnavailable;
    final limited = bytes.length > 65536 ? bytes.sublist(0, 65536) : bytes;
    final decoded = utf8.decode(limited, allowMalformed: true);
    var end = decoded.indexOf('\r\n\r\n');
    var separator = 4;
    final lf = decoded.indexOf('\n\n');
    if (lf != -1 && (end == -1 || lf < end)) {
      end = lf;
      separator = 2;
    }
    final block = end == -1 ? decoded : decoded.substring(0, end);
    return end != -1 && end + separator < decoded.length ? '$block\n…' : block;
  }

  Future<void> _inspectHeaders() async {
    final headers = _rawHeaders();
    final labels = widget.controller.labels;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.headers),
        content: SizedBox(
          width: 720,
          height: 480,
          child: SelectableText(
            headers,
            key: const ValueKey('mail-headers-text'),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            key: const ValueKey('mail-copy-headers'),
            onPressed: headers == labels.headersUnavailable
                ? null
                : () => Clipboard.setData(ClipboardData(text: headers)),
            icon: const Icon(Icons.copy),
            label: Text(labels.copyHeaders),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  String _addressLabel(MailAddress address) =>
      address.displayName?.isNotEmpty == true
      ? '${address.displayName} <${address.address}>'
      : address.address;

  Future<void> _inspectAddresses(
    String field,
    List<MailAddress> addresses,
    MailReaderLabels labels,
  ) async {
    final controller = widget.controller;
    final result = controller.result;
    bool current() =>
        mounted &&
        identical(controller, widget.controller) &&
        identical(controller.result, result);

    Future<void> copy(String text) async {
      if (current()) await Clipboard.setData(ClipboardData(text: text));
    }

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(field),
        content: SizedBox(
          width: 540,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .55,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: addresses.length,
              itemBuilder: (_, index) {
                final address = addresses[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: SelectableText(_addressLabel(address))),
                      IconButton(
                        key: ValueKey('mail-metadata-copy-$index'),
                        tooltip: labels.copyAddress,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(copy(address.address)),
                        icon: const Icon(Icons.copy_outlined, size: 18),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            key: const ValueKey('mail-metadata-copy-all'),
            onPressed: () => unawaited(
              copy(addresses.map((address) => address.address).join(', ')),
            ),
            icon: const Icon(Icons.copy_all_outlined),
            label: Text(labels.copyAllAddresses),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Widget _metadata(
    BuildContext context,
    MailEnvelope envelope,
    MailReaderLabels labels,
  ) {
    final rows = <(String, String, List<MailAddress>)>[
      if (envelope.from.isNotEmpty) ('from', labels.from, envelope.from),
      if (envelope.to.isNotEmpty) ('to', labels.to, envelope.to),
      if (envelope.cc.isNotEmpty) ('cc', labels.cc, envelope.cc),
      if (envelope.bcc.isNotEmpty) ('bcc', labels.bcc, envelope.bcc),
      if (envelope.replyTo.isNotEmpty)
        ('reply', labels.replyTo, envelope.replyTo),
    ];
    final date = envelope.sentAt;
    if (rows.isEmpty && date == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    Widget line(String id, String label, String value, {bool end = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Text.rich(
            key: ValueKey('mail-metadata-$id'),
            TextSpan(
              children: [
                TextSpan(
                  text: '$label: ',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: value),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: end ? TextAlign.end : TextAlign.start,
          ),
        );
    final dateLabel = date == null ? null : labels.formatDate(date);
    Widget? dateLine({required bool end}) => dateLabel == null
        ? null
        : Tooltip(
            message: '${labels.date}: $dateLabel',
            child: line('date', labels.date, dateLabel, end: end),
          );
    Widget addressLine(String id, String label, List<MailAddress> addresses) {
      final full = addresses.map(_addressLabel).join(', ');
      return Tooltip(
        message: full,
        excludeFromSemantics: true,
        child: InkWell(
          key: ValueKey('mail-metadata-open-$id'),
          onTap: () => unawaited(_inspectAddresses(label, addresses, labels)),
          child: line(id, label, full),
        ),
      );
    }

    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (id, label, addresses) in rows)
          addressLine(id, label, addresses),
      ],
    );
    return Container(
      key: const ValueKey('mail-metadata'),
      margin: const EdgeInsets.only(bottom: 3),
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 8 : 10,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns = dateLabel != null && constraints.maxWidth >= 480;
          if (!twoColumns) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [if (rows.isNotEmpty) left, ?dateLine(end: false)],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: dateLine(end: true),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _cryptoBadge(BuildContext context, MailCryptoStatus status) {
    final theme = Theme.of(context);
    final labels = widget.controller.labels;
    final label = switch (status.kind) {
      MailCryptoKind.smimeSigned => labels.signed(
        'S/MIME',
        verified: status.verified,
      ),
      MailCryptoKind.smimeEncrypted => labels.encrypted('S/MIME'),
      MailCryptoKind.pgpMimeSigned || MailCryptoKind.pgpInlineSigned =>
        labels.signed('OpenPGP', verified: status.verified),
      MailCryptoKind.pgpMimeEncrypted ||
      MailCryptoKind.pgpInlineEncrypted => labels.encrypted('OpenPGP'),
      MailCryptoKind.none => '',
    };
    final details = [
      if (status.signerIdentity != null) status.signerIdentity!,
      if (status.keyId != null) 'key=${status.keyId!}',
      if (status.algorithm != null) status.algorithm!,
      if (status.protocol != null) status.protocol!,
      if (status.micalg != null) 'micalg=${status.micalg!}',
      if (status.details != null) status.details!,
    ].join(' · ');
    final icon = status.isEncrypted
        ? Icons.lock_outline
        : status.verified
        ? Icons.verified_user_outlined
        : Icons.gpp_maybe_outlined;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Tooltip(
          message: details.isEmpty ? label : '$label ($details)',
          child: Container(
            key: const ValueKey('mail-crypto-badge'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer.withValues(
                alpha: .55,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionsBar(BuildContext context, List<MailReaderAction> actions) {
    final controller = widget.controller;
    final result = controller.result;
    final ordered = [...widget.messageActions, ...actions];
    final prioritized = [
      ...ordered.where((action) => !action.secondary),
      ...ordered.where((action) => action.secondary),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const extent = 36.0;
        final slots = constraints.maxWidth.isFinite
            ? (constraints.maxWidth / extent).floor()
            : prioritized.length;
        final visible = slots >= prioritized.length
            ? prioritized.length
            : (slots - 1).clamp(0, prioritized.length);
        return Row(
          key: const ValueKey('mail-reader-actions'),
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            for (final action in prioritized.take(visible))
              SizedBox.square(
                dimension: extent,
                child: IconButton(
                  key: action.key,
                  tooltip: action.label,
                  onPressed: action.onPressed,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  icon: action.icon,
                ),
              ),
            if (visible < prioritized.length)
              SizedBox(
                width: constraints.maxWidth.clamp(0, extent),
                height: extent,
                child: PopupMenuButton<(MailParseResult, Key?, String)>(
                  key: const ValueKey('mail-reader-more'),
                  tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                  padding: EdgeInsets.zero,
                  onSelected: (selection) {
                    final (openedResult, key, label) = selection;
                    if (!mounted ||
                        !identical(openedResult, widget.controller.result)) {
                      return;
                    }
                    for (final action in prioritized) {
                      if (action.key == key && action.label == label) {
                        action.onPressed?.call();
                        break;
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    for (final action in prioritized.skip(visible))
                      PopupMenuItem(
                        key: action.key,
                        value: (result, action.key, action.label),
                        enabled: action.onPressed != null,
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: action.icon,
                          title: Text(action.label),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _attachments(
    List<MailAttachment> attachments,
    MailReaderLabels labels,
  ) {
    final all = widget.onSaveAllAttachments;
    return Padding(
      key: ValueKey((widget.controller, 'mail-attachments')),
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Tooltip(
              message: '${labels.attachments} (${attachments.length})',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.attach_file, size: 16),
                  Text(
                    '${attachments.length}',
                    key: const ValueKey('mail-attachment-count'),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 6.0;
                final width = constraints.maxWidth;
                final target = width >= 660
                    ? 3
                    : width >= 420
                    ? 2
                    : 1;
                final columns = target.clamp(1, attachments.length);
                final cell = ((width - (columns - 1) * gap) / columns)
                    .floorToDouble();
                final tiles = Wrap(
                  spacing: gap,
                  runSpacing: 4,
                  children: [
                    for (final (index, attachment) in attachments.indexed)
                      SizedBox(
                        width: cell,
                        child: _attachmentRow(index, attachment, labels),
                      ),
                  ],
                );
                if (attachments.length <= columns * 3) return tiles;
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 116),
                  child: SingleChildScrollView(primary: false, child: tiles),
                );
              },
            ),
          ),
          if (all != null && attachments.length > 1)
            _attachmentAction(
              const ValueKey('mail-attachment-save-all'),
              labels.saveAllAttachments,
              Icons.download_for_offline_outlined,
              () => unawaited(_hostAction(() => all(attachments))),
            ),
        ],
      ),
    );
  }

  Widget _attachmentAction(
    Key key,
    String tooltip,
    IconData icon,
    VoidCallback action,
  ) => SizedBox.square(
    dimension: 29,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
      iconSize: 17,
      icon: Icon(icon),
      onPressed: action,
    ),
  );

  IconData _attachmentIcon(String type) => switch (type.toLowerCase()) {
    'application/pdf' => Icons.picture_as_pdf_outlined,
    final type when type.startsWith('image/') => Icons.image_outlined,
    final type when type.startsWith('audio/') => Icons.audio_file_outlined,
    final type when type.startsWith('video/') => Icons.video_file_outlined,
    final type when type.startsWith('text/') || type.contains('word') =>
      Icons.description_outlined,
    final type when type.contains('spreadsheet') || type.contains('excel') =>
      Icons.table_chart_outlined,
    final type when type.contains('zip') => Icons.folder_zip_outlined,
    _ => Icons.insert_drive_file_outlined,
  };

  Widget _attachmentRow(
    int index,
    MailAttachment attachment,
    MailReaderLabels labels,
  ) {
    final open = widget.onOpenAttachment ?? widget.onOpenAttachmentReadOnly;
    final canOpen =
        open != null && (widget.canOpenAttachment?.call(attachment) ?? true);
    final save = widget.onSaveAttachment;
    final size = labels.formatSize(attachment.observedSize);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final controller = widget.controller;
    final active = controller.activeSearchAttachment == index;
    final highlighted = controller.attachmentSearchMatches.contains(index);
    void openPart() => unawaited(_hostAction(() => open!(attachment)));
    void savePart() => unawaited(_hostAction(() => save!(attachment)));
    return Material(
      key: ValueKey('mail-attachment-tile-$index'),
      color: active
          ? colors.primaryContainer
          : highlighted
          ? colors.tertiaryContainer
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(5),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: KeyedSubtree(
        key: active ? _attachmentResultKey : null,
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message:
                    '${attachment.displayName}\n${attachment.mediaType} · $size',
                child: InkWell(
                  onTap: canOpen
                      ? openPart
                      : save == null
                      ? null
                      : savePart,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(5, 6, 3, 6),
                    child: Row(
                      children: [
                        Icon(_attachmentIcon(attachment.mediaType), size: 15),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            attachment.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium,
                          ),
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 62),
                          child: Text(
                            size,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (canOpen)
              _attachmentAction(
                ValueKey('mail-attachment-$index'),
                widget.onOpenAttachment == null
                    ? labels.openReadOnly
                    : labels.openAttachment,
                Icons.visibility_outlined,
                openPart,
              ),
            if (save != null)
              _attachmentAction(
                ValueKey('mail-attachment-save-$index'),
                labels.saveAttachment,
                Icons.download_outlined,
                savePart,
              ),
          ],
        ),
      ),
    );
  }

  String _formatName(MailReaderLabels labels, MailReaderContentMode mode) =>
      switch (mode) {
        MailReaderContentMode.plain => labels.plainTextFormat,
        MailReaderContentMode.html => 'HTML',
        MailReaderContentMode.rtf => 'RTF',
      };

  Future<void> _chooseFormat() async {
    final controller = widget.controller;
    final result = controller.result;
    final labels = controller.labels;
    final mode = await showDialog<MailReaderContentMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(labels.messageFormat),
        children: [
          for (final option in controller.availableContentModes)
            SimpleDialogOption(
              key: ValueKey('mail-view-format-${option.name}'),
              onPressed: () => Navigator.pop(context, option),
              child: Row(
                children: [
                  SizedBox(
                    width: 26,
                    child: option == controller.contentMode
                        ? const Icon(Icons.check, size: 18)
                        : null,
                  ),
                  const SizedBox(width: 6),
                  Text(_formatName(labels, option)),
                ],
              ),
            ),
        ],
      ),
    );
    if (!mounted ||
        mode == null ||
        !identical(widget.controller, controller) ||
        !identical(controller.result, result)) {
      return;
    }
    controller.setContentMode(mode);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final direction = widget.textDirection ?? Directionality.of(context);
    return Directionality(
      textDirection: direction,
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _key,
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            final result = controller.result;
            final presentation = controller.presentation;
            final rich = _isRich(presentation);
            final html = controller.contentMode == MailReaderContentMode.html;
            final message = result.message;
            final links = presentation.runs
                .map((run) => run.link)
                .whereType<Uri>()
                .toSet()
                .toList(growable: false);
            final labels = controller.labels;
            final subject = widget.messageSubject?.trim().isNotEmpty == true
                ? widget.messageSubject!
                : message?.envelope.subject ?? '';
            final padding = widget.compact ? 8.0 : 10.0;
            final actions = <MailReaderAction>[
              if (rich &&
                  html &&
                  widget.showLoadAllImages &&
                  (widget.onLoadRemoteImages != null ||
                      widget.remoteImagesLoading) &&
                  presentation.remoteImageUrls.isNotEmpty)
                MailReaderAction(
                  key: const ValueKey('mail-load-all-images'),
                  icon: Icon(
                    widget.remoteImagesLoading
                        ? Icons.hourglass_top
                        : Icons.image_outlined,
                    size: 20,
                  ),
                  label: labels.loadAllExternalImages,
                  onPressed: widget.remoteImagesLoading
                      ? null
                      : widget.onLoadRemoteImages,
                ),
              if (!rich)
                MailReaderAction(
                  key: const ValueKey('mail-select-all'),
                  icon: const Icon(Icons.select_all, size: 20),
                  secondary: true,
                  label: labels.selectAll,
                  onPressed: presentation.text.isEmpty
                      ? null
                      : controller.selectAll,
                ),
              MailReaderAction(
                key: const ValueKey('mail-copy'),
                icon: const Icon(Icons.copy, size: 20),
                label: labels.copySelection,
                onPressed: _selectedText.isEmpty
                    ? null
                    : () => unawaited(_copy()),
              ),
              MailReaderAction(
                key: const ValueKey('mail-find'),
                icon: const Icon(Icons.search, size: 20),
                label: labels.findInMessage,
                onPressed: _showFind,
              ),
              if (result.original != null && widget.onOpenSource != null)
                for (final view in MailSourceView.values)
                  MailReaderAction(
                    key: ValueKey('mail-${view.name}'),
                    icon: Icon(
                      view == MailSourceView.source
                          ? Icons.code
                          : Icons.data_array,
                      size: 20,
                    ),
                    secondary: true,
                    label: view == MailSourceView.source
                        ? labels.rawSource
                        : labels.hex,
                    onPressed: () => unawaited(
                      _hostAction(
                        () => widget.onOpenSource!(result.original!, view),
                      ),
                    ),
                  ),
              MailReaderAction(
                key: const ValueKey('mail-inspect-headers'),
                icon: const Icon(Icons.view_headline, size: 20),
                secondary: true,
                label: labels.inspectHeaders,
                onPressed: _inspectHeaders,
              ),
              if (controller.availableContentModes.length > 1)
                MailReaderAction(
                  key: const ValueKey('mail-toggle-format'),
                  icon: Icon(switch (controller.contentMode) {
                    MailReaderContentMode.plain => Icons.text_snippet_outlined,
                    MailReaderContentMode.html => Icons.html,
                    MailReaderContentMode.rtf => Icons.format_align_left,
                  }, size: 20),
                  secondary: true,
                  label:
                      '${labels.messageFormat} · ${_formatName(labels, controller.contentMode)}',
                  onPressed: () => unawaited(_chooseFormat()),
                ),
            ];
            final reader = RepaintBoundary(
              key: const ValueKey('mail-reader-repaint-boundary'),
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: CustomScrollView(
                  key: const ValueKey('mail-reader-scroll'),
                  controller: _scroll,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.all(padding),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // A completely decoded message needs no status
                            // line; partial or failed decoding is reported.
                            if (presentation.rejected ||
                                result.status != MailParseStatus.complete) ...[
                              Text(
                                presentation.rejected
                                    ? labels.displayUnavailable
                                    : labels.status(result.status),
                                key: const ValueKey('mail-reader-status'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                            ],
                            _actionsBar(context, actions),
                            if (message != null || subject.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    subject.trim().isEmpty
                                        ? labels.noSubject
                                        : subject,
                                    key: const ValueKey('mail-reader-subject'),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ),
                              ),
                            if (message != null && !presentation.rejected)
                              _metadata(context, message.envelope, labels),
                            if (!presentation.rejected &&
                                presentation.cryptoStatus.kind !=
                                    MailCryptoKind.none)
                              _cryptoBadge(context, presentation.cryptoStatus),
                            if ((_findVisible && !rich) ||
                                controller.searchQuery.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    if (_findVisible && !rich)
                                      Expanded(
                                        child: TextField(
                                          key: const ValueKey(
                                            'mail-find-input',
                                          ),
                                          controller: _findInput,
                                          focusNode: _findFocus,
                                          maxLength: 2048,
                                          decoration: InputDecoration(
                                            labelText: labels.findField,
                                            counterText: '',
                                            isDense: true,
                                            border: const OutlineInputBorder(),
                                          ),
                                          onChanged: controller.search,
                                          onSubmitted: (_) => _next(),
                                        ),
                                      ),
                                    if (controller.searchQuery.isNotEmpty) ...[
                                      if (_findVisible && !rich)
                                        const SizedBox(width: 8),
                                      Text(
                                        labels.matches(
                                          controller.searchMatchCount,
                                          more: controller.searchHasMore,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: labels.previousMatch,
                                        visualDensity: VisualDensity.compact,
                                        onPressed:
                                            controller.searchMatchCount == 0
                                            ? null
                                            : () => _next(backwards: true),
                                        icon: const Icon(Icons.arrow_upward),
                                      ),
                                      IconButton(
                                        tooltip: labels.nextMatch,
                                        visualDensity: VisualDensity.compact,
                                        onPressed:
                                            controller.searchMatchCount == 0
                                            ? null
                                            : _next,
                                        icon: const Icon(Icons.arrow_downward),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            if (_notice != null)
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _notice!,
                                  key: const ValueKey('mail-host-notice'),
                                ),
                              ),
                            for (final diagnostic in presentation.diagnostics)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 3,
                                ),
                                child: Semantics(
                                  liveRegion:
                                      diagnostic.severity ==
                                      MailDiagnosticSeverity.error,
                                  child: Text(
                                    diagnostic.message,
                                    style: TextStyle(
                                      color:
                                          diagnostic.severity ==
                                              MailDiagnosticSeverity.error
                                          ? Theme.of(context).colorScheme.error
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            if (!presentation.rejected &&
                                message != null &&
                                message.attachments.isNotEmpty)
                              _attachments(message.attachments, labels),
                            const Divider(),
                            if (!presentation.rejected)
                              if (rich)
                                MailHtmlMessageBody(
                                  key: const ValueKey('mail-rich-body'),
                                  selectionProvidedByAncestor: true,
                                  presentation: presentation,
                                  textStyle:
                                      (Theme.of(context).textTheme.bodyLarge ??
                                              const TextStyle(fontSize: 16))
                                          .copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                          ),
                                  onOpenLink: widget.onOpenApprovedLink == null
                                      ? null
                                      : _openLink,
                                  onOpenLabelledLink:
                                      widget.reviewLink == null ||
                                          widget.onOpenApprovedLink == null
                                      ? null
                                      : _openLink,
                                  onLoadRemoteImages: html
                                      ? widget.onLoadRemoteImages
                                      : null,
                                  onLoadRemoteImage: html
                                      ? widget.onLoadRemoteImage
                                      : null,
                                  remoteImageFailures:
                                      controller.remoteImageFailures,
                                  loadingRemoteImage: widget.loadingRemoteImage,
                                  remoteImagesLoading:
                                      widget.remoteImagesLoading,
                                  labels: labels,
                                )
                              else
                                MailSelectionSurface(
                                  key: _surfaceKey,
                                  controller: controller,
                                  textDirection: direction,
                                  style:
                                      (Theme.of(context).textTheme.bodyLarge ??
                                              const TextStyle(fontSize: 16))
                                          .copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                          ),
                                  linkColor: Theme.of(
                                    context,
                                  ).colorScheme.primary,
                                  textScaler: MediaQuery.textScalerOf(context),
                                  onFocusRequest: _focus.requestFocus,
                                  onCopy: () => unawaited(_copy()),
                                  onLink: widget.onOpenApprovedLink == null
                                      ? null
                                      : (target) => unawaited(
                                          _openLink(
                                            target,
                                            _selectionLinkLabel(target),
                                          ),
                                        ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    if (!presentation.rejected &&
                        !rich &&
                        presentation.images.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.symmetric(horizontal: padding),
                        sliver: SliverList.builder(
                          itemCount: presentation.images.length,
                          itemBuilder: (context, index) => _CidImage(
                            key: ValueKey(
                              presentation.images[index].attachment.partPath,
                            ),
                            image: presentation.images[index],
                            labels: controller.labels,
                          ),
                        ),
                      ),
                    if (!presentation.rejected &&
                        !rich &&
                        links.isNotEmpty &&
                        widget.onOpenApprovedLink != null)
                      SliverPadding(
                        padding: EdgeInsets.all(padding),
                        sliver: SliverList.builder(
                          itemCount: links.length,
                          itemBuilder: (context, index) => Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              key: ValueKey('mail-link-$index'),
                              onPressed: () =>
                                  unawaited(_openLink(links[index])),
                              icon: const Icon(Icons.open_in_new),
                              label: Text(
                                labels.openLink(links[index].toString()),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
            // The region must own the viewport to continue selection as it scrolls.
            final revision = controller.revision;
            return rich
                ? SelectionArea(
                    key: ValueKey((controller, result, controller.contentMode)),
                    onSelectionChanged: (content) {
                      if (!mounted ||
                          revision != controller.revision ||
                          !identical(widget.controller, controller)) {
                        return;
                      }
                      final text = content?.plainText ?? '';
                      if (text.isNotEmpty &&
                          controller.activeSearchAttachment != null) {
                        controller.select(controller.selection);
                      }
                      if (_richSelectionRevision == revision &&
                          _richSelection == text) {
                        return;
                      }
                      setState(() {
                        _richSelectionRevision = revision;
                        _richSelection = text;
                      });
                    },
                    child: reader,
                  )
                : reader;
          },
        ),
      ),
    );
  }
}

class _CidImage extends StatefulWidget {
  const _CidImage({super.key, required this.image, required this.labels});
  final MailInlineImage image;
  final MailReaderLabels labels;
  @override
  State<_CidImage> createState() => _CidImageState();
}

class _CidImageState extends State<_CidImage> {
  ui.Image? _image;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_CidImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.image.attachment.content,
      widget.image.attachment.content,
    )) {
      _image?.dispose();
      _image = null;
      _failed = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final spec = widget.image;
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(spec.attachment.content.bytes);
      if (codec.frameCount != 1) {
        throw const FormatException('Animated image rejected');
      }
      image = (await codec.getNextFrame()).image;
      if (image.width != spec.width || image.height != spec.height) {
        throw const FormatException('Image dimensions changed during decode');
      }
      if (mounted && generation == _generation) {
        setState(() => _image = image);
        image = null;
      }
    } on Object {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  @override
  void dispose() {
    _generation++;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return Text(widget.labels.inlineImageFailed);
    if (_image == null) return Text(widget.labels.inlineImageDecoding);
    return Semantics(
      image: true,
      label: 'Inline image ${widget.image.attachment.displayName}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: SizedBox(
          height: widget.image.height.clamp(1, 320).toDouble(),
          child: RawImage(image: _image, fit: BoxFit.contain),
        ),
      ),
    );
  }
}

/// A labeled command that can move from the reader toolbar to its menu.
final class MailReaderAction {
  const MailReaderAction({
    this.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.secondary = false,
  });

  factory MailReaderAction.fromButton(
    IconButton button, {
    bool secondary = false,
  }) => MailReaderAction(
    key: button.key,
    icon: button.icon,
    label: button.tooltip!,
    onPressed: button.onPressed,
    secondary: secondary,
  );

  final Key? key;
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final bool secondary;
}
