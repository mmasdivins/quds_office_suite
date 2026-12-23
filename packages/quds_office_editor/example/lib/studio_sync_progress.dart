import 'package:flutter/material.dart';

/// Uses counts only when the current operation has a known scope.
final class StudioSyncProgress extends StatelessWidget {
  const StudioSyncProgress({super.key, required this.label, this.counts});

  final String label;
  final ({int done, int total})? counts;

  @override
  Widget build(BuildContext context) {
    final counts = this.counts;
    final status = counts == null
        ? label
        : '$label · ${counts.done}/${counts.total}';
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Text(status, style: Theme.of(context).textTheme.labelSmall),
          ),
          const SizedBox(height: 3),
          LinearProgressIndicator(
            semanticsLabel: status,
            value: counts == null ? null : counts.done / counts.total,
          ),
        ],
      ),
    );
  }
}
