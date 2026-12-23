import 'package:flutter/widgets.dart';

import 'studio_strings.dart';

/// Browser assistant keys live in session memory; native vault UI is excluded
/// from the browser dependency graph (it includes platform FFI).
const assistantCredentialSettingsAvailable = false;

Future<void> showAssistantCredentialSettings(
  BuildContext context, {
  required StudioLanguage language,
}) async {
  throw UnsupportedError('Browser assistant keys use session storage.');
}
