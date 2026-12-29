import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:quds_office_engine/quds_productivity_automation.dart'
    show
        ProductivityAction,
        ProductivityActionPlan,
        ProductivityActions,
        ProductivityApprovalOutcome,
        ProductivityProposal,
        parseProductivityUtc;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_engine/quds_office_engine.dart' show OfficeFind;
import 'package:quds_tasks_caldav/quds_tasks_caldav_native.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials/keychain_interaction.dart';
import 'credentials/secure_storage_service.dart';
import 'credentials/utils/async_lock.dart';
import 'studio_live_productivity.dart';
import 'studio_productivity_export.dart';
import 'studio_calendar_categories.dart';
import 'studio_calendar_assistant.dart';
import 'studio_calendar_editor.dart';
import 'studio_calendar_grid.dart';
import 'studio_calendar_strings.dart';
import 'studio_chrome.dart';
import 'studio_keyboard_dialog.dart';
import 'studio_credential_storage.dart';
import 'studio_device_tasks.dart';
import 'studio_ews_credentials.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_organizer_exchange.dart';
import 'studio_productivity_accounts.dart';
import 'studio_strings.dart';
import 'studio_sync_progress.dart';

const studioCalendarPeriodPreferenceKey = 'studio.calendar.range.v1';
final _calendarPeriodPreferences = AsyncLock();

Widget buildStudioCalendar(
  String title,
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) => StudioCalendarPage(
  title: title,
  chromeBuilder: chromeBuilder,
  openConnections: openConnections,
  mailAccountStore: NativeStudioMailLocalAccountStore.instance,
  active: active,
  language: language,
  compactRibbon: compactRibbon,
  showCommandLabels: showCommandLabels,
  showGroupLabels: showGroupLabels,
  registerNewItem: registerNewItem,
);

final class StudioCalendarPage extends StatefulWidget {
  const StudioCalendarPage({
    super.key,
    this.registerNewItem,
    required this.title,
    required this.chromeBuilder,
    required this.openConnections,
    this.active = true,
    this.language = StudioLanguage.en,
    this.compactRibbon = false,
    this.showCommandLabels = true,
    this.showGroupLabels = true,
    this.credentialStorage,
    this.mailAccountStore,
    this.openDavClient,
    this.openEwsReader,
    this.initialDate,
    this.now = DateTime.now,
  });

  final ValueChanged<VoidCallback?>? registerNewItem;
  final String title;
  final WidgetBuilder chromeBuilder;
  final VoidCallback openConnections;
  final bool active;
  final StudioLanguage language;
  final bool compactRibbon;
  final bool showCommandLabels;
  final bool showGroupLabels;
  final StudioCredentialStorage? credentialStorage;
  final StudioMailLocalAccountStore? mailAccountStore;
  final http.Client Function()? openDavClient;
  final DateTime? initialDate;
  final DateTime Function() now;
  final EwsCalendarReader Function(
    TaskAccountId,
    MailEwsConfiguration,
    MailCredentialStore,
  )?
  openEwsReader;

  @override
  State<StudioCalendarPage> createState() => _StudioCalendarPageState();
}

enum _EventAction { followUp, edit, delete, accept, tentative, decline }

typedef _CalendarKey = ({TaskAccountId account, String id});
typedef _ExchangeCalendarMailbox = ({
  String origin,
  String mailbox,
  String login,
});

({bool activeSync, _ExchangeCalendarMailbox mailbox})? _exchangeCalendarRoute(
  TaskAccountId account,
  Map<String, Object?> record,
) {
  if (account.provider != 'ews' ||
      record['url'] is! String ||
      record['login'] is! String ||
      (record['mailbox'] != null && record['mailbox'] is! String) ||
      (record['domain'] != null && record['domain'] is! String)) {
    return null;
  }
  final uri = Uri.tryParse(record['url'] as String);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final activeSync = uri.path.toLowerCase() == '/microsoft-server-activesync';
  if (!activeSync && uri.path.toLowerCase() != '/ews/exchange.asmx') {
    return null;
  }
  final mailbox = studioExchangeMailbox(record);
  if (mailbox == null) return null;
  var login = (record['login'] as String).trim();
  if (login.isEmpty) return null;
  final domain = (record['domain'] as String? ?? '').trim();
  if (domain.isNotEmpty && !login.contains(r'\') && !login.contains('@')) {
    login = '$domain\\$login';
  }
  return (
    activeSync: activeSync,
    mailbox: (
      origin: uri.origin,
      mailbox: mailbox.toLowerCase(),
      login: login.toLowerCase(),
    ),
  );
}

typedef _CalendarWrite =
    Future<TaskResult<TaskUnit>> Function(
      CalDavEventFields fields,
      bool Function()? current,
    );
typedef _CalendarDelete =
    Future<TaskResult<TaskUnit>> Function(bool Function()? current);
typedef _EditableAppointment = ({
  CalDavEvent event,
  _CalendarWrite update,
  _CalendarDelete delete,
});
typedef _CalendarWrites = ({
  _CalendarWrite create,
  bool canCreate,
  bool canUpdate,
  bool canDelete,
  bool requiresEnd,
  bool Function(CalDavEvent) canDeleteEvent,
  bool canEditCategories,
  bool Function(CalDavEvent) hasRevision,
  Future<TaskResult<_EditableAppointment>> Function(CalDavEvent) open,
  Future<TaskResult<TaskUnit>> Function(CalDavEvent, EwsMeetingResponse)?
  respondToMeeting,
});
typedef _CalendarSource = ({
  _CalendarKey key,
  String name,
  String accountLabel,
  int colorSlot,
  Future<TaskResult<CalDavAgenda>> Function(DateTime, DateTime) load,
  _CalendarWrites? writes,
});

_CalendarKey _calendarKey(CalDavCalendar calendar) =>
    (account: calendar.account, id: calendar.url.toString());

typedef _CachedCalendarRange = ({
  _CalendarKey source,
  DateTime start,
  DateTime end,
});
typedef _CalendarTarget = ({
  _CalendarSource source,
  _CalendarWrites writes,
  int generation,
});

final class _StudioCalendarPageState extends State<StudioCalendarPage>
    with WidgetsBindingObserver {
  late final _storage =
      widget.credentialStorage ?? StudioCredentialStorage.instance;
  http.Client? _client;
  Timer? _poll;
  final _ewsSessions = <MailAccountSession>[];
  int _generation = 0;
  bool _busy = true;
  String _progressLabel = 'Finding calendars';
  ({int done, int total})? _syncProgress;
  String? _error;
  String? _notice;
  var _hasAccounts = false;
  var _discovered = false;
  Map<_CalendarKey, _CalendarSource> _sources = {};
  Set<_CalendarKey>? _selection;
  bool _customCalendarSelection = false;
  bool _allCalendarAccounts = false;
  List<String> _discoveryIssues = [];
  List<String> _issues = [];
  Map<CalDavEvent, _CalendarSource> _eventSources = {};

  /// Categories that each account offers, by lowercase name.
  final _categories = <TaskAccountId, Map<String, StudioCalendarCategory>>{};
  final _agendaCache = <_CachedCalendarRange, CalDavAgenda>{};
  final _freshSources = <_CalendarKey>{};
  int? _cacheRevision;
  final _colorSlots = <_CalendarKey, int>{};
  CalDavAgenda? _agenda;
  final _search = TextEditingController();
  late DateTime _anchor = _day(widget.initialDate ?? widget.now());
  StudioCalendarPeriod _period = StudioCalendarPeriod.month;
  bool _periodLoaded = false;
  bool _grid = false;
  bool _showPast = false;

  DateTime get _start => _period.start(_anchor);
  DateTime get _end => _period.advance(_start, 1);

  /// The list starts today. Other periods and the grid stay complete.
  bool get _listStartsToday {
    final today = _day(widget.now());
    return !_grid && _start.isBefore(today) && today.isBefore(_end);
  }

  bool _isPast(CalDavEvent event, DateTime today) {
    DateTime wall(CalDavDateValue value) {
      final shown = studioCalendarDisplayTime(value);
      return DateTime.utc(
        shown.year,
        shown.month,
        shown.day,
        shown.hour,
        shown.minute,
      );
    }

    final midnight = DateTime.utc(today.year, today.month, today.day);
    // An end at midnight belongs to the day before.
    return wall(event.start).isBefore(midnight) &&
        (event.end == null || !wall(event.end!).isAfter(midnight));
  }

  Iterable<_CalendarSource> get _visibleSources => _sources.entries
      .where((entry) => _selection?.contains(entry.key) == true)
      .map((entry) => entry.value);

  _CalendarTarget? _targetFor(_CalendarSource source) {
    final writes = source.writes;
    return writes == null
        ? null
        : (source: source, writes: writes, generation: _generation);
  }

  bool _currentTarget(_CalendarTarget target) {
    final key = target.source.key;
    return mounted &&
        target.generation == _generation &&
        _selection?.contains(key) == true &&
        _freshSources.contains(key) &&
        identical(_sources[key]?.load, target.source.load);
  }

  /// The account's own list, then the names used by its loaded events.
  List<StudioCalendarCategory> _categoryChoices(TaskAccountId account) {
    final offered = _categories[account] ?? const {};
    final used = <String, StudioCalendarCategory>{
      for (final MapEntry(:key, :value) in _agendaCache.entries)
        if (key.source.account == account)
          for (final event in value.events)
            for (final name in event.categories)
              if (!offered.containsKey(name.toLowerCase()))
                name.toLowerCase(): (name: name, color: null),
    };
    return [
      ...offered.values,
      for (final key in used.keys.toList()..sort()) used[key]!,
    ];
  }

  Color _sourceColor(_CalendarSource source, ColorScheme colors) {
    const accents = [
      Color(0xff15896c),
      Color(0xffa83e82),
      Color(0xffbd591c),
      Color(0xff6554c6),
      Color(0xff138595),
      Color(0xffa33f3f),
      Color(0xff7e8217),
    ];
    final slot = source.colorSlot % (accents.length + 1);
    return slot == 0 ? colors.primary : accents[slot - 1];
  }

  ({String label, Color color})? _appearanceOf(
    CalDavEvent event,
    ColorScheme colors,
  ) {
    final source = _eventSources[event];
    final categories = event.categories;
    if (categories.isNotEmpty) {
      final offered = _categories[source?.key.account];
      final color = studioCategoryColor(
        offered?[categories.first.toLowerCase()] ??
            (name: categories.first, color: null),
      );
      return (label: categories.join(', '), color: color);
    }
    return source == null || _visibleSources.length <= 1
        ? null
        : (label: _sourceName(source), color: _sourceColor(source, colors));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(minutes: 2), (_) => _pollCalendar());
    _storage.addListener(_reload);
    studioProductivityAccountChanges.addListener(_accountsChanged);
    studioOrganizerExchangeChanges.addListener(_accountsChanged);
    unawaited(_restorePeriod());
  }

  Future<void> _restorePeriod() async {
    String? saved;
    try {
      saved = await _calendarPeriodPreferences.synchronized(() async {
        final preferences = await SharedPreferences.getInstance();
        return preferences.getString(studioCalendarPeriodPreferenceKey);
      });
    } on Object {
      // Calendar remains available with its default view.
    }
    if (!mounted) return;
    _period =
        StudioCalendarPeriod.values
            .where((period) => period.name == saved)
            .firstOrNull ??
        StudioCalendarPeriod.month;
    _periodLoaded = true;
    await _reload();
  }

  void _selectPeriod(StudioCalendarPeriod period) {
    unawaited(_savePeriod(period));
    if (_period == period) return;
    _period = period;
    unawaited(_reload(rediscover: false));
  }

  Future<void> _savePeriod(StudioCalendarPeriod period) async {
    try {
      final saved = await _calendarPeriodPreferences.synchronized(() async {
        final preferences = await SharedPreferences.getInstance();
        return preferences.setString(
          studioCalendarPeriodPreferenceKey,
          period.name,
        );
      });
      if (saved) return;
    } on Object {
      // The selected range still applies for this session.
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(_label('Calendar range could not be saved.'))),
    );
  }

  void _accountsChanged() {
    _agendaCache.clear();
    unawaited(_reload());
  }

  void _pollCalendar() {
    if (!_busy &&
        _discovered &&
        _visibleSources.isNotEmpty &&
        (!widget.active || ModalRoute.of(context)?.isCurrent == true)) {
      unawaited(_reload(rediscover: false));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _pollCalendar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _storage.removeListener(_reload);
    studioProductivityAccountChanges.removeListener(_accountsChanged);
    studioOrganizerExchangeChanges.removeListener(_accountsChanged);
    _search.dispose();
    _closeConnections();
    super.dispose();
  }

  void _closeConnections() {
    _client?.close();
    _client = null;
    for (final session in _ewsSessions) {
      session.dispose();
    }
    _ewsSessions.clear();
  }

  static DateTime _day(DateTime date, [int offset = 0]) =>
      DateTime(date.year, date.month, date.day + offset);

  void _showCachedRange() {
    final start = _start.toUtc();
    final end = _end.toUtc();
    final eventSources = <CalDavEvent, _CalendarSource>{};
    var unexpanded = 0;
    var hasAgenda = false;
    for (final source in _visibleSources) {
      final agenda = _agendaCache[(source: source.key, start: start, end: end)];
      if (agenda == null) continue;
      hasAgenda = true;
      unexpanded += agenda.unexpandedSeries;
      for (final event in agenda.events) {
        eventSources[event] = source;
      }
    }
    _eventSources = eventSources;
    _agenda = hasAgenda
        ? CalDavAgenda(
            eventSources.keys.toList()..sort(
              (a, b) => _wallOrder(a.start).compareTo(_wallOrder(b.start)),
            ),
            unexpandedSeries: unexpanded,
          )
        : null;
  }

  void _trimCalendarCache(
    DateTime start,
    DateTime end,
    Set<_CalendarKey> visible,
  ) {
    final historical = [
      for (final entry in _agendaCache.entries)
        if (entry.key.start != start ||
            entry.key.end != end ||
            !visible.contains(entry.key.source))
          entry,
    ];
    var count = historical.length;
    var events = historical.fold(
      0,
      (total, entry) => total + entry.value.events.length,
    );
    for (final entry in historical) {
      if (count <= 8 && events <= 6000) break;
      _agendaCache.remove(entry.key);
      count--;
      events -= entry.value.events.length;
    }
  }

  Future<void> _reload({bool rediscover = true}) async {
    if (!_periodLoaded || !mounted) return;
    final generation = ++_generation;
    final revision = _storage.revision;
    bool current() =>
        mounted && generation == _generation && revision == _storage.revision;
    setState(() {
      _busy = true;
      _progressLabel = rediscover || !_discovered
          ? 'Finding calendars'
          : 'Updating calendars';
      _syncProgress = null;
      _error = null;
      _notice = null;
      _issues = rediscover ? [] : _discoveryIssues;
      if (_cacheRevision != revision) {
        _agendaCache.clear();
        _cacheRevision = revision;
      }
      _freshSources.clear();
      _showCachedRange();
    });
    try {
      if (rediscover || !_discovered) {
        _closeConnections();
        _discovered = false;

        SecureStorage? vault;
        var catalog = StudioTaskAccountCatalog({}, null);
        var vaultFailed = false;
        try {
          final loaded = await withoutStudioKeychainPrompt(() async {
            final store = await _storage.storage;
            return (store, await StudioTaskAccountCatalog.load(store));
          });
          vault = loaded.$1;
          catalog = loaded.$2;
        } on Object {
          // A locked or inaccessible credential store must not block an
          // already-connected Exchange session held in memory by Mail.
          vaultFailed = true;
        }
        final exchange = await loadStudioOrganizerExchange(
          _storage,
          catalog,
          directory: widget.mailAccountStore,
        );
        if (!current()) return;
        if (vaultFailed && exchange.isEmpty) {
          throw StateError('Credential store unavailable.');
        }
        final records = {
          ...catalog.records,
          for (final entry in exchange.entries)
            entry.key: entry.value.taskRecord,
        };
        Future<Set<StudioProductivityService>> servicesOf(
          TaskAccountId id,
          Map<String, Object?> record,
        ) async {
          if (vault == null) return studioDefaultServices(id, record);
          try {
            return await withoutStudioKeychainPrompt(
              () => studioAccountServices(vault!, id, record),
            );
          } on Object {
            return studioDefaultServices(id, record);
          }
        }

        final accounts = [
          for (final entry in records.entries)
            if (const {
                  'caldav',
                  'ews',
                  'graph',
                  'google',
                  'jmap',
                }.contains(entry.key.provider) &&
                (await servicesOf(
                  entry.key,
                  entry.value,
                )).contains(StudioProductivityService.calendar))
              entry,
        ];
        if (!current()) return;
        _hasAccounts = accounts.isNotEmpty;
        final sources = <_CalendarKey, _CalendarSource>{};
        final issues = <String>[];
        if (accounts.isNotEmpty) {
          final client = _client =
              accounts.any((entry) => entry.key.provider == 'caldav')
              ? widget.openDavClient?.call() ?? createNativeCalDavClient()
              : null;
          bool authorized() =>
              mounted &&
              identical(_client, client) &&
              revision == _storage.revision;

          final discoveries = await _loadBatches(accounts, (entry) async {
            final account = entry.key;
            var label = 'Calendar account';
            final exchangeRoute = _exchangeCalendarRoute(account, entry.value);
            try {
              label = studioTaskAccountLabel(account, entry.value);
              Future<String?> password() async {
                if (!authorized() || vault == null) return null;
                final fresh = await withoutStudioKeychainPrompt(
                  () => StudioTaskAccountCatalog.load(vault!),
                );
                if (!authorized()) return null;
                final record = fresh.records[account];
                const route = [
                  'url',
                  'login',
                  'domain',
                  'mailbox',
                  'davProfile',
                ];
                if (record == null ||
                    route.any((field) => record[field] != entry.value[field])) {
                  return null;
                }
                return record['secret'] as String?;
              }

              final route = exchange[account];
              final result = switch (account.provider) {
                'ews' => await _discoverEws(
                  account,
                  entry.value,
                  label,
                  route?.readPassword ?? password,
                  route: route,
                ),
                'graph' || 'google' => await _discoverCloudCalendar(
                  account,
                  entry.value,
                  label,
                  vault,
                ),
                'jmap' => await _discoverJmapCalendar(
                  account,
                  entry.value,
                  label,
                  password,
                ),
                _ => await _discoverDav(
                  account,
                  entry.value,
                  label,
                  client!,
                  password,
                ),
              };
              return (
                label: label,
                exchangeRoute: exchangeRoute,
                result: result,
              );
            } on Object {
              return (
                label: label,
                exchangeRoute: exchangeRoute,
                result: const TaskFailure<List<_CalendarSource>>(
                  TaskProblem(TaskProblemCode.invalidInput),
                ),
              );
            }
          }, current);
          if (!current()) return;
          final availableActiveSync = <_ExchangeCalendarMailbox>{
            for (final discovery in discoveries)
              if (discovery.exchangeRoute case (
                activeSync: true,
                :final mailbox,
              ))
                if (discovery.result case TaskSuccess(
                  :final value,
                ) when value.isNotEmpty)
                  mailbox,
          };
          for (final discovery in discoveries) {
            switch (discovery.result) {
              case TaskSuccess(:final value):
                sources.addEntries(
                  value.map((source) => MapEntry(source.key, source)),
                );
              case TaskFailure(:final problem):
                if (discovery.exchangeRoute
                    case (activeSync: false, :final mailbox)
                    when problem.code == TaskProblemCode.permissionDenied &&
                        availableActiveSync.contains(mailbox)) {
                  continue;
                }
                issues.add('${discovery.label} · ${_problem(problem.code)}');
            }
          }
        }
        if (!current()) return;
        final preferred = await studioOrganizerDefault(
          StudioProductivityService.calendar,
        );
        if (!current()) return;
        final firstByAccount = <TaskAccountId, _CalendarKey>{};
        for (final key in sources.keys) {
          firstByAccount.putIfAbsent(key.account, () => key);
        }
        final initial =
            firstByAccount.keys
                .where((id) => studioOrganizerTaskPreference(id) == preferred)
                .firstOrNull ??
            catalog.active;
        final first =
            firstByAccount[initial] ?? firstByAccount.values.firstOrNull;
        final automatic = {
          ?first,
          for (final id in exchange.keys) ?firstByAccount[id],
        };
        setState(() {
          _discovered = true;
          _sources = sources;
          _discoveryIssues = issues;
          _issues = issues;
          final selected = _selection;
          if (_allCalendarAccounts) {
            _selection = firstByAccount.values.toSet();
          } else if (!_customCalendarSelection ||
              selected == null ||
              (selected.isNotEmpty && !selected.any(sources.containsKey))) {
            _selection = automatic;
          } else {
            _selection = selected.where(sources.containsKey).toSet();
          }
          _showCachedRange();
        });
      }

      final visible = _visibleSources.toList(growable: false);
      if (visible.isEmpty) return;
      final start = _start.toUtc();
      final end = _end.toUtc();
      var done = 0;
      setState(() {
        _progressLabel = 'Updating calendars';
        _syncProgress = (done: 0, total: visible.length);
      });
      final results = await _loadBatches(visible, (source) async {
        final result = await source.load(start, end);
        if (current()) {
          setState(() => _syncProgress = (done: ++done, total: visible.length));
        }
        return (source: source, result: result);
      }, current);
      if (!current()) return;
      final issues = [..._discoveryIssues];
      for (final item in results) {
        switch (item.result) {
          case TaskSuccess(:final value):
            _freshSources.add(item.source.key);
            final key = (source: item.source.key, start: start, end: end);
            _agendaCache.remove(key);
            _agendaCache[key] = value;
          case TaskFailure(:final problem):
            issues.add(
              '${_sourceName(item.source)} · ${_problem(problem.code)}',
            );
        }
      }
      _trimCalendarCache(
        start,
        end,
        visible.map((source) => source.key).toSet(),
      );
      setState(() {
        _issues = issues;
        _showCachedRange();
      });
    } on Object {
      if (current()) {
        setState(() => _error = _label('Calendar could not load.'));
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  Future<TaskResult<List<_CalendarSource>>> _discoverCloudCalendar(
    TaskAccountId account,
    Map<String, Object?> record,
    String label,
    SecureStorage? vault,
  ) async {
    if (vault == null) {
      return const TaskFailure(
        TaskProblem(TaskProblemCode.authenticationRequired),
      );
    }
    final refreshKey = 'crispoffice.tasks.refresh.${account.value}';
    final refreshToken = await withoutStudioKeychainPrompt(
      () => vault.read(refreshKey),
    );
    if (refreshToken == null || refreshToken.isEmpty) {
      return const TaskFailure(
        TaskProblem(TaskProblemCode.authenticationRequired),
      );
    }
    final microsoft = account.provider == 'graph';
    final mail = MailAccountId(
      account.value,
      profile: MailProfileId('calendar', hostId: 'crispoffice'),
    );
    final session = MailAccountSession(mail);
    _ewsSessions.add(session);
    final config = MailOAuthConfiguration(
      service: microsoft
          ? MailCloudService.microsoft365
          : MailCloudService.gmail,
      clientId: record['client'] as String? ?? '',
      clientSecret: record['googleDesktopSecret'] as String?,
      tasksOnly: record['tasksOnly'] != false,
      googleTaskWrites: !microsoft && record['writes'] == true,
      includeCalendar: true,
      includeContacts: record['includeContacts'] == true,
      includeMailboxSettings:
          microsoft && record['includeMailboxSettings'] == true,
    );
    final tokens = restoreTasksCloud(
      configuration: config,
      account: mail,
      refreshToken: refreshToken,
      saveRefreshToken: (next) async {
        await withoutStudioKeychainPrompt(() => vault.write(refreshKey, next));
      },
    );
    final EwsCalendarWriter reader = microsoft
        ? createGraphCalendarReader(
            account: account,
            mailAccount: mail,
            tokens: tokens,
          )
        : createGoogleCalendarReader(
            account: account,
            mailAccount: mail,
            tokens: tokens,
            mailboxAddress: record['mailbox'] as String?,
          );
    final calendars = await reader.calendars(session.begin());
    if (session.isDisposed) {
      tokens.dispose();
      return const TaskFailure(TaskProblem(TaskProblemCode.staleOperation));
    }
    if (calendars case TaskFailure(:final problem)) return TaskFailure(problem);
    final entries = (calendars as TaskSuccess<List<EwsCalendar>>).value;
    final queue = AsyncLock();
    final observations = Expando<EwsCalendarEvent>();
    CalDavEvent observe(EwsCalendarEvent original) {
      final display = _ewsEvent(original);
      observations[display] = original;
      return display;
    }

    return TaskSuccess([
      for (final calendar in entries)
        _source(
          key: (account: account, id: calendar.id.value),
          name: calendar.name,
          label: label,
          load: (start, end) => queue.synchronized(() async {
            if (session.isDisposed) {
              return const TaskFailure(
                TaskProblem(TaskProblemCode.staleOperation),
              );
            }
            return switch (await reader.agenda(
              calendar.id,
              start: start,
              end: end,
              lease: session.begin(),
            )) {
              TaskFailure(:final problem) => TaskFailure(problem),
              TaskSuccess(:final value) => TaskSuccess(
                CalDavAgenda(value.map(observe).toList(), unexpandedSeries: 0),
              ),
            };
          }),
          writes: _ewsWrites(reader, calendar, observations, session, queue),
        ),
    ]);
  }

  Future<TaskResult<List<_CalendarSource>>> _discoverJmapCalendar(
    TaskAccountId account,
    Map<String, Object?> record,
    String label,
    Future<String?> Function() password,
  ) async {
    final mail = MailAccountId(
      account.value,
      profile: MailProfileId('calendar', hostId: 'crispoffice'),
    );
    final session = MailAccountSession(mail);
    _ewsSessions.add(session);
    final reference = MailCredentialReference(
      account: mail,
      key: 'jmap-calendar',
    );
    final credentials = StudioEwsCredentials(
      reference,
      () async => session.isDisposed ? null : await password(),
    );
    final auth = (record['auth'] as String? ?? '').toLowerCase() == 'basic'
        ? MailJmapAuthentication.basic
        : MailJmapAuthentication.bearer;
    final reader = createJmapCalendarReader(
      taskAccount: account,
      configuration: MailJmapConfiguration(
        account: mail,
        sessionEndpoint: Uri.parse(record['url'] as String),
        username: record['login'] as String,
        credential: reference,
        authentication: auth,
        mailboxAddress: record['mailbox'] as String?,
      ),
      credentialStore: credentials,
    );
    final calendars = await reader.calendars(session.begin());
    if (session.isDisposed) {
      return const TaskFailure(TaskProblem(TaskProblemCode.staleOperation));
    }
    if (calendars case TaskFailure(:final problem)) return TaskFailure(problem);
    final entries = (calendars as TaskSuccess<List<EwsCalendar>>).value;
    final queue = AsyncLock();
    final observations = Expando<EwsCalendarEvent>();
    CalDavEvent observe(EwsCalendarEvent original) {
      final display = _ewsEvent(original);
      observations[display] = original;
      return display;
    }

    return TaskSuccess([
      for (final calendar in entries)
        _source(
          key: (account: account, id: calendar.id.value),
          name: calendar.name,
          label: label,
          load: (start, end) => queue.synchronized(() async {
            if (session.isDisposed) {
              return const TaskFailure(
                TaskProblem(TaskProblemCode.staleOperation),
              );
            }
            return switch (await reader.agenda(
              calendar.id,
              start: start,
              end: end,
              lease: session.begin(),
            )) {
              TaskFailure(:final problem) => TaskFailure(problem),
              TaskSuccess(:final value) => TaskSuccess(
                CalDavAgenda(value.map(observe).toList(), unexpandedSeries: 0),
              ),
            };
          }),
          writes: _ewsWrites(reader, calendar, observations, session, queue),
        ),
    ]);
  }

  Future<TaskResult<List<_CalendarSource>>> _discoverDav(
    TaskAccountId account,
    Map<String, Object?> record,
    String label,
    http.Client client,
    Future<String?> Function() password,
  ) async {
    final provider = CalDavCalendarProvider(
      account: account,
      settings: studioDavSettings(record, useTaskCollection: false),
      client: client,
      appPassword: password,
    );
    return switch (await provider.discoverCalendars()) {
      TaskFailure(:final problem) => TaskFailure(problem),
      TaskSuccess(:final value) => TaskSuccess([
        for (final calendar in value)
          _source(
            key: _calendarKey(calendar),
            name: calendar.name,
            label: label,
            load: (start, end) =>
                provider.agenda(calendar, start: start, end: end),
            writes: _davWrites(provider, calendar),
          ),
      ]),
    };
  }

  _CalendarWrites? _davWrites(
    CalDavCalendarProvider provider,
    CalDavCalendar calendar,
  ) {
    if (!calendar.canCreate && !calendar.canUpdate && !calendar.canDelete) {
      return null;
    }
    return (
      canCreate: calendar.canCreate,
      canUpdate: calendar.canUpdate,
      canDelete: calendar.canDelete,
      requiresEnd: false,
      canDeleteEvent: (_) => calendar.canDelete,
      canEditCategories: true,
      respondToMeeting: null,
      hasRevision: (event) =>
          !event.isRecurring &&
          event.recurrenceId == null &&
          !event.isMeeting &&
          provider.hasEventRevision(calendar, event),
      create: (fields, _) {
        final random = Random.secure();
        final id = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        return provider.createEvent(
          calendar,
          operationId: id,
          fields: fields,
          timestamp: DateTime.now(),
        );
      },
      open: (event) async =>
          switch (await provider.openEvent(calendar, event)) {
            TaskFailure(:final problem) => TaskFailure(problem),
            TaskSuccess(:final value) => TaskSuccess((
              event: value.event,
              update: (fields, _) => provider.updateEvent(
                value,
                fields: fields,
                timestamp: DateTime.now(),
              ),
              delete: (_) => provider.deleteEvent(value),
            )),
          },
    );
  }

  Future<TaskResult<List<_CalendarSource>>> _discoverEws(
    TaskAccountId account,
    Map<String, Object?> record,
    String label,
    Future<String?> Function() password, {
    StudioOrganizerExchangeRoute? route,
  }) async {
    final mail = MailAccountId(
      account.value,
      profile: MailProfileId('calendar', hostId: 'crispoffice'),
    );
    final reference = MailCredentialReference(
      account: mail,
      key: 'ews-calendar',
    );
    final configuration =
        route?.configuration(reference) ??
        MailEwsConfiguration(
          verifyActiveSyncInactivityLock: verifyStudioExchangeInactivityLock,
          activeSyncStateStore: studioActiveSyncStateStore,
          account: mail,
          endpoint: Uri.parse(record['url'] as String),
          username: record['login'] as String,
          domain: record['domain'] as String,
          credential: reference,
          mailboxAddress: record['mailbox'] as String?,
        );
    final session = MailAccountSession(mail);
    _ewsSessions.add(session);
    final credentials = StudioEwsCredentials(reference, () async {
      if (session.isDisposed) return null;
      final secret = await withoutStudioKeychainPrompt(password);
      return session.isDisposed ? null : secret;
    });
    final reader =
        widget.openEwsReader?.call(account, configuration, credentials) ??
        createEwsCalendarReader(
          account: account,
          configuration: configuration,
          credentialStore: credentials,
          enableDeletes: record['ewsCalendarDeletes'] == true,
        );
    final calendars = await reader.calendars(session.begin());
    if (session.isDisposed) {
      return const TaskFailure(TaskProblem(TaskProblemCode.staleOperation));
    }
    if (calendars case TaskFailure(:final problem)) return TaskFailure(problem);
    final entries = (calendars as TaskSuccess<List<EwsCalendar>>).value;
    if (reader case final EwsCategoryListReader lists) {
      // Colors and choices are optional, so a failure keeps the last list.
      final result = await lists.categoryList(session.begin());
      if (result case TaskSuccess(:final value) when !session.isDisposed) {
        _categories[account] = {
          for (final (:name, :color) in value)
            name.toLowerCase(): (
              name: name,
              color: color == null ? null : studioOutlookCategoryColors[color],
            ),
        };
      }
    }
    // The native EWS connection runs one operation at a time per account.
    final queue = AsyncLock();
    final observations = Expando<EwsCalendarEvent>();
    CalDavEvent observe(EwsCalendarEvent original) {
      final display = _ewsEvent(original);
      observations[display] = original;
      return display;
    }

    return TaskSuccess([
      for (final calendar in entries)
        _source(
          key: (account: account, id: calendar.id.value),
          name: calendar.name,
          label: label,
          load: (start, end) => queue.synchronized(() async {
            if (session.isDisposed) {
              return const TaskFailure(
                TaskProblem(TaskProblemCode.staleOperation),
              );
            }
            return switch (await reader.agenda(
              calendar.id,
              start: start,
              end: end,
              lease: session.begin(),
            )) {
              TaskFailure(:final problem) => TaskFailure(problem),
              TaskSuccess(:final value) => TaskSuccess(
                CalDavAgenda(value.map(observe).toList(), unexpandedSeries: 0),
              ),
            };
          }),
          writes: reader is EwsCalendarWriter
              ? _ewsWrites(reader, calendar, observations, session, queue)
              : null,
        ),
    ]);
  }

  _CalendarWrites _ewsWrites(
    EwsCalendarWriter writer,
    EwsCalendar calendar,
    Expando<EwsCalendarEvent> observations,
    MailAccountSession session,
    AsyncLock queue,
  ) {
    Future<TaskResult<T>> run<T>(
      Future<TaskResult<T>> Function(MailOperationLease) action, [
      bool Function()? current,
    ]) => queue.synchronized(() async {
      if (session.isDisposed || current?.call() == false) {
        return const TaskFailure(
          TaskProblem(
            TaskProblemCode.staleOperation,
            mutationMayHaveOccurred: false,
          ),
        );
      }
      return action(session.begin());
    });

    Future<TaskResult<TaskUnit>> save(
      CalDavEventFields fields,
      bool Function()? current, {
      EwsCalendarEvent? observed,
      CalDavEvent? original,
    }) async {
      final start = fields.start;
      final end = fields.end;
      final allDay = start.kind == CalDavDateKind.date;
      if ((!allDay && start.kind != CalDavDateKind.utc) ||
          end == null ||
          end.kind != start.kind) {
        return const TaskFailure(
          TaskProblem(
            TaskProblemCode.invalidInput,
            mutationMayHaveOccurred: false,
          ),
        );
      }
      DateTime instant(
        CalDavDateValue value,
        CalDavDateValue? previous,
        DateTime? observedTime,
        DateTime? observedDay,
      ) {
        // Preserve the exact server instant when the displayed value is unchanged.
        if (value.kind == previous?.kind && value.value == previous?.value) {
          return observedTime!;
        }
        final date = studioCalendarDisplayTime(value);
        if (!allDay || observedDay == null) return date.toUtc();
        final local = observedTime!.toLocal();
        final localMidnight = DateTime(
          observedDay.year,
          observedDay.month,
          observedDay.day,
        );
        if (local == localMidnight) {
          return DateTime(date.year, date.month, date.day).toUtc();
        }
        // The agenda supplies the civil date and instant, which together
        // carry the original offset for events in another zone.
        return date.add(observedTime.difference(observedDay));
      }

      final values = (
        title: fields.title,
        start: instant(
          start,
          original?.start,
          observed?.start,
          observed?.allDayStart,
        ),
        end: instant(end, original?.end, observed?.end, observed?.allDayEnd),
        location: fields.location,
        description: fields.description,
        allDay: allDay,
      );
      if (writer is EwsCalendarCategoryWriter) {
        return run(
          (lease) => observed == null
              ? writer.createAppointment(
                  calendar.id,
                  values,
                  lease,
                  canWrite: current,
                  categories: fields.categories,
                )
              : writer.updateAppointment(
                  calendar.id,
                  observed,
                  values,
                  lease,
                  canWrite: current,
                  categories: fields.categories,
                ),
          current,
        );
      }
      return run(
        (lease) => observed == null
            ? writer.createAppointment(
                calendar.id,
                values,
                lease,
                canWrite: current,
              )
            : writer.updateAppointment(
                calendar.id,
                observed,
                values,
                lease,
                canWrite: current,
              ),
        current,
      );
    }

    final EwsCalendarMeetingResponder? meetingResponder =
        writer is EwsCalendarMeetingResponder
        ? writer as EwsCalendarMeetingResponder
        : null;

    return (
      canCreate: true,
      canUpdate: true,
      canDelete: writer.canDeleteAppointments,
      requiresEnd: true,
      canDeleteEvent: (event) =>
          writer.canDeleteAppointments &&
          !event.isMeeting &&
          !event.isRecurring,
      canEditCategories: writer is EwsCalendarCategoryWriter,
      respondToMeeting: meetingResponder == null
          ? null
          : (event, response) async {
              final snapshot = observations[event];
              if (snapshot == null) {
                return const TaskFailure(
                  TaskProblem(TaskProblemCode.staleOperation),
                );
              }
              final result = await run(
                (lease) => meetingResponder.respondToMeetingInvite(
                  calendar.id,
                  snapshot,
                  response,
                  lease,
                ),
              );
              return switch (result) {
                TaskSuccess() => const TaskSuccess(TaskUnit.value),
                TaskFailure(:final problem) => TaskFailure(problem),
              };
            },
      hasRevision: (event) => observations[event]?.appointmentRevision != null,
      create: (fields, current) => save(fields, current),
      open: (event) async {
        final snapshot = observations[event];
        if (snapshot == null || snapshot.appointmentRevision == null) {
          return const TaskFailure(TaskProblem(TaskProblemCode.staleOperation));
        }
        final result = await run(
          (lease) => writer.openAppointment(calendar.id, snapshot, lease),
        );
        if (result case TaskFailure(:final problem)) {
          return TaskFailure(problem);
        }
        final current = (result as TaskSuccess<EwsCalendarEvent>).value;
        final display = _ewsEvent(current);
        return TaskSuccess((
          event: display,
          update: (fields, allowed) =>
              save(fields, allowed, observed: current, original: display),
          delete: (allowed) => run(
            (lease) => writer.deleteAppointment(
              calendar.id,
              current,
              lease,
              canWrite: allowed,
            ),
            allowed,
          ),
        ));
      },
    );
  }

  _CalendarSource _source({
    required _CalendarKey key,
    required String name,
    required String label,
    required Future<TaskResult<CalDavAgenda>> Function(DateTime, DateTime) load,
    _CalendarWrites? writes,
  }) => (
    key: key,
    name: name,
    accountLabel: label,
    colorSlot: _colorSlots.putIfAbsent(key, () => _colorSlots.length),
    load: load,
    writes: writes,
  );

  static CalDavEvent _ewsEvent(EwsCalendarEvent event) {
    CalDavDateValue date(DateTime instant, DateTime? civil) =>
        CalDavDateValue.fromTaskDate(
          civil == null
              ? TaskDateTime(
                  instant.toIso8601String().substring(0, 19),
                  timeZone: 'UTC',
                )
              : TaskDate(civil.year, civil.month, civil.day),
        );
    return CalDavEvent(
      uid: event.id,
      title: event.title,
      start: date(event.start, event.allDayStart),
      end: date(event.end, event.allDayEnd),
      location: event.location,
      description: event.description,
      categories: event.categories,
      isRecurring: event.isRecurring,
      isMeeting: event.isMeeting,
    );
  }

  static Future<List<R>> _loadBatches<T, R>(
    List<T> items,
    Future<R> Function(T) fetch,
    bool Function() current,
  ) async {
    const batchSize = 4;
    final results = <R>[];
    for (var index = 0; index < items.length && current(); index += batchSize) {
      results.addAll(
        await Future.wait(items.skip(index).take(batchSize).map(fetch)),
      );
    }
    return results;
  }

  static DateTime _wallOrder(CalDavDateValue value) {
    final date = studioCalendarDisplayTime(value);
    return DateTime.utc(
      date.year,
      date.month,
      date.day,
      date.hour,
      date.minute,
      date.second,
    );
  }

  String _sourceName(_CalendarSource source) =>
      '${source.name} (${source.accountLabel})';

  void _navigate([int? direction]) {
    _anchor = direction == null
        ? _day(DateTime.now())
        : _period.advance(_anchor, direction);
    unawaited(_reload(rediscover: false));
  }

  void _showDay(DateTime day) {
    if (_busy) return;
    _period = StudioCalendarPeriod.day;
    _anchor = _day(day);
    unawaited(_reload(rediscover: false));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
      initialDate: _anchor,
    );
    if (!mounted || picked == null || _busy) return;
    _anchor = _day(picked);
    await _reload(rediscover: false);
  }

  _CalendarTarget? _mutationTarget(CalDavEvent event) {
    final source = _eventSources[event];
    if (_busy ||
        source == null ||
        event.hasDuration ||
        (event.start.kind != CalDavDateKind.utc &&
            event.start.kind != CalDavDateKind.date)) {
      return null;
    }
    final target = _targetFor(source);
    return target != null &&
            _currentTarget(target) &&
            target.writes.hasRevision(event)
        ? target
        : null;
  }

  StudioStrings get _strings => StudioStrings(widget.language);
  String _label(String text) => _strings.productivity(text);

  Future<T?> _showCalendarDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) => showStudioKeyboardDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (_) => Directionality(
      textDirection: widget.language == StudioLanguage.ar
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: Builder(builder: builder),
    ),
  );

  Future<void> _showEvent(CalDavEvent event) async {
    final strings = _strings;
    final title = event.title.isEmpty ? strings.calendarUntitled : event.title;
    final source = _eventSources[event];
    final target = _mutationTarget(event);
    final canEdit = target?.writes.canUpdate == true;
    final canDelete = target?.writes.canDeleteEvent(event) == true;
    final meetingTarget =
        source == null || !event.isMeeting || event.isRecurring
        ? null
        : _targetFor(source);
    final respondToMeeting =
        meetingTarget != null && _currentTarget(meetingTarget)
        ? meetingTarget.writes.respondToMeeting
        : null;
    final attendeeLabels = [
      for (final attendee in event.attendees)
        if (attendee.participationStatus case final status?)
          '${attendee.label} · ${strings.calendarEventStatus(status)}'
        else
          attendee.label,
    ];
    final action = await _showCalendarDialog<_EventAction>(
      builder: (context) {
        Widget detail(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              SelectableText(value),
            ],
          ),
        );
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: ListBody(
                children: [
                  if (source != null)
                    detail(strings.calendarName, _sourceName(source)),
                  detail(
                    strings.calendarStarts,
                    _format(event.start, showLocalZone: true),
                  ),
                  if (event.end case final end?
                      when end.kind != CalDavDateKind.date)
                    detail(
                      strings.calendarEnds,
                      _format(end, showLocalZone: true),
                    ),
                  if (event.end?.toTaskDate() case TaskDate(
                    :final year,
                    :final month,
                    :final day,
                  ))
                    if (DateTime.utc(year, month, day - 1) case final last
                        when studioCalendarDisplayTime(
                          event.start,
                        ).isBefore(last))
                      detail(
                        strings.calendarThrough,
                        strings.calendarDateLabel(last),
                      ),
                  if (event.isRecurring || event.recurrenceId != null)
                    detail(
                      strings.calendarRecurrence,
                      strings.calendarOccurrence,
                    ),
                  if (event.isMeeting)
                    detail(strings.calendarEventType, strings.calendarMeeting),
                  if (event.status case final status? when status.isNotEmpty)
                    detail(
                      strings.calendarStatus,
                      strings.calendarEventStatus(status),
                    ),
                  if (event.location case final location?
                      when location.isNotEmpty)
                    detail(strings.calendarLocation, location),
                  if (event.categories.isNotEmpty)
                    detail(
                      strings.calendarCategories,
                      event.categories.join(', '),
                    ),
                  if (event.organizer case final organizer?)
                    detail(strings.calendarOrganizer, organizer.label),
                  if (attendeeLabels.isNotEmpty)
                    detail(
                      strings.calendarAttendees,
                      attendeeLabels.join('\n'),
                    ),
                  if (event.description case final description?
                      when description.trim().isNotEmpty)
                    detail(strings.calendarDescription, description),
                  if (respondToMeeting != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const ValueKey('calendar-meeting-accept'),
                            onPressed: () =>
                                Navigator.pop(context, _EventAction.accept),
                            icon: const Icon(Icons.check_outlined, size: 18),
                            label: Text(strings.calendarAccept),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('calendar-meeting-tentative'),
                            onPressed: () =>
                                Navigator.pop(context, _EventAction.tentative),
                            icon: const Icon(Icons.help_outline, size: 18),
                            label: Text(strings.calendarTentative),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('calendar-meeting-decline'),
                            onPressed: () =>
                                Navigator.pop(context, _EventAction.decline),
                            icon: const Icon(Icons.close_outlined, size: 18),
                            label: Text(strings.calendarDecline),
                          ),
                        ],
                      ),
                    ),
                  if (!canEdit) Text(strings.calendarReadOnly),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              autofocus: !canEdit,
              child: Text(strings.close),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, _EventAction.followUp),
              icon: const Icon(Icons.add_task_outlined),
              label: Text(strings.calendarFollowUp),
            ),
            if (canDelete)
              TextButton(
                onPressed: () => Navigator.pop(context, _EventAction.delete),
                child: Text(strings.calendarDelete),
              ),
            if (canEdit)
              FilledButton.icon(
                autofocus: true,
                onPressed: () => Navigator.pop(context, _EventAction.edit),
                icon: const Icon(Icons.edit_outlined),
                label: Text(strings.calendarEdit),
              ),
          ],
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == _EventAction.accept ||
        action == _EventAction.tentative ||
        action == _EventAction.decline) {
      if (meetingTarget != null &&
          respondToMeeting != null &&
          _currentTarget(meetingTarget)) {
        final response = switch (action) {
          _EventAction.accept => EwsMeetingResponse.accept,
          _EventAction.tentative => EwsMeetingResponse.tentative,
          _EventAction.decline => EwsMeetingResponse.decline,
          _ => EwsMeetingResponse.tentative,
        };
        final problem = await _saveEvent(
          meetingTarget,
          () => respondToMeeting(event, response),
          success: strings.calendarMeetingResponded,
        );
        if (_currentTarget(meetingTarget) && problem != null) {
          setState(() => _notice = _writeProblem(problem));
        }
      }
      return;
    }
    if (action != _EventAction.followUp) {
      if (target != null && _currentTarget(target)) {
        if (action == _EventAction.edit) {
          await _editEvent(event: event);
        } else {
          await _deleteEvent(target, event);
        }
      }
      return;
    }
    final day = studioCalendarDisplayTime(event.start);
    await createStudioFollowUpTask(
      context,
      title: title,
      language: widget.language,
      due: TaskDate(day.year, day.month, day.day),
      notes: event.location,
    );
  }

  Future<_EditableAppointment?> _openEditable(
    _CalendarTarget target,
    CalDavEvent event,
  ) async {
    setState(() {
      _busy = true;
      _progressLabel = 'Loading event';
      _syncProgress = null;
      _notice = null;
    });
    try {
      final result = await target.writes.open(event);
      if (!_currentTarget(target)) return null;
      return switch (result) {
        TaskSuccess(:final value) => value,
        TaskFailure(:final problem) => _reportUneditable(problem),
      };
    } finally {
      if (_currentTarget(target)) setState(() => _busy = false);
    }
  }

  _EditableAppointment? _reportUneditable(TaskProblem problem) {
    _notice = _writeProblem(problem);
    return null;
  }

  Future<void> _editEvent({
    CalDavEvent? event,
    DateTime? startsAt,
    CalDavEvent? draft,
    bool Function()? canSave,
  }) async {
    if (_busy || canSave?.call() == false) return;
    final target = event == null
        ? await _chooseCreationTarget()
        : _mutationTarget(event);
    if (target == null ||
        !_currentTarget(target) ||
        canSave?.call() == false ||
        _busy ||
        (event == null ? !target.writes.canCreate : !target.writes.canUpdate)) {
      return;
    }
    final editable = event == null ? null : await _openEditable(target, event);
    if (!mounted ||
        !_currentTarget(target) ||
        (event != null && editable == null)) {
      return;
    }
    await _showCalendarDialog<void>(
      barrierDismissible: false,
      builder: (_) => StudioCalendarEditor(
        initial:
            startsAt ?? DateTime(_anchor.year, _anchor.month, _anchor.day, 9),
        calendarName: _visibleSources.length > 1
            ? _sourceName(target.source)
            : target.source.name,
        requiresEnd: target.writes.requiresEnd,
        editHint: switch (editable?.event) {
          CalDavEvent(isMeeting: true, isRecurring: true) =>
            '${_strings.calendarEditOccurrence} ${_strings.calendarMeetingSaveOnly}',
          CalDavEvent(isMeeting: true) => _strings.calendarMeetingSaveOnly,
          CalDavEvent(isRecurring: true) => _strings.calendarEditOccurrence,
          _ => null,
        },
        language: widget.language,
        canEditCategories: target.writes.canEditCategories,
        categories: _categoryChoices(target.source.key.account),
        event: editable?.event ?? draft,
        save: (fields) async {
          if (canSave?.call() == false) {
            return (message: _strings.calendarGrantExpired, retryable: false);
          }
          return _submitEvent(target, editable, fields, current: canSave);
        },
      ),
    );
  }

  Future<_CalendarTarget?> _chooseCreationTarget() async {
    final writable = _visibleSources
        .where(
          (source) =>
              source.writes?.canCreate == true &&
              _freshSources.contains(source.key),
        )
        .toList();
    if (writable.isEmpty) return null;
    if (writable.length == 1) return _targetFor(writable.single);
    final generation = _generation;
    final source = await _showCalendarDialog<_CalendarSource>(
      builder: (context) => SimpleDialog(
        title: Text(_strings.calendarChooseEventCalendar),
        children: [
          for (final calendar in writable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, calendar),
              child: Text(_sourceName(calendar)),
            ),
        ],
      ),
    );
    return mounted && generation == _generation && source != null
        ? _targetFor(source)
        : null;
  }

  Future<StudioCalendarSaveFailure?> _submitEvent(
    _CalendarTarget target,
    _EditableAppointment? editable,
    CalDavEventFields fields, {
    bool Function()? current,
  }) async {
    final problem = await _writeAppointment(
      target,
      editable,
      fields,
      current: current,
    );
    if (problem == null) return null;
    return (
      message: _writeProblem(problem),
      retryable:
          problem.mutationMayHaveOccurred != true &&
          (problem.code == TaskProblemCode.invalidInput ||
              problem.code == TaskProblemCode.throttled),
    );
  }

  Future<TaskProblem?> _writeAppointment(
    _CalendarTarget target,
    _EditableAppointment? editable,
    CalDavEventFields fields, {
    bool Function()? current,
  }) {
    bool allowed() => _currentTarget(target) && current?.call() != false;
    return _saveEvent(
      target,
      () => (editable?.update ?? target.writes.create)(fields, allowed),
      success: editable == null
          ? _strings.calendarEventCreated
          : _strings.calendarEventSaved,
      date: studioCalendarDisplayTime(fields.start),
    );
  }

  ProductivityApprovalOutcome _approvalOutcome(TaskProblem? problem) =>
      switch (problem) {
        null => ProductivityApprovalOutcome.saved,
        TaskProblem(mutationMayHaveOccurred: true) =>
          ProductivityApprovalOutcome.unconfirmed,
        _ => ProductivityApprovalOutcome.rejected,
      };

  Future<void> _deleteEvent(_CalendarTarget target, CalDavEvent event) async {
    if (_busy || !target.writes.canDeleteEvent(event)) return;
    final editable = await _openEditable(target, event);
    if (!mounted || !_currentTarget(target) || editable == null) return;
    final confirmed = await _showCalendarDialog<bool>(
      builder: (context) => AlertDialog(
        title: Text(_strings.calendarConfirmDelete),
        content: Text(
          editable.event.title.isEmpty
              ? _strings.calendarUntitled
              : editable.event.title,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            autofocus: true,
            child: Text(_strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_strings.calendarDeleteEvent),
          ),
        ],
      ),
    );
    if (confirmed != true || !_currentTarget(target) || _busy) return;
    final problem = await _saveEvent(
      target,
      () => editable.delete(() => _currentTarget(target)),
      success: _strings.calendarEventDeleted,
    );
    if (_currentTarget(target) && problem != null) {
      setState(() => _notice = _writeProblem(problem));
    }
  }

  Future<TaskProblem?> _saveEvent(
    _CalendarTarget target,
    Future<TaskResult<TaskUnit>> Function() operation, {
    required String success,
    DateTime? date,
  }) async {
    const retired = TaskProblem(TaskProblemCode.staleOperation);
    if (!_currentTarget(target) || _busy) return retired;
    setState(() {
      _busy = true;
      _progressLabel = 'Saving calendar changes';
      _syncProgress = null;
      _notice = null;
    });
    try {
      final result = await operation();
      if (!_currentTarget(target)) return retired;
      if (result case TaskFailure(:final problem)) return problem;
      if (date != null) _anchor = _day(date);
      await _reload(rediscover: false);
      if (mounted && _generation == target.generation + 1) {
        setState(() => _notice = success);
      }
      return null;
    } finally {
      if (_currentTarget(target)) setState(() => _busy = false);
    }
  }

  String _writeProblem(TaskProblem problem) {
    if (problem.mutationMayHaveOccurred == true) {
      return _strings.calendarWriteUncertain;
    }
    return switch (problem.code) {
      TaskProblemCode.conflict => _strings.calendarWriteConflict,
      TaskProblemCode.unsupported => _strings.calendarWriteUnsupported,
      TaskProblemCode.permissionDenied =>
        _strings.calendarWritePermissionDenied,
      TaskProblemCode.invalidInput => _strings.calendarWriteInvalid,
      TaskProblemCode.throttled => _strings.calendarRetryLater,
      TaskProblemCode.staleOperation => _strings.calendarWriteStale,
      TaskProblemCode.authenticationRequired => _problem(problem.code),
      _ => _strings.calendarWriteFailed,
    };
  }

  String _problem(TaskProblemCode code) => switch (code) {
    TaskProblemCode.authenticationRequired => _strings.calendarReconnect,
    TaskProblemCode.permissionDenied => _label(
      'This account cannot read the calendar.',
    ),
    TaskProblemCode.throttled => _strings.calendarRetryLater,
    TaskProblemCode.quotaExceeded => _label(
      'Too many events. Try a shorter date range.',
    ),
    TaskProblemCode.unsupported => _label(
      'This calendar connection is unavailable on this platform.',
    ),
    _ => _label('Calendar could not load.'),
  };

  Widget _accountMenu(List<_CalendarSource> visible) {
    final accounts = {
      for (final source in _sources.values)
        source.key.account: source.accountLabel,
    };
    final scope = visible.map((source) => source.key.account).toSet();
    const all = 'all';
    final strings = StudioStrings(widget.language);
    return PopupMenuButton<Object>(
      key: const ValueKey('studio-calendar-account-menu'),
      enabled: !_busy,
      tooltip: strings.productivity('Calendar accounts'),
      onSelected: (account) {
        final firstByAccount = <TaskAccountId, _CalendarKey>{};
        for (final key in _sources.keys) {
          if (account == all || key.account == account) {
            firstByAccount.putIfAbsent(key.account, () => key);
          }
        }
        _allCalendarAccounts = account == all;
        _customCalendarSelection = account != all;
        _selection = firstByAccount.values.toSet();
        unawaited(_reload(rediscover: false));
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: all,
          child: Text(strings.productivity('All accounts')),
        ),
        for (final MapEntry(:key, :value) in accounts.entries)
          CheckedPopupMenuItem(
            value: key,
            checked: scope.length == 1 && scope.contains(key),
            child: Text(value),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              scope.length == 1
                  ? accounts[scope.single]!
                  : strings.productivity('All accounts'),
            ),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseCalendars() async {
    final original = _selection ?? const <_CalendarKey>{};
    final selected = {...original};
    final generation = _generation;
    final colors = Theme.of(context).colorScheme;
    final byAccount = <TaskAccountId, List<_CalendarSource>>{};
    for (final source in _sources.values) {
      byAccount.putIfAbsent(source.key.account, () => []).add(source);
    }
    final result = await showDialog<Set<_CalendarKey>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          scrollable: true,
          title: Text(_label('Calendars')),
          content: SizedBox(
            width: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final calendars in byAccount.values) ...[
                  Text(
                    calendars.first.accountLabel,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final source in calendars)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        Icons.circle,
                        size: 11,
                        color: _sourceColor(source, colors),
                      ),
                      title: Text(source.name),
                      subtitle: source.writes == null
                          ? Text(_label('Read-only'))
                          : null,
                      value: selected.contains(source.key),
                      onChanged: (checked) => refresh(() {
                        final key = source.key;
                        if (checked == true) {
                          selected.add(key);
                        } else {
                          selected.remove(key);
                        }
                      }),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_label('Cancel')),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, {...selected, ..._sources.keys}),
              child: Text(_label('Show all')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: Text(_label('Apply')),
            ),
          ],
        ),
      ),
    );
    if (!mounted ||
        _busy ||
        generation != _generation ||
        result == null ||
        (result.length == original.length && result.containsAll(original))) {
      return;
    }
    _allCalendarAccounts = false;
    _customCalendarSelection = true;
    _selection = result;
    await _reload(rediscover: false);
  }

  Future<void> _showIssues() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(_label('Calendar loading issues')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final issue in _issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(issue),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_label('Close')),
        ),
      ],
    ),
  );

  String _emptyMessage(bool filtering, int shownCalendars, String period) {
    if (!_hasAccounts) {
      return _label(
        'Connect a CalDAV or Exchange EWS account in Tasks to see its calendars here.',
      );
    }
    if (_sources.isEmpty) {
      return _issues.isEmpty
          ? _label('No event calendars found.')
          : _label('Calendar data is unavailable.');
    }
    if (shownCalendars == 0) return _label('Choose calendars to display.');
    if (_agenda == null) return _label('Calendar data is unavailable.');
    if (filtering) return _label('No events match your search in this range.');
    return _listStartsToday && !_showPast
        ? _label('No more events this $period.')
        : _label('No events this $period.');
  }

  Future<void> _exportEvents(List<CalDavEvent> events) {
    final generation = _generation;
    return exportStudioProductivityView(
      context,
      kind: ProductivityKind.calendar,
      scope: 'the currently displayed calendars and date range',
      translate: _label,
      isCurrent: () => mounted && generation == _generation,
      rows: _eventDisplayRows(events),
    );
  }

  Iterable<Map<String, Object>> _eventDisplayRows(List<CalDavEvent> events) =>
      events.map(
        (event) => {
          'title': event.title,
          'start': event.start.value,
          'startTimeZone': ?event.start.timeZone,
          'end': ?event.end?.value,
          'endTimeZone': ?event.end?.timeZone,
        },
      );

  ProductivityActions _captureCalendarActions(List<CalDavEvent> events) {
    Iterable<ProductivityAction> actions() sync* {
      for (final event in events.take(50)) {
        final source = _eventSources[event];
        if (source == null) continue;
        final target = _targetFor(source);
        if (target == null || !target.writes.hasRevision(event)) {
          continue;
        }
        final destination = _sourceName(source);
        Future<ProductivityApprovalOutcome> apply(
          CalDavEventFields Function(CalDavEvent)? patch,
          bool Function() current,
        ) async {
          if (!current() || !_currentTarget(target) || _busy) {
            return ProductivityApprovalOutcome.rejected;
          }
          final editable = await _openEditable(target, event);
          if (editable == null || !current() || !_currentTarget(target)) {
            return ProductivityApprovalOutcome.rejected;
          }
          if (patch == null) {
            final problem = await _saveEvent(
              target,
              () => editable.delete(() => current() && _currentTarget(target)),
              success: _label('Event deleted.'),
            );
            return _approvalOutcome(problem);
          }
          return _approvalOutcome(
            await _writeAppointment(
              target,
              editable,
              patch(editable.event),
              current: current,
            ),
          );
        }

        final timing = _label(
          'Start: {}',
        ).replaceFirst('{}', '${studioCalendarDisplayTime(event.start)}');
        if (target.writes.canUpdate) {
          yield ProductivityAction(
            label: 'Rename appointment',
            destination: destination,
            subject: event.title,
            fields: const {'title': 250},
            prepare: (args) {
              final title = args['title']!;
              if (title.trim().isEmpty ||
                  title.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
                throw const FormatException('Invalid title');
              }
              return ProductivityActionPlan(
                label: _label('Approve and rename appointment'),
                destination: destination,
                subject: event.title,
                details:
                    '$timing\n${_label('New title: {}').replaceFirst('{}', title)}',
                execute: (current) => apply(
                  (old) => CalDavEventFields(
                    title: title,
                    start: old.start,
                    end: old.end,
                    location: old.location,
                    description: old.description,
                  ),
                  current,
                ),
              );
            },
          );
        }
        if (target.writes.canUpdate && event.start.kind == CalDavDateKind.utc) {
          yield ProductivityAction(
            label: 'Reschedule appointment',
            destination: destination,
            subject: event.title,
            fields: const {'start': 20, 'end': 20},
            prepare: (args) {
              final start = parseProductivityUtc(args['start']);
              final end = parseProductivityUtc(args['end']);
              final rangeStart = _start;
              final rangeEnd = _end;
              if (!end.isAfter(start) ||
                  start.isBefore(rangeStart) ||
                  !start.isBefore(rangeEnd) ||
                  end.isAfter(rangeEnd)) {
                throw const FormatException(
                  'Times are outside the authorized range',
                );
              }
              CalDavDateValue date(DateTime time) =>
                  CalDavDateValue.fromTaskDate(
                    TaskDateTime(
                      time.toIso8601String().substring(0, 19),
                      timeZone: 'UTC',
                    ),
                  );
              return ProductivityActionPlan(
                label: _label('Approve and reschedule appointment'),
                destination: destination,
                subject: event.title,
                details: [
                  timing,
                  _label(
                    'New start: {}',
                  ).replaceFirst('{}', start.toIso8601String()),
                  _label(
                    'New end: {}',
                  ).replaceFirst('{}', end.toIso8601String()),
                ].join('\n'),
                execute: (current) => apply(
                  (old) => CalDavEventFields(
                    title: old.title,
                    start: date(start),
                    end: date(end),
                    location: old.location,
                    description: old.description,
                  ),
                  current,
                ),
              );
            },
          );
        }
        if (target.writes.canDeleteEvent(event)) {
          yield ProductivityAction(
            label: 'Delete appointment',
            destination: destination,
            subject: event.title,
            fields: const {},
            prepare: (_) => ProductivityActionPlan(
              label: _label('Approve and delete appointment'),
              destination: destination,
              subject: event.title,
              details: timing,
              execute: (current) => apply(null, current),
            ),
          );
        }
      }
    }

    return ProductivityActions(actions());
  }

  CalDavEventFields? _mcpFields(ProductivityProposal proposal) {
    final start = proposal.start!;
    final end = proposal.end!;
    if (start.isBefore(_start) || !start.isBefore(_end) || end.isAfter(_end)) {
      return null;
    }
    CalDavDateValue value(DateTime time) => CalDavDateValue.fromTaskDate(
      TaskDateTime(time.toIso8601String().substring(0, 19), timeZone: 'UTC'),
    );
    return CalDavEventFields(
      title: proposal.title,
      start: value(start),
      end: value(end),
      description: proposal.text,
    );
  }

  Object? _liveScope() => widget.active && _selection?.isNotEmpty == true
      ? (
          _selection,
          _start,
          _end,
          _search.text,
          _storage.revision,
          _listStartsToday && !_showPast,
        )
      : null;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final loaded = _agenda?.events ?? const <CalDavEvent>[];
    final today = _day(widget.now());
    final allEvents = _listStartsToday && !_showPast
        ? loaded
              .where((event) => !_isPast(event, today))
              .toList(growable: false)
        : loaded;
    final query = _search.text.trim();
    final events = query.isEmpty
        ? allEvents
        : allEvents
              .where(
                (event) =>
                    OfficeFind.contains(event.title, query) ||
                    OfficeFind.contains(event.location ?? '', query) ||
                    OfficeFind.contains(event.description ?? '', query),
              )
              .toList(growable: false);
    final visible = _visibleSources.toList(growable: false);
    final multiple = visible.length > 1;
    final canCreate =
        !_busy &&
        visible.any(
          (source) =>
              source.writes?.canCreate == true &&
              _freshSources.contains(source.key),
        );
    widget.registerNewItem?.call(
      canCreate && widget.active ? _editEvent : null,
    );
    final only = visible.singleOrNull;
    final approvalTarget = canCreate && only?.writes?.canCreate == true
        ? _targetFor(only!)
        : null;
    final period = _period.label.toLowerCase();
    final liveScope = _liveScope();
    StudioCmd command(
      IconData icon,
      String label,
      VoidCallback? action, {
      bool selected = false,
    }) => StudioCmd(
      icon: icon,
      label: label,
      accent: colors.primary,
      foreground: colors.onSurface,
      onPressed: action,
      selected: selected,
    );
    return Scaffold(
      backgroundColor: colors.surface,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.chromeBuilder(context),
          StudioRibbon(
            compact: widget.compactRibbon,
            showCommandLabels: widget.showCommandLabels,
            showGroupLabels: widget.showGroupLabels,
            previousTooltip: _label('Previous commands'),
            nextTooltip: _label('More commands'),
            allTooltip: _label('All commands'),
            showDividers: false,
            groups: [
              StudioRibbonGroup(
                id: 'calendar-events',
                title: _strings.calendarEvents,
                children: [
                  command(
                    Icons.add_circle_outline,
                    _strings.calendarNewEvent,
                    canCreate ? _editEvent : null,
                  ),
                  command(
                    Icons.file_download_outlined,
                    _label(studioProductivityExportLabel),
                    _busy || events.isEmpty
                        ? null
                        : () => _exportEvents(events),
                  ),
                ],
              ),
              StudioRibbonGroup(
                id: 'calendar-navigation',
                title: _label('Calendar'),
                children: [
                  command(
                    Icons.chevron_left,
                    _label('Previous $period'),
                    _busy ? null : () => _navigate(-1),
                  ),
                  command(
                    Icons.today_outlined,
                    _label('Today'),
                    _busy ? null : _navigate,
                  ),
                  command(
                    Icons.chevron_right,
                    _label('Next $period'),
                    _busy ? null : () => _navigate(1),
                  ),
                  command(
                    Icons.event_outlined,
                    _label('Go to date'),
                    _busy ? null : _pickDate,
                  ),
                  StudioCommandMenu(
                    icon: _period.icon,
                    label: _label('Range'),
                    currentValue: _label(_period.label),
                    accent: colors.primary,
                    foreground: colors.onSurface,
                    commands: [
                      for (final option in StudioCalendarPeriod.values)
                        command(
                          option.icon,
                          _label(option.label),
                          _busy ? null : () => _selectPeriod(option),
                          selected: option == _period,
                        ),
                    ],
                  ),
                  command(
                    _grid ? Icons.view_agenda_outlined : _period.icon,
                    _label(_grid ? 'Show agenda' : 'Show grid'),
                    _busy ? null : () => setState(() => _grid = !_grid),
                  ),
                  if (_listStartsToday)
                    command(
                      Icons.history,
                      _label(
                        _showPast ? 'Hide past events' : 'Show past events',
                      ),
                      _busy
                          ? null
                          : () => setState(() => _showPast = !_showPast),
                      selected: _showPast,
                    ),
                ],
              ),
              StudioRibbonGroup(
                id: 'calendar-connection',
                title: _label('Accounts'),
                children: [
                  command(
                    Icons.sync,
                    _label('Refresh'),
                    _busy ? null : _reload,
                  ),
                ],
              ),
            ],
          ),
          if (_busy)
            StudioSyncProgress(
              key: const ValueKey('calendar-sync-progress'),
              label: _strings.productivity(_progressLabel),
              counts: _syncProgress,
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _period == StudioCalendarPeriod.day
                      ? _strings.calendarFullDate(_start)
                      : '${_strings.calendarDateLabel(_start)} – ${_strings.calendarDateLabel(_day(_end, -1))}',
                ),
                if (_sources.isNotEmpty) ...[
                  _accountMenu(visible),
                  OutlinedButton.icon(
                    key: const ValueKey('studio-calendar-picker'),
                    onPressed: _busy ? null : _chooseCalendars,
                    icon: const Icon(Icons.calendar_view_month_outlined),
                    label: Text(
                      visible.isEmpty
                          ? _label('Choose calendars')
                          : multiple
                          ? _label(
                              '{} calendars',
                            ).replaceFirst('{}', '${visible.length}')
                          : visible.single.name,
                    ),
                  ),
                ],
                StudioLiveProductivityButton(
                  kind: ProductivityKind.calendar,
                  scope: _label('the displayed calendars and date range'),
                  scopeKey: liveScope,
                  scopeIsCurrent: () => mounted && liveScope == _liveScope(),
                  readRows: () {
                    if (_busy || _agenda == null) {
                      throw StateError('Calendar is unavailable');
                    }
                    return _eventDisplayRows(events);
                  },
                  reviewProposal: !canCreate
                      ? null
                      : (proposal, current) async {
                          final fields = _mcpFields(proposal);
                          if (!current() || fields == null) {
                            if (mounted && current()) {
                              setState(
                                () => _notice = _label(
                                  'The suggestion falls outside the granted date range.',
                                ),
                              );
                            }
                            return;
                          }
                          await _editEvent(
                            draft: CalDavEvent(
                              uid: '',
                              title: fields.title,
                              start: fields.start,
                              end: fields.end,
                              description: fields.description,
                            ),
                            canSave: current,
                          );
                        },
                  approval: approvalTarget == null || only == null
                      ? null
                      : (
                          label: _label('Approve and save appointment'),
                          destination: _sourceName(only),
                          apply: (proposal, current) async {
                            final fields = _mcpFields(proposal);
                            if (!current() ||
                                fields == null ||
                                _busy ||
                                !_currentTarget(approvalTarget)) {
                              return ProductivityApprovalOutcome.rejected;
                            }
                            return _approvalOutcome(
                              await _writeAppointment(
                                approvalTarget,
                                null,
                                fields,
                                current: current,
                              ),
                            );
                          },
                        ),
                  captureActions:
                      visible.any(
                        (source) =>
                            source.writes?.canUpdate == true ||
                            source.writes?.canDelete == true,
                      )
                      ? () => _captureCalendarActions(events)
                      : null,
                  enabled: widget.active && !_busy && _agenda != null,
                ),
                IconButton(
                  tooltip: _label('Calendar assistant tools'),
                  icon: const Icon(Icons.event_available_outlined),
                  onPressed: !widget.active || _busy
                      ? null
                      : () => unawaited(
                          showStudioCalendarAssistant(
                            context,
                            isCurrent: () => mounted && widget.active,
                            language: widget.language,
                          ),
                        ),
                ),
                if (visible.isNotEmpty)
                  SizedBox(
                    width: 232,
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search),
                        hintText: _label('Search this range'),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: _label('Clear search'),
                                icon: const Icon(Icons.clear),
                                onPressed: () => setState(_search.clear),
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_error case final error?)
            Padding(padding: const EdgeInsets.all(12), child: Text(error)),
          if (_issues.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.info_outline),
                onPressed: _showIssues,
                label: Text(
                  _issues.length == 1
                      ? _label('One calendar source could not load')
                      : _label(
                          '{} calendar sources could not load',
                        ).replaceFirst('{}', '${_issues.length}'),
                ),
              ),
            ),
          if (_notice case final notice?)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Semantics(liveRegion: true, child: Text(notice)),
            ),
          if (_agenda?.unexpandedSeries case final count? when count > 0)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _label(
                  '{} recurring series could not be expanded.',
                ).replaceFirst('{}', '$count'),
              ),
            ),
          Expanded(
            child:
                _grid &&
                    (_agenda != null || _busy || !_periodLoaded) &&
                    (query.isEmpty || events.isNotEmpty)
                ? StudioCalendarGrid(
                    language: widget.language,
                    key: ValueKey((_period, _start)),
                    period: _period,
                    start: _start,
                    end: _end,
                    events: events,
                    openEvent: _showEvent,
                    openDay: _showDay,
                    selectedDay: _anchor,
                    selectDay: (day) {
                      if (!_busy) setState(() => _anchor = _day(day));
                    },
                    createEvent: canCreate
                        ? (startsAt) => _editEvent(startsAt: startsAt)
                        : null,
                    appearanceOf: (event) => _appearanceOf(event, colors),
                  )
                : !_busy && _error == null && events.isEmpty
                ? Center(
                    child: Text(
                      _emptyMessage(query.isNotEmpty, visible.length, period),
                    ),
                  )
                : ListView.builder(
                    itemCount: events.length,
                    itemBuilder: (context, index) {
                      final event = events[index];
                      final when = _format(event.start);
                      final source = _eventSources[event];
                      return ListTile(
                        onTap: () => _showEvent(event),
                        textColor: colors.onSurface,
                        leading: Icon(
                          Icons.event_outlined,
                          color:
                              _appearanceOf(event, colors)?.color ??
                              colors.onSurfaceVariant,
                        ),
                        title: Text(
                          event.title.isEmpty
                              ? _strings.calendarUntitled
                              : event.title,
                        ),
                        trailing:
                            _mutationTarget(event)?.writes.canUpdate == true
                            ? IconButton(
                                tooltip: _strings.calendarEditEvent,
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _editEvent(event: event),
                              )
                            : null,
                        subtitle: Text(
                          [
                            when,
                            if (multiple && source != null) _sourceName(source),
                            if (event.location case final location?
                                when location.isNotEmpty)
                              location,
                          ].join(' · '),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _format(CalDavDateValue value, {bool showLocalZone = false}) {
    final strings = _strings;
    final wall = value.toTaskDate();
    if (wall case TaskDate(:final year, :final month, :final day)) {
      final date = strings.calendarDateLabel(DateTime(year, month, day));
      return '$date · ${strings.calendarAllDay}';
    }
    final shown = studioCalendarDisplayTime(value);
    final date = strings.calendarDateLabel(shown);
    final clock = strings.calendarTimeLabel(
      shown,
      use24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final zone = switch (value.kind) {
      CalDavDateKind.zoned => value.timeZone,
      CalDavDateKind.utc when showLocalZone => shown.timeZoneName,
      _ => null,
    };
    return '$date · $clock${zone == null || zone.isEmpty ? '' : ' $zone'}';
  }
}
