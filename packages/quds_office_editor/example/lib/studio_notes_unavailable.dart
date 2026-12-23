import 'package:flutter/widgets.dart';

import 'studio_strings.dart';

Widget buildStudioNotes(
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) => const SizedBox.shrink();
