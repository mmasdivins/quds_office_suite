import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

import 'credentials/utils/async_lock.dart';
import 'studio_chrome.dart';
import 'studio_mail_mailbox_store.dart';
import 'studio_mail_message_view.dart';
import 'studio_mail_reader_labels.dart';
import 'studio_strings.dart';

/// Serializes aggregate checks while preserving each connected account's timer.
class StudioMailUnifiedInboxScheduler {
  StudioMailUnifiedInboxScheduler({required this.isActive});

  final bool Function() isActive;
  final _lock = AsyncLock();
  final _scheduled = <StudioMailUnifiedInboxSource>{};
  int _visibility = 0;

  void cancelPending() => _visibility++;

  /// Returns true when the active aggregate takes responsibility for this tick.
  bool schedule(StudioMailUnifiedInboxSource source) {
    if (!isActive()) return false;
    final connection = source._connection;
    final check = source._scheduledRefresh;
    if (connection == null || check == null || !_scheduled.add(source)) {
      return true;
    }
    final visibility = _visibility;
    unawaited(
      _lock.synchronized(() async {
        try {
          if (visibility != _visibility ||
              !isActive() ||
              source._connection != connection) {
            return;
          }
          try {
            await check();
          } on Object {
            if (source._connection == connection) source.failed();
          }
        } finally {
          _scheduled.remove(source);
        }
      }),
    );
    return true;
  }

  Future<void> runManual(Future<void> Function() action) {
    final visibility = _visibility;
    return _lock.synchronized(() async {
      if (visibility == _visibility && isActive()) await action();
    });
  }
}

typedef StudioMailUnifiedFlagCommand =
    Future<MailBulkFlagReport?> Function(
      MailRemoteIdentity identity,
      MailBulkFlagAction action,
    );

class StudioMailUnifiedInboxSource extends ChangeNotifier {
  StudioMailUnifiedInboxSource();

  StudioMailUnifiedInboxSource.offline({
    required MailAccountId this._account,
    required String this._label,
    required Future<MailSavedFolderHeaderPage> Function(
      MailSavedFolderHeaderCursor?,
      int,
    )
    loadPage,
    required Future<MailMessage?> Function(MailHeaderRecord) readMessage,
  }) : _connection = Object(),
       _offlinePage = loadPage,
       _offlineMessage = readMessage;

  MailMailboxId? _inbox;
  MailAccountId? _account;
  Future<MailSavedFolderHeaderPage> Function(MailSavedFolderHeaderCursor?, int)?
  _offlinePage;
  Future<MailMessage?> Function(MailHeaderRecord)? _offlineMessage;
  String? _label;
  Future<void> Function()? _refresh;
  Future<void> Function()? _scheduledRefresh;
  Future<void> Function(MailRemoteIdentity, bool Function())?
  _openAccountMessage;
  StudioMailUnifiedFlagCommand? _flagCommand;

  StudioMailMailboxStore? _store;
  Object? _connection;
  List<MailHeaderRecord> _headers = const [];
  final _liveIds = <MailRemoteIdentity>{};
  final _confirmedFlags = <MailRemoteIdentity, ({bool? read, bool? flagged})>{};

  final _pendingSaved = ListQueue<MailHeaderRecord>();
  final _savedHeaders = <MailRemoteIdentity, MailHeaderRecord>{};
  MailSavedFolderHeaderCursor? _savedCursor;
  bool _savedComplete = false;
  bool _savedFailed = false;
  static const _savedLimit = 1000;
  static const _savedPageSize = 50;

  bool get _canLoadSaved =>
      _connection != null &&
      (_offlinePage != null || _store is StudioMailSavedFolderHeaderStore) &&
      (!_savedComplete || _pendingSaved.isNotEmpty) &&
      _savedHeaders.length < _savedLimit;

  void _resetSaved() {
    _savedHeaders.clear();
    _pendingSaved.clear();
    _savedCursor = null;
    _savedComplete = _savedFailed = false;
  }

  Iterable<MailHeaderRecord> get _mergedHeaders sync* {
    yield* _headers;
    yield* _savedHeaders.values.where(
      (header) => !_liveIds.contains(header.remote),
    );
  }

  DateTime? _checkedAt;
  bool _hasOlder = false;
  bool _failed = false;
  bool _deferred = false;

  void attach(
    MailMailboxId inbox, {
    required String label,
    required Future<void> Function() refresh,
    Future<void> Function()? scheduledRefresh,
    Future<void> Function(MailRemoteIdentity, bool Function())?
    openAccountMessage,
    required StudioMailMailboxStore? store,
    StudioMailUnifiedFlagCommand? flagCommand,
  }) {
    _connection = Object();
    _inbox = inbox;
    _account = inbox.account;
    _label = label;
    _refresh = refresh;
    _scheduledRefresh = scheduledRefresh;
    _openAccountMessage = openAccountMessage;
    _store = store;
    _flagCommand = flagCommand;
    _headers = const [];
    _liveIds.clear();
    _confirmedFlags.clear();
    _resetSaved();
    _checkedAt = null;
    _hasOlder = _failed = _deferred = false;
    notifyListeners();
  }

  void detach() {
    if (_connection == null) return;
    _connection = null;
    _inbox = null;
    _account = null;
    _offlinePage = null;
    _offlineMessage = null;
    _label = null;
    _refresh = null;
    _scheduledRefresh = null;
    _openAccountMessage = null;
    _store = null;
    _flagCommand = null;
    _headers = const [];
    _liveIds.clear();
    _confirmedFlags.clear();
    _resetSaved();
    _checkedAt = null;
    _hasOlder = _failed = _deferred = false;
    notifyListeners();
  }

  void update(
    MailMailboxId inbox,
    Iterable<MailHeaderRecord> headers, {
    required bool hasOlder,
  }) {
    if (_inbox != inbox) return;
    final verified = <MailRemoteIdentity, MailHeaderRecord>{};
    for (final header in headers) {
      final remote = header.remote;
      if (remote.account != inbox.account ||
          remote is MailImapIdentity && remote.mailbox != inbox) {
        continue;
      }
      verified[remote] = studioMailCachedHeader(header);
    }
    _headers = List.unmodifiable(verified.values);
    _liveIds
      ..clear()
      ..addAll(verified.keys);
    _confirmedFlags.removeWhere(
      (identity, _) =>
          verified[identity]?.flags != null ||
          !verified.containsKey(identity) &&
              !_savedHeaders.containsKey(identity),
    );
    _hasOlder = hasOlder;
    _checkedAt = DateTime.now();
    _failed = _deferred = false;
    notifyListeners();
  }

  void failed() {
    if (_connection == null) return;
    _failed = true;
    _deferred = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    final connection = _connection;
    final checkedAt = _checkedAt;
    final refresh = _refresh;
    if (refresh == null) return;
    _failed = _deferred = false;
    try {
      await refresh();
    } on Object {
      if (_connection == connection) failed();
    }
    if (_connection == connection &&
        identical(checkedAt, _checkedAt) &&
        !_failed) {
      _deferred = true;
      notifyListeners();
    }
  }

  MailHeaderRecord? get _savedHead {
    while (_pendingSaved.isNotEmpty) {
      final header = _pendingSaved.first;
      if (!_liveIds.contains(header.remote) &&
          !_savedHeaders.containsKey(header.remote)) {
        return header;
      }
      _pendingSaved.removeFirst();
    }
    return null;
  }

  void _publishSavedHead() {
    final header = _pendingSaved.removeFirst();
    _savedHeaders[header.remote] = header;
    if (_savedHeaders.length == _savedLimit) _pendingSaved.clear();
  }

  Future<bool> _loadSavedPage() async {
    final connection = _connection;
    final mailbox = _inbox;
    final account = _account;
    final store = _store;
    final offline = _offlinePage;
    if (connection == null || account == null) return false;
    try {
      final MailSavedFolderHeaderPage page;
      if (offline != null) {
        page = await offline(_savedCursor, _savedPageSize);
      } else {
        final history = store as StudioMailSavedFolderHeaderStore;
        page = await history.listSavedFolderHeaders(
          mailbox!,
          cursor: _savedCursor,
          limit: _savedPageSize,
        );
      }
      if (connection != _connection) return false;
      for (final header in page.headers) {
        final remote = header.remote;
        if (remote.account != account ||
            mailbox != null &&
                remote is MailImapIdentity &&
                remote.mailbox != mailbox) {
          throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
        }
      }
      _pendingSaved.addAll(page.headers);
      _savedCursor = page.next;
      _savedComplete = page.next == null;
      _savedFailed = false;
      return true;
    } on Object {
      if (connection == _connection) _savedFailed = true;
      return false;
    }
  }

  Future<void> openInAccount(
    StudioMailUnifiedInboxRow row,
    bool Function() routeIsCurrent,
  ) async {
    bool current() =>
        identical(row.source, this) &&
        _connection == row.connection &&
        row.header.remote.account == _account &&
        routeIsCurrent();
    final open = _openAccountMessage;
    if (open != null && current()) await open(row.header.remote, current);
  }

  Future<MailBulkFlagReport?> _applyFlag(
    StudioMailUnifiedInboxRow row,
    MailBulkFlagAction action,
  ) async {
    final remote = row.header.remote;
    if (!action.isFlagAction ||
        !identical(row.source, this) ||
        _connection != row.connection ||
        _account != remote.account ||
        (!_liveIds.contains(remote) && !_savedHeaders.containsKey(remote))) {
      return null;
    }
    final report = await _flagCommand?.call(remote, action);
    if (_connection == row.connection &&
        report?.plan.messages.singleOrNull == remote &&
        report?.plan.action == action &&
        report?.confirmedCount == 1) {
      final previous = _confirmedFlags[remote];
      _confirmedFlags[remote] = (
        read: switch (action) {
          MailBulkFlagAction.markRead => true,
          MailBulkFlagAction.markUnread => false,
          _ => previous?.read,
        },
        flagged: switch (action) {
          MailBulkFlagAction.flag => true,
          MailBulkFlagAction.unflag => false,
          _ => previous?.flagged,
        },
      );
      notifyListeners();
    }
    return report;
  }

  Future<MailMessage?> _read(StudioMailUnifiedInboxRow row) async {
    if (_connection != row.connection) return null;
    final offline = _offlineMessage;
    final message = offline == null
        ? await _store?.loadMessage(row.header)
        : await offline(row.header);
    if (_connection != row.connection ||
        message?.localId != row.header.id ||
        message?.remoteIdentity != row.header.remote) {
      return null;
    }
    return message;
  }

  static List<StudioMailUnifiedInboxRow> merge(
    Iterable<StudioMailUnifiedInboxSource> sources,
  ) {
    final rows = <StudioMailUnifiedInboxRow>[
      for (final source in sources)
        if (source._connection case final connection?)
          for (final header in source._mergedHeaders)
            (
              source: source,
              connection: connection,
              account: source._label!,
              header: header,
            ),
    ];
    rows.sort(
      (a, b) => _compareInboxHeaders(a.header, a.account, b.header, b.account),
    );
    return rows;
  }
}

int _compareInboxHeaders(
  MailHeaderRecord a,
  String aLabel,
  MailHeaderRecord b,
  String bLabel,
) {
  final aDate = a.envelope.sentAt;
  final bDate = b.envelope.sentAt;
  final date = aDate == null
      ? (bDate == null ? 0 : 1)
      : (bDate == null ? -1 : bDate.compareTo(aDate));
  if (date != 0) return date;
  final label = aLabel.compareTo(bLabel);
  if (label != 0) return label;
  final aAccount = a.remote.account;
  final bAccount = b.remote.account;
  final account = aAccount.value.compareTo(bAccount.value);
  if (account != 0) return account;
  final profileHost = aAccount.profile.hostId.compareTo(
    bAccount.profile.hostId,
  );
  if (profileHost != 0) return profileHost;
  final profile = aAccount.profile.value.compareTo(bAccount.profile.value);
  return profile == 0 ? a.id.value.compareTo(b.id.value) : profile;
}

typedef StudioMailUnifiedInboxRow = ({
  StudioMailUnifiedInboxSource source,
  Object connection,
  String account,
  MailHeaderRecord header,
});

typedef StudioMailUnifiedInboxEntry = ({
  StudioMailUnifiedInboxSource source,
  String fallback,
  VoidCallback openAccount,
});

String studioMailUnifiedInboxTitle(StudioStrings strings) => _text(
  strings,
  'Unified Inbox',
  'Gemeinsamer Posteingang',
  'صندوق الوارد الموحد',
);

String _text(StudioStrings strings, String en, String de, String ar) =>
    switch (strings.language) {
      StudioLanguage.en => en,
      StudioLanguage.de => de,
      StudioLanguage.ar => ar,
    };

class StudioMailUnifiedInbox extends StatefulWidget {
  const StudioMailUnifiedInbox({
    super.key,
    required this.strings,
    required this.accounts,
    required this.accountMenu,
    required this.active,
    this.loadOfflineAccounts,
    this.scheduler,
    this.openSourceMessage,
  });

  final StudioStrings strings;
  final List<StudioMailUnifiedInboxEntry> accounts;
  final Widget accountMenu;
  final bool active;
  final StudioMailUnifiedInboxScheduler? scheduler;
  final Future<void> Function(StudioMailUnifiedInboxRow)? openSourceMessage;
  final Future<List<StudioMailUnifiedInboxEntry>> Function()?
  loadOfflineAccounts;

  @override
  State<StudioMailUnifiedInbox> createState() => _StudioMailUnifiedInboxState();
}

class _StudioMailUnifiedInboxState extends State<StudioMailUnifiedInbox> {
  List<StudioMailUnifiedInboxRow> _rows = const [];
  Map<MailRemoteIdentity, int> _rowIndexes = const {};
  List<List<StudioMailUnifiedInboxRow>> _conversations = const [];
  bool _groupConversations = false;
  StudioMailUnifiedInboxRow? _selected;
  MailReaderController? _reader;
  bool _reading = false;
  bool _readFailed = false;
  bool _refreshing = false;
  bool _loadingSaved = false;
  bool _applyingFlag = false;
  String? _flagError;
  List<StudioMailUnifiedInboxEntry>? _offlineAccounts;
  bool _loadingOfflineAccounts = false;
  bool _offlineAccountsFailed = false;
  bool _rebuildQueued = false;
  int _readRevision = 0;

  String t(String en, String de, String ar) =>
      _text(widget.strings, en, de, ar);

  Iterable<StudioMailUnifiedInboxEntry> get _entries sync* {
    final connected = {
      for (final entry in widget.accounts)
        if (entry.source._account != null) entry.source._account,
    };
    yield* widget.accounts;
    if (_offlineAccounts case final offline?) {
      yield* offline.where(
        (entry) => !connected.contains(entry.source._account),
      );
    }
  }

  Iterable<StudioMailUnifiedInboxSource> get _sources =>
      _entries.map((account) => account.source);

  Future<void> _toggleOfflineAccounts() async {
    if (_offlineAccounts != null) {
      setState(() {
        _offlineAccounts = null;
        _updateRows();
      });
      return;
    }
    final load = widget.loadOfflineAccounts;
    if (_loadingOfflineAccounts || load == null) return;
    setState(() {
      _loadingOfflineAccounts = true;
      _offlineAccountsFailed = false;
    });
    try {
      final entries = await load();
      if (mounted && widget.active) {
        setState(() {
          _offlineAccounts = entries;
          _updateRows();
        });
      }
    } on Object {
      if (mounted) setState(() => _offlineAccountsFailed = true);
    } finally {
      if (mounted) setState(() => _loadingOfflineAccounts = false);
    }
  }

  @override
  void initState() {
    super.initState();
    for (final source in widget.accounts.map((entry) => entry.source)) {
      source.addListener(_scheduleUpdate);
    }
    _updateRows();
  }

  @override
  void didUpdateWidget(StudioMailUnifiedInbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSources = oldWidget.accounts
        .map((account) => account.source)
        .toSet();
    final sources = widget.accounts.map((entry) => entry.source).toSet();
    for (final source in oldSources.difference(sources)) {
      source.removeListener(_scheduleUpdate);
    }
    for (final source in sources.difference(oldSources)) {
      source.addListener(_scheduleUpdate);
    }
    if (!oldSources.containsAll(sources) || !sources.containsAll(oldSources)) {
      _updateRows();
    }
  }

  void _scheduleUpdate() {
    if (_rebuildQueued) return;
    _rebuildQueued = true;
    scheduleMicrotask(() {
      _rebuildQueued = false;
      if (mounted) setState(_updateRows);
    });
  }

  void _updateRows() {
    _rows = StudioMailUnifiedInboxSource.merge(_sources);
    _updateList();
    if (_selected case final selected?) {
      if (!_sources.contains(selected.source) ||
          selected.source._connection != selected.connection) {
        _selected = null;
        _reading = false;
        _readRevision++;
        _retireReader();
      } else {
        _selected =
            _rows
                .where(
                  (row) =>
                      identical(row.source, selected.source) &&
                      row.header.remote == selected.header.remote,
                )
                .firstOrNull ??
            selected;
      }
    }
  }

  void _updateList() {
    if (_groupConversations) {
      final groups = groupMailConversations([
        for (var index = 0; index < _rows.length; index++)
          _conversationEntry(_rows[index], index),
      ], acrossAccounts: true);
      _conversations = [
        for (final group in groups)
          [for (final entry in group.entries) _rows[int.parse(entry.id)]],
      ];
    } else {
      _conversations = const [];
    }
    final count = _groupConversations ? _conversations.length : _rows.length;
    _rowIndexes = {
      for (var index = 0; index < count; index++)
        (_groupConversations ? _conversations[index].first : _rows[index])
                .header
                .remote:
            index,
    };
  }

  MailConversationEntry _conversationEntry(
    StudioMailUnifiedInboxRow row,
    int index,
  ) {
    final account = row.header.remote.account;
    final envelope = row.header.envelope;
    return MailConversationEntry(
      id: '$index',
      accountId: jsonEncode([
        account.profile.hostId,
        account.profile.value,
        account.value,
      ]),
      messageId: envelope.messageId,
      inReplyTo: envelope.inReplyTo,
      references: envelope.references,
      conversationId: row.header.conversationId,
    );
  }

  void _retireReader() {
    final reader = _reader;
    _reader = null;
    if (reader != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => reader.dispose());
    }
  }

  Future<void> _select(StudioMailUnifiedInboxRow row) async {
    final revision = ++_readRevision;
    setState(() {
      _selected = row;
      _flagError = null;
      _retireReader();
      _reading = true;
      _readFailed = false;
    });
    MailMessage? message;
    var failed = false;
    try {
      message = await row.source._read(row);
    } on Object {
      failed = true;
    }
    if (!mounted ||
        revision != _readRevision ||
        row.connection != row.source._connection) {
      return;
    }
    setState(() {
      _reading = false;
      _readFailed = failed;
      if (message != null) {
        _reader = MailReaderController(
          result: MailParseResult(
            status: MailParseStatus.complete,
            message: message,
          ),
          labels: StudioMailReaderLabels(widget.strings.language),
        );
      }
    });
    if (message != null) await _markOpenedRead(row);
  }

  /// A failure needs no report, because the message just stays unread.
  Future<void> _markOpenedRead(StudioMailUnifiedInboxRow row) async {
    final confirmed = row.source._confirmedFlags[row.header.remote];
    if ((confirmed?.read ?? row.header.flags?.isRead) != false ||
        row.header.flags?.isDraft == true ||
        !widget.active ||
        _applyingFlag ||
        _refreshing ||
        _loadingSaved) {
      return;
    }
    setState(() => _applyingFlag = true);
    try {
      await row.source._applyFlag(row, MailBulkFlagAction.markRead);
    } on Object {
      // The next refresh shows what the server has.
    } finally {
      if (mounted) setState(() => _applyingFlag = false);
    }
  }

  Future<void> _refresh() async {
    if (_refreshing ||
        _loadingSaved ||
        _loadingOfflineAccounts ||
        _applyingFlag) {
      return;
    }
    final sources = [
      for (final source in _sources)
        if (source._refresh != null)
          if (source._connection case final connection?) (source, connection),
    ];
    Future<void> run() async {
      for (final (source, connection) in sources) {
        if (!mounted || !widget.active) break;
        if (_sources.contains(source) && source._connection == connection) {
          await source.refresh();
        }
      }
    }

    setState(() => _refreshing = true);
    try {
      final scheduler = widget.scheduler;
      if (scheduler == null) {
        await run();
      } else {
        await scheduler.runManual(run);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _loadSaved() async {
    if (_loadingSaved ||
        _refreshing ||
        _loadingOfflineAccounts ||
        _applyingFlag) {
      return;
    }
    final connections = {
      for (final source in _sources) source: ?source._connection,
    };
    final reads = <StudioMailUnifiedInboxSource, int>{};
    bool current() =>
        mounted &&
        widget.active &&
        _sources.every((source) => connections[source] == source._connection) &&
        connections.keys.every(_sources.contains);
    setState(() => _loadingSaved = true);
    try {
      for (
        var published = 0;
        published < StudioMailUnifiedInboxSource._savedPageSize && current();
        published++
      ) {
        for (final source in connections.keys) {
          // A head is required from every unfinished source before selecting
          // the global next row. Keep read work bounded even if the cache is
          // changing and repeatedly returns duplicate or live rows.
          while (source._savedHead == null && source._canLoadSaved) {
            if ((reads[source] ?? 0) == 3) return;
            reads.update(source, (count) => count + 1, ifAbsent: () => 1);
            if (!await source._loadSavedPage() || !current()) return;
          }
        }
        StudioMailUnifiedInboxSource? winner;
        MailHeaderRecord? first;
        for (final source in connections.keys) {
          if (!source._canLoadSaved) continue;
          final candidate = source._savedHead;
          // Live rows may have changed during another source's asynchronous
          // read. Re-establish its frontier before advancing the merge.
          if (candidate == null) {
            if (source._canLoadSaved) {
              first = null;
              break;
            }
            continue;
          }
          if (first == null ||
              _compareInboxHeaders(
                    candidate,
                    source._label!,
                    first,
                    winner!._label!,
                  ) <
                  0) {
            first = candidate;
            winner = source;
          }
        }
        if (first == null) break;
        winner!._publishSavedHead();
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingSaved = false;
          _updateRows();
        });
      }
    }
  }

  @override
  void dispose() {
    for (final source in widget.accounts.map((entry) => entry.source)) {
      source.removeListener(_scheduleUpdate);
    }
    _reader?.dispose();
    super.dispose();
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatShortDate(local)} · '
        '${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  void _showCoverage() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          t('Inbox coverage', 'Umfang des Posteingangs', 'نطاق صندوق الوارد'),
        ),
        content: SizedBox(
          width: 460,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final account in _entries) _coverageTile(context, account),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Widget _coverageTile(
    BuildContext context,
    StudioMailUnifiedInboxEntry account,
  ) {
    final open = TextButton(
      onPressed: () {
        Navigator.of(context).pop();
        account.openAccount();
      },
      child: Text(_openAccountLabel),
    );
    final coverage = Text(_coverage(account.source));
    // Beside the button, a phone has no room left for the text.
    final below =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(480);
    return ListTile(
      title: Text(account.source._label ?? account.fallback),
      subtitle: below
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [coverage, open],
            )
          : coverage,
      trailing: below ? null : open,
    );
  }

  String _coverage(StudioMailUnifiedInboxSource source) {
    final checkedAt = source._checkedAt;
    if (checkedAt == null && source._offlinePage == null) {
      return t(
        'Inbox unavailable',
        'Posteingang nicht verfügbar',
        'صندوق الوارد غير متاح',
      );
    }
    final count = source._headers.length;
    return [
      if (source._offlinePage != null)
        t('Offline account', 'Offlinekonto', 'حساب غير متصل')
      else
        t('$count loaded', '$count geladen', 'تم تحميل $count'),
      if (source._savedHeaders.isNotEmpty)
        t(
          '${source._savedHeaders.length} from cache',
          '${source._savedHeaders.length} aus dem Cache',
          '${source._savedHeaders.length} من ذاكرة التخزين المؤقت',
        ),
      if (source._savedFailed)
        t(
          'Saved history could not be loaded',
          'Gespeicherter Verlauf konnte nicht geladen werden',
          'تعذر تحميل السجل المحفوظ',
        )
      else if (source._savedHeaders.length ==
          StudioMailUnifiedInboxSource._savedLimit)
        t(
          'Saved history display limit reached',
          'Anzeigegrenze für den gespeicherten Verlauf erreicht',
          'تم بلوغ حد عرض السجل المحفوظ',
        )
      else if (source._offlinePage != null &&
          source._savedComplete &&
          source._pendingSaved.isEmpty &&
          source._savedHeaders.isEmpty)
        t(
          'No saved Inbox messages',
          'Keine gespeicherten Posteingangsnachrichten',
          'لا توجد رسائل واردة محفوظة',
        )
      else if (source._savedComplete && source._pendingSaved.isEmpty)
        t(
          'Saved history loaded',
          'Gespeicherter Verlauf geladen',
          'تم تحميل السجل المحفوظ',
        ),
      if (source._hasOlder)
        t(
          'Older messages available in account',
          'Ältere Nachrichten im Konto verfügbar',
          'توجد رسائل أقدم في الحساب',
        ),
      if (source._failed)
        t('Refresh failed', 'Aktualisierung fehlgeschlagen', 'فشل التحديث'),
      if (source._deferred)
        t(
          'Refresh deferred',
          'Aktualisierung zurückgestellt',
          'تم تأجيل التحديث',
        ),
      if (checkedAt != null) _date(checkedAt),
    ].join(' · ');
  }

  String get _openAccountLabel =>
      t('Open account', 'Konto öffnen', 'فتح الحساب');

  String _subject(StudioMailUnifiedInboxRow row) {
    final subject = row.header.envelope.subject;
    return subject.isEmpty
        ? t('(No subject)', '(Kein Betreff)', '(بلا موضوع)')
        : subject;
  }

  String _rowDetails(StudioMailUnifiedInboxRow row) {
    final envelope = row.header.envelope;
    final from = envelope.from.firstOrNull;
    final date = envelope.sentAt;
    return [
      if (from != null) from.displayName ?? from.address,
      row.account,
      if (date != null) _date(date),
    ].join(' · ');
  }

  Future<void> _openConversation(List<StudioMailUnifiedInboxRow> rows) async {
    final selected = await showDialog<StudioMailUnifiedInboxRow>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _subject(rows.first),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 520,
          height: 360,
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              return ListTile(
                title: Text(
                  _subject(row),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(_rowDetails(row)),
                onTap: () => Navigator.pop(context, row),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
    if (mounted &&
        widget.active &&
        selected != null &&
        _sources.contains(selected.source) &&
        selected.source._connection == selected.connection) {
      await _select(selected);
    }
  }

  Widget _list() => _rows.isEmpty
      ? Center(
          child: Text(
            t(
              'No recent Inbox messages',
              'Keine aktuellen Nachrichten im Posteingang',
              'لا توجد رسائل واردة حديثة',
            ),
          ),
        )
      : ListView.builder(
          itemCount: _groupConversations ? _conversations.length : _rows.length,
          findChildIndexCallback: (key) => key is ValueKey<MailRemoteIdentity>
              ? _rowIndexes[key.value]
              : null,
          itemBuilder: (context, index) {
            final group = _groupConversations ? _conversations[index] : null;
            final row = group?.first ?? _rows[index];
            final conversation = group != null && group.length > 1;
            return ListTile(
              key: ValueKey(row.header.remote),
              selected: conversation
                  ? group.any(
                      (entry) =>
                          entry.header.remote == _selected?.header.remote,
                    )
                  : _selected?.header.remote == row.header.remote,
              title: Text(
                _subject(row),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _rowDetails(row),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: conversation
                  ? Text(
                      t(
                        '${group.length} messages',
                        '${group.length} Nachrichten',
                        '${group.length} رسائل',
                      ),
                    )
                  : null,
              onTap: conversation
                  ? () => unawaited(_openConversation(group))
                  : () => unawaited(_select(row)),
            );
          },
        );

  Future<void> _applyFlag(
    StudioMailUnifiedInboxRow row,
    MailBulkFlagAction action,
  ) async {
    if (_applyingFlag || _refreshing || _loadingSaved || !widget.active) return;
    setState(() {
      _applyingFlag = true;
      _flagError = null;
    });
    String? error;
    Future<void> run() async {
      if (!mounted || !widget.active || !_sources.contains(row.source)) return;
      final report = await row.source._applyFlag(row, action);
      if (report?.requiresRefresh == true) {
        error = t(
          'Refresh the account Inbox to confirm the change.',
          'Aktualisieren Sie den Posteingang des Kontos, um die Änderung zu bestätigen.',
          'حدّث صندوق وارد الحساب لتأكيد التغيير.',
        );
      } else if (report?.confirmedCount != 1) {
        error = t(
          'The change could not be applied. Open the message in its account.',
          'Die Änderung konnte nicht angewendet werden. Öffnen Sie die Nachricht im Konto.',
          'تعذر تطبيق التغيير. افتح الرسالة في حسابها.',
        );
      }
    }

    try {
      final scheduler = widget.scheduler;
      if (scheduler == null) {
        await run();
      } else {
        await scheduler.runManual(run);
      }
    } on Object {
      error = t(
        'Could not apply the change.',
        'Die Änderung konnte nicht angewendet werden.',
        'تعذر تطبيق التغيير.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _applyingFlag = false;
          if (_selected?.header.remote == row.header.remote) _flagError = error;
        });
      }
    }
  }

  Widget _flagActions(StudioMailUnifiedInboxRow row) {
    final flags = row.header.flags;
    final confirmed = row.source._confirmedFlags[row.header.remote];
    final read = (confirmed?.read ?? flags?.isRead) == true;
    final flagged = (confirmed?.flagged ?? flags?.isFlagged) == true;
    return PopupMenuButton<MailBulkFlagAction>(
      key: const ValueKey('studio-mail-unified-flag-actions'),
      tooltip: t('Message actions', 'Nachrichtenaktionen', 'إجراءات الرسالة'),
      enabled: !_applyingFlag && !_refreshing && !_loadingSaved,
      onSelected: (action) => unawaited(_applyFlag(row, action)),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: read
              ? MailBulkFlagAction.markUnread
              : MailBulkFlagAction.markRead,
          child: Text(
            read
                ? t(
                    'Mark as unread',
                    'Als ungelesen markieren',
                    'تحديد كغير مقروءة',
                  )
                : t('Mark as read', 'Als gelesen markieren', 'تحديد كمقروءة'),
          ),
        ),
        PopupMenuItem(
          value: flagged ? MailBulkFlagAction.unflag : MailBulkFlagAction.flag,
          child: Text(
            flagged
                ? t('Remove flag', 'Kennzeichnung entfernen', 'إزالة العلامة')
                : t('Flag', 'Kennzeichnen', 'وضع علامة'),
          ),
        ),
      ],
    );
  }

  Widget _openSource(StudioMailUnifiedInboxRow row) {
    final openMessage = widget.openSourceMessage;
    if (openMessage != null && row.source._openAccountMessage != null) {
      return TextButton(
        key: const ValueKey('studio-mail-open-source-message'),
        onPressed: () => unawaited(openMessage(row)),
        child: Text(t('Open in account', 'Im Konto öffnen', 'فتح في الحساب')),
      );
    }
    return TextButton(
      onPressed: _entries
          .firstWhere((account) => account.source == row.source)
          .openAccount,
      child: Text(_openAccountLabel),
    );
  }

  Widget _preview(StudioMailUnifiedInboxRow row) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.arrow_back),
          onPressed: () => setState(() {
            _readRevision++;
            _reading = false;
            _selected = null;
            _retireReader();
          }),
        ),
        title: Text(
          row.header.envelope.subject,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(row.account),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (row.source._flagCommand != null) _flagActions(row),
            _openSource(row),
          ],
        ),
      ),
      const Divider(height: 1),
      if (_flagError case final error?)
        Padding(padding: const EdgeInsets.all(8), child: Text(error)),
      Expanded(
        child: _reading
            ? const Center(child: CircularProgressIndicator())
            : _reader != null
            ? StudioMailMessageView(controller: _reader!)
            : Center(
                child: Text(
                  _readFailed
                      ? t(
                          'Could not read the saved message',
                          'Gespeicherte Nachricht konnte nicht gelesen werden',
                          'تعذرت قراءة الرسالة المحفوظة',
                        )
                      : t(
                          'Message body unavailable on this device',
                          'Nachrichteninhalt auf diesem Gerät nicht verfügbar',
                          'محتوى الرسالة غير متاح على هذا الجهاز',
                        ),
                ),
              ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      StudioRibbonSurface(
        child: SizedBox(
          height: StudioRibbonStrip.preferredHeight(
            context,
            showCommandLabels: false,
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(width: 255, child: widget.accountMenu),
                ),
              ),
              if (_refreshing ||
                  _loadingSaved ||
                  _loadingOfflineAccounts ||
                  _applyingFlag)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              IconButton(
                tooltip: t(
                  'Refresh Inbox accounts',
                  'Posteingänge aktualisieren',
                  'تحديث الحسابات الواردة',
                ),
                onPressed:
                    _refreshing ||
                        _loadingSaved ||
                        _loadingOfflineAccounts ||
                        _applyingFlag ||
                        !_sources.any((source) => source._refresh != null)
                    ? null
                    : () => unawaited(_refresh()),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: t(
                  'Load saved Inbox messages',
                  'Gespeicherte Nachrichten laden',
                  'تحميل رسائل الوارد المحفوظة',
                ),
                onPressed:
                    _loadingSaved ||
                        _refreshing ||
                        _loadingOfflineAccounts ||
                        _applyingFlag ||
                        !_sources.any((source) => source._canLoadSaved)
                    ? null
                    : () => unawaited(_loadSaved()),
                icon: const Icon(Icons.history),
              ),
              if (widget.loadOfflineAccounts != null)
                IconButton(
                  isSelected: _offlineAccounts != null,
                  tooltip: _offlineAccountsFailed
                      ? t(
                          'Could not load offline accounts. Retry',
                          'Offlinekonten konnten nicht geladen werden. Erneut versuchen',
                          'تعذر تحميل الحسابات غير المتصلة. أعد المحاولة',
                        )
                      : t(
                          'Include offline accounts',
                          'Offlinekonten einbeziehen',
                          'تضمين الحسابات غير المتصلة',
                        ),
                  onPressed:
                      _loadingSaved || _refreshing || _loadingOfflineAccounts
                      ? null
                      : () => unawaited(_toggleOfflineAccounts()),
                  icon: Icon(
                    _offlineAccountsFailed
                        ? Icons.error_outline
                        : Icons.cloud_off_outlined,
                  ),
                ),
              IconButton(
                tooltip: t('Conversations', 'Unterhaltungen', 'المحادثات'),
                isSelected: _groupConversations,
                icon: const Icon(Icons.forum_outlined),
                onPressed: () => setState(() {
                  _groupConversations = !_groupConversations;
                  _updateList();
                }),
              ),
              IconButton(
                tooltip: t(
                  'Inbox coverage',
                  'Umfang des Posteingangs',
                  'نطاق صندوق الوارد',
                ),
                onPressed: _showCoverage,
                icon: Icon(
                  _sources.any(
                        (source) =>
                            source._failed ||
                            source._deferred ||
                            source._savedFailed,
                      )
                      ? Icons.info
                      : Icons.info_outline,
                ),
              ),
            ],
          ),
        ),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final selected = _selected;
            if (selected == null) return _list();
            if (constraints.maxWidth < 720) return _preview(selected);
            return Row(
              children: [
                SizedBox(width: 320, child: _list()),
                const VerticalDivider(width: 1),
                Expanded(child: _preview(selected)),
              ],
            );
          },
        ),
      ),
    ],
  );
}
