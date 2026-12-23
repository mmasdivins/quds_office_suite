import 'wbxml.dart';

/// Extracts supported requirements. Unknown controls fail closed.
({Duration? inactivityLock})? readEasPolicy(EasElement? document) {
  if (document == null || document.tag != 0xe0d || document.content != null) {
    return null;
  }
  final tags = <int>{};
  for (final setting in document.children) {
    if (!tags.add(setting.tag) || setting.children.isNotEmpty) return null;
  }
  final passwordEnabled = document.text(0xe0e);
  if (passwordEnabled != null && passwordEnabled != '0') return null;
  final idleSeconds = document.text(0xe15);
  final idle = int.tryParse(idleSeconds ?? '');
  if (idleSeconds != null &&
      idleSeconds.isNotEmpty &&
      (idle == null || idle <= 0 || idle > 0xffffffff)) {
    return null;
  }
  for (final setting in document.children) {
    final value = document.text(setting.tag);
    final supported = switch (setting.tag) {
      0xe0e => value == '0',
      // These settings are ignored when DevicePasswordEnabled is false.
      0xe0f ||
      0xe14 ||
      0xe16 ||
      0xe18 ||
      0xe19 ||
      0xe1a ||
      0xe20 => passwordEnabled == '0',
      0xe15 => true,
      0xe10 ||
      0xe11 ||
      0xe1d ||
      0xe26 ||
      0xe28 ||
      0xe2a ||
      0xe2d ||
      0xe2e ||
      0xe2f ||
      0xe30 => value == '0',
      0xe13 ||
      0xe1b ||
      0xe1c ||
      0xe1e ||
      0xe1f ||
      0xe21 ||
      0xe22 ||
      0xe23 ||
      0xe25 ||
      0xe27 ||
      0xe29 ||
      0xe32 ||
      0xe33 ||
      0xe34 ||
      0xe35 ||
      0xe36 => value == '1',
      0xe24 || 0xe31 => value == '2',
      0xe2b || 0xe2c => value == '-1',
      0xe17 || 0xe37 || 0xe39 => value == null || value.isEmpty,
      _ => false,
    };
    if (!supported) return null;
  }
  return (
    inactivityLock: idle != null && idle < 9999
        ? Duration(seconds: idle)
        : null,
  );
}
