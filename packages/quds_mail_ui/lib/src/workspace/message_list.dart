import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

/// An immutable, provider-neutral row for foreground mailbox navigation.
///
/// [id] must be unique in the loaded collection and stable across refreshes.
/// Hosts own its account/provider namespace and must never use an IMAP sequence
/// number or an RFC Message-ID as the row's mailbox identity. Null flag values
/// mean unobserved and do not match the unread or flagged filters.
final class MailMessageListItem {
  const MailMessageListItem({
    required this.id,
    required this.subject,
    required this.sender,
    this.to = '',
    this.cc = '',
    this.date,
    this.dateLabel,
    this.isRead,
    this.isFlagged,
    this.accountId,
    this.messageId,
    this.inReplyTo,
    this.conversationId,
    this.references = const [],
    this.tags = const [],
  });

  final String id;
  final String subject;
  final String sender;

  /// Already loaded, visible recipient headers, never hidden recipients or body.
  final String to;
  final String cc;

  /// Actual message timestamp for search/sort; [dateLabel] is presentation only.
  final DateTime? date;
  final String? dateLabel;
  final bool? isRead;
  final bool? isFlagged;

  /// Account namespace; absent means conversation grouping is unavailable.
  final String? accountId;
  final String? messageId;
  final String? inReplyTo;

  /// Persistent account-scoped conversation key from the local index.
  final String? conversationId;
  final List<String> references;

  /// Local account tag display names attached by the repository.
  final List<String> tags;

  bool _sameObservation(MailMessageListItem other) =>
      identical(this, other) ||
      id == other.id &&
          subject == other.subject &&
          sender == other.sender &&
          to == other.to &&
          cc == other.cc &&
          date == other.date &&
          dateLabel == other.dateLabel &&
          isRead == other.isRead &&
          isFlagged == other.isFlagged &&
          accountId == other.accountId &&
          messageId == other.messageId &&
          inReplyTo == other.inReplyTo &&
          conversationId == other.conversationId &&
          listEquals(references, other.references) &&
          listEquals(tags, other.tags);
}

/// Local ordering of the loaded rows. Equal values retain provider order.
enum MailMessageListSort {
  providerOrder,
  newestFirst,
  oldestFirst,
  senderAscending,
  subjectAscending,
}

/// A live header request as reported by the mailbox host.
enum MailMessageFetchStage { checkingInbox, openingFolder, olderHeaders }

typedef MailMessageFetchStatus = ({
  MailMessageFetchStage stage,
  int? loaded,
  int? total,
});

/// Host-localized copy; the shared list has no application localization global.
final class MailMessageListStrings {
  const MailMessageListStrings({
    required this.searchLoaded,
    required this.unread,
    required this.flagged,
    required this.noMessages,
    required this.noMatches,
    required this.loadMore,
    required this.loading,
    required this.loadedScope,
    required this.count,
    this.checkingInbox = 'Checking for new mail…',
    this.fetchingOlder = 'Fetching older mail',
    this.clearSearch = 'Clear search',
    this.searchHelp = 'Search help',
    this.filter = 'Filters',
    this.searchHelpTitle = 'Search loaded message headers',
    this.searchHelpText =
        'Separate terms or use AND to require every match. Use OR for '
        'alternatives and NOT or a leading - to exclude a match. '
        'NOT applies before AND, then OR; parentheses group conditions. '
        'Use from:, to:, cc:, recipient:, participant:, subject:, '
        'is:read, is:unread, is:flagged or is:unflagged. '
        'recipient: searches To or Cc; participant: searches From, To or Cc. '
        'Both match names and addresses and exclude Bcc. '
        'Use before:YYYY-MM-DD, after:YYYY-MM-DD or '
        'on:YYYY-MM-DD for dates. Before and after exclude the named day. '
        'Unknown dates and flags remain unknown, including with NOT. '
        'Put phrases or literal operators in double quotes. '
        'Only loaded message headers are searched. '
        'Use at most 1,024 characters, 32 terms, 32 explicit operators '
        'and 8 nested groups. Body text, attachments and wildcards '
        'are not searched.',
    this.close = 'Close',
    this.sort = 'Sort loaded messages',
    this.providerOrder = 'Provider order',
    this.newestFirst = 'Newest first',
    this.oldestFirst = 'Oldest first',
    this.senderAscending = 'Sender (A–Z)',
    this.subjectAscending = 'Subject (A–Z)',
    this.searchError = _defaultSearchError,
    this.selectMessage = 'Select message',
    String? selectShown,
    String? selectVisible,
    this.selectShort = 'Select',
    this.clearSelection = 'Clear selection',
    this.selectionHelp = 'Selection help',
    this.selectionHelpTitle = 'Select messages',
    this.selectionHelpText =
        'Arrow keys and Home/End move the list cursor without opening mail. '
        'Space toggles its checkbox. Hold Shift with Up/Down or Home/End '
        'to extend or shrink a checked range. Shift+Space, Shift+click on '
        'a row or Shift+click on a checkbox selects a range from the anchor. '
        'Separately checked messages stay selected when a range shrinks. '
        'Ctrl/Cmd+A selects shown rows; Escape clears the checked selection. '
        'Search, sorting, conversation folding and refreshed rows reset '
        'the range anchor. Only shown rows are included. '
        'Choose an action from Selected messages to apply changes.',
    this.selectedCount = _defaultSelectedCount,
    this.folderTotal = _defaultFolderTotal,
    this.bulkActions = 'Selected messages',
    this.markRead = 'Mark as read',
    this.markUnread = 'Mark as unread',
    this.flag = 'Flag',
    this.unflag = 'Remove flag',
    this.move = 'Move…',
    this.delete = 'Delete…',
    this.archive = 'Archive…',
    this.stopBulk = 'Stop after current message',
    this.bulkWorking = 'Applying changes…',
    this.groupConversations = 'Conversations',
    this.conversationCount = _defaultConversationCount,
    this.collapseConversation = 'Collapse conversation',
    this.expandConversation = 'Expand conversation',
    this.conversationSummary = _defaultConversationSummary,
    this.conversationUnknown = _defaultConversationUnknown,
  }) : assert(
         selectShown == null ||
             selectVisible == null ||
             selectShown == selectVisible,
       ),
       selectShown = selectShown ?? selectVisible ?? 'Select shown';

  final String checkingInbox;
  final String fetchingOlder;
  final String searchLoaded;
  final String unread;
  final String flagged;
  final String noMessages;
  final String noMatches;
  final String loadMore;
  final String loading;
  final String loadedScope;
  final String Function(int shown, int loaded) count;
  final String clearSearch;
  final String searchHelp;
  final String filter;
  final String searchHelpTitle;
  final String searchHelpText;
  final String close;
  final String sort;
  final String providerOrder;
  final String newestFirst;
  final String oldestFirst;
  final String senderAscending;
  final String subjectAscending;
  final String Function(MailHeaderSearchError error) searchError;
  final String selectMessage;
  final String selectShown;
  String get selectVisible => selectShown;
  final String selectShort;
  final String clearSelection;
  final String selectionHelp;
  final String selectionHelpTitle;
  final String selectionHelpText;
  final String Function(int selected) selectedCount;
  final String Function(int total) folderTotal;
  final String bulkActions;
  final String markRead;
  final String markUnread;
  final String flag;
  final String unflag;
  final String move;
  final String delete;
  final String archive;
  final String stopBulk;
  final String bulkWorking;
  final String groupConversations;
  final String Function(int count) conversationCount;
  final String collapseConversation;
  final String expandConversation;

  /// Counts cover the filtered, loaded members, including collapsed children.
  /// Unknown flag values are excluded from both observed counts.
  final String Function(int loaded, int unread, int flagged)
  conversationSummary;
  final String Function(int unknownRead, int unknownFlagged)
  conversationUnknown;
}

String _defaultConversationCount(int count) =>
    '$count loaded messages in conversation';

String _defaultConversationSummary(int loaded, int unread, int flagged) =>
    '$loaded loaded · $unread unread · $flagged flagged';

String _defaultConversationUnknown(int unknownRead, int unknownFlagged) =>
    'Read state unknown: $unknownRead · Flag state unknown: $unknownFlagged';

String _defaultFolderTotal(int total) => '$total in folder';

String _defaultSelectedCount(int selected) => '$selected selected';

String _defaultSearchError(MailHeaderSearchError error) => switch (error) {
  MailHeaderSearchError.queryTooLong => 'The search is too long.',
  MailHeaderSearchError.tooManyTerms => 'Use fewer search terms.',
  MailHeaderSearchError.invalidCharacter =>
    'The search contains an unsupported character.',
  MailHeaderSearchError.unclosedQuote => 'Close the quoted search phrase.',
  MailHeaderSearchError.invalidEscape =>
    'Inside quotes, only a quote or backslash can be escaped.',
  MailHeaderSearchError.emptyTerm => 'Enter text inside the quoted phrase.',
  MailHeaderSearchError.missingValue => 'Enter a value after the search field.',
  MailHeaderSearchError.unknownField => 'This search field is not supported.',
  MailHeaderSearchError.invalidState =>
    'Use is:read, is:unread, is:flagged or is:unflagged.',
  MailHeaderSearchError.invalidDate => 'Enter a valid date as YYYY-MM-DD.',
  MailHeaderSearchError.unsupportedOperator =>
    'Wildcards, brackets and symbolic operators are not supported.',
  MailHeaderSearchError.invalidExpression =>
    'Complete each AND, OR or NOT expression and balance parentheses. '
        'Use at most 32 explicit operators.',
  MailHeaderSearchError.nestingTooDeep => 'Use no more than 8 nested groups.',
};

final _searchExampleLine = RegExp(
  r'^\s*(?:[-(]\s*|NOT\b\s*)*(?:from|subject|to|cc|recipient|participant|is|before|after|on):',
  caseSensitive: false,
);

/// Shared, virtualized foreground message navigation for native/cloud hosts.
///
/// Structured header search, sorting and the conjunctive unread/flagged filters
/// only inspect [items]. They never trigger a provider request. The host owns
/// pagination, opened-message selection, reads, mutations and durable storage.
/// If [onBulkAction] is supplied, this view owns an independent checked set and
/// forwards only explicit actions over immutable visible-row snapshots. It
/// never calls a provider. Arrow/Home/End move a separate keyboard cursor;
/// Enter or explicit row activation invokes [onOpen]. Space checks the cursor
/// when bulk actions are available, and Ctrl/Cmd+A checks visible rows only
/// while the list owns focus. Search editing owns its own keys.
/// Shift+Up/Down/Home/End extends or contracts a visible checked range.
/// Shift+Space and Shift+click on a row/checkbox extend from the same anchor.
/// Independent checks survive contraction. A new unmodified navigation or
/// toggle establishes a new anchor. Query/sort/folding and host updates end
/// the active range, so it never expands across a changed projection.
/// Conversation groups start expanded. Their disclosure only hides/shows loaded
/// children; it never opens a message or authorizes a group-wide action. Hidden
/// children immediately leave the checked set. Left/Right collapse/expand the
/// cursor's conversation (mirrored in RTL). Aggregate counts describe filtered,
/// loaded members and keep unobserved read/flag states separate.
///
/// Change [scopeId] (or the widget key) for a different account or mailbox.
/// That resets query, filters, sort and keyboard focus. The scroll position
/// also resets unless [rememberFolderScroll] restores a previous visit.
/// Within one scope the keyboard cursor follows the stable row ID through
/// reordering.
class MailMessageList extends StatefulWidget {
  MailMessageList({
    super.key,
    required List<MailMessageListItem> items,
    required this.strings,
    required this.onOpen,
    this.selectedId,
    this.scopeId,
    this.rememberFolderScroll = false,
    this.busy = false,
    this.allowOpenWhileBusy = false,
    this.hasMore = false,
    this.folderTotal,
    this.onLoadMore,
    this.onSearchFolder,
    this.searchFolderLabel,
    this.onSearchSaved,
    this.searchSavedLabel,
    this.autoLoadMore = false,
    this.fetchStatus,
    this.idleFooter,
    this.limitNotice,
    this.loadMoreKey,
    this.onBulkAction,
    Set<MailBulkFlagAction> supportedBulkActions = const {
      MailBulkFlagAction.markRead,
      MailBulkFlagAction.markUnread,
      MailBulkFlagAction.flag,
      MailBulkFlagAction.unflag,
    },
    Object? selectionScopeId,
    Object? selectionRevision,
    bool? bulkActionsEnabled,
    bool? bulkEnabled,
    this.bulkStatus,
    this.onCancelBulk,
    this.normalizeSearch,
    this.compareText,
  }) : items = List.unmodifiable(items),
       supportedBulkActions = Set.unmodifiable(supportedBulkActions),
       selectionScopeId = selectionScopeId ?? selectionRevision,
       bulkActionsEnabled = bulkActionsEnabled ?? bulkEnabled ?? true {
    if (selectionScopeId != null &&
        selectionRevision != null &&
        selectionScopeId != selectionRevision) {
      throw ArgumentError(
        'Selection revision aliases must identify one scope.',
      );
    }
    if (bulkActionsEnabled != null &&
        bulkEnabled != null &&
        bulkActionsEnabled != bulkEnabled) {
      throw ArgumentError('Bulk enabled aliases must agree.');
    }
    final identities = <String>{};
    for (final item in this.items) {
      if (item.id.isEmpty || !identities.add(item.id)) {
        throw ArgumentError('Message rows require unique nonempty identities.');
      }
    }
  }

  /// Replace changed rows or the list when publishing a mailbox observation.
  final List<MailMessageListItem> items;
  final MailMessageListStrings strings;
  final void Function(String id) onOpen;
  final String? selectedId;
  final String? scopeId;

  /// Restores the viewport of recently visited, unfiltered folders while this
  /// list is mounted, and anchors the unfiltered viewport during refresh.
  /// Requires an account- and folder-specific [scopeId].
  final bool rememberFolderScroll;
  final bool busy;

  /// Permits row activation while [busy] keeps bulk commands and paging
  /// disabled. The host must limit the work performed by [onOpen].
  final bool allowOpenWhileBusy;
  final bool hasMore;

  /// Last known provider total, independent of filters or loaded rows.
  final int? folderTotal;
  final VoidCallback? onLoadMore;

  /// Submit the typed text to the host's whole-folder search.
  final ValueChanged<String>? onSearchFolder;
  final String? searchFolderLabel;

  /// Searches the local index for this folder. When a server search is
  /// available, this remains a separate action.
  final ValueChanged<String>? onSearchSaved;
  final String? searchSavedLabel;

  /// Request one next page when an unfiltered list approaches its end.
  final bool autoLoadMore;

  /// Active header work only. A continuation cursor or a generic [busy] state
  /// does not imply a fetch. Updates repaint the footer independently.
  final ValueListenable<MailMessageFetchStatus?>? fetchStatus;

  /// Optional host status sharing the load-more row. Active header fetches
  /// temporarily take priority while the idle status remains mounted.
  final Widget? idleFooter;
  final String? limitNotice;
  final Key? loadMoreKey;

  /// Omit for read-only/cached hosts. IDs arrive in the current visible order.
  /// The checked set is cleared before this explicit callback is invoked.
  /// Move/Delete callbacks request the host's destination/confirmation workflow;
  /// the host must validate exact identities and capabilities before dispatch.
  final void Function(MailBulkFlagAction action, List<String> ids)?
  onBulkAction;

  /// Explicit host-supported choices, copied into an immutable snapshot.
  /// Defaults to the four flag assignments. Move/Delete require host opt-in and
  /// their own destination or confirmation workflow; this view never dispatches
  /// provider commands. An empty set disables selection/action controls.
  /// Replacing this snapshot invalidates pending menus through the host update.
  final Set<MailBulkFlagAction> supportedBulkActions;

  /// Change after refresh or any host identity/session revision. This clears
  /// checked rows and invalidates already-open menus, even if row IDs overlap.
  final Object? selectionScopeId;
  Object? get selectionRevision => selectionScopeId;

  /// Keep controls visible but unavailable when the host requires a refresh.
  final bool bulkActionsEnabled;
  bool get bulkEnabled => bulkActionsEnabled;

  /// Optional host-owned progress/results, kept in the scrollable header.
  final Widget? bulkStatus;

  /// Present only during a batch; remains usable while busy blocks new work.
  final VoidCallback? onCancelBulk;

  /// Makes the text of the search and of the messages comparable, instead of
  /// lower case alone: see [MailHeaderSearchQuery.parse].
  final String Function(String text)? normalizeSearch;

  /// The order of senders and subjects, instead of that of their characters in
  /// lower case.
  final int Function(String a, String b)? compareText;

  @override
  State<MailMessageList> createState() => _MailMessageListState();
}

typedef _FolderScrollAnchor = ({String rowId, int index, double fraction});

class _MailMessageListState extends State<MailMessageList> {
  static const _rememberedFolderLimit = 12;
  final _folderScroll = <String, _FolderScrollAnchor>{};
  _FolderScrollAnchor? _pendingFolderScroll;

  final _query = TextEditingController();
  final _listFocus = FocusNode(debugLabel: 'Mail message list');
  final _headerScroll = ScrollController();
  final _scroll = ScrollController();
  bool _autoLoadSent = false;
  bool _autoLoadScheduled = false;
  bool _unread = false;

  /// The open message keeps its row in the unread filter after it was read.
  String? _openUnreadId;
  bool _flagged = false;
  bool _conversations = false;
  bool _filtersOpen = false;
  MailHeaderSearchQuery? _compiledQuery = MailHeaderSearchQuery.parse('');
  MailHeaderSearchException? _queryError;
  MailMessageListSort _sort = MailMessageListSort.providerOrder;
  int _interactionGeneration = 0;
  final _checkedIds = <String>{};
  String? _selectionAnchorId;
  Set<String>? _rangeBaseIds;
  // Stable account + local row identities, never RFC Message-ID or list index.
  // Remember every current member so sort/filter changes and refreshed heads
  // preserve the user's choice without merging across account namespaces.
  final _collapsedMembers = <(String?, String)>{};
  String? _activeId;
  double _itemExtent = 84;
  _MessageListProjection? _cachedProjection;
  bool? _groupable;

  _MessageListProjection get _projection => _cachedProjection ??= _project();

  bool _sameRows(List<MailMessageListItem> oldItems) {
    final items = widget.items;
    if (identical(oldItems, items)) return true;
    if (oldItems.length != items.length) return false;
    for (var index = 0; index < items.length; index++) {
      if (!oldItems[index]._sameObservation(items[index])) return false;
    }
    return true;
  }

  bool get _canGroupConversations => _groupable ??= widget.items.any(
    (item) =>
        (item.accountId?.isNotEmpty ?? false) &&
        ((item.conversationId?.isNotEmpty ?? false) ||
            item.messageId != null ||
            item.inReplyTo != null ||
            item.references.isNotEmpty),
  );

  List<MailConversationGroup> _conversationGroups(
    List<MailMessageListItem> items,
  ) => groupMailConversations([
    for (final item in items)
      MailConversationEntry(
        id: item.id,
        // Without an explicit account, refuse to group this row with others.
        accountId: item.accountId?.isNotEmpty == true
            ? item.accountId!
            : '\u0000unscoped:${item.id}',
        messageId: item.messageId,
        inReplyTo: item.inReplyTo,
        conversationId: item.conversationId,
        references: item.references,
      ),
  ]);

  List<MailMessageListItem> get _matching {
    final query = _compiledQuery;
    if (query == null) return const [];
    if (!_unread &&
        !_flagged &&
        query.isEmpty &&
        _sort == MailMessageListSort.providerOrder) {
      return widget.items;
    }
    final rows = <({int index, MailMessageListItem item})>[];
    for (var index = 0; index < widget.items.length; index++) {
      final item = widget.items[index];
      if ((!_unread || item.isRead == false || item.id == _openUnreadId) &&
          (!_flagged || item.isFlagged == true) &&
          (query.isEmpty ||
              query.matches(
                MailHeaderSearchDocument(
                  subject: item.subject,
                  sender: item.sender,
                  to: item.to,
                  cc: item.cc,
                  date: item.date,
                  isRead: item.isRead,
                  isFlagged: item.isFlagged,
                ),
              ))) {
        rows.add((index: index, item: item));
      }
    }
    if (_sort != MailMessageListSort.providerOrder) {
      final compareText =
          widget.compareText ??
          (String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
      rows.sort((a, b) {
        final comparison = switch (_sort) {
          MailMessageListSort.providerOrder => 0,
          MailMessageListSort.newestFirst => _compareDates(
            a.item,
            b.item,
            true,
          ),
          MailMessageListSort.oldestFirst => _compareDates(
            a.item,
            b.item,
            false,
          ),
          MailMessageListSort.senderAscending => compareText(
            a.item.sender,
            b.item.sender,
          ),
          MailMessageListSort.subjectAscending => compareText(
            a.item.subject,
            b.item.subject,
          ),
        };
        return comparison == 0 ? a.index.compareTo(b.index) : comparison;
      });
    }
    return [for (final row in rows) row.item];
  }

  (String?, String) _memberKey(MailMessageListItem item) =>
      (item.accountId, item.id);

  _MessageListProjection _project() {
    final matching = _matching;
    if (!_conversations || !_canGroupConversations) {
      return _MessageListProjection(matching, const {});
    }
    final byId = {for (final item in matching) item.id: item};
    final rows = <MailMessageListItem>[];
    final conversations = <String, _LoadedConversation>{};
    for (final group in _conversationGroups(matching)) {
      final members = [for (final member in group.entries) byId[member.id]!];
      final collapsed = members.any(
        (item) => _collapsedMembers.contains(_memberKey(item)),
      );
      if (members.length > 1) {
        conversations[members.first.id] = _LoadedConversation(
          members,
          collapsed: collapsed,
        );
      }
      rows.addAll(collapsed ? members.take(1) : members);
    }
    return _MessageListProjection(rows, conversations);
  }

  List<MailMessageListItem> get _visible => _projection.rows;

  _LoadedConversation? _conversationFor(String? id) {
    if (id == null) return null;
    for (final conversation in _projection.conversations.values) {
      if (conversation.members.any((item) => item.id == id)) {
        return conversation;
      }
    }
    return null;
  }

  void _reconcileCollapsedMembers() {
    if (_collapsedMembers.isEmpty) return;
    final byId = {for (final item in widget.items) item.id: item};
    final retained = <(String?, String)>{};
    for (final group in _conversationGroups(widget.items)) {
      final keys = [
        for (final entry in group.entries) _memberKey(byId[entry.id]!),
      ];
      if (keys.any(_collapsedMembers.contains)) retained.addAll(keys);
    }
    _collapsedMembers
      ..clear()
      ..addAll(retained);
  }

  void _setConversationCollapsed(
    String headId,
    bool collapsed,
    int generation,
  ) {
    if (!mounted || widget.busy || generation != _interactionGeneration) return;
    final conversation = _projection.conversations[headId];
    if (conversation == null || conversation.collapsed == collapsed) return;
    // Use full loaded membership for state retention, while presentation and
    // actions stay restricted to the filtered members shown by this view.
    final byId = {for (final item in widget.items) item.id: item};
    final visibleKeys = conversation.members.map(_memberKey).toSet();
    final keys = <(String?, String)>{};
    for (final group in _conversationGroups(widget.items)) {
      final members = [
        for (final entry in group.entries) _memberKey(byId[entry.id]!),
      ];
      if (members.any(visibleKeys.contains)) keys.addAll(members);
    }
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      if (collapsed) {
        _collapsedMembers.addAll(keys);
      } else {
        _collapsedMembers.removeAll(keys);
      }
      _activeId = headId;
      _cachedProjection = null;
      _pruneSelection();
      _reconcileCursor();
    });
    _listFocus.requestFocus();
    _revealCursor();
  }

  int _compareDates(
    MailMessageListItem a,
    MailMessageListItem b,
    bool descending,
  ) {
    final left = a.date;
    final right = b.date;
    if (left == null) return right == null ? 0 : 1;
    if (right == null) return -1;
    return descending ? right.compareTo(left) : left.compareTo(right);
  }

  bool get _filtered => _unread || _flagged || _query.text.trim().isNotEmpty;
  bool get _canOpen => !widget.busy || widget.allowOpenWhileBusy;

  bool get _canBulk =>
      widget.onBulkAction != null &&
      widget.supportedBulkActions.isNotEmpty &&
      widget.bulkActionsEnabled &&
      !widget.busy;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleAutoLoad());
  }

  void _onScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter > _itemExtent * 3) {
      _autoLoadSent = false;
      return;
    }
    _scheduleAutoLoad();
  }

  bool get _canAutoLoad =>
      mounted &&
      widget.autoLoadMore &&
      !_autoLoadSent &&
      _pendingFolderScroll == null &&
      widget.hasMore &&
      widget.onLoadMore != null &&
      !widget.busy &&
      !_filtered &&
      !_conversations &&
      _scroll.hasClients &&
      _scroll.position.extentAfter <= _itemExtent * 3 &&
      widget.items.isNotEmpty;

  void _scheduleAutoLoad() {
    if (_autoLoadScheduled || !_canAutoLoad) return;
    _autoLoadScheduled = true;
    final scope = widget.scopeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoLoadScheduled = false;
      if (!_canAutoLoad || widget.scopeId != scope) return;
      _autoLoadSent = true;
      widget.onLoadMore!.call();
    });
  }

  @override
  void didUpdateWidget(MailMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scopeId != widget.scopeId ||
        !oldWidget.hasMore && widget.hasMore) {
      _autoLoadSent = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleAutoLoad());
    }
    // A host rebuild can replace a provider/session or header observations.
    // Keep compatible checked rows, but never reuse its old pointer/menu work.
    _interactionGeneration++;
    _resetRangeSelection();
    if (oldWidget.selectionScopeId != widget.selectionScopeId ||
        oldWidget.scopeId != widget.scopeId ||
        widget.onBulkAction == null ||
        widget.supportedBulkActions.isEmpty ||
        !widget.bulkActionsEnabled) {
      _checkedIds.clear();
    }
    final scopeChanged = oldWidget.scopeId != widget.scopeId;
    if (!widget.rememberFolderScroll) {
      _folderScroll.clear();
      _pendingFolderScroll = null;
    } else if (scopeChanged && oldWidget.rememberFolderScroll) {
      _rememberScroll(oldWidget.scopeId);
    }
    final selected = widget.selectedId;
    final openUnreadId =
        _unread &&
            !scopeChanged &&
            (_cachedProjection?.indices.containsKey(selected) ?? false)
        ? selected
        : null;
    final rowsChanged =
        scopeChanged ||
        openUnreadId != _openUnreadId ||
        !_sameRows(oldWidget.items);
    _openUnreadId = openUnreadId;
    final refreshAnchor =
        widget.rememberFolderScroll &&
            !scopeChanged &&
            rowsChanged &&
            !_listFocus.hasFocus
        ? _captureFolderScroll()
        : null;
    if (rowsChanged) {
      _cachedProjection = null;
      _groupable = null;
    }
    if (scopeChanged) {
      _query.clear();
      _compileQuery();
      _unread = false;
      _flagged = false;
      _conversations = false;
      _collapsedMembers.clear();
      _sort = MailMessageListSort.providerOrder;
      _activeId = null;
      _listFocus.unfocus();
      _pendingFolderScroll = _folderScroll.remove(widget.scopeId);
    } else {
      if (rowsChanged) {
        _reconcileCollapsedMembers();
        _pruneSelection();
      }
      _reconcileCursor();
      if (rowsChanged && _listFocus.hasFocus) _revealCursor();
      if (refreshAnchor != null) {
        final newIndex = _projection.indices[refreshAnchor.rowId];
        if (newIndex != null && newIndex != refreshAnchor.index) {
          _pendingFolderScroll = refreshAnchor;
        }
      }
    }
    if (scopeChanged || _pendingFolderScroll != null) {
      final scope = widget.scopeId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.scopeId != scope) return;
        if (scopeChanged && _headerScroll.hasClients) _headerScroll.jumpTo(0);
        _restoreFolderScroll(reset: scopeChanged);
      });
    }
  }

  void _rememberScroll(String? scope) {
    if (scope == null) return;
    final anchor = _captureFolderScroll();
    if (anchor == null) return;
    _folderScroll.remove(scope);
    _folderScroll[scope] = anchor;
    if (_folderScroll.length > _rememberedFolderLimit) {
      _folderScroll.remove(_folderScroll.keys.first);
    }
  }

  _FolderScrollAnchor? _captureFolderScroll() {
    final rows = _cachedProjection?.rows;
    if (rows == null ||
        rows.isEmpty ||
        !_scroll.hasClients ||
        _scroll.offset <= 0 ||
        _pendingFolderScroll != null ||
        _filtered ||
        _conversations ||
        _sort != MailMessageListSort.providerOrder) {
      return null;
    }
    final rowOffset = _scroll.offset / _itemExtent;
    final index = rowOffset.floor().clamp(0, rows.length - 1);
    return (
      rowId: rows[index].id,
      index: index,
      fraction: rowOffset - rowOffset.floor(),
    );
  }

  void _restoreFolderScroll({required bool reset}) {
    final anchor = _pendingFolderScroll;
    final index = anchor == null ? null : _projection.indices[anchor.rowId];
    // An opening folder can have no rows or only an initial cached page.
    final ready = anchor != null && (!widget.busy || index != null);
    if (ready) _pendingFolderScroll = null;
    if ((!ready && !reset) || !_scroll.hasClients) return;
    final position = _scroll.position;
    final offset = ready
        ? ((index ?? anchor.index) + anchor.fraction) * _itemExtent
        : 0.0;
    final target = offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (position.pixels != target) _scroll.jumpTo(target);
    if (ready) {
      final rows = _projection.rows;
      if (!_listFocus.hasFocus && rows.isNotEmpty) {
        final firstVisible = (target / _itemExtent).floor();
        _activeId = rows[firstVisible.clamp(0, rows.length - 1)].id;
      }
      _scheduleAutoLoad();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _listFocus.dispose();
    _headerScroll.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _reconcileCursor() {
    final projection = _projection;
    if (projection.indices.containsKey(_activeId)) return;
    final head = _conversationFor(_activeId)?.members.first.id;
    if (projection.indices.containsKey(head)) {
      _activeId = head;
      return;
    }
    _activeId = projection.indices.containsKey(widget.selectedId)
        ? widget.selectedId
        : projection.rows.firstOrNull?.id;
  }

  void _resetScroll() {
    _pendingFolderScroll = null;
    final scope = widget.scopeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.scopeId != scope) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _filterChanged(VoidCallback update) {
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      update();
      _cachedProjection = null;
      _pruneSelection();
      _reconcileCursor();
    });
    _resetScroll();
  }

  void _compileQuery() {
    try {
      final normalize = widget.normalizeSearch;
      _compiledQuery = normalize == null
          ? MailHeaderSearchQuery.parse(_query.text)
          : MailHeaderSearchQuery.parse(_query.text, normalize: normalize);
      _queryError = null;
    } on MailHeaderSearchException catch (error) {
      _compiledQuery = null;
      _queryError = error;
    }
  }

  String _sortLabel(MailMessageListSort sort) => switch (sort) {
    MailMessageListSort.providerOrder => widget.strings.providerOrder,
    MailMessageListSort.newestFirst => widget.strings.newestFirst,
    MailMessageListSort.oldestFirst => widget.strings.oldestFirst,
    MailMessageListSort.senderAscending => widget.strings.senderAscending,
    MailMessageListSort.subjectAscending => widget.strings.subjectAscending,
  };

  void _sortChanged(MailMessageListSort value) {
    _pendingFolderScroll = null;
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      _sort = value;
      _cachedProjection = null;
      _pruneSelection();
      _reconcileCursor();
    });
    if (_listFocus.hasFocus) {
      _revealCursor();
    } else {
      _resetScroll();
    }
  }

  void _pruneSelection() {
    if (_checkedIds.isEmpty) return;
    final indices = _projection.indices;
    _checkedIds.removeWhere((id) => !indices.containsKey(id));
  }

  bool _acceptBulkCallback(int generation) =>
      mounted && _canBulk && generation == _interactionGeneration;

  void _resetRangeSelection({String? anchorId}) {
    _selectionAnchorId = anchorId;
    _rangeBaseIds = null;
  }

  bool get _onlyShiftPressed =>
      HardwareKeyboard.instance.isShiftPressed &&
      !HardwareKeyboard.instance.isControlPressed &&
      !HardwareKeyboard.instance.isMetaPressed &&
      !HardwareKeyboard.instance.isAltPressed;

  void _extendSelectionTo(String id, int generation) {
    if (!_acceptBulkCallback(generation)) return;
    final visible = _visible;
    final target = _projection.indices[id] ?? -1;
    if (target < 0) return;
    var anchor = _projection.indices[_selectionAnchorId] ?? -1;
    if (anchor < 0) {
      anchor = _projection.indices[_activeId] ?? -1;
    }
    if (anchor < 0) anchor = target;
    final start = math.min(anchor, target);
    final end = math.max(anchor, target);
    final visibleIds = _projection.indices.keys;
    setState(() {
      _interactionGeneration++;
      _selectionAnchorId = visible[anchor].id;
      // Only this gesture's additions are removed when the range contracts.
      // Explicit checks made before it remain selected.
      _rangeBaseIds ??= Set<String>.of(_checkedIds);
      _rangeBaseIds!.retainAll(visibleIds);
      _checkedIds
        ..clear()
        ..addAll(_rangeBaseIds!)
        ..addAll(visible.sublist(start, end + 1).map((item) => item.id));
      _activeId = id;
    });
    _listFocus.requestFocus();
    _revealCursor();
  }

  void _checkFromPointer(String id, bool checked, int generation) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (_onlyShiftPressed) _extendSelectionTo(id, generation);
      return;
    }
    _checkRow(id, checked, generation);
  }

  void _activateRow(String id, int generation) {
    if (widget.onBulkAction != null &&
        HardwareKeyboard.instance.isShiftPressed) {
      if (_onlyShiftPressed) _extendSelectionTo(id, generation);
      return;
    }
    _open(id, interactionGeneration: generation);
  }

  void _checkRow(String id, bool checked, int generation) {
    if (!_acceptBulkCallback(generation) ||
        !_projection.indices.containsKey(id)) {
      return;
    }
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection(anchorId: id);
      if (checked) {
        _checkedIds.add(id);
      } else {
        _checkedIds.remove(id);
      }
      _activeId = id;
    });
    _listFocus.requestFocus();
  }

  void _selectShown(int generation) {
    if (!_acceptBulkCallback(generation)) return;
    final visible = _visible;
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      _checkedIds
        ..clear()
        ..addAll(visible.map((item) => item.id));
      _reconcileCursor();
    });
    _listFocus.requestFocus();
  }

  void _clearSelection(int generation) {
    if (!_acceptBulkCallback(generation)) return;
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      _checkedIds.clear();
    });
  }

  String _bulkLabel(MailBulkFlagAction action) => switch (action) {
    MailBulkFlagAction.markRead => widget.strings.markRead,
    MailBulkFlagAction.markUnread => widget.strings.markUnread,
    MailBulkFlagAction.flag => widget.strings.flag,
    MailBulkFlagAction.unflag => widget.strings.unflag,
    MailBulkFlagAction.move => widget.strings.move,
    MailBulkFlagAction.delete => widget.strings.delete,
    MailBulkFlagAction.archive => widget.strings.archive,
  };

  void _runBulk(_BulkChoice choice) {
    if (!_acceptBulkCallback(choice.generation) ||
        !widget.supportedBulkActions.contains(choice.action) ||
        choice.ids.isEmpty) {
      return;
    }
    final current = [
      for (final row in _visible)
        if (_checkedIds.contains(row.id)) row.id,
    ];
    if (current.length != choice.ids.length) return;
    for (var i = 0; i < current.length; i++) {
      if (current[i] != choice.ids[i]) return;
    }
    final callback = widget.onBulkAction!;
    setState(() {
      _interactionGeneration++;
      _resetRangeSelection();
      _checkedIds.clear();
    });
    callback(choice.action, choice.ids);
  }

  void _showSearchHelp() => _showHelp(
    widget.strings.searchHelpTitle,
    widget.strings.searchHelpText,
    searchExamples: true,
  );

  void _showSelectionHelp() => _showHelp(
    widget.strings.selectionHelpTitle,
    widget.strings.selectionHelpText,
  );

  void _showHelp(String title, String content, {bool searchExamples = false}) {
    final strings = widget.strings;
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    showDialog<void>(
      context: context,
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: Directionality(
          textDirection: direction,
          child: AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final line in content.split('\n'))
                    Text(
                      line.isEmpty ? ' ' : line,
                      textDirection:
                          searchExamples && _searchExampleLine.hasMatch(line)
                          ? TextDirection.ltr
                          : null,
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(strings.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _revealCursor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final index = _projection.indices[_activeId] ?? -1;
      if (index < 0) return;
      final position = _scroll.position;
      final top = index * _itemExtent;
      final bottom = top + _itemExtent;
      final desired = top < position.pixels
          ? top
          : bottom > position.pixels + position.viewportDimension
          ? bottom - position.viewportDimension
          : position.pixels;
      _scroll.jumpTo(
        desired
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
    });
  }

  void _open(String id, {int? interactionGeneration}) {
    if (!mounted ||
        interactionGeneration != null &&
            interactionGeneration != _interactionGeneration ||
        !_canOpen ||
        !_projection.indices.containsKey(id)) {
      return;
    }
    setState(() {
      _resetRangeSelection(anchorId: id);
      _activeId = id;
    });
    _listFocus.requestFocus();
    widget.onOpen(id);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final selectAll =
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed) &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isShiftPressed &&
        key == LogicalKeyboardKey.keyA;
    if (selectAll && widget.onBulkAction != null) {
      if (event is KeyDownEvent) _selectShown(_interactionGeneration);
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (widget.onBulkAction == null) return KeyEventResult.ignored;
      if (key == LogicalKeyboardKey.space) {
        if (event is KeyDownEvent) {
          if (_activeId case final id?) {
            _extendSelectionTo(id, _interactionGeneration);
          }
        }
        return KeyEventResult.handled;
      }
      if (!_isCursorKey(key)) return KeyEventResult.ignored;
      if (_canBulk) _moveCursor(key, extend: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final conversation = _conversationFor(_activeId);
      if (conversation == null) return KeyEventResult.ignored;
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final collapse =
          key ==
          (rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
      if (event is KeyDownEvent) {
        _setConversationCollapsed(
          conversation.members.first.id,
          collapse,
          _interactionGeneration,
        );
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape &&
        widget.onBulkAction != null &&
        _checkedIds.isNotEmpty) {
      if (event is KeyDownEvent) _clearSelection(_interactionGeneration);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space && widget.onBulkAction != null) {
      if (event is KeyDownEvent) {
        if (_activeId case final id?) {
          _checkRow(id, !_checkedIds.contains(id), _interactionGeneration);
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        if (_activeId case final id?) _open(id);
      }
      return KeyEventResult.handled;
    }
    if (!_isCursorKey(key)) return KeyEventResult.ignored;
    _moveCursor(key);
    return KeyEventResult.handled;
  }

  bool _isCursorKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.home ||
      key == LogicalKeyboardKey.end;

  void _moveCursor(LogicalKeyboardKey key, {bool extend = false}) {
    final visible = _visible;
    if (visible.isEmpty) return;
    final current = _projection.indices[_activeId] ?? -1;
    final index = switch (key) {
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => visible.length - 1,
      LogicalKeyboardKey.arrowUp => math.max(0, current - 1),
      _ => math.min(visible.length - 1, current + 1),
    };
    final id = visible[index].id;
    if (extend) {
      _extendSelectionTo(id, _interactionGeneration);
    } else {
      setState(() {
        _resetRangeSelection(anchorId: id);
        _activeId = id;
      });
      _revealCursor();
    }
  }

  @override
  Widget build(BuildContext context) {
    final projection = _projection;
    final visible = projection.rows;
    final notAllLoaded = widget.hasMore || widget.limitNotice != null;
    final strings = widget.strings;
    final total = widget.folderTotal;
    final scaler = MediaQuery.textScalerOf(context);
    final generation = _interactionGeneration;
    final direction = Directionality.of(context);
    final bulkControls = widget.onBulkAction == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: strings.selectShown,
                child: TextButton.icon(
                  key: const ValueKey('mail-list-select-shown'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: _canBulk && visible.isNotEmpty
                      ? () => _selectShown(generation)
                      : null,
                  icon: const Icon(Icons.select_all, size: 18),
                  label: Text(strings.selectShort),
                ),
              ),
              IconButton(
                key: const ValueKey('mail-list-clear-selection'),
                tooltip: strings.clearSelection,
                visualDensity: VisualDensity.compact,
                onPressed: _canBulk && _checkedIds.isNotEmpty
                    ? () => _clearSelection(generation)
                    : null,
                icon: const Icon(Icons.deselect, size: 18),
              ),
              IconButton(
                key: const ValueKey('mail-list-selection-help'),
                tooltip: strings.selectionHelp,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: _showSelectionHelp,
                icon: const Icon(Icons.keyboard_outlined, size: 18),
              ),
              PopupMenuButton<_BulkChoice>(
                key: const ValueKey('mail-list-bulk-actions'),
                tooltip: strings.bulkActions,
                enabled: _canBulk && _checkedIds.isNotEmpty,
                onSelected: _runBulk,
                itemBuilder: (context) {
                  if (!_acceptBulkCallback(generation)) return [];
                  final ids = List<String>.unmodifiable([
                    for (final row in _visible)
                      if (_checkedIds.contains(row.id)) row.id,
                  ]);
                  final menuGeneration = _interactionGeneration;
                  return [
                    for (final action in MailBulkFlagAction.values.where(
                      widget.supportedBulkActions.contains,
                    ))
                      PopupMenuItem(
                        key: ValueKey('mail-list-bulk-${action.name}'),
                        value: _BulkChoice(action, ids, menuGeneration),
                        child: Directionality(
                          textDirection: direction,
                          child: Text(_bulkLabel(action), textScaler: scaler),
                        ),
                      ),
                  ];
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.checklist,
                    size: 20,
                    color: _canBulk && _checkedIds.isNotEmpty
                        ? null
                        : Theme.of(context).disabledColor,
                  ),
                ),
              ),
            ],
          );
    _itemExtent = math.max(
      84.0,
      scaler.scale(14) * 1.3 +
          scaler.scale(12) * 1.3 +
          scaler.scale(11) * 1.3 +
          24,
    );
    if (projection.conversations.isNotEmpty) {
      _itemExtent += scaler.scale(11) * 1.3 + 6;
    }
    final savedSearch = widget.onSearchSaved;
    final folderSearch = widget.onSearchFolder ?? savedSearch;
    final folderSearchLabel = widget.onSearchFolder == null
        ? widget.searchSavedLabel
        : widget.searchFolderLabel;
    final searchText = _query.text.trim();
    final canSearchFolder = folderSearch != null && searchText.isNotEmpty;
    final showSavedSearch =
        widget.onSearchFolder != null &&
        savedSearch != null &&
        searchText.isNotEmpty;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('mail-list-search'),
                  controller: _query,
                  onChanged: (_) => _filterChanged(_compileQuery),
                  textInputAction: folderSearch == null
                      ? null
                      : TextInputAction.search,
                  onSubmitted: folderSearch == null
                      ? null
                      : (value) {
                          final query = value.trim();
                          if (query.isNotEmpty) folderSearch(query);
                        },
                  style: Theme.of(context).textTheme.bodyMedium,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    prefixIcon: canSearchFolder
                        ? IconButton(
                            tooltip: folderSearchLabel,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => folderSearch(searchText),
                            icon: const Icon(Icons.manage_search, size: 18),
                          )
                        : const Icon(Icons.search, size: 18),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    hintText: strings.searchLoaded,
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            key: const ValueKey('mail-list-clear-search'),
                            tooltip: strings.clearSearch,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () => _filterChanged(() {
                              _query.clear();
                              _compileQuery();
                            }),
                          ),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('mail-list-filters'),
                tooltip: strings.filter,
                visualDensity: VisualDensity.compact,
                isSelected:
                    _filtersOpen || _unread || _flagged || _conversations,
                icon: const Icon(Icons.filter_alt_outlined, size: 18),
                selectedIcon: const Icon(Icons.filter_alt, size: 18),
                onPressed: () => setState(() => _filtersOpen = !_filtersOpen),
              ),
              if (showSavedSearch)
                IconButton(
                  key: const ValueKey('mail-list-search-saved'),
                  tooltip: widget.searchSavedLabel,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.offline_bolt_outlined, size: 18),
                  onPressed: () => savedSearch(searchText),
                ),
              IconButton(
                key: const ValueKey('mail-list-search-help'),
                tooltip: strings.searchHelp,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.help_outline, size: 18),
                onPressed: _showSearchHelp,
              ),
            ],
          ),
        ),
        if (_queryError case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                strings.searchError(error.code),
                key: const ValueKey('mail-list-search-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        if (_filtersOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                Tooltip(
                  message: strings.unread,
                  child: FilterChip(
                    key: const ValueKey('mail-list-unread'),
                    label: const Icon(
                      Icons.mark_email_unread_outlined,
                      size: 18,
                    ),
                    tooltip: strings.unread,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    labelPadding: EdgeInsets.zero,
                    padding: const EdgeInsets.all(6),
                    selected: _unread,
                    onSelected: (value) => _filterChanged(() {
                      _unread = value;
                      _openUnreadId = null;
                    }),
                  ),
                ),
                Tooltip(
                  message: strings.flagged,
                  child: FilterChip(
                    key: const ValueKey('mail-list-flagged'),
                    label: const Icon(Icons.outlined_flag, size: 18),
                    tooltip: strings.flagged,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    labelPadding: EdgeInsets.zero,
                    padding: const EdgeInsets.all(6),
                    selected: _flagged,
                    onSelected: (value) =>
                        _filterChanged(() => _flagged = value),
                  ),
                ),
                if (_canGroupConversations)
                  Tooltip(
                    message: strings.groupConversations,
                    child: FilterChip(
                      key: const ValueKey('mail-list-conversations'),
                      label: const Icon(Icons.forum_outlined, size: 18),
                      tooltip: strings.groupConversations,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      labelPadding: EdgeInsets.zero,
                      padding: const EdgeInsets.all(6),
                      selected: _conversations,
                      onSelected: (value) =>
                          _filterChanged(() => _conversations = value),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: FittedBox(
            key: const ValueKey('mail-list-controls'),
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: strings.loadedScope,
                  child: KeyedSubtree(
                    key: notAllLoaded || visible.length != widget.items.length
                        ? const ValueKey('mail-list-scope')
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: strings.selectedCount(_checkedIds.length),
                          child: Text(
                            compactMailCount(_checkedIds.length),
                            key: const ValueKey('mail-list-selected-count'),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                        Text(
                          ' / ',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        Tooltip(
                          message: strings.count(
                            visible.length,
                            widget.items.length,
                          ),
                          child: Text(
                            compactMailCount(visible.length),
                            key: const ValueKey('mail-list-shown-count'),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                        Text(
                          ' / ',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        Tooltip(
                          message: total == null
                              ? strings.count(
                                  visible.length,
                                  widget.items.length,
                                )
                              : '${strings.count(visible.length, widget.items.length)} · '
                                    '${strings.folderTotal(total)}',
                          child: Text(
                            compactMailCount(total ?? widget.items.length),
                            key: const ValueKey('mail-list-loaded-count'),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<MailMessageListSort>(
                  key: const ValueKey('mail-list-sort'),
                  tooltip: strings.sort,
                  initialValue: _sort,
                  onSelected: _sortChanged,
                  itemBuilder: (context) => [
                    for (final sort in MailMessageListSort.values)
                      PopupMenuItem(
                        key: ValueKey('mail-list-sort-${sort.name}'),
                        value: sort,
                        child: Text(_sortLabel(sort), textScaler: scaler),
                      ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.sort, size: 20),
                  ),
                ),
                ?bulkControls,
              ],
            ),
          ),
        ),
        if (widget.onCancelBulk case final cancel?)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              key: const ValueKey('mail-list-stop-bulk'),
              tooltip: strings.stopBulk,
              visualDensity: VisualDensity.compact,
              onPressed: cancel,
              icon: const Icon(Icons.stop_circle_outlined, size: 20),
            ),
          ),
        if (widget.bulkStatus case final status?)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: status,
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Long translations and errors can outgrow a compact dialog.
                // Keep every control reachable without consuming the row area.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.min(
                      constraints.maxHeight * 0.65,
                      math.max(
                        constraints.maxHeight * 0.5,
                        constraints.maxHeight - _itemExtent,
                      ),
                    ),
                  ),
                  child: Scrollbar(
                    controller: _headerScroll,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      key: const ValueKey('mail-list-header-scroll'),
                      controller: _headerScroll,
                      primary: false,
                      child: header,
                    ),
                  ),
                ),
                Expanded(
                  child: Focus(
                    key: const ValueKey('mail-list-focus'),
                    focusNode: _listFocus,
                    onKeyEvent: _onKey,
                    onFocusChange: (focused) {
                      if (!mounted) return;
                      setState(() {
                        if (focused) _reconcileCursor();
                      });
                      if (focused) _revealCursor();
                    },
                    child: visible.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.busy && widget.items.isEmpty
                                        ? strings.loading
                                        : _filtered
                                        ? strings.noMatches
                                        : strings.noMessages,
                                    textAlign: TextAlign.center,
                                  ),
                                  if (canSearchFolder &&
                                      folderSearchLabel != null)
                                    TextButton(
                                      onPressed: () => folderSearch(searchText),
                                      child: Text(folderSearchLabel),
                                    ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            key: const ValueKey('mail-list-rows'),
                            controller: _scroll,
                            itemExtent: _itemExtent,
                            itemCount: visible.length,
                            findChildIndexCallback: (key) =>
                                key is ValueKey<String>
                                ? projection.indices[key.value]
                                : null,
                            itemBuilder: (context, index) => _row(
                              visible[index],
                              conversation:
                                  projection.conversations[visible[index].id],
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.limitNotice case final notice?)
          Padding(
            padding: const EdgeInsets.all(10),
            child: Text(notice, style: Theme.of(context).textTheme.bodySmall),
          ),
        if (widget.fetchStatus case final activity?)
          ValueListenableBuilder<MailMessageFetchStatus?>(
            valueListenable: activity,
            child: widget.idleFooter,
            builder: (context, fetch, child) => _footer(context, fetch, child),
          )
        else
          _footer(context, null, widget.idleFooter),
      ],
    );
  }

  Widget _footer(
    BuildContext context,
    MailMessageFetchStatus? fetch,
    Widget? idle,
  ) {
    if (idle == null) return _fetchFooter(context, fetch);
    return Column(
      children: [
        if (fetch != null) _fetchFooter(context, fetch),
        Row(
          key: const ValueKey('mail-list-idle-footer'),
          children: [
            Expanded(child: idle),
            if (fetch == null && widget.hasMore)
              Flexible(child: _fetchFooter(context, null)),
          ],
        ),
      ],
    );
  }

  Widget _fetchFooter(BuildContext context, MailMessageFetchStatus? fetch) {
    final strings = widget.strings;
    if (fetch == null) {
      if (!widget.hasMore) {
        return const SizedBox.shrink();
      }
      return Center(
        child: TextButton.icon(
          key: widget.loadMoreKey ?? const ValueKey('mail-list-load-more'),
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: widget.busy || widget.onLoadMore == null
              ? null
              : () {
                  _autoLoadSent = true;
                  widget.onLoadMore!.call();
                },
          icon: const Icon(Icons.expand_more, size: 15),
          label: Text(
            strings.loadMore,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    final (:stage, :loaded, :total) = fetch;
    final action = switch (stage) {
      MailMessageFetchStage.checkingInbox => strings.checkingInbox,
      MailMessageFetchStage.openingFolder => strings.loading,
      MailMessageFetchStage.olderHeaders => strings.fetchingOlder,
    };
    String? counts({required bool compact}) {
      if (loaded == null) return null;
      final format = compact ? compactMailCount : (int value) => '$value';
      return '${format(loaded)}${total == null ? '' : '/${format(total)}'}';
    }

    final exact = counts(compact: false);
    final label = exact == null ? action : '$action: $exact';
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          label: label,
          liveRegion: true,
          excludeSemantics: true,
          child: Row(
            key: const ValueKey('mail-list-fetch-status'),
            children: [
              SizedBox.square(
                dimension: 11,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  value: loaded != null && total != null && total > 0
                      ? (loaded / total).clamp(0.0, 1.0)
                      : null,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final painter = TextPainter(
                      text: TextSpan(text: label, style: style),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                    )..layout();
                    final fits = painter.width <= constraints.maxWidth;
                    painter.dispose();
                    if (fits || exact == null) {
                      return Text(
                        label,
                        key: const ValueKey('mail-list-fetch-text'),
                        style: style,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: Text(
                            action,
                            style: style,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            counts(compact: true)!,
                            key: const ValueKey('mail-list-fetch-text'),
                            style: style,
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _rowMetadata(MailMessageListItem item) {
    final parts = <String>[
      ?item.dateLabel,
      if (item.tags.isNotEmpty)
        '🏷 ${item.tags.take(3).join(', ')}'
            '${item.tags.length > 3 ? ' +${item.tags.length - 3}' : ''}',
    ];
    return parts.isEmpty ? null : parts.join('  ·  ');
  }

  Widget _row(MailMessageListItem item, {_LoadedConversation? conversation}) {
    final generation = _interactionGeneration;
    final colors = Theme.of(context).colorScheme;
    final active = _listFocus.hasFocus && item.id == _activeId;
    final selected = item.id == widget.selectedId;
    return Semantics(
      key: ValueKey(item.id),
      button: true,
      selected: selected,
      focused: active,
      enabled: _canOpen,
      child: Material(
        color: selected
            ? colors.secondaryContainer
            : active
            ? colors.surfaceContainerHighest
            : Colors.transparent,
        child: InkWell(
          canRequestFocus: false,
          onTap: _canOpen ? () => _activateRow(item.id, generation) : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                color: active ? colors.primary : Colors.transparent,
                width: 2,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  if (widget.onBulkAction != null)
                    ExcludeFocus(
                      child: Checkbox(
                        key: ValueKey('mail-list-check-${item.id}'),
                        value: _checkedIds.contains(item.id),
                        semanticLabel:
                            '${widget.strings.selectMessage}: ${item.subject}, '
                            '${item.sender}',
                        onChanged: _canBulk
                            ? (value) => _checkFromPointer(
                                item.id,
                                value ?? false,
                                generation,
                              )
                            : null,
                      ),
                    ),
                  if (conversation != null)
                    _conversationDisclosure(item, conversation, generation),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          item.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.3,
                            fontWeight: item.isRead == false
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        Text(
                          item.sender,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, height: 1.3),
                        ),
                        if (_rowMetadata(item) case final metadata?)
                          Text(
                            metadata,
                            key: ValueKey('mail-list-meta-${item.id}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, height: 1.3),
                          ),
                        if (conversation != null) ...[
                          const SizedBox(height: 4),
                          _conversationSummary(item, conversation),
                        ],
                      ],
                    ),
                  ),
                  if (item.isRead == false)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 6),
                      child: Icon(
                        Icons.circle,
                        size: 8,
                        semanticLabel: widget.strings.unread,
                      ),
                    ),
                  if (item.isFlagged == true)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 6),
                      child: Icon(
                        Icons.flag,
                        size: 18,
                        semanticLabel: widget.strings.flagged,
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

  Widget _conversationDisclosure(
    MailMessageListItem head,
    _LoadedConversation conversation,
    int generation,
  ) {
    final strings = widget.strings;
    final action = conversation.collapsed
        ? strings.expandConversation
        : strings.collapseConversation;
    void toggle() =>
        _setConversationCollapsed(head.id, !conversation.collapsed, generation);
    return Semantics(
      key: ValueKey('mail-list-conversation-toggle-${head.id}'),
      button: true,
      enabled: !widget.busy,
      expanded: !conversation.collapsed,
      label:
          '$action: ${strings.conversationCount(conversation.members.length)}',
      onTap: widget.busy ? null : toggle,
      onExpand: !widget.busy && conversation.collapsed ? toggle : null,
      onCollapse: !widget.busy && !conversation.collapsed ? toggle : null,
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: IconButton(
            tooltip: action,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            icon: Icon(
              conversation.collapsed ? Icons.chevron_right : Icons.expand_more,
              size: 20,
            ),
            onPressed: widget.busy ? null : toggle,
          ),
        ),
      ),
    );
  }

  Widget _conversationSummary(
    MailMessageListItem head,
    _LoadedConversation conversation,
  ) {
    final strings = widget.strings;
    final summary = strings.conversationSummary(
      conversation.members.length,
      conversation.unread,
      conversation.flagged,
    );
    return Row(
      children: [
        Expanded(
          child: Tooltip(
            message: strings.conversationCount(conversation.members.length),
            child: Text(
              summary,
              key: ValueKey('mail-list-conversation-summary-${head.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, height: 1.3),
            ),
          ),
        ),
        if (conversation.unknownRead > 0 || conversation.unknownFlagged > 0)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: Tooltip(
              message: strings.conversationUnknown(
                conversation.unknownRead,
                conversation.unknownFlagged,
              ),
              child: const Icon(Icons.help_outline, size: 14),
            ),
          ),
      ],
    );
  }
}

final class _MessageListProjection {
  _MessageListProjection(this.rows, this.conversations);

  final List<MailMessageListItem> rows;
  late final indices = {
    for (var index = 0; index < rows.length; index++) rows[index].id: index,
  };
  final Map<String, _LoadedConversation> conversations;
}

final class _LoadedConversation {
  const _LoadedConversation(this.members, {required this.collapsed});

  final List<MailMessageListItem> members;
  final bool collapsed;
  int get unread => members.where((item) => item.isRead == false).length;
  int get flagged => members.where((item) => item.isFlagged == true).length;
  int get unknownRead => members.where((item) => item.isRead == null).length;
  int get unknownFlagged =>
      members.where((item) => item.isFlagged == null).length;
}

final class _BulkChoice {
  const _BulkChoice(this.action, this.ids, this.generation);

  final MailBulkFlagAction action;
  final List<String> ids;
  final int generation;
}

/// Keep mailbox chrome readable while its tooltips expose the exact count.
String compactMailCount(int count) {
  if (count < 1000) return '$count';
  final (divisor, suffix) = switch (count) {
    >= 1000000000 => (1000000000, 'B'),
    >= 1000000 => (1000000, 'M'),
    _ => (1000, 'k'),
  };
  final tenths = count * 10 ~/ divisor;
  return tenths % 10 == 0
      ? '${tenths ~/ 10}$suffix'
      : '${tenths ~/ 10}.${tenths % 10}$suffix';
}
