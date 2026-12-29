import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'studio_strings.dart';

/// Gives what stands above the workspace, such as dialogs, the language chosen
/// in Studio: its direction, the framework's own texts and the form of dates.
class StudioLocale extends StatefulWidget {
  const StudioLocale({super.key, required this.child});

  final Widget child;

  /// The language to show from the next frame on. Nothing happens where the
  /// workspace runs without a [StudioLocale].
  static void show(BuildContext context, StudioLanguage language) =>
      context.findAncestorStateOfType<_StudioLocaleState>()?._show(language);

  @override
  State<StudioLocale> createState() => _StudioLocaleState();
}

class _StudioLocaleState extends State<StudioLocale> {
  late StudioLanguage _language = StudioLanguage.ofDevice();
  late StudioLanguage _next = _language;

  void _show(StudioLanguage language) {
    if (language == _next) return;
    _next = language;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _language != _next) setState(() => _language = _next);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => Localizations.override(
    context: context,
    locale: Locale(_language.name),
    delegates: GlobalMaterialLocalizations.delegates,
    child: widget.child,
  );
}
