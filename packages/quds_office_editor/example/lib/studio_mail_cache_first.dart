import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_office_engine/quds_office_engine.dart'
    show compareOfficeText;

import 'studio_mail_cached_search_strings.dart';
import 'studio_mail_cached_strings.dart';
import 'studio_mail_indexed_search_dialog.dart';
import 'studio_mail_mailbox_store.dart';
import 'studio_mail_message_view.dart';
import 'studio_mail_reader_labels.dart';
import 'studio_mail_workspace_strings.dart';
import 'studio_strings.dart';

/// Displays a retained window during a live header request. These rows are
/// local observations and never become identities for provider mutations.
class StudioMailCacheFirstView extends StatefulWidget {
  const StudioMailCacheFirstView({
    super.key,
    required this.store,
    required this.mailbox,
    required this.refreshing,
    this.fetchStatus,
    required this.strings,
    required this.child,
    this.messageListWidth = 350,
  });

  final StudioMailMailboxStore store;
  final MailMailboxId mailbox;
  final bool refreshing;
  final ValueListenable<MailMessageFetchStatus?>? fetchStatus;
  final StudioStrings strings;
  final Widget child;
  final double messageListWidth;

  @override
  State<StudioMailCacheFirstView> createState() =>
      _StudioMailCacheFirstViewState();
}

class _StudioMailCacheFirstViewState extends State<StudioMailCacheFirstView> {
  List<MailHeaderRecord> _headers = const [];
  int? _total;
  String? _selected;
  MailReaderController? _reader;
  bool _opening = false;
  bool _missing = false;
  int _readEpoch = 0;
  int _windowEpoch = 0;

  @override
  void initState() {
    super.initState();
    if (widget.refreshing) unawaited(_readWindow());
  }

  @override
  void didUpdateWidget(StudioMailCacheFirstView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        oldWidget.mailbox != widget.mailbox ||
        !identical(oldWidget.store, widget.store);
    if (changed) {
      _windowEpoch++;
      _headers = const [];
      _total = null;
      _closeReader();
    }
    if (widget.refreshing && (changed || !oldWidget.refreshing)) {
      unawaited(_readWindow());
    }
  }

  Future<void> _readWindow() async {
    final epoch = ++_windowEpoch;
    final store = widget.store;
    final mailbox = widget.mailbox;
    bool current() => mounted && epoch == _windowEpoch && widget.refreshing;
    try {
      final window = await store.loadView(mailbox);
      if (!current()) return;
      if (window != null &&
          window.mailbox.id == mailbox &&
          window.headers.isNotEmpty) {
        setState(() {
          _headers = window.headers.take(100).toList(growable: false);
          _total = window.hasMore ? null : window.headers.length;
        });
      }
      if (store case final StudioMailSyncStore sync) {
        final saved = await sync.loadSyncMailbox(
          mailbox,
          limit: 100,
          offset: 0,
        );
        if (!current()) return;
        if (saved case MailSuccess<MailMailboxSyncSnapshot?>(
          value: final snapshot?,
        ) when snapshot.mailbox.id == mailbox && snapshot.headers.isNotEmpty) {
          if (_selected != null) return;
          setState(() {
            _headers = snapshot.headers;
            _total = snapshot.headerCount;
          });
        }
      }
    } on Object {
      // The live load can still succeed when no usable local data exists.
    }
  }

  Future<void> _openIndexedSearch(String query) async {
    final store = widget.store;
    final mailbox = widget.mailbox;
    if (store is! StudioMailIndexedSearchStore ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => StudioMailIndexedSearchDialog(
        strings: widget.strings,
        store: store,
        currentMailbox: mailbox,
        isCurrent: () =>
            mounted &&
            identical(store, widget.store) &&
            mailbox == widget.mailbox,
        initialQuery: query,
      ),
    );
  }

  void _closeReader() {
    _readEpoch++;
    final previous = _reader;
    setState(() {
      _opening = false;
      _selected = null;
      _reader = null;
      _missing = false;
    });
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  Future<void> _open(String id) async {
    final header = _headers.where((entry) => entry.id.value == id).firstOrNull;
    if (header == null || header.remote.account != widget.store.account) return;
    _closeReader();
    final epoch = _readEpoch;
    setState(() {
      _selected = id;
      _opening = true;
    });
    MailMessage? message;
    try {
      message = await widget.store.loadMessage(header);
    } on Object {
      // The ordinary live reader can open an uncached or damaged local copy.
    }
    if (!mounted || epoch != _readEpoch) return;
    final valid =
        message?.localId == header.id &&
        message?.remoteIdentity == header.remote;
    setState(() {
      _opening = false;
      _missing = !valid;
      if (valid) {
        _reader = MailReaderController(
          result: MailParseResult(
            status: MailParseStatus.complete,
            message: message,
          ),
          labels: StudioMailReaderLabels(widget.strings.language),
        );
      }
    });
  }

  @override
  void dispose() {
    _reader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showCache =
        _opening || _reader != null || widget.refreshing && _headers.isNotEmpty;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: showCache,
          child: TickerMode(
            enabled: !showCache,
            child: ExcludeFocus(excluding: showCache, child: widget.child),
          ),
        ),
        if (showCache) _cachedContent(),
      ],
    );
  }

  Widget _cachedContent() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 720;
        final strings = widget.strings;
        final list = MailMessageList(
          normalizeSearch: mailSearchText,
          compareText: compareOfficeText,
          scopeId: widget.mailbox.value,
          items: [
            for (final header in _headers)
              MailMessageListItem(
                id: header.id.value,
                subject: header.envelope.subject,
                sender: header.envelope.from
                    .map((address) => address.displayName ?? address.address)
                    .join(', '),
                to: header.envelope.to.map(_searchAddress).join(', '),
                cc: header.envelope.cc.map(_searchAddress).join(', '),
                date: header.envelope.sentAt,
                dateLabel: studioMailListDate(
                  header.envelope.sentAt,
                  strings.language,
                ),
                isRead: header.flags?.isRead,
                isFlagged: header.flags?.isFlagged,
                tags: header.tags,
              ),
          ],
          folderTotal: _total,
          fetchStatus: widget.fetchStatus,
          selectedId: _selected,
          searchSavedLabel: strings.mailIndexedSearch,
          onSearchSaved: widget.store is StudioMailIndexedSearchStore
              ? (query) => unawaited(_openIndexedSearch(query))
              : null,
          strings: strings.mailMessageListStrings,
          onOpen: (id) => unawaited(_open(id)),
        );
        final reader = Column(
          children: [
            if (_selected != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('studio-mail-refresh-cache-back'),
                  onPressed: _closeReader,
                  icon: const Icon(Icons.arrow_back),
                  label: Text(strings.backToMessages),
                ),
              ),
            Expanded(
              child: _reader == null
                  ? Center(
                      child: Text(
                        _missing
                            ? strings.mailCacheMissingBody
                            : _opening
                            ? strings.mailMessageListStrings.loading
                            : strings.noMessage,
                      ),
                    )
                  : StudioMailMessageView(
                      controller: _reader!,
                      compact: compact,
                      messageSubject: _reader!.result.message?.envelope.subject,
                    ),
            ),
          ],
        );
        if (compact) return _selected == null ? list : reader;
        return Row(
          children: [
            SizedBox(width: widget.messageListWidth, child: list),
            const VerticalDivider(width: 1),
            Expanded(child: reader),
          ],
        );
      },
    );
  }
}

String _searchAddress(MailAddress address) =>
    address.displayName?.isNotEmpty == true
    ? '${address.displayName} <${address.address}>'
    : address.address;
