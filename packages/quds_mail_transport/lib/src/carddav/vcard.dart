import 'dart:convert';

import '../ews/contacts.dart';

/// Parsed vCard representation retaining UID alongside editable contact fields.
typedef ParsedVCard = ({String? uid, Map<EwsContactField, String> fields});

/// Parses a vCard 3.0 or 4.0 document into [EwsContactField] entries.
ParsedVCard parseVCard(String raw) {
  final lines = _unfoldLines(raw);
  String? uid;
  final fields = <EwsContactField, String>{};
  final emails = <String>[];
  final fallbackPhones = <String>[];

  for (final line in lines) {
    final colon = _indexOfUnquotedColon(line);
    if (colon <= 0) continue;
    final left = line.substring(0, colon);
    var value = line.substring(colon + 1);

    final parts = left.split(';');
    var name = parts.first.trim().toUpperCase();
    final dot = name.indexOf('.');
    if (dot >= 0) name = name.substring(dot + 1);

    final types = <String>{};
    var quotedPrintable = false;
    for (var i = 1; i < parts.length; i++) {
      final param = parts[i].trim();
      final eq = param.indexOf('=');
      if (eq < 0) {
        types.add(param.toUpperCase());
      } else {
        final key = param.substring(0, eq).trim().toUpperCase();
        final rawVal = param
            .substring(eq + 1)
            .trim()
            .replaceAll('"', '')
            .toUpperCase();
        if (key == 'TYPE') {
          for (final t in rawVal.split(',')) {
            if (t.trim().isNotEmpty) types.add(t.trim());
          }
        } else if (key == 'ENCODING' && rawVal == 'QUOTED-PRINTABLE') {
          quotedPrintable = true;
        }
      }
    }

    if (quotedPrintable) {
      value = _decodeQuotedPrintable(value);
    }

    switch (name) {
      case 'UID':
        final v = _unescape(value).trim();
        if (v.isNotEmpty) uid = v;
      case 'FN':
        final v = _unescape(value).trim();
        if (v.isNotEmpty) fields[EwsContactField.displayName] = v;
      case 'N':
        final comps = _splitUnescaped(value, ';');
        final surname = comps.isNotEmpty ? _unescape(comps[0]).trim() : '';
        final given = comps.length > 1 ? _unescape(comps[1]).trim() : '';
        if (surname.isNotEmpty) fields[EwsContactField.surname] = surname;
        if (given.isNotEmpty) fields[EwsContactField.givenName] = given;
      case 'ORG':
        final comps = _splitUnescaped(value, ';');
        final org = comps.isNotEmpty ? _unescape(comps[0]).trim() : '';
        if (org.isNotEmpty) fields[EwsContactField.company] = org;
      case 'TITLE':
        final v = _unescape(value).trim();
        if (v.isNotEmpty) fields[EwsContactField.jobTitle] = v;
      case 'EMAIL':
        final v = _unescape(value).trim();
        if (v.isNotEmpty && !emails.contains(v)) emails.add(v);
      case 'TEL':
        var v = _unescape(value).trim();
        if (v.toLowerCase().startsWith('tel:')) v = v.substring(4).trim();
        if (v.isEmpty) break;
        if (types.contains('CELL') || types.contains('MOBILE')) {
          fields.putIfAbsent(EwsContactField.mobilePhone, () => v);
        } else if (types.contains('HOME')) {
          fields.putIfAbsent(EwsContactField.homePhone, () => v);
        } else if (types.contains('WORK')) {
          fields.putIfAbsent(EwsContactField.businessPhone, () => v);
        } else {
          fallbackPhones.add(v);
        }
    }
  }

  for (final phone in fallbackPhones) {
    if (!fields.containsKey(EwsContactField.businessPhone)) {
      fields[EwsContactField.businessPhone] = phone;
    } else if (!fields.containsKey(EwsContactField.mobilePhone)) {
      fields[EwsContactField.mobilePhone] = phone;
    } else if (!fields.containsKey(EwsContactField.homePhone)) {
      fields[EwsContactField.homePhone] = phone;
    }
  }
  if (emails.isNotEmpty) fields[EwsContactField.email1] = emails[0];
  if (emails.length > 1) fields[EwsContactField.email2] = emails[1];
  if (emails.length > 2) fields[EwsContactField.email3] = emails[2];

  if (!fields.containsKey(EwsContactField.fileAs) &&
      fields.containsKey(EwsContactField.displayName)) {
    fields[EwsContactField.fileAs] = fields[EwsContactField.displayName]!;
  }
  return (uid: uid, fields: fields);
}

/// Serializes [fields] to a RFC 6350 / vCard 3.0 payload. When [existingRaw]
/// is supplied, preserves non-managed properties (ADR, BDAY, PHOTO, NOTE, X-*).
String serializeVCard(
  Map<EwsContactField, String> fields, {
  required String uid,
  String? existingRaw,
}) {
  const managed = {
    'BEGIN',
    'END',
    'VERSION',
    'PRODID',
    'UID',
    'FN',
    'N',
    'ORG',
    'TITLE',
    'EMAIL',
    'TEL',
  };
  final preserved = <String>[];
  var version = '3.0';
  if (existingRaw != null && existingRaw.isNotEmpty) {
    for (final line in _unfoldLines(existingRaw)) {
      final colon = _indexOfUnquotedColon(line);
      if (colon <= 0) continue;
      var name = line.substring(0, colon).split(';').first.trim().toUpperCase();
      final dot = name.indexOf('.');
      if (dot >= 0) name = name.substring(dot + 1);
      if (name == 'VERSION') {
        final v = line.substring(colon + 1).trim();
        if (v == '3.0' || v == '4.0') version = v;
        continue;
      }
      if (!managed.contains(name)) preserved.add(line);
    }
  }

  final given = fields[EwsContactField.givenName]?.trim() ?? '';
  final surname = fields[EwsContactField.surname]?.trim() ?? '';
  final display =
      fields[EwsContactField.displayName]?.trim() ??
      fields[EwsContactField.fileAs]?.trim() ??
      [given, surname].where((s) => s.isNotEmpty).join(' ');
  final fn = display.isNotEmpty
      ? display
      : (fields[EwsContactField.company]?.trim() ??
            fields[EwsContactField.email1]?.trim() ??
            'Contact');

  final out = <String>[
    'BEGIN:VCARD',
    'VERSION:$version',
    'PRODID:-//CrispOffice//CardDAV//EN',
    'UID:${_escape(uid)}',
    'FN:${_escape(fn)}',
    'N:${_escape(surname)};${_escape(given)};;;',
  ];
  if (fields[EwsContactField.company]?.trim() case final org?
      when org.isNotEmpty) {
    out.add('ORG:${_escape(org)}');
  }
  if (fields[EwsContactField.jobTitle]?.trim() case final title?
      when title.isNotEmpty) {
    out.add('TITLE:${_escape(title)}');
  }
  for (final f in const [
    EwsContactField.email1,
    EwsContactField.email2,
    EwsContactField.email3,
  ]) {
    final email = fields[f]?.trim();
    if (email != null && email.isNotEmpty) {
      out.add('EMAIL;TYPE=INTERNET:${_escape(email)}');
    }
  }
  if (fields[EwsContactField.businessPhone]?.trim() case final tel?
      when tel.isNotEmpty) {
    out.add('TEL;TYPE=WORK,VOICE:${_escape(tel)}');
  }
  if (fields[EwsContactField.homePhone]?.trim() case final tel?
      when tel.isNotEmpty) {
    out.add('TEL;TYPE=HOME,VOICE:${_escape(tel)}');
  }
  if (fields[EwsContactField.mobilePhone]?.trim() case final tel?
      when tel.isNotEmpty) {
    out.add('TEL;TYPE=CELL,VOICE:${_escape(tel)}');
  }
  out.addAll(preserved);
  out.add('END:VCARD');
  return '${out.join('\r\n')}\r\n';
}

List<String> _unfoldLines(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final result = <String>[];
  for (final line in normalized.split('\n')) {
    if ((line.startsWith(' ') || line.startsWith('\t')) && result.isNotEmpty) {
      result[result.length - 1] += line.substring(1);
    } else if (line.isNotEmpty) {
      result.add(line);
    }
  }
  return result;
}

int _indexOfUnquotedColon(String line) {
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line.codeUnitAt(i);
    if (ch == 0x22) inQuotes = !inQuotes;
    if (ch == 0x3a && !inQuotes) return i;
  }
  return -1;
}

List<String> _splitUnescaped(String input, String sep) {
  final result = <String>[];
  final buf = StringBuffer();
  var escaped = false;
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (escaped) {
      buf.write('\\');
      buf.write(ch);
      escaped = false;
    } else if (ch == '\\') {
      escaped = true;
    } else if (ch == sep) {
      result.add(buf.toString());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  result.add(buf.toString());
  return result;
}

String _escape(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,');

String _unescape(String value) {
  final buf = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    if (value[i] == '\\' && i + 1 < value.length) {
      final next = value[++i];
      buf.write(next == 'n' || next == 'N' ? '\n' : next);
    } else {
      buf.write(value[i]);
    }
  }
  return buf.toString();
}

String _decodeQuotedPrintable(String input) {
  final bytes = <int>[];
  for (var i = 0; i < input.length; i++) {
    if (input[i] == '=' && i + 2 < input.length) {
      final hex = int.tryParse(input.substring(i + 1, i + 3), radix: 16);
      if (hex != null) {
        bytes.add(hex);
        i += 2;
        continue;
      }
    }
    bytes.addAll(utf8.encode(input[i]));
  }
  return utf8.decode(bytes, allowMalformed: true);
}
