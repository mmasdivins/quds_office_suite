import 'package:flutter/material.dart';

import 'studio_strings.dart';

/// Web fallback; the desktop/mobile build supplies the real demo session.
const studioDemoBadgeLabel = 'Demo data';

Widget buildStudioDemoMail({
  required StudioStrings strings,
  required WidgetBuilder chromeBuilder,
  required VoidCallback onClose,
  required VoidCallback openConnections,
  required ValueChanged<VoidCallback?> registerNewItem,
}) => const SizedBox.shrink();

Widget buildStudioDemoCalendar(
  String title,
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) => const SizedBox.shrink();
