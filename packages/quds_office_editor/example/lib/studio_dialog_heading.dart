import 'package:flutter/material.dart';

import 'studio_strings.dart';

/// The title of a dialog with its buttons, and a paragraph on what it is for.
///
/// The paragraph takes a fourth of a phone. There it stands behind a question
/// mark as soon as the dialog has something to show ([hasContent]).
class StudioDialogHeading extends StatefulWidget {
  const StudioDialogHeading({
    super.key,
    required this.strings,
    required this.title,
    required this.explanation,
    required this.hasContent,
    required this.actions,
  });

  final StudioStrings strings;
  final String title;
  final String explanation;
  final bool hasContent;
  final List<Widget> actions;

  @override
  State<StudioDialogHeading> createState() => _StudioDialogHeadingState();
}

class _StudioDialogHeadingState extends State<StudioDialogHeading> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final folded = widget.hasContent && MediaQuery.sizeOf(context).width < 600;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (folded)
              IconButton(
                key: const ValueKey('studio-dialog-explanation'),
                tooltip: widget.strings.productivity('Explanation'),
                isSelected: _open,
                onPressed: () => setState(() => _open = !_open),
                icon: const Icon(Icons.help_outline),
                selectedIcon: const Icon(Icons.help),
              ),
            ...widget.actions,
          ],
        ),
        if (!folded || _open) ...[
          Text(widget.explanation),
          const SizedBox(height: 12),
        ] else
          const SizedBox(height: 4),
      ],
    );
  }
}
