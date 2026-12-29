import 'package:flutter/material.dart';

/// Gives [child] all the height there is, and lets it scroll where that is
/// less than [minHeight], as on a phone with its keyboard open.
///
/// In an [AlertDialog] it needs a [SizedBox] with a width around it.
class StudioRoomOrScroll extends StatelessWidget {
  const StudioRoomOrScroll({
    super.key,
    required this.minHeight,
    required this.child,
  });

  final double minHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // The same widgets in both cases, so that a field keeps its focus when
    // the keyboard it opened takes the room.
    builder: (context, constraints) => SingleChildScrollView(
      physics: constraints.maxHeight < minHeight
          ? null
          : const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: constraints.maxHeight < minHeight
            ? minHeight
            : constraints.maxHeight,
        child: child,
      ),
    ),
  );
}
