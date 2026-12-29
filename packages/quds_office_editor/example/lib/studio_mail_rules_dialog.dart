import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'studio_mail_rule_strings.dart';
import 'studio_strings.dart';

typedef StudioMailRulePreview = Future<int> Function(MailRule rule);
typedef StudioMailRuleApply = Future<int> Function(List<MailRule> rules);
typedef StudioMailRuleSave = Future<void> Function(List<MailRule> rules);
typedef StudioServerRuleLeaseFactory = MailOperationLease Function();

/// Opens a dedicated server-side Inbox Rules dialog (Exchange EWS / Microsoft
/// Graph / ManageSieve) backed by [MailServerRulesProvider].
Future<void> showStudioServerRulesDialog(
  BuildContext context, {
  required StudioStrings strings,
  required MailServerRulesProvider provider,
  required StudioServerRuleLeaseFactory beginLease,
  List<MailMailbox> mailboxes = const [],
}) => showDialog<void>(
  context: context,
  builder: (_) => _StudioServerRulesDialog(
    strings: strings,
    provider: provider,
    beginLease: beginLease,
    mailboxes: mailboxes,
  ),
);

Future<void> showStudioMailRulesDialog(
  BuildContext context, {
  required StudioStrings strings,
  required List<MailRule> rules,
  required StudioMailRulePreview preview,
  required StudioMailRuleApply apply,
  required StudioMailRuleSave save,
  MailServerRulesProvider? serverRulesProvider,
  StudioServerRuleLeaseFactory? beginServerLease,
  List<MailMailbox> mailboxes = const [],
}) => showDialog<void>(
  context: context,
  builder: (_) => _StudioMailRulesDialog(
    strings: strings,
    initial: rules,
    preview: preview,
    apply: apply,
    save: save,
    serverRulesProvider: serverRulesProvider,
    beginServerLease: beginServerLease,
    mailboxes: mailboxes,
  ),
);

class _StudioMailRulesDialog extends StatefulWidget {
  const _StudioMailRulesDialog({
    required this.strings,
    required this.initial,
    required this.preview,
    required this.apply,
    required this.save,
    this.serverRulesProvider,
    this.beginServerLease,
    this.mailboxes = const [],
  });

  final StudioStrings strings;
  final List<MailRule> initial;
  final StudioMailRulePreview preview;
  final StudioMailRuleApply apply;
  final StudioMailRuleSave save;
  final MailServerRulesProvider? serverRulesProvider;
  final StudioServerRuleLeaseFactory? beginServerLease;
  final List<MailMailbox> mailboxes;

  @override
  State<_StudioMailRulesDialog> createState() => _StudioMailRulesDialogState();
}

class _StudioMailRulesDialogState extends State<_StudioMailRulesDialog> {
  late List<MailRule> _rules = MailRuleSet.parse(widget.initial).rules.toList();
  final Map<String, int> _counts = {};
  bool _busy = false;
  String? _status;
  bool _statusIsError = false;

  List<MailRule> _repositioned(List<MailRule> rules) => [
    for (var index = 0; index < rules.length; index++)
      rules[index].copyWith(position: index),
  ];

  Future<void> _persist(List<MailRule> next) async {
    final previous = _rules;
    setState(() {
      _rules = _repositioned(next);
      _counts.clear();
      _busy = true;
      _status = null;
    });
    try {
      await widget.save(_rules);
      if (mounted) setState(() => _busy = false);
    } on Object {
      if (!mounted) return;
      setState(() {
        _rules = previous;
        _busy = false;
        _status = widget.strings.mailRuleSaveFailed;
        _statusIsError = true;
      });
    }
  }

  Future<void> _add() async {
    if (_rules.length >= MailRule.maxRules) {
      setState(() {
        _status = widget.strings.mailRuleInvalid;
        _statusIsError = true;
      });
      return;
    }
    final rule = await showDialog<MailRule>(
      context: context,
      builder: (_) => _StudioMailRuleEditor(
        strings: widget.strings,
        ruleId: MailRule.newId(),
        position: _rules.length,
        isNew: true,
      ),
    );
    if (rule == null || !mounted) return;
    await _persist([..._rules, rule]);
  }

  Future<void> _edit(MailRule rule) async {
    final edited = await showDialog<MailRule>(
      context: context,
      builder: (_) => _StudioMailRuleEditor(
        strings: widget.strings,
        initial: rule,
        ruleId: rule.id,
        position: rule.position,
      ),
    );
    if (edited == null || !mounted) return;
    await _persist([
      for (final current in _rules) current.id == edited.id ? edited : current,
    ]);
  }

  Future<void> _delete(MailRule rule) async {
    await _persist([
      for (final current in _rules)
        if (current.id != rule.id) current,
    ]);
  }

  Future<void> _move(MailRule rule, int delta) async {
    final index = _rules.indexWhere((current) => current.id == rule.id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= _rules.length) return;
    final next = [..._rules];
    final removed = next.removeAt(index);
    next.insert(target, removed);
    await _persist(next);
  }

  Future<void> _toggle(MailRule rule, bool enabled) => _persist([
    for (final current in _rules)
      current.id == rule.id ? current.copyWith(enabled: enabled) : current,
  ]);

  Future<void> _preview() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
      _statusIsError = false;
    });
    try {
      final counts = <String, int>{};
      for (final rule in _rules) {
        if (!rule.enabled) continue;
        counts[rule.id] = await widget.preview(rule);
      }
      if (!mounted) return;
      setState(() {
        _counts
          ..clear()
          ..addAll(counts);
        _busy = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = widget.strings.mailRuleOperationFailed;
        _statusIsError = true;
      });
    }
  }

  Future<void> _apply() async {
    if (_busy || _rules.every((rule) => !rule.enabled)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(widget.strings.mailRuleApplyConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            key: const ValueKey('studio-mail-rule-apply-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(widget.strings.mailRuleApply),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
      _statusIsError = false;
    });
    try {
      final changed = await widget.apply(_rules);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _counts.clear();
        _status = changed == 0
            ? widget.strings.mailRuleNoChanges
            : widget.strings.mailRuleChanged(changed);
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = widget.strings.mailRuleOperationFailed;
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.rule_outlined),
          const SizedBox(width: 8),
          Text(strings.mailRules),
          const Spacer(),
          IconButton(
            key: const ValueKey('studio-mail-rule-add'),
            tooltip: strings.mailRuleAdd,
            onPressed: _busy ? null : _add,
            icon: const Icon(Icons.add),
          ),
          if (widget.serverRulesProvider != null &&
              widget.beginServerLease != null)
            TextButton.icon(
              key: const ValueKey('studio-mail-open-server-rules-tab'),
              onPressed: _busy
                  ? null
                  : () => showStudioServerRulesDialog(
                      context,
                      strings: strings,
                      provider: widget.serverRulesProvider!,
                      beginLease: widget.beginServerLease!,
                      mailboxes: widget.mailboxes,
                    ),
              icon: const Icon(Icons.cloud_sync_outlined, size: 18),
              label: Text(strings.productivity('Server rules')),
            ),
        ],
      ),
      content: SizedBox(
        width: 660,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(strings.mailRulesHelp),
            if (_status case final status?) ...[
              const SizedBox(height: 8),
              Text(
                status,
                key: const ValueKey('studio-mail-rule-status'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _statusIsError
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Expanded(
              child: _rules.isEmpty
                  ? Center(
                      child: Text(
                        strings.mailRuleEmpty,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: _rules.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final rule = _rules[index];
                        final count = _counts[rule.id];
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            key: ValueKey('studio-mail-rule-${rule.id}'),
                            leading: Switch(
                              value: rule.enabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => _toggle(rule, value),
                            ),
                            title: Text(rule.name),
                            subtitle: Text(
                              [
                                rule.query,
                                if (rule.addTags.isNotEmpty)
                                  '+ ${rule.addTags.join(', ')}',
                                if (rule.removeTags.isNotEmpty)
                                  '− ${rule.removeTags.join(', ')}',
                                if (count != null)
                                  strings.mailRuleMatches(count),
                              ].join('\n'),
                            ),
                            isThreeLine: true,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: strings.mailRuleMoveUp,
                                  onPressed: _busy || index == 0
                                      ? null
                                      : () => _move(rule, -1),
                                  icon: const Icon(
                                    Icons.arrow_upward,
                                    size: 18,
                                  ),
                                ),
                                IconButton(
                                  tooltip: strings.mailRuleMoveDown,
                                  onPressed: _busy || index == _rules.length - 1
                                      ? null
                                      : () => _move(rule, 1),
                                  icon: const Icon(
                                    Icons.arrow_downward,
                                    size: 18,
                                  ),
                                ),
                                IconButton(
                                  tooltip: strings.mailRuleEdit,
                                  onPressed: _busy ? null : () => _edit(rule),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                  ),
                                ),
                                IconButton(
                                  tooltip: strings.mailRuleDelete,
                                  onPressed: _busy ? null : () => _delete(rule),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
        OutlinedButton.icon(
          key: const ValueKey('studio-mail-rule-preview'),
          onPressed: _busy ? null : _preview,
          icon: const Icon(Icons.visibility_outlined),
          label: Text(strings.mailRulePreview),
        ),
        FilledButton.icon(
          key: const ValueKey('studio-mail-rule-apply'),
          onPressed: _busy ? null : _apply,
          icon: const Icon(Icons.play_arrow),
          label: Text(strings.mailRuleApply),
        ),
      ],
    );
  }
}

class _StudioMailRuleEditor extends StatefulWidget {
  const _StudioMailRuleEditor({
    required this.strings,
    required this.ruleId,
    required this.position,
    this.initial,
    this.isNew = false,
  });

  final StudioStrings strings;
  final String ruleId;
  final int position;
  final MailRule? initial;
  final bool isNew;

  @override
  State<_StudioMailRuleEditor> createState() => _StudioMailRuleEditorState();
}

class _StudioMailRuleEditorState extends State<_StudioMailRuleEditor> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _query = TextEditingController(text: widget.initial?.query ?? '');
  late final _add = TextEditingController(
    text: widget.initial?.addTags.join(', ') ?? '',
  );
  late final _remove = TextEditingController(
    text: widget.initial?.removeTags.join(', ') ?? '',
  );
  late bool _enabled = widget.initial?.enabled ?? true;
  String? _error;

  static Iterable<String> _split(String value) => value
      .split(RegExp(r'[,;]'))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty);

  @override
  void dispose() {
    _name.dispose();
    _query.dispose();
    _add.dispose();
    _remove.dispose();
    super.dispose();
  }

  void _save() {
    try {
      final rule = MailRule.parse(
        id: widget.ruleId,
        name: _name.text,
        query: _query.text,
        enabled: _enabled,
        position: widget.position,
        addTags: _split(_add.text),
        removeTags: _split(_remove.text),
      );
      Navigator.pop(context, rule);
    } on FormatException {
      setState(() => _error = widget.strings.mailRuleInvalid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AlertDialog(
      title: Text(widget.isNew ? strings.mailRuleAdd : strings.mailRuleEdit),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('studio-mail-rule-name'),
                controller: _name,
                maxLength: MailRule.maxNameLength,
                decoration: InputDecoration(
                  labelText: strings.mailRuleName,
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('studio-mail-rule-query'),
                controller: _query,
                maxLength: MailRule.maxQueryLength,
                decoration: InputDecoration(
                  labelText: strings.mailRuleQuery,
                  helperText: strings.mailRuleQueryHelp,
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('studio-mail-rule-add-tags'),
                controller: _add,
                decoration: InputDecoration(
                  labelText: strings.mailRuleAddTags,
                  helperText: strings.mailRuleTagsHelp,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('studio-mail-rule-remove-tags'),
                controller: _remove,
                decoration: InputDecoration(
                  labelText: strings.mailRuleRemoveTags,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _enabled ? strings.mailRuleEnabled : strings.mailRuleDisabled,
                ),
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
              if (_error case final error?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    error,
                    key: const ValueKey('studio-mail-rule-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          key: const ValueKey('studio-mail-rule-save'),
          onPressed: _save,
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}

class _StudioServerRulesDialog extends StatefulWidget {
  const _StudioServerRulesDialog({
    required this.strings,
    required this.provider,
    required this.beginLease,
    required this.mailboxes,
  });

  final StudioStrings strings;
  final MailServerRulesProvider provider;
  final StudioServerRuleLeaseFactory beginLease;
  final List<MailMailbox> mailboxes;

  @override
  State<_StudioServerRulesDialog> createState() =>
      _StudioServerRulesDialogState();
}

class _StudioServerRulesDialogState extends State<_StudioServerRulesDialog> {
  List<MailServerRule> _rules = const [];
  bool _loading = true;
  bool _busy = false;
  String? _status;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _status = null;
      _statusIsError = false;
    });
    final result = await widget.provider.listInboxRules(
      lease: widget.beginLease(),
    );
    if (!mounted) return;
    switch (result) {
      case MailSuccess(:final value):
        setState(() {
          _rules = value;
          _loading = false;
        });
      case MailFailure(:final problem):
        setState(() {
          _loading = false;
          _status = widget.strings.filled('Failed to load server rules ({}).', [
            problem.code.name,
          ]);
          _statusIsError = true;
        });
    }
  }

  Future<void> _create() async {
    final created = await showDialog<MailServerRule>(
      context: context,
      builder: (_) => _StudioServerRuleEditor(
        strings: widget.strings,
        mailboxes: widget.mailboxes,
      ),
    );
    if (created == null || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
      _statusIsError = false;
    });
    final result = await widget.provider.createInboxRule(
      created,
      lease: widget.beginLease(),
    );
    if (!mounted) return;
    switch (result) {
      case MailSuccess(:final value):
        setState(() {
          _rules = [..._rules, value];
          _busy = false;
          _status = widget.strings.filled('Created server rule “{}”.', [
            value.displayName,
          ]);
        });
      case MailFailure(:final problem):
        setState(() {
          _busy = false;
          _status = widget.strings.filled(
            'Failed to create server rule ({}).',
            [problem.code.name],
          );
          _statusIsError = true;
        });
    }
  }

  Future<void> _delete(MailServerRule rule) async {
    final id = rule.id;
    if (id == null || id.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
      _statusIsError = false;
    });
    final result = await widget.provider.deleteInboxRule(
      id,
      lease: widget.beginLease(),
    );
    if (!mounted) return;
    switch (result) {
      case MailSuccess():
        setState(() {
          _rules = [
            for (final item in _rules)
              if (item.id != id) item,
          ];
          _busy = false;
          _status = widget.strings.filled('Deleted server rule “{}”.', [
            rule.displayName,
          ]);
        });
      case MailFailure(:final problem):
        setState(() {
          _busy = false;
          _status = widget.strings.filled(
            'Failed to delete server rule ({}).',
            [problem.code.name],
          );
          _statusIsError = true;
        });
    }
  }

  String _summary(MailServerRule rule) {
    final parts = <String>[];
    if (rule.senderContains.isNotEmpty) {
      parts.add(
        widget.strings.filled('From contains: {}', [
          rule.senderContains.join(', '),
        ]),
      );
    }
    if (rule.subjectContains.isNotEmpty) {
      parts.add(
        widget.strings.filled('Subject contains: {}', [
          rule.subjectContains.join(', '),
        ]),
      );
    }
    if (rule.moveToFolderId != null && rule.moveToFolderId!.isNotEmpty) {
      final folderName =
          widget.mailboxes
              .where((m) => m.id.value == rule.moveToFolderId)
              .firstOrNull
              ?.displayName ??
          rule.moveToFolderId!;
      parts.add(widget.strings.filled('Move to: {}', [folderName]));
    }
    if (rule.markAsRead) parts.add(widget.strings.productivity('Mark as read'));
    if (rule.stopProcessingRules) {
      parts.add(widget.strings.productivity('Stop processing'));
    }
    if (parts.isEmpty) {
      return rule.enabled
          ? widget.strings.productivity('Enabled')
          : widget.strings.productivity('Disabled');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.cloud_sync_outlined),
          const SizedBox(width: 8),
          Expanded(
            child: Text(widget.strings.productivity('Server Inbox Rules')),
          ),
          IconButton(
            key: const ValueKey('studio-server-rule-refresh'),
            tooltip: widget.strings.productivity('Refresh'),
            onPressed: _busy || _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            key: const ValueKey('studio-server-rule-add'),
            tooltip: widget.strings.productivity('Add server rule'),
            onPressed: _busy || _loading ? null : _create,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      content: SizedBox(
        width: 660,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_status case final status?) ...[
              Text(
                status,
                key: const ValueKey('studio-server-rule-status'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _statusIsError
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _rules.isEmpty
                  ? Center(
                      child: Text(
                        widget.strings.productivity(
                          'No server-side inbox rules configured on this mailbox.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: _rules.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final rule = _rules[index];
                        final narrow = MediaQuery.sizeOf(context).width < 600;
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            key: ValueKey(
                              'studio-server-rule-${rule.id ?? index}',
                            ),
                            contentPadding: narrow
                                ? const EdgeInsetsDirectional.only(start: 12)
                                : null,
                            horizontalTitleGap: narrow ? 8 : null,
                            minLeadingWidth: narrow ? 24 : null,
                            leading: Icon(
                              rule.enabled
                                  ? Icons.check_circle_outline
                                  : Icons.pause_circle_outline,
                              color: rule.enabled
                                  ? theme.colorScheme.primary
                                  : theme.disabledColor,
                            ),
                            title: Text(rule.displayName),
                            subtitle: Text(_summary(rule)),
                            trailing: IconButton(
                              key: ValueKey(
                                'studio-server-rule-delete-${rule.id ?? index}',
                              ),
                              tooltip: widget.strings.productivity(
                                'Delete rule',
                              ),
                              onPressed:
                                  _busy || rule.id == null || rule.id!.isEmpty
                                  ? null
                                  : () => _delete(rule),
                              icon: const Icon(Icons.delete_outline, size: 18),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}

class _StudioServerRuleEditor extends StatefulWidget {
  const _StudioServerRuleEditor({
    required this.strings,
    required this.mailboxes,
  });

  final StudioStrings strings;
  final List<MailMailbox> mailboxes;

  @override
  State<_StudioServerRuleEditor> createState() =>
      _StudioServerRuleEditorState();
}

class _StudioServerRuleEditorState extends State<_StudioServerRuleEditor> {
  final _name = TextEditingController();
  final _sender = TextEditingController();
  final _subject = TextEditingController();
  String? _moveToFolderId;
  bool _markAsRead = false;
  bool _stopProcessing = false;
  bool _enabled = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _sender.dispose();
    _subject.dispose();
    super.dispose();
  }

  List<String> _split(String raw) =>
      raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  void _save() {
    final name = _name.text.trim();
    final senders = _split(_sender.text);
    final subjects = _split(_subject.text);
    if (name.isEmpty || (senders.isEmpty && subjects.isEmpty)) {
      setState(
        () => _error = widget.strings.productivity(
          'Enter a rule name and at least one sender or subject match.',
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      MailServerRule(
        displayName: name,
        enabled: _enabled,
        senderContains: senders,
        subjectContains: subjects,
        moveToFolderId: _moveToFolderId,
        markAsRead: _markAsRead,
        stopProcessingRules: _stopProcessing,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.strings.productivity('New Server Inbox Rule')),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            TextField(
              key: const ValueKey('studio-server-rule-name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: widget.strings.productivity('Rule name'),
              ),
            ),
            TextField(
              key: const ValueKey('studio-server-rule-sender'),
              controller: _sender,
              decoration: InputDecoration(
                labelText: widget.strings.productivity('Sender contains'),
                helperText: widget.strings.productivity(
                  'Separate several with commas.',
                ),
              ),
            ),
            TextField(
              key: const ValueKey('studio-server-rule-subject'),
              controller: _subject,
              decoration: InputDecoration(
                labelText: widget.strings.productivity('Subject contains'),
                helperText: widget.strings.productivity(
                  'Separate several with commas.',
                ),
              ),
            ),
            if (widget.mailboxes.isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                initialValue: _moveToFolderId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: widget.strings.productivity(
                    'Move to folder (optional)',
                  ),
                ),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(widget.strings.productivity('(Do not move)')),
                  ),
                  for (final box in widget.mailboxes)
                    DropdownMenuItem<String?>(
                      value: box.id.value,
                      child: Text(box.displayName),
                    ),
                ],
                onChanged: (value) => setState(() => _moveToFolderId = value),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(widget.strings.productivity('Mark as read')),
              value: _markAsRead,
              onChanged: (v) => setState(() => _markAsRead = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                widget.strings.productivity('Stop processing more rules'),
              ),
              value: _stopProcessing,
              onChanged: (v) => setState(() => _stopProcessing = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(widget.strings.productivity('Enabled')),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            if (_error case final error?)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
      ),
      FilledButton(
        key: const ValueKey('studio-server-rule-save'),
        onPressed: _save,
        child: Text(widget.strings.productivity('Save')),
      ),
    ],
  );
}
