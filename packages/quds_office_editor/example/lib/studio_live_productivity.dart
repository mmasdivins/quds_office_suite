import 'dart:async';

import 'package:crispoffice_doc/crispoffice_device_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_office_engine/quds_productivity_automation.dart';
import 'package:quds_office_engine/quds_productivity_live.dart';

import 'studio_assistant_tools.dart';
import 'studio_strings.dart';

const studioLiveProductivityLabel = 'Live MCP access';

typedef StudioProductivityApproval = ({
  String label,
  String destination,
  Future<ProductivityApprovalOutcome> Function(
    ProductivityProposal,
    bool Function(),
  )
  apply,
});

/// One grant belongs to the mounted view and one exact scope. Its data source
/// follows the view's latest approved rows, including ordinary refreshes.
final class StudioLiveProductivityButton extends StatefulWidget {
  const StudioLiveProductivityButton({
    super.key,
    required this.kind,
    required this.scope,
    required this.scopeKey,
    required this.scopeIsCurrent,
    required this.readRows,
    this.openedMail,
    this.reviewProposal,
    this.approval,
    this.captureActions,
    this.captureMailSelection,
    this.captureFolder,
    this.enabled = true,
  });

  final ProductivityKind kind;
  final String scope;
  final Object? scopeKey;
  final bool Function() scopeIsCurrent;
  final Iterable<Map<String, Object>> Function() readRows;
  final MailMessage? Function()? openedMail;
  final Future<void> Function(ProductivityProposal, bool Function())?
  reviewProposal;
  final StudioProductivityApproval? approval;
  final ProductivityActions Function()? captureActions;
  final ProductivityMailSelection? Function()? captureMailSelection;
  final ProductivityFolderBrowser? Function(bool allowText)? captureFolder;
  final bool enabled;

  @override
  State<StudioLiveProductivityButton> createState() =>
      _StudioLiveProductivityButtonState();
}

final class _StudioLiveProductivityButtonState
    extends State<StudioLiveProductivityButton> {
  ProductivityGrant? _grant;
  ProductivityProposals? _proposals;
  bool _opening = false;

  String _text(String text) => StudioStrings.of(context).productivity(text);

  String _filled(String text, List<Object> values) =>
      StudioStrings.of(context).filled(text, values);

  @override
  void didUpdateWidget(StudioLiveProductivityButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scopeKey != oldWidget.scopeKey || !widget.scopeIsCurrent()) {
      _revoke();
    }
  }

  void _revoke() {
    final grant = _grant;
    _grant = null;
    _proposals = null;
    if (grant != null) unawaited(grant.revoke());
  }

  @override
  void dispose() {
    _revoke();
    super.dispose();
  }

  Future<void> _manage({bool assistant = false}) async {
    if (crispOfficeAiAndMcpRestricted) return;
    if (_grant case final grant? when grant.isActive && !assistant) {
      await _showTicket(grant);
      return;
    }
    _revoke();
    final scope = widget.scope;
    final key = widget.scopeKey;
    final scopeIsCurrent = widget.scopeIsCurrent;
    bool isCurrent() =>
        mounted &&
        !crispOfficeAiAndMcpRestricted &&
        key == widget.scopeKey &&
        scopeIsCurrent();
    final message = widget.openedMail?.call();
    var includeText = false;
    var allowProposals = false;
    var includeMailboxText = false;
    var browseFolder = false;
    var browseText = false;
    final mailbox = widget.captureMailSelection?.call();
    setState(() => _opening = true);
    try {
      final allowed = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(
              _text(
                assistant
                    ? 'Share with AI Assistant'
                    : 'Grant live read access',
              ),
            ),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_filled('Share display fields from {} for up to 10 minutes.', [scope])} '
                  '${_text(assistant ? 'You choose which tool results are sent to the configured model.' : 'The MCP client can copy the returned data.')}',
                ),
                if ((widget.reviewProposal != null ||
                    widget.captureActions != null))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_text('Allow suggestions for review')),
                    subtitle: Text(
                      _text('Suggestions wait here for you to review.'),
                    ),
                    value: allowProposals,
                    onChanged: (value) =>
                        update(() => allowProposals = value ?? false),
                  ),
                if (widget.captureFolder != null)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _text('Browse the selected folder on the server'),
                    ),
                    subtitle: Text(
                      _text('Includes older messages outside this view.'),
                    ),
                    value: browseFolder,
                    onChanged: (value) =>
                        update(() => browseFolder = value ?? false),
                  ),
                if (browseFolder)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _text('Include plain text from browsed messages'),
                    ),
                    value: browseText,
                    onChanged: (value) =>
                        update(() => browseText = value ?? false),
                  ),
                if (mailbox != null && mailbox.subjects.isNotEmpty)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _text('Include plain text from loaded messages'),
                    ),
                    subtitle: Text(
                      _filled('{} messages currently loaded in this folder.', [
                        mailbox.subjects.length,
                      ]),
                    ),
                    value: includeMailboxText,
                    onChanged: (value) =>
                        update(() => includeMailboxText = value ?? false),
                  ),
                if (message?.body.plainText?.isNotEmpty == true)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: includeText,
                    title: Text(
                      _text('Include plain text from this open email'),
                    ),
                    subtitle: Text(message!.envelope.subject),
                    onChanged: (value) =>
                        update(() => includeText = value ?? false),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(_text('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_text('Grant read access')),
              ),
            ],
          ),
        ),
      );
      if (allowed != true || !isCurrent()) return;
      final kind = widget.kind;
      final proposals =
          allowProposals &&
              (widget.reviewProposal != null || widget.captureActions != null)
          ? ProductivityProposals(kind)
          : null;
      final grant = await ProductivityGrant.open(
        session: ProductivityMcp.live(
          kind: kind,
          proposals: proposals,
          actions: proposals == null ? null : widget.captureActions?.call(),
          folderBrowser: browseFolder
              ? widget.captureFolder?.call(browseText)
              : null,
          mailSelection: includeMailboxText ? mailbox : null,
          isCurrent: () => isCurrent() && _grant?.isActive == true,
          read: () => ProductivitySnapshot.capture(
            kind: kind,
            capturedAt: DateTime.now(),
            rows: widget.readRows(),
          ),
          readOpenedMail: includeText && message != null
              ? () {
                  if (!identical(widget.openedMail?.call(), message)) {
                    return null;
                  }
                  return ProductivityMailText(
                    subject: message.envelope.subject,
                    text: message.body.plainText!,
                  );
                }
              : null,
        ),
        isCurrent: isCurrent,
      );
      if (!isCurrent()) {
        await grant.revoke();
        return;
      }
      setState(() {
        _grant = grant;
        _proposals = proposals;
      });
      if (assistant) {
        await _showAssistant(grant);
      } else {
        await _showTicket(grant);
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(_text('Live MCP access could not be started.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _showAssistant(ProductivityGrant grant) async {
    final relay = ProductivityGrantRelay(grant.ticket);
    bool current() => mounted && identical(_grant, grant) && grant.isActive;
    var nextId = 0;
    Future<Map<String, Object?>> invoke(
      String method, [
      Map<String, Object?>? params,
    ]) async {
      final reply = await relay.forward({
        'jsonrpc': '2.0',
        'id': ++nextId,
        'method': method,
        'params': ?params,
      });
      if (reply?['result'] case final Map<String, Object?> result) {
        return result;
      }
      return {
        'isError': true,
        'error':
            'The current productivity grant could not complete the request.',
      };
    }

    try {
      await invoke('initialize', {
        'protocolVersion': '2025-11-25',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'CrispOffice Studio', 'version': '1'},
      });
      await relay.forward({
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      final listing = await invoke('tools/list');
      if (!current() || !mounted) return;
      final descriptors = (listing['tools']! as List)
          .cast<Map<String, Object?>>();
      await showStudioAssistantTools(
        context,
        title: _filled('AI Assistant · {}', [widget.scope]),
        language: StudioStrings.of(context).language,
        tools: StudioAssistantTools(
          descriptors: descriptors,
          isCurrent: current,
          call: (name, args) async {
            if (!current()) return {'isError': true, 'error': 'Grant expired.'};
            final result = await invoke('tools/call', {
              'name': name,
              'arguments': args,
            });
            return {
              'isError': result['isError'],
              'result': result['structuredContent'] ?? result['error'],
            };
          },
        ),
        reviewSuggestion: _proposals == null ? null : () => _review(grant),
      );
    } finally {
      relay.close();
      if (mounted && identical(_grant, grant)) setState(_revoke);
    }
  }

  Future<void> _showTicket(ProductivityGrant grant) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_text(studioLiveProductivityLabel)),
        content: Text(
          '${_text('Copy the grant into the CRISPOFFICE_MCP_GRANT environment setting of your trusted local productivity MCP client. The grant expires after 10 minutes and is withdrawn when you leave this scope.')}\n\n'
          '${_filled('Successful reads so far: {}', [grant.successfulReads])}',
        ),
        actions: [
          if (_proposals?.pending != null)
            TextButton(
              onPressed: () => Navigator.pop(context, 'review'),
              child: Text(_text('Review suggestion')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'revoke'),
            child: Text(_text('Revoke access')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_text('Done')),
          ),
          FilledButton(
            onPressed: () async {
              if (!grant.isActive) return;
              await Clipboard.setData(
                ClipboardData(text: grant.ticket.relayCredential),
              );
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(_text('Copy grant')),
          ),
        ],
      ),
    );
    if (!mounted || !identical(_grant, grant)) return;
    if (action == 'revoke') setState(_revoke);
    if (action == 'review') await _review(grant);
  }

  Future<void> _review(ProductivityGrant grant) async {
    final proposals = _proposals;
    final pending = proposals?.pending;
    if (proposals == null || pending == null || !grant.isActive) return;
    final action = pending.action;
    final approval = action == null
        ? widget.approval
        : (
            label: action.label,
            destination: action.destination,
            apply: (ProductivityProposal _, bool Function() current) =>
                action.execute(current),
          );
    final review = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_text('Review suggestion')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_filled('Scope: {}', [widget.scope])),
            if (approval != null)
              Text(_filled('Destination: {}', [approval.destination])),
            Text(pending.title),
            if (pending.start case final start?)
              Text(
                '${start.toIso8601String()} – ${pending.end!.toIso8601String()}',
              ),
            if (pending.text.isNotEmpty) Text(pending.text),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_text('Back')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'dismiss'),
            child: Text(_text('Dismiss suggestion')),
          ),
          if (approval != null)
            FilledButton.tonal(
              onPressed: () => Navigator.pop(context, 'apply'),
              child: Text(_text(approval.label)),
            ),
          if (action == null && widget.reviewProposal != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, 'editor'),
              child: Text(_text('Open in editor')),
            ),
        ],
      ),
    );
    bool current() => mounted && identical(_grant, grant) && grant.isActive;
    final open = widget.reviewProposal;
    if (review == null || !current()) return;
    if (review == 'apply' && approval != null) {
      await proposals.apply(pending, () => approval.apply(pending, current));
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              _text(switch (proposals.status['status']) {
                'saved' => 'Approved change saved.',
                'sent' => 'The mail provider accepted the message.',
                'queued' => 'Change recorded locally.',
                'rejected' => 'Suggestion could not be saved in this scope.',
                _ =>
                  'Save outcome could not be confirmed. Refresh before you retry.',
              }),
            ),
          ),
        );
      }
    } else if (review == 'editor' && open != null) {
      if (proposals.resolve(pending, review: true)) {
        await open(pending, current);
      }
    } else if (review == 'dismiss') {
      proposals.resolve(pending, review: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _grant?.isActive == true;
    final restricted = crispOfficeAiAndMcpRestricted;
    final enabled = !restricted && widget.enabled && widget.scopeKey != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _text('AI Assistant'),
          icon: const Icon(Icons.auto_awesome_outlined),
          onPressed: _opening || !enabled
              ? null
              : () => _manage(assistant: true),
        ),
        IconButton(
          tooltip: _text(
            restricted
                ? 'Live MCP access is disabled by your device administrator'
                : studioLiveProductivityLabel,
          ),
          icon: Icon(active ? Icons.lock_open_outlined : Icons.lock_outline),
          onPressed: restricted || _opening || (!active && !enabled)
              ? null
              : _manage,
        ),
      ],
    );
  }
}
