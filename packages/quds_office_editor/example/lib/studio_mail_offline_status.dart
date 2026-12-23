import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

import 'studio_mail_mailbox_store.dart';
import 'studio_mail_offline_downloads.dart';
import 'studio_mail_offline_history.dart';
import 'studio_mail_polling.dart';
import 'studio_mail_sync_strings.dart';
import 'studio_strings.dart';

/// The live folder footer combines exact synchronized coverage with account
/// download activity. Its listeners never rebuild the message list itself.
final class StudioMailOfflineStatus extends StatefulWidget {
  const StudioMailOfflineStatus({
    super.key,
    required this.store,
    required this.mailbox,
    required this.history,
    required this.downloads,
    required this.strings,
  });

  final StudioMailFolderOfflineStore store;
  final MailMailboxId mailbox;
  final StudioMailOfflineHistory history;
  final StudioMailOfflineDownloads downloads;
  final StudioStrings strings;

  @override
  State<StudioMailOfflineStatus> createState() =>
      _StudioMailOfflineStatusState();
}

class _StudioMailOfflineStatusState extends State<StudioMailOfflineStatus> {
  MailFolderOfflineCoverage? _coverage;
  Timer? _refresh;
  Timer? _retryExpiry;
  int _revision = 0;
  late int _historyRevision;
  late bool _explicitRunning;

  @override
  void initState() {
    super.initState();
    _listen();
    _scheduleCoverage();
  }

  void _listen() {
    _historyRevision = widget.history.coverageRevision;
    _explicitRunning = widget.downloads.running;
    widget.history.addListener(_changed);
    widget.downloads.addListener(_changed);
    _scheduleRetryExpiry();
  }

  @override
  void didUpdateWidget(covariant StudioMailOfflineStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.history, widget.history) ||
        !identical(oldWidget.downloads, widget.downloads)) {
      oldWidget.history.removeListener(_changed);
      oldWidget.downloads.removeListener(_changed);
      _listen();
    }
    if (!identical(oldWidget.store, widget.store) ||
        oldWidget.mailbox != widget.mailbox) {
      _coverage = null;
      _scheduleCoverage();
      _scheduleRetryExpiry();
    }
  }

  @override
  void dispose() {
    widget.history.removeListener(_changed);
    widget.downloads.removeListener(_changed);
    _refresh?.cancel();
    _retryExpiry?.cancel();
    super.dispose();
  }

  void _changed() {
    final historyRevision = widget.history.coverageRevision;
    final explicitRunning = widget.downloads.running;
    if (_historyRevision != historyRevision ||
        _explicitRunning && !explicitRunning) {
      _scheduleCoverage();
    }
    _historyRevision = historyRevision;
    _explicitRunning = explicitRunning;
    _scheduleRetryExpiry();
    setState(() {});
  }

  void _scheduleCoverage() {
    final revision = ++_revision;
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 220), () async {
      final store = widget.store;
      final mailbox = widget.mailbox;
      try {
        final coverage = await store.loadFolderOfflineCoverage(mailbox);
        if (mounted && revision == _revision && _coverage != coverage) {
          setState(() => _coverage = coverage);
        }
      } on Object {
        // A retiring store must not replace the next folder's count.
      }
    });
  }

  DateTime? get _retryAt {
    final retry =
        widget.downloads.retryAt ?? widget.history.retryAtFor(widget.mailbox);
    return retry != null && retry.isAfter(DateTime.now()) ? retry : null;
  }

  void _scheduleRetryExpiry() {
    _retryExpiry?.cancel();
    if (_retryAt case final retry?) {
      _retryExpiry = Timer(retry.difference(DateTime.now()), () {
        setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final queue = widget.downloads;
    final active = widget.history.status;
    final coverage = _coverage;
    final retry = _retryAt;
    String label;
    String exact;
    var working = false;
    double? fraction;
    var showingCoverage = false;
    var icon = Icons.download_for_offline_outlined;

    if (queue.progress case final progress? when queue.running) {
      working = true;
      if (progress.total > 0) fraction = progress.processed / progress.total;
      label = strings.mailOfflineProgress(
        compactMailCount(progress.processed),
        compactMailCount(progress.total),
      );
      exact = strings.mailDownloadProgress(
        progress.downloaded,
        progress.alreadyCached,
        progress.remaining,
      );
    } else if (active != null) {
      working = true;
      final downloaded = active.downloaded;
      label = switch (downloaded) {
        null => strings.mailOfflineFindingOlder,
        0 => strings.mailOfflineCaching,
        _ => '${strings.mailOfflineCaching} · ${compactMailCount(downloaded)}',
      };
      exact = downloaded == null ? label : strings.mailOfflineSaved(downloaded);
    } else if (retry != null) {
      icon = Icons.schedule;
      final time = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(retry.toLocal()),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      label = strings.mailOfflineRetry(time);
      exact = studioMailInboxCheckLabel(context, strings, (
        lastSuccess: null,
        failed: false,
        retryAt: retry,
      ));
    } else if (queue.hasPendingRequest) {
      icon = Icons.pause_circle_outline;
      label = strings.mailOfflinePaused;
      exact = label;
    } else if (coverage != null && coverage.headers > 0) {
      showingCoverage = true;
      label = strings.mailOfflineProgress(
        compactMailCount(coverage.readable),
        compactMailCount(coverage.headers),
      );
      exact = strings.mailSyncOfflineCoverage(
        coverage.readable,
        coverage.headers,
      );
    } else {
      return const SizedBox.shrink();
    }
    final details = coverage == null || coverage.headers == 0 || showingCoverage
        ? exact
        : '$exact\n${strings.mailSyncOfflineCoverage(coverage.readable, coverage.headers)}';
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Tooltip(
        message: details,
        excludeFromSemantics: true,
        child: Semantics(
          label: details,
          excludeSemantics: true,
          child: Row(
            key: const ValueKey('studio-mail-live-offline-status'),
            children: [
              if (working)
                SizedBox.square(
                  dimension: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    value: fraction,
                  ),
                )
              else
                Icon(icon, size: 13, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
