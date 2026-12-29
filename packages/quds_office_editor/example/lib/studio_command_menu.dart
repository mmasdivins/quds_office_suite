import 'package:flutter/material.dart';

/// Something the user can do with what is shown.
typedef StudioCommand = ({
  Key key,
  IconData? icon,
  String label,
  VoidCallback? run,
});

/// Commands with their names behind one button, for windows without the room
/// to show a button for each.
class StudioCommandMenu extends StatelessWidget {
  const StudioCommandMenu({
    super.key,
    required this.commands,
    required this.tooltip,
  });

  final List<StudioCommand> commands;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    // The menu opens outside of the dialog and would lose its direction.
    final direction = Directionality.of(context);
    return PopupMenuButton<VoidCallback>(
      enabled: commands.any((command) => command.run != null),
      tooltip: tooltip,
      onSelected: (run) => run(),
      itemBuilder: (context) => [
        for (final command in commands)
          PopupMenuItem(
            enabled: command.run != null,
            value: command.run,
            child: Directionality(
              key: command.key,
              textDirection: direction,
              child: Row(
                spacing: 12,
                children: [
                  if (commands.any((command) => command.icon != null))
                    Icon(command.icon, size: 20),
                  Expanded(child: Text(command.label)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
