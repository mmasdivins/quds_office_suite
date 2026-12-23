import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../crispoffice_device_policy.dart';
import 'contract.dart';

/// Most items one lookup fetches.
const docZoteroMaxItems = 50;

const _maxResponse = 8 * 1024 * 1024;
final _key = RegExp(r'^[A-Z0-9]{8}$');

/// Where items are looked up: the Zotero app on this computer (Zotero 7,
/// with "Allow other applications on this computer to communicate with
/// Zotero" on) or a zotero.org library (`users/ID` or `groups/ID`, with an
/// API key in `ZOTERO_API_KEY` for private libraries).
final class ZoteroSource {
  ZoteroSource._(this.base, this.library, {this.apiKey});

  /// The Zotero app on this computer.
  factory ZoteroSource.local({int port = 23119}) =>
      ZoteroSource._(Uri.parse('http://127.0.0.1:$port/api/users/0'), null);

  /// A zotero.org library: `users/123` or `groups/456`.
  factory ZoteroSource.web(String library, {String? apiKey, Uri? server}) {
    if (!RegExp(r'^(users|groups)/[0-9]{1,12}$').hasMatch(library)) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'The library must be users/ID or groups/ID.',
      );
    }
    final root = server ?? Uri.parse('https://api.zotero.org');
    return ZoteroSource._(
      root.replace(path: '${root.path}/$library'.replaceAll('//', '/')),
      library,
      apiKey: apiKey,
    );
  }

  /// Parses `local`, `local:PORT`, `users/ID` or `groups/ID`.
  factory ZoteroSource.parse(String value, {String? apiKey}) {
    if (value == 'local') return ZoteroSource.local();
    final local = RegExp(r'^local:([0-9]{2,5})$').firstMatch(value);
    if (local != null) {
      return ZoteroSource.local(port: int.parse(local.group(1)!));
    }
    return ZoteroSource.web(value, apiKey: apiKey);
  }

  final Uri base;
  final String? library;
  final String? apiKey;
}

/// Looks up Zotero items by key and renders them with a CSL [style]. The
/// result holds `citation` arguments for `docx.citationInsert`
/// (`{"items": [...], "text": "..."}`), and the rendered `bibliography`
/// text for `docx.bibliographyInsert` / `bibliographyUpdate`.
///
/// Zotero renders each item; a citation of several items joins them the way
/// author-date ("(A, 2020; B, 2021)") and numeric ("[1], [2]" → "[1, 2]")
/// styles do. Zotero's Refresh in Word re-renders the field exactly.
Future<DocOutcome> docZoteroLookup(
  ZoteroSource source,
  List<String> keys, {
  String style = 'apa',
  String locale = 'en-US',
  String? locator,
  String? label,
  Duration timeout = const Duration(seconds: 20),
}) async {
  if (crispOfficeAiAndMcpRestricted) {
    throw const DocException(
      DocErrorCode.permissionDenied,
      'Zotero network lookup is disabled by your device administrator.',
    );
  }
  final unique = <String>{
    for (final key in keys.map((k) => k.trim().toUpperCase()))
      if (key.isNotEmpty) key,
  }.toList();
  if (unique.isEmpty || unique.length > docZoteroMaxItems) {
    throw const DocException(
      DocErrorCode.invalidArgument,
      'Give 1–$docZoteroMaxItems Zotero item keys.',
    );
  }
  final bad = unique.where((k) => !_key.hasMatch(k)).toList();
  if (bad.isNotEmpty) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'Zotero item keys are 8 letters or digits.',
      detail: {'keys': bad},
    );
  }
  if (!RegExp(r'^[A-Za-z0-9._/-]{1,200}$').hasMatch(style) ||
      !RegExp(r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$').hasMatch(locale)) {
    throw const DocException(
      DocErrorCode.invalidArgument,
      'The style must be a CSL style id or URL path; the locale like en-US.',
    );
  }
  final query = {'itemKey': unique.join(','), 'style': style, 'locale': locale};
  final items = await _get(source, {
    ...query,
    'format': 'json',
    'include': 'csljson,citation',
  }, timeout);
  final decoded = jsonDecode(items);
  if (decoded is! List) {
    throw const DocException(
      DocErrorCode.corrupt,
      'Zotero sent an unexpected answer.',
    );
  }
  final byKey = {
    for (final item in decoded.whereType<Map<String, Object?>>())
      '${item['key']}': item,
  };
  final missing = unique.where((k) => !byKey.containsKey(k)).toList();
  if (missing.isNotEmpty) {
    throw DocException(
      DocErrorCode.notFound,
      'These items are not in the library.',
      detail: {'keys': missing},
    );
  }
  final bibliography = _bibliographyText(
    await _get(source, {...query, 'format': 'bib'}, timeout),
  );
  final citations = <String>[];
  final citationItems = <Map<String, Object?>>[];
  for (final (i, key) in unique.indexed) {
    final item = byKey[key]!;
    final csl = item['csljson'];
    if (csl is! Map) {
      throw const DocException(
        DocErrorCode.corrupt,
        'Zotero sent an item without CSL data.',
      );
    }
    citations.add(_text('${item['citation'] ?? ''}'));
    citationItems.add({
      'uris': [_uri(source, item, key)],
      'itemData': csl,
      if (i == 0 && locator != null) 'locator': locator,
      if (i == 0 && label != null) 'label': label,
    });
  }
  var text = _join(citations);
  if (locator != null && unique.length == 1) {
    text = _withLocator(text, locator);
  }
  return DocOutcome({
    'citation': {'items': citationItems, 'text': text},
    'bibliography': bibliography,
    'style': style,
  });
}

Future<String> _get(
  ZoteroSource source,
  Map<String, String> query,
  Duration timeout,
) async {
  final uri = source.base.replace(
    path: '${source.base.path}/items',
    queryParameters: query,
  );
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers
      ..set('Zotero-API-Version', '3')
      ..set(HttpHeaders.acceptHeader, 'application/json, text/html');
    if (source.apiKey != null) {
      request.headers.set('Zotero-API-Key', source.apiKey!);
    }
    final response = await request.close().timeout(timeout);
    final body = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      body.addAll(chunk);
      if (body.length > _maxResponse) {
        throw const DocException(
          DocErrorCode.tooLarge,
          'Zotero sent too much data.',
        );
      }
    }
    final text = utf8.decode(body, allowMalformed: true);
    if (response.statusCode == 403 || response.statusCode == 401) {
      throw const DocException(
        DocErrorCode.permissionDenied,
        'Zotero refused access: set ZOTERO_API_KEY for a private library, '
        'or allow local access in Zotero\'s settings.',
      );
    }
    if (response.statusCode != 200) {
      throw DocException(
        DocErrorCode.unavailable,
        'Zotero answered ${response.statusCode}.',
      );
    }
    return text;
  } on SocketException {
    throw DocException(
      DocErrorCode.unavailable,
      source.library == null
          ? 'Zotero is not running on this computer, or its local API is off '
                '(Settings → Advanced → allow other applications).'
          : 'zotero.org cannot be reached.',
    );
  } on TimeoutException {
    throw const DocException(DocErrorCode.unavailable, 'Zotero timed out.');
  } finally {
    client.close(force: true);
  }
}

String _uri(ZoteroSource source, Map<String, Object?> item, String key) {
  final canonical = RegExp(
    r'^https?://(?:www\.)?zotero\.org/((?:users/[1-9][0-9]*|groups/[1-9][0-9]*|users/local/[A-Za-z0-9]{8})/items/([A-Z0-9]{8}))$',
  );
  // Zotero sets the CSL id to the item's canonical address, including the
  // local user key of an unsynced library.
  final csl = item['csljson'];
  final id = csl is Map ? '${csl['id'] ?? ''}' : '';
  final match = canonical.firstMatch(id);
  if (match != null && match.group(2) == key) {
    return 'http://zotero.org/${match.group(1)}';
  }
  final library = item['library'];
  if (library is Map && library['id'] is int && (library['id'] as int) > 0) {
    final kind = library['type'] == 'group' ? 'groups' : 'users';
    return 'http://zotero.org/$kind/${library['id']}/items/$key';
  }
  if (source.library != null) {
    return 'http://zotero.org/${source.library}/items/$key';
  }
  throw DocException(
    DocErrorCode.corrupt,
    'Zotero did not tell the address of item $key, so Zotero could not '
    'refresh the citation later. Update Zotero, or name the library '
    '(--library users/ID).',
  );
}

/// Plain text of Zotero's rendered HTML.
String _text(String html) {
  final text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#38;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(
        RegExp(r'&#(x?)([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(
          int.parse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16),
        ),
      );
  return text.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
}

String _bibliographyText(String html) {
  final entries = RegExp(
    r'<div class="csl-entry"[^>]*>([\s\S]*?)</div>\s*(?=<div class="csl-entry"|</div>\s*$|$)',
  ).allMatches(html).map((m) => _text(m[1]!)).where((e) => e.isNotEmpty);
  return entries.isEmpty ? _text(html) : entries.join('\n');
}

/// Joins single-item citations the way the style's delimiters suggest.
String _join(List<String> citations) {
  if (citations.length == 1) return citations.single;
  bool wrapped(String open, String close) =>
      citations.every((c) => c.startsWith(open) && c.endsWith(close));
  String inner(String c) => c.substring(1, c.length - 1);
  if (wrapped('(', ')')) return '(${citations.map(inner).join('; ')})';
  if (wrapped('[', ']')) return '[${citations.map(inner).join(', ')}]';
  return citations.join('; ');
}

String _withLocator(String text, String locator) {
  if (text.endsWith(')') || text.endsWith(']')) {
    return '${text.substring(0, text.length - 1)}, $locator'
        '${text.substring(text.length - 1)}';
  }
  return '$text, $locator';
}
