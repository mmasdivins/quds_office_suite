import 'package:flutter/widgets.dart';

import 'studio_credential_settings.dart';
import 'studio_strings.dart';

const assistantCredentialSettingsAvailable = true;

Future<void> showAssistantCredentialSettings(
  BuildContext context, {
  required StudioLanguage language,
}) async {
  await showStudioCredentialSettings(context, strings: StudioStrings(language));
}
