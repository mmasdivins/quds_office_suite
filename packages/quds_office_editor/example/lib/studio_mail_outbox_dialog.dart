import 'dart:async';
import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import 'studio_command_menu.dart';
import 'studio_dialog_heading.dart';
import 'studio_mail_draft.dart';
import 'studio_mail_outbox.dart';
import 'studio_mail_outbox_export.dart';
import 'studio_mail_outbox_review.dart';
import 'studio_mail_outbox_schedule_session.dart';
import 'studio_mail_outbox_strings.dart';
import 'studio_mail_schedule_dialog.dart';
import 'studio_mail_schedule_strings.dart';
import 'studio_strings.dart';

/// A local, account-scoped foreground queue. Opening or refreshing never sends.
enum _ActionRank { first, second, other }

/// A command for a message, and whether it is shown `always` or, on a phone,
/// in the menu.
typedef _OutboxAction = ({
  StudioCommand command,
  _ActionRank rank,
  bool always,
});

class StudioMailOutboxDialog extends StatefulWidget {
  const StudioMailOutboxDialog({
    super.key,
    required this.strings,
    required this.store,
    required this.submit,
    required this.isCurrent,
    this.runSubmission,
    this.exporter = exportStudioMailOutboxFile,
    this.clock,
    this.elapsed,
    this.onClose,
    this.onEdited,
    this.onBusyChanged,
  });

  final StudioStrings strings;
  final StudioMailOutboxStore store;
  final StudioMailOutboxSubmit submit;
  final bool Function() isCurrent;
  final StudioMailOutboxSubmissionRunner? runSubmission;
  final StudioMailOutboxExporter exporter;
  final DateTime Function()? clock;
  final Duration Function()? elapsed;
  final VoidCallback? onClose;
  final ValueChanged<StudioMailDraft>? onEdited;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<StudioMailOutboxDialog> createState() => _StudioMailOutboxDialogState();
}

class _StudioMailOutboxDialogState extends State<StudioMailOutboxDialog>
    with WidgetsBindingObserver {
  List<MailOutboxEntry> _entries = const [];
  bool _busy = true;
  String? _error;
  String? _selectedId;
  bool get _inline => widget.onClose != null;
  final Stopwatch _stopwatch = Stopwatch();
  late final StudioMailOutboxScheduleSession _scheduleSession;
  Timer? _scheduleTimer;
  int _permissionGeneration = 0;
  bool _paneVisible = true;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  StudioMailOutboxSchedulingStore? get _scheduling => switch (widget.store) {
    StudioMailOutboxSchedulingStore value => value,
    _ => null,
  };

  StudioMailOutboxManagementStore? get _management => switch (widget.store) {
    StudioMailOutboxManagementStore value => value,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _stopwatch.start();
    _scheduleSession = StudioMailOutboxScheduleSession(
      clock: () => _now,
      elapsed: () => widget.elapsed?.call() ?? _stopwatch.elapsed,
    );
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pauseSchedules();
    _stopwatch.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _pauseSchedules();
      if (mounted) setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_paneVisible && !visible) _pauseSchedules();
    _paneVisible = visible;
  }

  @override
  void didUpdateWidget(StudioMailOutboxDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) _pauseSchedules();
  }

  void _pauseSchedules() {
    _permissionGeneration++;
    _scheduleSession.pauseAll();
    _scheduleTimer?.cancel();
  }

  bool get _foreground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _paneVisible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  void _arm(
    MailOutboxEntry entry, {
    required int permissionGeneration,
    Duration minimumWait = Duration.zero,
  }) {
    if (!mounted ||
        _busy ||
        _error != null ||
        !widget.isCurrent() ||
        !_foreground ||
        permissionGeneration != _permissionGeneration) {
      return;
    }
    _scheduleSession.arm(entry, minimumWait: minimumWait);
    _scheduleSession.reconcile(_entries);
    if (_scheduleSession.isEmpty) return;
    _scheduleTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tick(),
    );
    if (!_scheduleTimer!.isActive) {
      _scheduleTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _tick(),
      );
    }
    setState(() {});
  }

  void _tick() {
    if (!mounted) return;
    if (!widget.isCurrent() || !_foreground) _pauseSchedules();
    if (_scheduleSession.isEmpty) {
      _scheduleTimer?.cancel();
      setState(() {});
      return;
    }
    if (_busy) return;
    final due = _scheduleSession.takeDue(_entries);
    setState(() {});
    if (due != null) unawaited(_send(due, fromSchedule: true));
  }

  void _replaceEntries(List<MailOutboxEntry> entries) {
    _entries = entries.reversed.toList();
    _scheduleSession.reconcile(_entries);
  }

  Future<void> _refresh() async {
    if (!widget.isCurrent()) {
      setState(() {
        _busy = false;
        _error = widget.strings.mailOutboxFailed;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final entries = await widget.store.loadOutbox();
      if (mounted && widget.isCurrent()) {
        setState(() => _replaceEntries(entries));
      }
    } on Object {
      if (mounted) setState(() => _error = widget.strings.mailOutboxFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(
    String title,
    String explanation, {
    bool acknowledge = false,
  }) async {
    var checked = false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(title),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(explanation),
                  if (acknowledge)
                    CheckboxListTile(
                      key: const ValueKey('studio-mail-outbox-acknowledge'),
                      value: checked,
                      onChanged: (value) =>
                          setDialogState(() => checked = value ?? false),
                      title: Text(widget.strings.mailOutboxAcknowledgement),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(widget.strings.cancel),
                ),
                FilledButton(
                  key: const ValueKey('studio-mail-outbox-confirm'),
                  onPressed: acknowledge && !checked
                      ? null
                      : () => Navigator.pop(context, true),
                  child: Text(title),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !widget.isCurrent()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onBusyChanged?.call(true);
    try {
      await action();
    } on Object {
      if (mounted) setState(() => _error = widget.strings.mailOutboxFailed);
    } finally {
      // A failed result commit is recovered conservatively on this refresh.
      if (mounted && widget.isCurrent()) {
        try {
          final entries = await widget.store.loadOutbox();
          if (mounted && widget.isCurrent()) {
            setState(() => _replaceEntries(entries));
          }
        } on Object {
          if (mounted) setState(() => _error = widget.strings.mailOutboxFailed);
        }
      }
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(false);
      }
    }
  }

  Future<void> _send(MailOutboxEntry entry, {bool fromSchedule = false}) =>
      _run(() async {
        final permissionGeneration = _permissionGeneration;
        final owner = widget.store;
        final isCurrentOwner = widget.isCurrent;
        final submit = widget.submit;
        final runSubmission = widget.runSubmission;
        var ready = entry;
        if (!fromSchedule && entry.canSchedule && entry.sendNotBefore != null) {
          final scheduling = _scheduling;
          if (scheduling == null ||
              !await _confirm(
                widget.strings.mailOutboxSend,
                widget.strings.mailScheduleSendNowExplanation,
              ) ||
              !mounted ||
              !widget.isCurrent()) {
            return;
          }
          _scheduleSession.pause(entry);
          ready = await scheduling.scheduleOutbox(entry, sendNotBefore: null);
        }
        final acknowledge = entry.canBeginAcknowledgedAttempt;
        if (acknowledge &&
            !await _confirm(
              widget.strings.mailOutboxCheckRetry,
              widget.strings.mailOutboxUncertainExplanation,
              acknowledge: true,
            )) {
          return;
        }
        if (!mounted || !identical(widget.store, owner) || !isCurrentOwner()) {
          return;
        }
        Future<MailOutboxEntry> attempt() => submitStudioMailOutbox(
          store: owner,
          entry: ready,
          submit: submit,
          isCurrent: () =>
              mounted &&
              identical(widget.store, owner) &&
              isCurrentOwner() &&
              (!fromSchedule ||
                  (_foreground &&
                      permissionGeneration == _permissionGeneration &&
                      ready.isDueAt(_now))),
          acknowledgeUncertain: acknowledge,
          onAttemptPersisted: (attempt) {
            if (mounted && identical(widget.store, owner) && isCurrentOwner()) {
              setState(
                () => _entries = [
                  for (final item in _entries)
                    if (item.id == attempt.id) attempt else item,
                ],
              );
            }
          },
        );
        if (runSubmission == null) {
          await attempt();
        } else {
          await runSubmission(attempt);
        }
      });

  Future<void> _schedule(
    MailOutboxEntry entry, {
    bool undoWindow = false,
  }) async {
    final permissionGeneration = _permissionGeneration;
    MailOutboxEntry? saved;
    await _run(() async {
      final scheduling = _scheduling;
      if (scheduling == null || !entry.canSchedule) return;
      DateTime? deadline;
      if (undoWindow) {
        deadline = _now.add(const Duration(seconds: 10));
      } else {
        deadline = await showDialog<DateTime>(
          context: context,
          builder: (_) => StudioMailScheduleDialog(
            strings: widget.strings,
            isCurrent: () => mounted && widget.isCurrent(),
            initial: entry.sendNotBefore,
            clock: () => _now,
          ),
        );
      }
      if (deadline == null || !mounted || !widget.isCurrent()) return;
      _scheduleSession.pause(entry);
      saved = await scheduling.scheduleOutbox(entry, sendNotBefore: deadline);
    });
    // Start only after save AND readback finish, when Undo is usable. A slow
    // refresh cannot consume the advertised window, and a hide/resume cycle
    // during either await cannot silently restore foreground permission.
    if (saved case final entry?) {
      _arm(
        entry,
        permissionGeneration: permissionGeneration,
        minimumWait: undoWindow ? const Duration(seconds: 10) : Duration.zero,
      );
    }
  }

  Future<void> _resume(MailOutboxEntry entry) async {
    final permissionGeneration = _permissionGeneration;
    MailOutboxEntry? saved;
    await _run(() async {
      if (!await _confirm(
            widget.strings.mailScheduleResume,
            widget.strings.mailScheduleExplanation,
          ) ||
          !mounted ||
          !widget.isCurrent()) {
        return;
      }
      // A fresh read prevents resuming stale timing after another window edits it.
      final current = await widget.store.loadOutbox();
      for (final candidate in current) {
        if (candidate.id == entry.id &&
            candidate.prepared.account == entry.prepared.account &&
            candidate.scheduleRevision == entry.scheduleRevision &&
            candidate.sendNotBefore == entry.sendNotBefore &&
            candidate.canSchedule) {
          saved = candidate;
        }
      }
      if (saved == null) throw StateError('The saved schedule changed.');
    });
    if (saved case final entry?) {
      _arm(entry, permissionGeneration: permissionGeneration);
    }
  }

  Future<void> _undoSchedule(MailOutboxEntry entry) => _run(() async {
    final scheduling = _scheduling;
    if (scheduling == null) return;
    // Pause before storage: a failed cancellation cannot trigger a send while
    // the user is trying to stop it. The saved entry remains reviewable.
    _scheduleSession.pause(entry);
    await scheduling.scheduleOutbox(entry, sendNotBefore: null);
  });

  Widget _scheduleStatus(MailOutboxEntry entry) {
    final strings = widget.strings;
    final active = _scheduleSession.isArmed(entry);
    final remaining = _scheduleSession.remaining(entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(strings.mailScheduleAt(entry.sendNotBefore!)),
        if (entry.canSchedule)
          Text(
            active
                ? remaining <= const Duration(seconds: 60)
                      ? strings.mailScheduleCountdown(remaining)
                      : strings.mailScheduleActive
                : strings.mailSchedulePaused,
          ),
        if (active && remaining <= const Duration(seconds: 10))
          Text(strings.mailScheduleUndoExplanation),
      ],
    );
  }

  List<_OutboxAction> _scheduleActions(MailOutboxEntry entry) {
    if (_scheduling == null || !entry.canSchedule) return const [];
    final strings = widget.strings;
    final active = _scheduleSession.isArmed(entry);
    return [
      if (entry.sendNotBefore == null)
        (
          command: (
            key: ValueKey('studio-mail-outbox-delay-${entry.id}'),
            icon: Icons.undo,
            label: strings.mailSendWithUndo,
            run: _busy ? null : () => _schedule(entry, undoWindow: true),
          ),
          rank: _ActionRank.second,
          always: false,
        ),
      (
        command: (
          key: ValueKey('studio-mail-outbox-schedule-${entry.id}'),
          icon: Icons.schedule_send_outlined,
          label: strings.mailSendLater,
          run: _busy ? null : () => _schedule(entry),
        ),
        rank: _ActionRank.second,
        always: false,
      ),
      if (entry.sendNotBefore != null) ...[
        (
          command: active
              ? (
                  key: ValueKey('studio-mail-outbox-pause-${entry.id}'),
                  icon: null,
                  label: strings.mailSchedulePause,
                  run: _busy
                      ? null
                      : () => setState(() => _scheduleSession.pause(entry)),
                )
              : (
                  key: ValueKey('studio-mail-outbox-resume-${entry.id}'),
                  icon: null,
                  label: strings.mailScheduleResume,
                  run: _busy ? null : () => _resume(entry),
                ),
          rank: active ? _ActionRank.other : _ActionRank.second,
          always: true,
        ),
        (
          command: (
            key: ValueKey('studio-mail-outbox-undo-${entry.id}'),
            icon: null,
            label: strings.mailScheduleUndo,
            run: _busy ? null : () => _undoSchedule(entry),
          ),
          rank: _ActionRank.other,
          always: false,
        ),
      ],
    ];
  }

  List<_OutboxAction> _actions(MailOutboxEntry entry) {
    final strings = widget.strings;
    _OutboxAction other(
      String name,
      IconData? icon,
      String label,
      VoidCallback run, {
      bool always = false,
    }) => (
      command: (
        key: ValueKey('studio-mail-outbox-$name-${entry.id}'),
        icon: icon,
        label: label,
        run: _busy ? null : run,
      ),
      rank: _ActionRank.other,
      always: always,
    );
    return [
      if (!_inline)
        other(
          'review',
          Icons.preview_outlined,
          strings.mailOutboxPreview,
          () => _review(entry),
          always: true,
        ),
      if (entry.canBeginAttempt || entry.canBeginAcknowledgedAttempt)
        (
          command: (
            key: ValueKey('studio-mail-outbox-send-${entry.id}'),
            icon: Icons.send_outlined,
            label: entry.canBeginAcknowledgedAttempt
                ? strings.mailOutboxCheckRetry
                : entry.attemptNumber == 0
                ? strings.mailOutboxSend
                : strings.mailOutboxRetry,
            run:
                _busy ||
                    (entry.sendNotBefore != null &&
                        entry.canSchedule &&
                        _scheduling == null)
                ? null
                : () => _send(entry),
          ),
          rank: _ActionRank.first,
          always: true,
        ),
      ..._scheduleActions(entry),
      if (entry.canCancel)
        other('cancel', null, strings.mailOutboxCancel, () => _cancel(entry)),
      if (_management != null && entry.canCancel)
        other(
          'edit',
          Icons.edit_outlined,
          strings.mailOutboxEdit,
          () => _edit(entry),
        ),
      if (_management != null && entry.canCloseUncertain)
        other(
          'stop',
          null,
          strings.mailOutboxStopRetrying,
          () => _closeUncertain(entry),
        ),
      if (entry.canRemove)
        other('remove', null, strings.mailOutboxRemove, () => _remove(entry)),
    ];
  }

  Widget _actionButton(_OutboxAction action) {
    final command = action.command;
    final icon = command.icon == null ? null : Icon(command.icon);
    final label = Text(command.label);
    return switch (action.rank) {
      _ActionRank.first => FilledButton.icon(
        key: command.key,
        onPressed: command.run,
        icon: icon,
        label: label,
      ),
      _ActionRank.second => OutlinedButton.icon(
        key: command.key,
        onPressed: command.run,
        icon: icon,
        label: label,
      ),
      _ActionRank.other => TextButton.icon(
        key: command.key,
        onPressed: command.run,
        icon: icon,
        label: label,
      ),
    };
  }

  Future<void> _cancel(MailOutboxEntry entry) => _run(() async {
    if (await _confirm(
          widget.strings.mailOutboxCancel,
          widget.strings.mailOutboxCancelExplanation,
        ) &&
        widget.isCurrent()) {
      _scheduleSession.pause(entry);
      await widget.store.cancelOutbox(entry);
    }
  });

  Future<void> _remove(MailOutboxEntry entry) => _run(() async {
    if (await _confirm(
          widget.strings.mailOutboxRemove,
          entry.state == MailOutboxState.closedUncertain
              ? widget.strings.mailOutboxRemoveUnknownExplanation
              : widget.strings.mailOutboxRemoveExplanation,
        ) &&
        widget.isCurrent()) {
      await widget.store.removeOutbox(entry);
    }
  });

  Future<void> _review(MailOutboxEntry entry) => _run(() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StudioMailOutboxReviewDialog(
        entry: entry,
        strings: widget.strings,
        isCurrent: () => mounted && widget.isCurrent(),
        exporter: widget.exporter,
      ),
    );
  });

  Future<void> _edit(MailOutboxEntry entry) => _run(() async {
    final management = _management;
    if (management == null || !entry.canCancel) return;
    if (!await _confirm(
          widget.strings.mailOutboxEdit,
          widget.strings.mailOutboxEditExplanation,
        ) ||
        !mounted ||
        !widget.isCurrent()) {
      return;
    }
    _scheduleSession.pause(entry);
    final draft = await management.editOutboxAsDraft(entry);
    if (mounted && widget.isCurrent()) {
      // The same owner has selected the newly saved draft. Return that exact
      // snapshot so the host never reuses its previous selected-draft content.
      final edited = widget.onEdited;
      if (edited != null) {
        edited(draft);
      } else {
        Navigator.pop<StudioMailDraft>(context, draft);
      }
    }
  });

  Future<void> _closeUncertain(MailOutboxEntry entry) => _run(() async {
    final management = _management;
    if (management == null || !entry.canCloseUncertain) return;
    if (await _confirm(
          widget.strings.mailOutboxStopRetrying,
          widget.strings.mailOutboxStopRetryingExplanation,
        ) &&
        mounted &&
        widget.isCurrent()) {
      await management.closeUncertainOutbox(entry);
    }
  });

  // Only bounded local headers are decoded for the list. No body, attachment or
  // remote resource is rendered, and the envelope comes from frozen transport.
  String _subject(MailOutboxEntry entry) {
    final bytes = entry.prepared.wire.bytes;
    final limit = bytes.length < 65536 ? bytes.length : 65536;
    for (var i = 0; i + 3 < limit; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        try {
          final header = ascii.decode(bytes.sublist(0, i + 4));
          final subject = mail.MimeMessage.parseFromText(
            header,
          ).decodeSubject();
          if (subject != null && subject.isNotEmpty) return subject;
        } on Object {
          break;
        }
        break;
      }
    }
    return widget.strings.mailOutboxNoSubject;
  }

  Widget _entryCard(MailOutboxEntry entry) {
    final strings = widget.strings;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final actions = _actions(entry);
    return Card(
      key: ValueKey('studio-mail-outbox-${entry.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _subject(entry),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (entry.sendNotBefore == null ||
                entry.state != MailOutboxState.queued)
              Text(strings.mailOutboxState(entry.state)),
            if (entry.result?.sentCopySaved == false)
              Text(strings.sentCopyWarning),
            if (entry.sendNotBefore != null) _scheduleStatus(entry),
            Text(
              '${entry.prepared.envelope.sender} · ${strings.mailOutboxAttempt(entry.attemptNumber)}',
              textDirection: TextDirection.ltr,
            ),
            ExpansionTile(
              tilePadding: narrow ? EdgeInsets.zero : null,
              title: Text(strings.mailOutboxRecipients),
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    entry.prepared.envelope.recipients.join(', '),
                    textDirection: TextDirection.ltr,
                  ),
                ),
              ],
            ),
            if (entry.state == MailOutboxState.closedUncertain)
              Text(strings.mailOutboxClosedExplanation)
            else if (entry.priorSubmissionUncertain ||
                entry.state == MailOutboxState.uncertain)
              Text(strings.mailOutboxUncertainExplanation),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final action in actions)
                  if (!narrow || action.always) _actionButton(action),
                if (narrow && actions.any((action) => !action.always))
                  StudioCommandMenu(
                    key: ValueKey('studio-mail-outbox-more-${entry.id}'),
                    tooltip: strings.productivity('More commands'),
                    commands: [
                      for (final action in actions)
                        if (!action.always) action.command,
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _folderContent() {
    final selected = _entries
        .where((entry) => entry.id == _selectedId)
        .firstOrNull;
    final list = ListView.builder(
      key: const ValueKey('studio-mail-outbox-folder-list'),
      itemCount: _entries.length,
      itemBuilder: (context, index) {
        final entry = _entries[index];
        return ListTile(
          key: ValueKey('studio-mail-outbox-folder-${entry.id}'),
          selected: entry.id == _selectedId,
          title: Text(
            _subject(entry),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(widget.strings.mailOutboxState(entry.state)),
          onTap: _busy ? null : () => setState(() => _selectedId = entry.id),
        );
      },
    );
    final details = selected == null
        ? Center(child: Text(widget.strings.noMessage))
        : Column(
            children: [
              Flexible(
                flex: 2,
                child: SingleChildScrollView(child: _entryCard(selected)),
              ),
              Expanded(
                flex: 3,
                child: StudioMailOutboxReviewDialog(
                  key: ValueKey(selected),
                  entry: selected,
                  strings: widget.strings,
                  isCurrent: () =>
                      mounted &&
                      _selectedId == selected.id &&
                      widget.isCurrent(),
                  exporter: widget.exporter,
                  embedded: true,
                ),
              ),
            ],
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 620) {
          return Row(
            children: [
              SizedBox(width: 300, child: list),
              const VerticalDivider(width: 1),
              Expanded(child: details),
            ],
          );
        }
        if (selected == null) return list;
        return Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: _busy
                    ? null
                    : () => setState(() => _selectedId = null),
                icon: const BackButtonIcon(),
              ),
            ),
            Expanded(child: details),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final content = Padding(
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 12 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioDialogHeading(
            strings: strings,
            title: strings.mailOutbox,
            explanation: strings.mailOutboxExplanation,
            hasContent: _entries.isNotEmpty,
            actions: [
              IconButton(
                tooltip: strings.refresh,
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: strings.close,
                onPressed: _busy
                    ? null
                    : widget.onClose ?? () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Expanded(
            child: _entries.isEmpty
                ? Center(child: Text(_busy ? '' : strings.mailOutboxEmpty))
                : _inline
                ? _folderContent()
                : ListView.builder(
                    itemCount: _entries.length,
                    itemBuilder: (context, index) {
                      final entry = _entries[index];
                      return _entryCard(entry);
                    },
                  ),
          ),
        ],
      ),
    );
    if (_inline) return content;
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: MediaQuery.sizeOf(context).width < 600
            ? const EdgeInsets.all(12)
            : null,
        child: SizedBox(width: 760, height: 620, child: content),
      ),
    );
  }
}
