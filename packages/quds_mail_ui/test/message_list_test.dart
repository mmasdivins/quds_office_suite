import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

String _count(int shown, int loaded) => '$shown shown · $loaded loaded';

const _strings = MailMessageListStrings(
  searchLoaded: 'Search loaded messages',
  unread: 'Unread',
  flagged: 'Flagged',
  noMessages: 'No messages loaded',
  noMatches: 'No loaded messages match',
  loadMore: 'Load more messages',
  loading: 'Loading messages',
  loadedScope: 'Search and filters apply to loaded messages.',
  count: _count,
);

const _items = [
  MailMessageListItem(
    id: 'one',
    subject: 'Alpha planning',
    sender: 'alice@example.test',
    to: 'Planning Team <team@example.test>',
    cc: 'review@example.test',
    dateLabel: '20 November',
    isRead: false,
    isFlagged: true,
  ),
  MailMessageListItem(
    id: 'two',
    subject: 'Beta planning',
    sender: 'bob@example.test',
    to: 'other@example.test',
    isRead: true,
    isFlagged: true,
  ),
  MailMessageListItem(
    id: 'three',
    subject: 'Gamma update',
    sender: 'alice@example.test',
    isRead: false,
    isFlagged: false,
  ),
  MailMessageListItem(
    id: 'unknown',
    subject: 'Unobserved flags',
    sender: 'unknown@example.test',
  ),
];

Widget _app(
  Widget child, {
  double width = 360,
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  ),
);

MailMessageList _list({
  List<MailMessageListItem> items = _items,
  MailMessageListStrings strings = _strings,
  void Function(String)? onOpen,
  String? selectedId,
  String scopeId = 'account-a/inbox',
  bool rememberFolderScroll = false,
  bool autoLoadMore = false,
  bool busy = false,
  bool hasMore = false,
  VoidCallback? onLoadMore,
  String? limitNotice,
  Key? loadMoreKey,
}) => MailMessageList(
  items: items,
  strings: strings,
  onOpen: onOpen ?? (_) {},
  selectedId: selectedId,
  scopeId: scopeId,
  rememberFolderScroll: rememberFolderScroll,
  autoLoadMore: autoLoadMore,
  busy: busy,
  hasMore: hasMore,
  onLoadMore: onLoadMore,
  limitNotice: limitNotice,
  loadMoreKey: loadMoreKey,
);

Future<void> _focusList(WidgetTester tester) async {
  tester
      .widget<Focus>(find.byKey(const ValueKey('mail-list-focus')))
      .focusNode!
      .requestFocus();
  await tester.pump();
}

Future<void> _showFilters(WidgetTester tester) async {
  if (find.byKey(const ValueKey('mail-list-unread')).evaluate().isNotEmpty) {
    return;
  }
  await tester.tap(find.byKey(const ValueKey('mail-list-filters')));
  await tester.pump();
}

void _expectStats(
  WidgetTester tester, {
  int? selected,
  int? shown,
  int? loaded,
}) {
  if (selected != null) {
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('mail-list-selected-count')))
          .data,
      '$selected',
    );
  }
  if (shown != null) {
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('mail-list-shown-count')))
          .data,
      '$shown',
    );
  }
  if (loaded != null) {
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('mail-list-loaded-count')))
          .data,
      '$loaded',
    );
  }
}

Finder _row(String id) => find.byKey(ValueKey(id));

Future<void> _sortBy(WidgetTester tester, MailMessageListSort sort) async {
  await tester.tap(find.byKey(const ValueKey('mail-list-sort')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('mail-list-sort-${sort.name}')));
  await tester.pumpAndSettle();
}

List<String> _rowOrder(WidgetTester tester, List<String> ids) => [...ids]
  ..sort(
    (a, b) =>
        tester.getTopLeft(_row(a)).dy.compareTo(tester.getTopLeft(_row(b)).dy),
  );

String _localizedSearchError(MailHeaderSearchError error) =>
    'Localized error: ${error.name}';

String _compactGermanError(MailHeaderSearchError _) =>
    'Vervollständigen Sie jeden AND-, OR- oder NOT-Ausdruck und schließen '
    'Sie alle Klammern. Verwenden Sie höchstens 32 ausdrückliche Operatoren.';

String _compactArabicError(MailHeaderSearchError _) =>
    'أكمل كل تعبير AND أو OR أو NOT وأغلق جميع الأقواس. '
    'استخدم 32 عاملًا صريحًا كحد أقصى.';

void main() {
  testWidgets('keeps Exchange submission and saved index search distinct', (
    tester,
  ) async {
    final serverQueries = <String>[];
    final savedQueries = <String>[];
    await tester.pumpWidget(
      _app(
        MailMessageList(
          items: _items,
          strings: _strings,
          onOpen: (_) {},
          onSearchFolder: serverQueries.add,
          searchFolderLabel: 'Search on server',
          onSearchSaved: savedQueries.add,
          searchSavedLabel: 'Search indexed mail',
        ),
      ),
    );
    final field = find.byKey(const ValueKey('mail-list-search'));
    await tester.enterText(field, '  logo  ');
    await tester.pump();
    expect(serverQueries, isEmpty);
    expect(savedQueries, isEmpty);
    await tester.tap(find.byKey(const ValueKey('mail-list-search-saved')));
    expect(savedQueries, ['logo']);
    expect(serverQueries, isEmpty);
    await tester.tap(field);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    expect(serverQueries, ['logo']);
    expect(savedQueries, ['logo']);
  });

  test('row collection is immutable and identities cannot alias', () {
    final source = [..._items];
    final list = _list(items: source);
    source.clear();
    expect(list.items, hasLength(4));
    expect(() => list.items.clear(), throwsUnsupportedError);
    expect(
      () => _list(items: [_items.first, _items.first]),
      throwsArgumentError,
    );
    expect(
      () => _list(
        items: [const MailMessageListItem(id: '', subject: '', sender: '')],
      ),
      throwsArgumentError,
    );
  });

  testWidgets('shows honest loaded scope without opening or fetching', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    _expectStats(tester, shown: 4, loaded: 4);
    expect(find.text('Load more messages'), findsOneWidget);
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets('a fully loaded folder hides the loaded-scope line', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_list()));
    expect(find.byKey(const ValueKey('mail-list-scope')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'planning',
    );
    await tester.pump();
    // Filters hiding rows still show the count, without the loaded scope.
    _expectStats(tester, shown: 2, loaded: 4);
    expect(find.textContaining(_strings.loadedScope), findsNothing);
  });

  testWidgets('search matches subject and sender without network work', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      '  ALICE@EXAMPLE  ',
    );
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('three'), findsOneWidget);
    expect(_row('two'), findsNothing);
    expect(_row('unknown'), findsNothing);
    _expectStats(tester, shown: 2, loaded: 4);
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'planning',
    );
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('two'), findsOneWidget);
    expect(_row('three'), findsNothing);
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets(
    'unread and flagged filters intersect and exclude unknown flags',
    (tester) async {
      await tester.pumpWidget(_app(_list()));
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
      await tester.pump();
      expect(_row('one'), findsOneWidget);
      expect(_row('three'), findsOneWidget);
      expect(_row('unknown'), findsNothing);
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-flagged')));
      await tester.pump();
      expect(_row('one'), findsOneWidget);
      expect(_row('two'), findsNothing);
      expect(_row('three'), findsNothing);
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
      await tester.pump();
      expect(_row('one'), findsOneWidget);
      expect(_row('two'), findsOneWidget);
      expect(_row('unknown'), findsNothing);
    },
  );

  testWidgets('the unread filter keeps the open message after it was read', (
    tester,
  ) async {
    final read = [
      const MailMessageListItem(
        id: 'one',
        subject: 'Alpha planning',
        sender: 'alice@example.test',
        isRead: true,
      ),
      ..._items.skip(1),
    ];
    await tester.pumpWidget(_app(_list()));
    await _showFilters(tester);
    await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
    await tester.pump();
    await tester.pumpWidget(_app(_list(selectedId: 'one')));
    await tester.pumpWidget(_app(_list(items: read, selectedId: 'one')));
    expect(_row('one'), findsOneWidget);
    await tester.pumpWidget(_app(_list(items: read, selectedId: 'three')));
    expect(_row('one'), findsNothing);
    expect(_row('three'), findsOneWidget);
    // A read message that was not in the filtered list does not appear.
    await tester.pumpWidget(_app(_list(items: read, selectedId: 'two')));
    expect(_row('two'), findsNothing);
  });

  testWidgets('structured header terms are conjunctive and use recipients', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'from:ALICE to:"Planning Team" cc:review subject:planning is:unread',
    );
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('two'), findsNothing);
    expect(_row('three'), findsNothing);
    expect(_row('unknown'), findsNothing);
    _expectStats(tester, shown: 1, loaded: 4);
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'is:unflagged',
    );
    await tester.pump();
    expect(_row('three'), findsOneWidget);
    expect(_row('unknown'), findsNothing);
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets('people search filters rows without opening or loading mail', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    const cases = <String, List<String>>{
      'participant:alice': ['one', 'three'],
      'recipient:team': ['one'],
      'participant:review': ['one'],
      'recipient:alice': [],
      'NOT participant:alice': ['two', 'unknown'],
    };
    for (final entry in cases.entries) {
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        entry.key,
      );
      await tester.pump();
      for (final item in _items) {
        expect(
          _row(item.id),
          entry.value.contains(item.id) ? findsOneWidget : findsNothing,
          reason: entry.key,
        );
      }
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsNothing,
      );
    }
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets('dates use timestamps rather than the localized display label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        _list(
          items: [
            MailMessageListItem(
              id: 'date-match',
              subject: 'Local calendar day',
              sender: 'test@example.test',
              date: DateTime(2026, 11, 20, 23, 30),
              dateLabel: 'A host-provided date label',
            ),
            const MailMessageListItem(
              id: 'label-only',
              subject: 'No observed date',
              sender: 'test@example.test',
              dateLabel: '2026-11-20',
            ),
          ],
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'after:2026-11-19 before:2026-11-21 on:2026-11-20',
    );
    await tester.pump();
    expect(_row('date-match'), findsOneWidget);
    expect(_row('label-only'), findsNothing);
  });

  testWidgets(
    'invalid query shows localized error, no rows, and explicit clear',
    (tester) async {
      const localized = MailMessageListStrings(
        searchLoaded: 'Local search',
        unread: 'Local unread',
        flagged: 'Local flagged',
        noMessages: 'Local empty',
        noMatches: 'Local no matches',
        loadMore: 'Local more',
        loading: 'Local loading',
        loadedScope: 'Local scope',
        count: _count,
        clearSearch: 'Local clear',
        searchError: _localizedSearchError,
      );
      var loads = 0;
      final opened = <String>[];
      await tester.pumpWidget(
        _app(
          _list(
            strings: localized,
            onOpen: opened.add,
            hasMore: true,
            onLoadMore: () => loads++,
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        'subject:"unfinished',
      );
      await tester.pump();
      expect(find.text('Localized error: unclosedQuote'), findsOneWidget);
      _expectStats(tester, shown: 0, loaded: 4);
      expect(find.text('Local no matches'), findsOneWidget);
      expect(find.byTooltip('Local clear'), findsOneWidget);
      expect(_row('one'), findsNothing);
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, isEmpty);
      expect(loads, 0);
      await tester.tap(find.byKey(const ValueKey('mail-list-clear-search')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('mail-list-clear-search')),
        findsNothing,
      );
      _expectStats(tester, shown: 4, loaded: 4);
      expect(_row('one'), findsOneWidget);
      expect(opened, isEmpty);
      expect(loads, 0);
    },
  );

  testWidgets(
    'oversized search fails closed without discarding trailing predicates',
    (tester) async {
      var opens = 0;
      var loads = 0;
      await tester.pumpWidget(
        _app(
          _list(
            onOpen: (_) => opens++,
            hasMore: true,
            onLoadMore: () => loads++,
          ),
        ),
      );
      final search = find.byKey(const ValueKey('mail-list-search'));
      final query =
          '${'from:alice'.padRight(MailHeaderSearchQuery.maxCodeUnits)} is:unread';
      await tester.enterText(search, query);
      await tester.pump();
      final controller = tester.widget<TextField>(search).controller!;
      expect(controller.text, query);
      expect(find.text('The search is too long.'), findsOneWidget);
      expect(_row('one'), findsNothing);
      expect(_row('three'), findsNothing);
      _expectStats(tester, shown: 0, loaded: 4);
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opens, 0);
      expect(loads, 0);
      await tester.enterText(search, 'from:alice is:unread');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsNothing,
      );
      expect(_row('one'), findsOneWidget);
      expect(_row('three'), findsOneWidget);
    },
  );

  testWidgets('search preserves active IME text and composing ranges', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_list()));
    final search = find.byKey(const ValueKey('mail-list-search'));
    await tester.showKeyboard(search);
    const composing = TextEditingValue(
      text: 'subject:تخطيط',
      selection: TextSelection.collapsed(offset: 13),
      composing: TextRange(start: 8, end: 13),
    );
    tester.testTextInput.updateEditingValue(composing);
    await tester.pump();
    final controller = tester.widget<TextField>(search).controller!;
    expect(controller.value, composing);
    final oversized = TextEditingValue(
      text: 'ش' * (MailHeaderSearchQuery.maxCodeUnits + 1),
      selection: TextSelection.collapsed(
        offset: MailHeaderSearchQuery.maxCodeUnits + 1,
      ),
      composing: TextRange(
        start: 0,
        end: MailHeaderSearchQuery.maxCodeUnits + 1,
      ),
    );
    tester.testTextInput.updateEditingValue(oversized);
    await tester.pump();
    expect(controller.value, oversized);
    expect(find.text('The search is too long.'), findsOneWidget);
    expect(_row('one'), findsNothing);
    tester.testTextInput.updateEditingValue(
      oversized.copyWith(composing: TextRange.empty),
    );
    await tester.pump();
    expect(controller.text, oversized.text);
    expect(controller.value.composing, TextRange.empty);
    expect(find.text('The search is too long.'), findsOneWidget);
  });

  testWidgets(
    'stale row callbacks cannot open filtered or invalid-query rows',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      final staleTap = tester
          .widget<InkWell>(
            find.descendant(of: _row('one'), matching: find.byType(InkWell)),
          )
          .onTap!;
      final search = find.byKey(const ValueKey('mail-list-search'));
      await tester.enterText(search, 'from:bob');
      staleTap();
      await tester.pump();
      expect(_row('one'), findsNothing);
      staleTap();
      expect(opened, isEmpty);
      await tester.enterText(search, 'bcc:private');
      staleTap();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsOneWidget,
      );
      expect(opened, isEmpty);
    },
  );

  testWidgets(
    'stale callbacks cannot cross mailbox scopes with overlapping ids',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      final staleTap = tester
          .widget<InkWell>(
            find.descendant(of: _row('one'), matching: find.byType(InkWell)),
          )
          .onTap!;
      await tester.pumpWidget(
        _app(_list(scopeId: 'account-b/inbox', onOpen: opened.add)),
      );
      staleTap();
      expect(opened, isEmpty);
      // Returning to the old scope must not revive an obsolete pointer callback.
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      staleTap();
      expect(opened, isEmpty);
      await tester.tap(_row('one'));
      expect(opened, ['one']);
      await tester.pumpWidget(_app(const SizedBox.shrink()));
      staleTap();
      expect(opened, ['one']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'date sorting is stable and unknown dates always follow known dates',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(500, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final items = [
        const MailMessageListItem(
          id: 'unknown-date',
          subject: 'Unknown',
          sender: 'a',
        ),
        MailMessageListItem(
          id: 'later-a',
          subject: 'A',
          sender: 'b',
          date: DateTime.utc(2026, 11, 20, 12),
        ),
        MailMessageListItem(
          id: 'earlier',
          subject: 'B',
          sender: 'c',
          date: DateTime.utc(2026, 11, 19, 12),
        ),
        MailMessageListItem(
          id: 'later-b',
          subject: 'C',
          sender: 'd',
          date: DateTime.utc(2026, 11, 20, 12),
        ),
      ];
      final ids = items.map((item) => item.id).toList();
      var opens = 0;
      var loads = 0;
      await tester.pumpWidget(
        _app(
          _list(
            items: items,
            onOpen: (_) => opens++,
            hasMore: true,
            onLoadMore: () => loads++,
          ),
        ),
      );
      expect(_rowOrder(tester, ids), ids);
      await _sortBy(tester, MailMessageListSort.newestFirst);
      expect(_rowOrder(tester, ids), [
        'later-a',
        'later-b',
        'earlier',
        'unknown-date',
      ]);
      await _sortBy(tester, MailMessageListSort.oldestFirst);
      expect(_rowOrder(tester, ids), [
        'earlier',
        'later-a',
        'later-b',
        'unknown-date',
      ]);
      await _sortBy(tester, MailMessageListSort.providerOrder);
      expect(_rowOrder(tester, ids), ids);
      expect(opens, 0);
      expect(loads, 0);
    },
  );

  testWidgets('sender and subject sorting preserve case-insensitive ties', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const items = [
      MailMessageListItem(id: 'z', subject: 'Zulu', sender: 'Zoe'),
      MailMessageListItem(id: 'tie-a', subject: 'alpha', sender: 'Alice'),
      MailMessageListItem(id: 'tie-b', subject: 'Alpha', sender: 'alice'),
      MailMessageListItem(id: 'b', subject: 'Beta', sender: 'Bob'),
    ];
    final ids = items.map((item) => item.id).toList();
    await tester.pumpWidget(_app(_list(items: items)));
    await _sortBy(tester, MailMessageListSort.senderAscending);
    expect(_rowOrder(tester, ids), ['tie-a', 'tie-b', 'b', 'z']);
    await _sortBy(tester, MailMessageListSort.subjectAscending);
    expect(_rowOrder(tester, ids), ['tie-a', 'tie-b', 'b', 'z']);
  });

  testWidgets(
    'keyboard identity survives local sorting without activating a row',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await _sortBy(tester, MailMessageListSort.senderAscending);
      expect(opened, isEmpty);
      await _focusList(tester);
      expect(tester.widget<Semantics>(_row('two')).properties.focused, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, ['two']);
    },
  );

  testWidgets('scope change resets sort and clears a previous query error', (
    tester,
  ) async {
    final ids = _items.map((item) => item.id).toList();
    await tester.pumpWidget(_app(_list()));
    await _sortBy(tester, MailMessageListSort.senderAscending);
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'bcc:private',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('mail-list-search-error')),
      findsOneWidget,
    );
    await tester.pumpWidget(_app(_list(scopeId: 'account-b/inbox')));
    await tester.pump();
    expect(find.byKey(const ValueKey('mail-list-search-error')), findsNothing);
    expect(
      tester
          .widget<PopupMenuButton<MailMessageListSort>>(
            find.byKey(const ValueKey('mail-list-sort')),
          )
          .initialValue,
      MailMessageListSort.providerOrder,
    );
    expect(_rowOrder(tester, ids), ids);
  });

  testWidgets(
    'no matches retains explicit pagination even with no visible rows',
    (tester) async {
      var loads = 0;
      await tester.pumpWidget(
        _app(_list(hasMore: true, onLoadMore: () => loads++)),
      );
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        'not-yet-loaded',
      );
      await tester.pump();
      expect(find.text('No loaded messages match'), findsOneWidget);
      expect(find.text('No messages loaded'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mail-list-load-more')));
      await tester.pump();
      expect(loads, 1);
    },
  );

  testWidgets('empty and loading states remain distinct', (tester) async {
    await tester.pumpWidget(_app(_list(items: const [])));
    expect(find.text('No messages loaded'), findsOneWidget);
    await tester.pumpWidget(_app(_list(items: const [], busy: true)));
    expect(find.text('Loading messages'), findsOneWidget);
    expect(find.text('No messages loaded'), findsNothing);
    await tester.pumpWidget(_app(_list(items: _items, busy: true)));
    expect(_row('one'), findsOneWidget);
  });

  testWidgets(
    'busy blocks opening and pagination while preserving local filters',
    (tester) async {
      final opened = <String>[];
      var loads = 0;
      await tester.pumpWidget(
        _app(
          _list(
            onOpen: opened.add,
            busy: true,
            hasMore: true,
            onLoadMore: () => loads++,
          ),
        ),
      );
      await tester.tap(_row('one'));
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.tap(find.byKey(const ValueKey('mail-list-load-more')));
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
      await _sortBy(tester, MailMessageListSort.subjectAscending);
      await tester.pump();
      expect(_row('two'), findsNothing);
      expect(opened, isEmpty);
      expect(loads, 0);
    },
  );

  testWidgets('host row activation uses stable id and explicit selection', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(selectedId: 'two', onOpen: opened.add)));
    await tester.tap(_row('one'));
    await tester.pump();
    expect(opened, ['one']);
    expect(tester.widget<Semantics>(_row('one')).properties.selected, isFalse);
    expect(tester.widget<Semantics>(_row('two')).properties.selected, isTrue);
  });

  testWidgets('arrows Home and End move focus without opening messages', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(onOpen: opened.add, selectedId: 'two')));
    await _focusList(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.widget<Semantics>(_row('three')).properties.focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(tester.widget<Semantics>(_row('one')).properties.focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(opened, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['unknown']);
    expect(tester.widget<Semantics>(_row('two')).properties.selected, isTrue);
  });

  testWidgets('search owns editing keys and Enter does not open a row', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(onOpen: opened.add)));
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'planning',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, isEmpty);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('mail-list-search')))
          .controller!
          .text,
      'planning',
    );
  });

  testWidgets('modifier navigation is not consumed as plain list movement', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_list()));
    await _focusList(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(tester.widget<Semantics>(_row('one')).properties.focused, isTrue);
  });

  testWidgets('keyboard cursor follows stable identity through a row reorder', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(onOpen: opened.add)));
    await _focusList(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpWidget(
      _app(_list(items: _items.reversed.toList(), onOpen: opened.add)),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['two']);
  });

  testWidgets('removed keyboard target falls back without opening stale data', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(onOpen: opened.add)));
    await _focusList(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpWidget(
      _app(_list(items: [_items.first, _items[2]], onOpen: opened.add)),
    );
    expect(opened, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['one']);
  });

  testWidgets('new pages retain the current query and keyboard identity', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _app(_list(items: [_items.first], onOpen: opened.add)),
    );
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'planning',
    );
    await _focusList(tester);
    await tester.pumpWidget(_app(_list(onOpen: opened.add)));
    expect(_row('three'), findsNothing);
    expect(_row('two'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['one']);
  });

  testWidgets(
    'account or mailbox scope change resets query filters and focus',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        'alice',
      );
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-flagged')));
      await _focusList(tester);
      await tester.pumpWidget(
        _app(_list(scopeId: 'account-b/inbox', onOpen: opened.add)),
      );
      await tester.pump();
      expect(_row('two'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('mail-list-search')))
            .controller!
            .text,
        isEmpty,
      );
      expect(
        tester
            .widget<FilterChip>(find.byKey(const ValueKey('mail-list-unread')))
            .selected,
        isFalse,
      );
      expect(
        tester
            .widget<FilterChip>(find.byKey(const ValueKey('mail-list-flagged')))
            .selected,
        isFalse,
      );
      expect(
        tester
            .widget<Focus>(find.byKey(const ValueKey('mail-list-focus')))
            .focusNode!
            .hasFocus,
        isFalse,
      );
      expect(opened, isEmpty);
    },
  );

  group('folder scroll memory', () {
    const inbox = 'account-a/inbox';
    const sent = 'account-a/sent';
    const otherAccount = 'account-b/inbox';
    final rows = List.generate(
      80,
      (i) => MailMessageListItem(
        id: 'item-$i',
        subject: 'Message $i',
        sender: 'sender@example.test',
      ),
    );
    final listFinder = find.byKey(const ValueKey('mail-list-rows'));
    ScrollController scroll(WidgetTester tester) =>
        tester.widget<ListView>(listFinder).controller!;
    double rowHeight(WidgetTester tester) =>
        tester.widget<ListView>(listFinder).itemExtent!;

    testWidgets('returns to the same header after new messages arrive', (
      tester,
    ) async {
      final opened = <String>[];
      Future<void> show(String scope, List<MailMessageListItem> items) async {
        await tester.pumpWidget(
          _app(
            _list(
              scopeId: scope,
              items: items,
              rememberFolderScroll: true,
              onOpen: opened.add,
            ),
          ),
        );
        await tester.pump();
      }

      await show(inbox, rows);
      final controller = scroll(tester);
      final offset = rowHeight(tester) * 25.25;
      controller.jumpTo(offset);
      await tester.pump();
      final rowY = tester.getTopLeft(_row('item-25')).dy;

      await show(otherAccount, rows);
      expect(scroll(tester), same(controller));
      expect(controller.offset, 0);
      controller.jumpTo(rowHeight(tester) * 8);
      await tester.pump();
      await show(sent, rows);
      expect(controller.offset, 0);
      await show(inbox, [
        const MailMessageListItem(id: 'new', subject: 'New mail', sender: ''),
        ...rows,
      ]);
      expect(controller.offset, closeTo(offset + rowHeight(tester), 0.01));
      expect(tester.getTopLeft(_row('item-25')).dy, closeTo(rowY, 0.01));
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, ['item-26']);
      await show(otherAccount, rows);
      expect(controller.offset, closeTo(rowHeight(tester) * 8, 0.01));
      await show(sent, [
        const MailMessageListItem(id: 'recent', subject: 'Recent', sender: ''),
        ...rows,
      ]);
      expect(
        controller.offset,
        0,
        reason: 'A folder left at the top shows new mail.',
      );
    });

    testWidgets('refresh inserts rows above the viewport without a jump', (
      tester,
    ) async {
      Future<void> show(
        List<MailMessageListItem> items, {
        bool busy = false,
      }) async {
        await tester.pumpWidget(
          _app(
            _list(
              scopeId: inbox,
              items: items,
              busy: busy,
              rememberFolderScroll: true,
            ),
          ),
        );
        await tester.pump();
      }

      await show(rows);
      final controller = scroll(tester);
      controller.jumpTo(rowHeight(tester) * 21.5);
      await tester.pump();
      final rowY = tester.getTopLeft(_row('item-21')).dy;
      final refreshed = [
        const MailMessageListItem(id: 'fresh', subject: 'New mail', sender: ''),
        ...rows,
      ];
      await show(refreshed, busy: true);
      expect(tester.getTopLeft(_row('item-21')).dy, closeTo(rowY, 0.01));
      await show(refreshed);
      expect(tester.getTopLeft(_row('item-21')).dy, closeTo(rowY, 0.01));
    });

    testWidgets('waits for the folder rows and clamps a missing anchor', (
      tester,
    ) async {
      var loads = 0;
      Future<void> show(
        String scope,
        List<MailMessageListItem> items, {
        bool busy = false,
      }) async {
        await tester.pumpWidget(
          _app(
            _list(
              scopeId: scope,
              items: items,
              busy: busy,
              rememberFolderScroll: true,
              autoLoadMore: true,
              hasMore: true,
              onLoadMore: () => loads++,
            ),
          ),
        );
        await tester.pump();
      }

      await show(inbox, rows);
      final controller = scroll(tester);
      controller.jumpTo(rowHeight(tester) * 40);
      await tester.pump();
      await show(sent, rows);
      await show(inbox, [], busy: true);
      expect(listFinder, findsNothing);
      await show(inbox, rows.take(5).toList(), busy: true);
      expect(controller.offset, 0);
      expect(loads, 0);
      await show(inbox, rows.take(15).toList());
      expect(controller.offset, controller.position.maxScrollExtent);
      await tester.pump();
      expect(loads, 1);
    });

    testWidgets('does not remember a filtered view as the folder position', (
      tester,
    ) async {
      Future<void> show(String scope) async {
        await tester.pumpWidget(
          _app(_list(scopeId: scope, items: rows, rememberFolderScroll: true)),
        );
        await tester.pump();
      }

      await show(inbox);
      await tester.enterText(find.byType(TextField), 'subject:Message');
      await tester.pump();
      scroll(tester).jumpTo(rowHeight(tester) * 20);
      await tester.pump();
      await show(sent);
      await show(inbox);
      expect(scroll(tester).offset, 0);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });
  });

  testWidgets('navigates and refreshes a 4096-row search result', (
    tester,
  ) async {
    MailMessageListItem row(int index, {String subject = 'Message'}) =>
        MailMessageListItem(
          id: 'large-$index',
          subject: '$subject $index',
          sender: 'sender@example.test',
        );

    final rows = List.generate(4096, row);
    final opened = <String>[];
    await tester.pumpWidget(_app(_list(items: rows, onOpen: opened.add)));
    await tester.enterText(find.byType(TextField), 'subject:Message');
    await tester.pump();
    await _focusList(tester);

    for (var index = 0; index < 10; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['large-4095']);

    final list = find.byKey(const ValueKey('mail-list-rows'));
    final scroll = tester.widget<ListView>(list).controller!;
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _app(
        _list(
          items: List.generate(4096, row),
          selectedId: 'large-4095',
          onOpen: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      scroll.offset,
      0,
      reason: 'Opening a row does not move the viewport.',
    );
    expect(_row('large-0'), findsOneWidget);

    final refreshed = List.generate(
      4096,
      (index) => row(index, subject: index == 4095 ? 'Archived' : 'Message'),
    );
    await tester.pumpWidget(_app(_list(items: refreshed, onOpen: opened.add)));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['large-4095', 'large-4094']);
  });

  testWidgets('End reveals the final virtualized row and Enter opens that id', (
    tester,
  ) async {
    final opened = <String>[];
    final rows = [
      for (var i = 0; i < 1000; i++)
        MailMessageListItem(
          id: 'row-$i',
          subject: 'Message $i',
          sender: 'sender@example.test',
        ),
    ];
    await tester.pumpWidget(_app(_list(items: rows, onOpen: opened.add)));
    expect(_row('row-999'), findsNothing);
    await _focusList(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(_row('row-999'), findsOneWidget);
    expect(_row('row-0'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['row-999']);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_row('row-0'), findsOneWidget);
  });

  testWidgets('host pagination key and limit explanation remain available', (
    tester,
  ) async {
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(
          hasMore: true,
          onLoadMore: () => loads++,
          loadMoreKey: const ValueKey('provider-load-more'),
          limitNotice: 'The loaded-message limit has been reached.',
        ),
      ),
    );
    expect(
      find.text('The loaded-message limit has been reached.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('provider-load-more')));
    expect(loads, 1);
  });

  testWidgets(
    'RTL help preserves prose and displays exact query examples LTR',
    (tester) async {
      const prose = 'استخدم العبارات التالية للبحث.';
      const example = 'from:alice subject:"quarterly report"';
      const recipientExample = '  TO:team@example.test cc:manager';
      const peopleRecipientExample = 'recipient:"Review Team"';
      const participantExample = 'participant:alice@example.test';
      const groupedExample = '(from:alice OR from:bob) NOT subject:invoice';
      const negatedExample = 'NOT (from:alice OR from:bob)';
      const tightNegatedExample = 'NOT(from:alice OR from:bob)';
      const nestedNegatedExample = '(NOT(from:alice OR from:bob))';
      const minusExample = '-subject:"weekly digest"';
      const closing = 'يشمل البحث الترويسات المحمّلة فقط.';
      const localized = MailMessageListStrings(
        searchLoaded: 'البحث',
        unread: 'غير مقروءة',
        flagged: 'معلّمة',
        noMessages: 'لا رسائل',
        noMatches: 'لا نتائج',
        loadMore: 'المزيد',
        loading: 'تحميل',
        loadedScope: 'الترويسات المحمّلة',
        count: _count,
        searchHelpTitle: 'مساعدة البحث',
        searchHelpText:
            '$prose\n\n$example\n$recipientExample\n'
            '$peopleRecipientExample\n$participantExample\n$groupedExample\n'
            '$negatedExample\n$tightNegatedExample\n$nestedNegatedExample\n'
            '$minusExample\n\n$closing',
      );
      await tester.pumpWidget(
        _app(_list(strings: localized), direction: TextDirection.rtl),
      );
      await tester.tap(find.byKey(const ValueKey('mail-list-search-help')));
      await tester.pumpAndSettle();
      for (final text in [
        example,
        recipientExample,
        peopleRecipientExample,
        participantExample,
        groupedExample,
        negatedExample,
        tightNegatedExample,
        nestedNegatedExample,
        minusExample,
      ]) {
        final rendered = tester.widget<Text>(find.text(text));
        expect(rendered.data, text);
        expect(rendered.textDirection, TextDirection.ltr);
      }
      for (final text in [prose, closing]) {
        expect(tester.widget<Text>(find.text(text)).textDirection, isNull);
        expect(
          Directionality.of(tester.element(find.text(text))),
          TextDirection.rtl,
        );
      }
      expect(
        find.descendant(of: find.byType(AlertDialog), matching: find.text(' ')),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final (language, direction, strings) in const [
    (
      'de',
      TextDirection.ltr,
      MailMessageListStrings(
        searchLoaded: 'Geladene Nachrichtenköpfe durchsuchen',
        unread: 'Ungelesen',
        flagged: 'Gekennzeichnet',
        noMessages: 'Keine Nachrichten',
        noMatches: 'Keine geladene Nachricht entspricht diesen Filtern.',
        loadMore: 'Weitere Nachrichten laden',
        loading: 'Wird geladen…',
        loadedScope:
            'Suche, Filter und Sortierung gelten nur für geladene '
            'Nachrichtenköpfe dieses Ordners.',
        count: _count,
        providerOrder: 'Ordnerreihenfolge',
        searchError: _compactGermanError,
      ),
    ),
    (
      'ar',
      TextDirection.rtl,
      MailMessageListStrings(
        searchLoaded: 'البحث في الترويسات المحمّلة',
        unread: 'غير مقروءة',
        flagged: 'المعلّمة',
        noMessages: 'لا توجد رسائل',
        noMatches: 'لا توجد رسائل محمّلة تطابق هذه المرشحات.',
        loadMore: 'تحميل المزيد من الرسائل',
        loading: 'جارٍ التحميل…',
        loadedScope:
            'ينطبق البحث والترشيح والترتيب على الترويسات المحمّلة '
            'في هذا المجلد فقط.',
        count: _count,
        providerOrder: 'ترتيب المجلد',
        searchError: _compactArabicError,
      ),
    ),
  ]) {
    testWidgets('compact $language header scrolls while rows remain usable', (
      tester,
    ) async {
      final opened = <String>[];
      var loads = 0;
      Widget compact({String scopeId = 'a'}) => _app(
        SizedBox(
          height: 260,
          child: _list(
            strings: strings,
            scopeId: scopeId,
            onOpen: opened.add,
            hasMore: true,
            onLoadMore: () => loads++,
          ),
        ),
        width: 320,
        scale: 1.4,
        direction: direction,
      );
      await tester.pumpWidget(compact());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(const ValueKey('mail-list-rows'))).height,
        greaterThanOrEqualTo(70),
      );
      final header = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('mail-list-header-scroll')),
          )
          .controller!;
      await tester.ensureVisible(find.byKey(const ValueKey('mail-list-scope')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mail-list-scope')).hitTestable(),
        findsOneWidget,
      );
      expect(opened, isEmpty);
      expect(loads, 0);

      await tester.pumpWidget(compact(scopeId: 'b'));
      await tester.pumpAndSettle();
      expect(header.offset, 0);
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        'from:alice OR',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('mail-list-search-error')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('mail-list-clear-search')),
      );
      await tester.tap(find.byKey(const ValueKey('mail-list-clear-search')));
      await tester.pumpAndSettle();
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, ['unknown']);
      await tester.tap(find.byKey(const ValueKey('mail-list-load-more')));
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('narrow $direction and enlarged text stay within the list', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          _list(hasMore: true, onLoadMore: () {}),
          width: 280,
          scale: 1.8,
          direction: direction,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _showFilters(tester);
      await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('mail-list-search-help')));
      await tester.pumpAndSettle();
      expect(find.text(_strings.searchHelpTitle), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text(_strings.searchHelpTitle))),
        direction,
      );
      expect(
        MediaQuery.textScalerOf(
          tester.element(find.text(_strings.searchHelpTitle)),
        ).scale(10),
        18,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(_strings.close));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await _sortBy(tester, MailMessageListSort.newestFirst);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const ValueKey('mail-list-search')),
        'subject:"unfinished',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Boolean groups combine with chips without provider work', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    final search = find.byKey(const ValueKey('mail-list-search'));
    await tester.enterText(
      search,
      '(from:alice OR from:bob) NOT subject:update',
    );
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('two'), findsOneWidget);
    expect(_row('three'), findsNothing);
    expect(_row('unknown'), findsNothing);
    await _showFilters(tester);
    await tester.tap(find.byKey(const ValueKey('mail-list-unread')));
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('two'), findsNothing);
    await tester.enterText(search, 'NOT is:read');
    await tester.pump();
    expect(_row('one'), findsOneWidget);
    expect(_row('three'), findsOneWidget);
    expect(_row('unknown'), findsNothing);
    expect(find.byKey(const ValueKey('mail-list-search-error')), findsNothing);
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets('malformed Boolean expressions fail closed and recover', (
    tester,
  ) async {
    var opens = 0;
    var loads = 0;
    await tester.pumpWidget(
      _app(
        _list(onOpen: (_) => opens++, hasMore: true, onLoadMore: () => loads++),
      ),
    );
    final search = find.byKey(const ValueKey('mail-list-search'));
    for (final query in [
      'from:alice OR',
      '(from:alice OR from:bob',
      'from:alice OR bcc:hidden',
      'NOT',
    ]) {
      await tester.enterText(search, query);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('mail-list-search-error')),
        findsOneWidget,
      );
      expect(_row('one'), findsNothing);
      expect(_row('two'), findsNothing);
      expect(_row('three'), findsNothing);
      expect(_row('unknown'), findsNothing);
      await _focusList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opens, 0);
      expect(loads, 0);
    }
    await tester.enterText(search, 'from:alice OR from:bob');
    await tester.pump();
    expect(find.byKey(const ValueKey('mail-list-search-error')), findsNothing);
    expect(_row('one'), findsOneWidget);
    expect(_row('two'), findsOneWidget);
    expect(_row('three'), findsOneWidget);
    expect(opens, 0);
    expect(loads, 0);
  });

  testWidgets('header controls occupy two compact rows', (tester) async {
    await tester.pumpWidget(
      _app(
        SizedBox(
          height: 520,
          child: MailMessageList(
            items: _items,
            strings: _strings,
            onOpen: (_) {},
            onBulkAction: (_, _) {},
            hasMore: true,
          ),
        ),
      ),
    );
    double y(String key) =>
        tester.getCenter(find.byKey(ValueKey(key))).dy.roundToDouble();
    expect(y('mail-list-search'), y('mail-list-filters'));
    expect(y('mail-list-search'), y('mail-list-search-help'));
    expect(y('mail-list-selected-count'), y('mail-list-shown-count'));
    expect(y('mail-list-selected-count'), y('mail-list-loaded-count'));
    expect(y('mail-list-selected-count'), y('mail-list-sort'));
    expect(y('mail-list-selected-count'), y('mail-list-select-shown'));
    expect(y('mail-list-selected-count'), isNot(y('mail-list-search')));
  });

  testWidgets('auto-load attempts once and keeps an idle retry', (
    tester,
  ) async {
    var loads = 0;
    Widget surface({bool busy = false}) => _app(
      SizedBox(
        height: 520,
        child: MailMessageList(
          items: _items,
          strings: _strings,
          onOpen: (_) {},
          hasMore: true,
          busy: busy,
          autoLoadMore: true,
          onLoadMore: () => loads++,
        ),
      ),
    );
    await tester.pumpWidget(surface());
    await tester.pump();
    await tester.pump();
    expect(loads, 1);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final more = find.byKey(const ValueKey('mail-list-load-more'));
    expect(more, findsOneWidget);
    // A provider error clears busy but leaves the same cursor retryable.
    await tester.pumpWidget(surface(busy: true));
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(loads, 1);
    await tester.tap(more);
    expect(loads, 2);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'footer shows header and offline work together and reports known progress',
    (tester) async {
      final activity = ValueNotifier<MailMessageFetchStatus?>(null);
      addTearDown(activity.dispose);
      Widget surface(double width) => _app(
        MailMessageList(
          items: _items,
          strings: _strings,
          onOpen: (_) {},
          hasMore: true,
          fetchStatus: activity,
          idleFooter: const Text('Offline 4/50'),
          onLoadMore: () {},
        ),
        width: width,
      );
      await tester.pumpWidget(surface(500));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Offline 4/50'), findsOneWidget);
      final loadMore = find.byKey(const ValueKey('mail-list-load-more'));
      expect(loadMore, findsOneWidget);
      expect(
        tester.getCenter(loadMore).dy,
        closeTo(tester.getCenter(find.text('Offline 4/50')).dy, 1),
      );
      activity.value = (
        stage: MailMessageFetchStage.olderHeaders,
        loaded: 6123,
        total: 12800,
      );
      await tester.pump();
      expect(find.text('Fetching older mail: 6123/12800'), findsOneWidget);
      expect(find.text('Offline 4/50'), findsOneWidget);
      expect(loadMore, findsNothing);
      final progress = find.byType(CircularProgressIndicator);
      expect(
        tester.widget<CircularProgressIndicator>(progress).value,
        6123 / 12800,
      );
      await tester.pumpWidget(surface(150));
      expect(find.text('6.1k/12.8k'), findsOneWidget);
      expect(find.byTooltip('Fetching older mail: 6123/12800'), findsOneWidget);

      activity.value = (
        stage: MailMessageFetchStage.olderHeaders,
        loaded: 6123,
        total: null,
      );
      await tester.pumpWidget(surface(500));
      expect(find.text('Fetching older mail: 6123'), findsOneWidget);
      activity.value = (
        stage: MailMessageFetchStage.checkingInbox,
        loaded: null,
        total: null,
      );
      await tester.pump();
      expect(find.text(_strings.checkingInbox), findsOneWidget);
      expect(tester.widget<CircularProgressIndicator>(progress).value, isNull);
      activity.value = null;
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Offline 4/50'), findsOneWidget);
    },
  );

  testWidgets('shows bounded local tag names in row metadata', (tester) async {
    await tester.pumpWidget(
      _app(
        _list(
          items: const [
            MailMessageListItem(
              id: 'tagged',
              subject: 'Tagged mail',
              sender: 'alice@example.test',
              dateLabel: '23 November',
              tags: ['Work', 'Receipts', 'Travel', 'Later'],
            ),
          ],
        ),
      ),
    );
    expect(find.textContaining('🏷 Work, Receipts, Travel +1'), findsOneWidget);
    expect(find.byKey(const ValueKey('mail-list-meta-tagged')), findsOneWidget);
  });

  testWidgets(
    'changing account clears a Boolean query and stale row callback',
    (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(_app(_list(onOpen: opened.add)));
      final search = find.byKey(const ValueKey('mail-list-search'));
      await tester.enterText(
        search,
        '(from:alice OR from:bob) -subject:update',
      );
      await tester.pump();
      final staleTap = tester
          .widget<InkWell>(
            find.descendant(of: _row('one'), matching: find.byType(InkWell)),
          )
          .onTap!;
      await tester.pumpWidget(
        _app(_list(onOpen: opened.add, scopeId: 'account-b/inbox')),
      );
      await tester.pump();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      staleTap();
      expect(opened, isEmpty);
      expect(_row('three'), findsOneWidget);
    },
  );

  testWidgets('the host decides the order of senders and subjects', (
    tester,
  ) async {
    const items = [
      MailMessageListItem(id: 'z', subject: 'Z', sender: 'Zoe'),
      MailMessageListItem(id: 'o', subject: 'Ö', sender: 'Özlem'),
    ];
    await tester.pumpWidget(
      _app(
        MailMessageList(
          items: items,
          strings: _strings,
          onOpen: (_) {},
          compareText: (a, b) =>
              a.replaceAll('Ö', 'O').compareTo(b.replaceAll('Ö', 'O')),
        ),
      ),
    );
    for (final sort in [
      MailMessageListSort.senderAscending,
      MailMessageListSort.subjectAscending,
    ]) {
      await _sortBy(tester, sort);
      expect(_rowOrder(tester, ['z', 'o']), ['o', 'z']);
    }
  });

  testWidgets('the host decides what makes texts comparable', (tester) async {
    await tester.pumpWidget(
      _app(
        MailMessageList(
          items: const [
            MailMessageListItem(
              id: 'one',
              subject: 'Résumé',
              sender: 'a@b.test',
            ),
            MailMessageListItem(
              id: 'two',
              subject: 'Report',
              sender: 'a@b.test',
            ),
          ],
          strings: _strings,
          onOpen: (_) {},
          normalizeSearch: (text) => text.toLowerCase().replaceAll('é', 'e'),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('mail-list-search')),
      'resume',
    );
    await tester.pumpAndSettle();
    expect(find.text('Résumé'), findsOneWidget);
    expect(find.text('Report'), findsNothing);
  });
}
