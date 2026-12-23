import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// The Windows time zone ID of this device, which Exchange needs to keep an
/// all-day event on its civil dates. Null when it cannot be determined.
String? deviceEwsTimeZone() {
  try {
    if (Platform.isWindows) return _windowsZone();
    final configured = Platform.environment['TZ'];
    final name = configured != null && configured.isNotEmpty
        ? configured.replaceFirst(':', '')
        : Link('/etc/localtime').resolveSymbolicLinksSync();
    return ewsTimeZoneForIana(name);
  } on Object {
    return null;
  }
}

/// Accepts an IANA name or a path that ends in one.
String? ewsTimeZoneForIana(String name) {
  final parts = name.split('/');
  for (var start = 0; start < parts.length; start++) {
    final zone = _windowsZones[parts.sublist(start).join('/')];
    if (zone != null) return zone;
  }
  return null;
}

String? _windowsZone() {
  // DYNAMIC_TIME_ZONE_INFORMATION: TimeZoneKeyName is a WCHAR[128] at 172.
  const size = 432;
  const keyOffset = 172;
  const invalid = 0xffffffff;
  final read = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Uint32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)
      >('GetDynamicTimeZoneInformation');
  return using((arena) {
    final data = arena<Uint8>(size);
    data.asTypedList(size).fillRange(0, size, 0);
    if (read(data) == invalid) return null;
    final name = (data + keyOffset).cast<Utf16>().toDartString();
    return name.isEmpty ? null : name;
  });
}

/// Common zones from the Unicode CLDR windowsZones table.
const _windowsZones = {
  'UTC': 'UTC',
  'Etc/UTC': 'UTC',
  'Europe/Berlin': 'W. Europe Standard Time',
  'Europe/Busingen': 'W. Europe Standard Time',
  'Europe/Vienna': 'W. Europe Standard Time',
  'Europe/Zurich': 'W. Europe Standard Time',
  'Europe/Amsterdam': 'W. Europe Standard Time',
  'Europe/Luxembourg': 'W. Europe Standard Time',
  'Europe/Rome': 'W. Europe Standard Time',
  'Europe/Stockholm': 'W. Europe Standard Time',
  'Europe/Oslo': 'W. Europe Standard Time',
  'Europe/Paris': 'Romance Standard Time',
  'Europe/Brussels': 'Romance Standard Time',
  'Europe/Copenhagen': 'Romance Standard Time',
  'Europe/Madrid': 'Romance Standard Time',
  'Europe/Budapest': 'Central Europe Standard Time',
  'Europe/Prague': 'Central Europe Standard Time',
  'Europe/Belgrade': 'Central Europe Standard Time',
  'Europe/Ljubljana': 'Central Europe Standard Time',
  'Europe/Bratislava': 'Central Europe Standard Time',
  'Europe/Warsaw': 'Central European Standard Time',
  'Europe/Zagreb': 'Central European Standard Time',
  'Europe/Sarajevo': 'Central European Standard Time',
  'Europe/London': 'GMT Standard Time',
  'Europe/Dublin': 'GMT Standard Time',
  'Europe/Lisbon': 'GMT Standard Time',
  'Atlantic/Reykjavik': 'Greenwich Standard Time',
  'Europe/Helsinki': 'FLE Standard Time',
  'Europe/Kiev': 'FLE Standard Time',
  'Europe/Kyiv': 'FLE Standard Time',
  'Europe/Riga': 'FLE Standard Time',
  'Europe/Sofia': 'FLE Standard Time',
  'Europe/Tallinn': 'FLE Standard Time',
  'Europe/Vilnius': 'FLE Standard Time',
  'Europe/Athens': 'GTB Standard Time',
  'Europe/Bucharest': 'GTB Standard Time',
  'Europe/Istanbul': 'Turkey Standard Time',
  'Europe/Moscow': 'Russian Standard Time',
  'Asia/Jerusalem': 'Israel Standard Time',
  'Asia/Riyadh': 'Arab Standard Time',
  'Asia/Baghdad': 'Arabic Standard Time',
  'Asia/Amman': 'Jordan Standard Time',
  'Asia/Beirut': 'Middle East Standard Time',
  'Asia/Dubai': 'Arabian Standard Time',
  'Africa/Cairo': 'Egypt Standard Time',
  'Africa/Johannesburg': 'South Africa Standard Time',
  'Africa/Lagos': 'W. Central Africa Standard Time',
  'Africa/Nairobi': 'E. Africa Standard Time',
  'Asia/Kolkata': 'India Standard Time',
  'Asia/Calcutta': 'India Standard Time',
  'Asia/Bangkok': 'SE Asia Standard Time',
  'Asia/Shanghai': 'China Standard Time',
  'Asia/Singapore': 'Singapore Standard Time',
  'Asia/Tokyo': 'Tokyo Standard Time',
  'Asia/Seoul': 'Korea Standard Time',
  'Australia/Brisbane': 'E. Australia Standard Time',
  'Australia/Melbourne': 'AUS Eastern Standard Time',
  'Australia/Perth': 'W. Australia Standard Time',
  'Australia/Sydney': 'AUS Eastern Standard Time',
  'Pacific/Auckland': 'New Zealand Standard Time',
  'America/New_York': 'Eastern Standard Time',
  'America/Toronto': 'Eastern Standard Time',
  'America/Chicago': 'Central Standard Time',
  'America/Denver': 'Mountain Standard Time',
  'America/Phoenix': 'US Mountain Standard Time',
  'America/Los_Angeles': 'Pacific Standard Time',
  'America/Vancouver': 'Pacific Standard Time',
  'America/Anchorage': 'Alaskan Standard Time',
  'Pacific/Honolulu': 'Hawaiian Standard Time',
  'America/Halifax': 'Atlantic Standard Time',
  'America/Sao_Paulo': 'E. South America Standard Time',
  'America/Argentina/Buenos_Aires': 'Argentina Standard Time',
  'America/Bogota': 'SA Pacific Standard Time',
  'America/Mexico_City': 'Central Standard Time (Mexico)',
};
