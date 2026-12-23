import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'credentials/secure_storage_macos_keychain.dart';
import 'credentials/secure_storage_service.dart';
import 'credentials/utils/async_lock.dart';
import 'studio_credential_storage.dart';
import 'studio_ews_credentials.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_notes_strings.dart';
import 'studio_organizer_exchange.dart';
import 'studio_productivity_accounts.dart';
import 'studio_strings.dart';

typedef StudioNotesProviderFactory =
    EwsNotesProvider Function(
      TaskAccountId account,
      MailEwsConfiguration configuration,
      MailCredentialStore credentials,
    );

EwsNotesProvider createStudioNotesProvider(
  TaskAccountId account,
  MailEwsConfiguration configuration,
  MailCredentialStore credentials,
) => createEwsNotesProvider(
  account: account,
  configuration: configuration,
  credentialStore: credentials,
);

Widget buildStudioNotes(
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) => StudioNotesPage(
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

final class _NotesAccount {
  _NotesAccount(this.id, this.label, this.provider, this.session);

  final TaskAccountId id;
  final String label;
  final EwsNotesProvider provider;
  final MailAccountSession session;
  final _queue = AsyncLock();

  Future<TaskResult<T>> run<T>(
    Future<TaskResult<T>> Function(MailOperationLease lease) action,
  ) => _queue.synchronized(() async {
    if (session.isDisposed) {
      return const TaskFailure(TaskProblem(TaskProblemCode.staleOperation));
    }
    return action(session.begin());
  });
}

final class StudioNotesPage extends StatefulWidget {
  const StudioNotesPage({
    super.key,
    required this.chromeBuilder,
    required this.openConnections,
    this.active = true,
    this.language = StudioLanguage.en,
    this.compactRibbon = false,
    this.showCommandLabels = true,
    this.showGroupLabels = true,
    this.registerNewItem,
    this.credentialStorage,
    this.mailAccountStore,
    this.providerFactory = createStudioNotesProvider,
  });

  final WidgetBuilder chromeBuilder;
  final VoidCallback openConnections;
  final bool active;
  final StudioLanguage language;
  final bool compactRibbon;
  final bool showCommandLabels;
  final bool showGroupLabels;
  final ValueChanged<VoidCallback?>? registerNewItem;
  final StudioCredentialStorage? credentialStorage;
  final StudioMailLocalAccountStore? mailAccountStore;
  final StudioNotesProviderFactory providerFactory;

  @override
  State<StudioNotesPage> createState() => _StudioNotesPageState();
}

class _StudioNotesPageState extends State<StudioNotesPage> {
  late final _storage =
      widget.credentialStorage ?? StudioCredentialStorage.instance;
  final _search = TextEditingController();
  List<_NotesAccount> _accounts = const [];
  TaskAccountId? _selectedAccountId;
  List<EwsNotebook> _notebooks = const [];
  TaskListId? _selectedNotebookId;
  List<EwsNote> _notes = const [];
  String? _selectedNoteId;
  String? _selectedCategory;
  bool _busy = false;
  String? _error;
  int _epoch = 0;

  StudioStrings get _strings => StudioStrings(widget.language);

  _NotesAccount? get _account =>
      _accounts.where((a) => a.id == _selectedAccountId).firstOrNull;

  EwsNote? get _selectedNote =>
      _notes.where((n) => n.id == _selectedNoteId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _storage.addListener(_reloadAccounts);
    studioOrganizerExchangeChanges.addListener(_reloadAccounts);
    widget.registerNewItem?.call(_newNote);
    unawaited(_loadAccounts());
  }

  @override
  void didUpdateWidget(StudioNotesPage old) {
    super.didUpdateWidget(old);
    if (old.registerNewItem != widget.registerNewItem) {
      old.registerNewItem?.call(null);
      widget.registerNewItem?.call(_newNote);
    }
    if (!old.active && widget.active) {
      unawaited(_loadAccounts());
    }
  }

  @override
  void dispose() {
    widget.registerNewItem?.call(null);
    _storage.removeListener(_reloadAccounts);
    studioOrganizerExchangeChanges.removeListener(_reloadAccounts);
    _search.dispose();
    for (final account in _accounts) {
      account.session.dispose();
    }
    super.dispose();
  }

  void _reloadAccounts() => unawaited(_loadAccounts());

  Future<void> _loadAccounts() async {
    final token = ++_epoch;
    bool current() => mounted && token == _epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    final previous = _accounts;
    final accounts = <_NotesAccount>[];
    try {
      SecureStorage? vault;
      var catalog = StudioTaskAccountCatalog({}, null);
      final revision = _storage.revision;
      try {
        final loaded = await withoutStudioKeychainPrompt(() async {
          final store = await _storage.storage;
          return (store, await StudioTaskAccountCatalog.load(store));
        });
        vault = loaded.$1;
        catalog = loaded.$2;
      } on Object {
        // Vault may be locked or unavailable; fall back to live Mail Exchange routes.
        vault = null;
      }
      if (!current()) return;
      final routes = await loadStudioOrganizerExchange(
        _storage,
        catalog,
        directory: widget.mailAccountStore,
      );
      if (!current()) return;
      final records = <TaskAccountId, Map<String, Object?>>{
        for (final entry in catalog.records.entries)
          if (entry.key.provider == 'ews') entry.key: entry.value,
        for (final entry in routes.entries) entry.key: entry.value.taskRecord,
      };
      for (final MapEntry(key: id, value: record) in records.entries) {
        Future<String?> savedPassword() async {
          if (vault == null) return null;
          final fresh = await StudioTaskAccountCatalog.load(vault);
          final latest = fresh.records[id];
          const routeFields = ['url', 'login', 'domain', 'mailbox'];
          return latest == null ||
                  revision != _storage.revision ||
                  routeFields.any((field) => latest[field] != record[field])
              ? null
              : latest['secret'] as String?;
        }

        try {
          accounts.add(
            _open(
              id,
              record,
              routes[id],
              routes[id]?.readPassword ?? savedPassword,
            ),
          );
        } on Object {
          // Ignore damaged saved connections without blocking healthy accounts.
        }
      }
    } on Object {
      if (current()) {
        setState(() {
          _busy = false;
          _error = _strings.notesLoadFailed;
        });
      }
      return;
    }
    if (!current()) {
      for (final account in accounts) {
        account.session.dispose();
      }
      return;
    }
    for (final old in previous) {
      old.session.dispose();
    }
    final prevSelected = _selectedAccountId;
    _accounts = accounts;
    if (_account == null) _selectedAccountId = accounts.firstOrNull?.id;
    if (_selectedAccountId != prevSelected) {
      _notebooks = const [];
      _selectedNotebookId = null;
      _notes = const [];
      _selectedNoteId = null;
      _selectedCategory = null;
    }
    if (_account == null) {
      setState(() => _busy = false);
      return;
    }
    await _loadNotebooks(token);
  }

  _NotesAccount _open(
    TaskAccountId id,
    Map<String, Object?> record,
    StudioOrganizerExchangeRoute? route,
    Future<String?> Function() password,
  ) {
    final mail = MailAccountId(
      id.value,
      profile: MailProfileId('notes', hostId: 'crispoffice'),
    );
    final reference = MailCredentialReference(account: mail, key: 'ews-notes');
    final configuration =
        route?.configuration(reference) ??
        MailEwsConfiguration(
          verifyActiveSyncInactivityLock: verifyStudioExchangeInactivityLock,
          activeSyncStateStore: studioActiveSyncStateStore,
          account: mail,
          endpoint: Uri.parse(record['url'] as String),
          username: record['login'] as String,
          domain: record['domain'] as String? ?? '',
          credential: reference,
          mailboxAddress: record['mailbox'] as String?,
        );
    final session = MailAccountSession(mail);
    return _NotesAccount(
      id,
      studioTaskAccountLabel(id, record),
      widget.providerFactory(
        id,
        configuration,
        StudioEwsCredentials(
          reference,
          () async => session.isDisposed
              ? null
              : await withoutStudioKeychainPrompt(password),
        ),
      ),
      session,
    );
  }

  Future<void> _loadNotebooks([int? inheritedToken]) async {
    final account = _account;
    if (account == null) return;
    final token = inheritedToken ?? ++_epoch;
    bool current() => mounted && token == _epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await account.run((lease) => account.provider.notebooks(lease));
    if (!current()) return;
    switch (res) {
      case TaskFailure():
        setState(() {
          _busy = false;
          _error = _strings.notesLoadFailed;
        });
        return;
      case TaskSuccess(:final value):
        _notebooks = value;
        if (_notebooks.every((nb) => nb.id != _selectedNotebookId)) {
          _selectedNotebookId = _notebooks.firstOrNull?.id;
        }
    }
    if (_selectedNotebookId == null) {
      setState(() {
        _notes = const [];
        _selectedNoteId = null;
        _busy = false;
      });
      return;
    }
    await _loadNotes(token);
  }

  Future<void> _loadNotes([int? inheritedToken]) async {
    final account = _account;
    final notebook = _selectedNotebookId;
    if (account == null || notebook == null) return;
    final token = inheritedToken ?? ++_epoch;
    bool current() => mounted && token == _epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await account.run(
      (lease) => account.provider.readNotes(notebook, lease),
    );
    if (!current()) return;
    switch (res) {
      case TaskFailure():
        setState(() {
          _busy = false;
          _error = _strings.notesLoadFailed;
        });
      case TaskSuccess(:final value):
        final sorted = [...value]
          ..sort((a, b) {
            final am = a.lastModified;
            final bm = b.lastModified;
            if (am != null && bm != null) return bm.compareTo(am);
            if (bm != null) return 1;
            if (am != null) return -1;
            return a.subject.toLowerCase().compareTo(b.subject.toLowerCase());
          });
        setState(() {
          _notes = sorted;
          if (_selectedNoteId == null ||
              sorted.every((n) => n.id != _selectedNoteId)) {
            _selectedNoteId = sorted.firstOrNull?.id;
          }
          _busy = false;
        });
    }
  }

  Future<void> _newNote() async {
    final account = _account;
    final notebook = _selectedNotebookId;
    if (account == null || notebook == null || _busy) return;
    final edited = await showDialog<_NoteDraft>(
      context: context,
      builder: (_) => _NoteEditorDialog(strings: _strings),
    );
    if (edited == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await account.run(
      (lease) => account.provider.createNote(
        notebook,
        subject: edited.subject,
        body: edited.body,
        categories: edited.categories,
        lease: lease,
      ),
    );
    if (!mounted) return;
    switch (res) {
      case TaskFailure():
        setState(() {
          _busy = false;
          _error = _strings.notesSaveFailed;
        });
      case TaskSuccess(:final value):
        if (value != null && value.isNotEmpty) {
          _selectedNoteId = value;
        }
        await _loadNotes();
    }
  }

  Future<void> _editNote(EwsNote note) async {
    final account = _account;
    final notebook = _selectedNotebookId;
    if (account == null || notebook == null || _busy) return;
    final edited = await showDialog<_NoteDraft>(
      context: context,
      builder: (_) => _NoteEditorDialog(strings: _strings, existing: note),
    );
    if (edited == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await account.run(
      (lease) => account.provider.updateNote(
        notebook,
        id: note.id,
        subject: edited.subject,
        body: edited.body,
        categories: edited.categories,
        lease: lease,
      ),
    );
    if (!mounted) return;
    if (res is TaskFailure) {
      setState(() {
        _busy = false;
        _error = _strings.notesSaveFailed;
      });
      return;
    }
    await _loadNotes();
  }

  Future<void> _deleteNote(EwsNote note) async {
    final account = _account;
    final notebook = _selectedNotebookId;
    if (account == null || notebook == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_strings.notesDelete),
        content: Text(_strings.notesDeleteConfirm(note.subject)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('studio-note-delete-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_strings.notesDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await account.run(
      (lease) =>
          account.provider.deleteNote(notebook, id: note.id, lease: lease),
    );
    if (!mounted) return;
    if (res is TaskFailure) {
      setState(() {
        _busy = false;
        _error = _strings.notesDeleteFailed;
      });
      return;
    }
    if (_selectedNoteId == note.id) _selectedNoteId = null;
    await _loadNotes();
  }

  List<EwsNote> get _visibleNotes {
    final query = _search.text.trim().toLowerCase();
    return [
      for (final note in _notes)
        if ((_selectedCategory == null ||
                note.categories.contains(_selectedCategory)) &&
            (query.isEmpty ||
                note.subject.toLowerCase().contains(query) ||
                note.body.toLowerCase().contains(query) ||
                note.categories.any((c) => c.toLowerCase().contains(query))))
          note,
    ];
  }

  List<String> get _allCategories {
    final cats = <String>{
      for (final note in _notes) ...note.categories,
    }.toList()..sort();
    return cats;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _visibleNotes;
    final selected = _selectedNote;
    final categories = _allCategories;

    return Column(
      children: [
        widget.chromeBuilder(context),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const ValueKey('studio-notes-new'),
                onPressed: _busy || _selectedNotebookId == null
                    ? null
                    : _newNote,
                icon: const Icon(Icons.note_add_outlined, size: 18),
                label: Text(_strings.notesNew),
              ),
              OutlinedButton.icon(
                key: const ValueKey('studio-notes-refresh'),
                onPressed: _busy || _account == null
                    ? null
                    : () => unawaited(_loadNotebooks()),
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(_strings.notesRefresh),
              ),
              if (_accounts.length > 1)
                DropdownButton<TaskAccountId>(
                  value: _selectedAccountId,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final acc in _accounts)
                      DropdownMenuItem(value: acc.id, child: Text(acc.label)),
                  ],
                  onChanged: _busy
                      ? null
                      : (next) {
                          if (next == null || next == _selectedAccountId) {
                            return;
                          }
                          setState(() {
                            _selectedAccountId = next;
                            _notebooks = const [];
                            _selectedNotebookId = null;
                            _notes = const [];
                            _selectedNoteId = null;
                            _selectedCategory = null;
                          });
                          unawaited(_loadNotebooks());
                        },
                ),
              if (_notebooks.length > 1)
                DropdownButton<TaskListId>(
                  key: const ValueKey('studio-notes-notebook-picker'),
                  value: _selectedNotebookId,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final nb in _notebooks)
                      DropdownMenuItem(value: nb.id, child: Text(nb.name)),
                  ],
                  onChanged: _busy
                      ? null
                      : (next) {
                          if (next == null || next == _selectedNotebookId) {
                            return;
                          }
                          setState(() {
                            _selectedNotebookId = next;
                            _notes = const [];
                            _selectedNoteId = null;
                            _selectedCategory = null;
                          });
                          unawaited(_loadNotes());
                        },
                ),
              if (_busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: scheme.error, fontSize: 13),
                ),
            ],
          ),
        ),
        Expanded(
          child: _accounts.isEmpty && !_busy
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.sticky_note_2_outlined,
                          size: 48,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _strings.notesNoAccount,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: widget.openConnections,
                          child: Text(_strings.notesConnectAction),
                        ),
                      ],
                    ),
                  ),
                )
              : Row(
                  children: [
                    SizedBox(
                      width: 300,
                      child: Material(
                        color: scheme.surface,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              right: BorderSide(color: scheme.outlineVariant),
                            ),
                          ),
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: TextField(
                                  key: const ValueKey('studio-notes-search'),
                                  controller: _search,
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(
                                      Icons.search,
                                      size: 18,
                                    ),
                                    hintText: _strings.notesSearchHint,
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              if (categories.isNotEmpty)
                                SizedBox(
                                  height: 38,
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    children: [
                                      for (final cat in categories)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            right: 6,
                                          ),
                                          child: FilterChip(
                                            label: Text(cat),
                                            selected: _selectedCategory == cat,
                                            onSelected: (on) => setState(
                                              () => _selectedCategory = on
                                                  ? cat
                                                  : null,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: visible.isEmpty
                                    ? Center(
                                        child: Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Text(
                                            _strings.notesEmpty,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      )
                                    : ListView.separated(
                                        itemCount: visible.length,
                                        separatorBuilder: (_, _) =>
                                            const Divider(height: 1),
                                        itemBuilder: (_, index) {
                                          final note = visible[index];
                                          final isSelected =
                                              note.id == _selectedNoteId;
                                          return ListTile(
                                            key: ValueKey(
                                              'studio-note-row-${note.id}',
                                            ),
                                            selected: isSelected,
                                            title: Text(
                                              note.subject.isEmpty
                                                  ? '(Untitled)'
                                                  : note.subject,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            subtitle: note.body.isEmpty
                                                ? null
                                                : Text(
                                                    note.body,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                            onTap: () => setState(
                                              () => _selectedNoteId = note.id,
                                            ),
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: selected == null
                          ? Center(
                              child: Text(
                                _strings.notesSelectPrompt,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : Container(
                              color: scheme.surfaceContainerLowest,
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SelectableText(
                                          selected.subject,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.headlineSmall,
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        key: const ValueKey('studio-note-edit'),
                                        onPressed: _busy
                                            ? null
                                            : () => _editNote(selected),
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        label: Text(_strings.notesEdit),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'studio-note-delete',
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _deleteNote(selected),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                        ),
                                        label: Text(_strings.notesDelete),
                                      ),
                                    ],
                                  ),
                                  if (selected.categories.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final cat in selected.categories)
                                          Chip(
                                            label: Text(cat),
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                      ],
                                    ),
                                  ],
                                  const Divider(height: 24),
                                  Expanded(
                                    child: SingleChildScrollView(
                                      child: SelectableText(
                                        selected.body,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodyLarge,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

typedef _NoteDraft = ({String subject, String body, List<String> categories});

final class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({required this.strings, this.existing});

  final StudioStrings strings;
  final EwsNote? existing;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  late final TextEditingController _subjectCtrl = TextEditingController(
    text: widget.existing?.subject ?? '',
  );
  late final TextEditingController _bodyCtrl = TextEditingController(
    text: widget.existing?.body ?? '',
  );
  late final TextEditingController _categoriesCtrl = TextEditingController(
    text: widget.existing?.categories.join(', ') ?? '',
  );

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _bodyCtrl.dispose();
    _categoriesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.existing == null
          ? widget.strings.notesNew
          : widget.strings.notesEdit,
    ),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('studio-note-subject-input'),
              controller: _subjectCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.strings.notesSubject,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('studio-note-categories-input'),
              controller: _categoriesCtrl,
              decoration: InputDecoration(
                labelText: widget.strings.notesCategories,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('studio-note-body-input'),
              controller: _bodyCtrl,
              minLines: 6,
              maxLines: 14,
              decoration: InputDecoration(
                labelText: widget.strings.notesBody,
                border: const OutlineInputBorder(),
              ),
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
        key: const ValueKey('studio-note-save'),
        onPressed: _subjectCtrl.text.trim().isEmpty
            ? null
            : () {
                final cats = _categoriesCtrl.text
                    .split(',')
                    .map((c) => c.trim())
                    .where((c) => c.isNotEmpty)
                    .toList();
                Navigator.pop<_NoteDraft>(context, (
                  subject: _subjectCtrl.text.trim(),
                  body: _bodyCtrl.text,
                  categories: cats,
                ));
              },
        child: Text(widget.strings.notesSave),
      ),
    ],
  );
}
