import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keeps outside clicks from closing an editor or credential form while
/// allowing Escape to request cancellation through the form's PopScope.
Future<T?> showStudioKeyboardDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = false,
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  builder: (context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        unawaited(Navigator.of(context).maybePop());
      },
    },
    child: FocusScope(autofocus: true, child: Builder(builder: builder)),
  ),
);

/// Submits a single-line field on desktop Enter. A composing IME or an open
/// selection menu gets the key first.
Widget studioSubmitOnEnter({
  required TextEditingController controller,
  required VoidCallback submit,
  required Widget child,
  bool Function()? canSubmit,
}) => Focus(
  canRequestFocus: false,
  skipTraversal: true,
  onKeyEvent: (_, event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        (controller.value.isComposingRangeValid &&
            !controller.value.composing.isCollapsed) ||
        canSubmit?.call() == false) {
      return KeyEventResult.ignored;
    }
    submit();
    return KeyEventResult.handled;
  },
  child: child,
);
