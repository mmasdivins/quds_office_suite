import 'package:flutter/material.dart';

/// Makes room for the script keyboard below the whole app, as a phone does for
/// its own: messages, notes, tasks and events are written in dialogs, which
/// would cover a keyboard inside the page.
///
/// Belongs around the navigator, in [MaterialApp.builder].
class StudioScriptKeyboardHost extends StatefulWidget {
  const StudioScriptKeyboardHost({super.key, required this.child});

  final Widget child;

  static StudioScriptKeyboardHostState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<StudioScriptKeyboardHostState>();

  @override
  State<StudioScriptKeyboardHost> createState() =>
      StudioScriptKeyboardHostState();
}

class StudioScriptKeyboardHostState extends State<StudioScriptKeyboardHost> {
  Widget? _pane;
  VoidCallback? _toggle;
  ShortcutActivator? _shortcut;

  /// Shows or hides the keyboard, if there is one to show.
  VoidCallback? get toggle => _toggle;

  /// Whether the keyboard takes a part of the window now.
  bool get isShown => _pane != null;

  /// What the workspace shows now. [shortcut] calls [toggle] where nothing
  /// else takes the keys, such as in a dialog.
  void update({
    Widget? pane,
    VoidCallback? toggle,
    ShortcutActivator? shortcut,
  }) => setState(() {
    _pane = pane;
    _toggle = toggle;
    _shortcut = shortcut;
  });

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final pane = _pane;
    return CallbackShortcuts(
      bindings: {
        if ((_shortcut, _toggle) case (final keys?, final toggle?))
          keys: toggle,
      },
      child: Overlay.wrap(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, room) => MediaQuery(
                  // The keyboard stands on the system's keyboard and bars, so
                  // the pages above need not leave them room.
                  data: pane == null
                      ? media
                      : media
                            .removeViewInsets(removeBottom: true)
                            .removePadding(removeBottom: true)
                            .copyWith(size: room.biggest),
                  child: widget.child,
                ),
              ),
            ),
            if (pane != null)
              Padding(
                padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
                child: SafeArea(
                  top: false,
                  child: MediaQuery(data: media, child: pane),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
