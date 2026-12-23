import 'dart:convert';

import 'package:xml/xml.dart';

/// Protocol discovered via Autoconfig, Autodiscover, or DNS SRV hints.
enum MailDiscoveredProtocol {
  imap,
  smtp,
  pop3,
  ews,
  activeSync,
  caldav,
  carddav,
  jmap,
}

/// Source that suggested a [MailDiscoveredEndpoint].
enum MailDiscoverySource { autoconfigXml, autodiscoverV2, dnsSrv }

/// TLS negotiation mode advertised by a discovered endpoint.
enum MailDiscoveredTlsMode { implicitTls, startTls, https }

/// One candidate mail/calendar/contacts endpoint discovered for an email
/// address. Callers must always display discovered endpoints for explicit user
/// confirmation before sending credentials to them.
final class MailDiscoveredEndpoint {
  const MailDiscoveredEndpoint({
    required this.protocol,
    required this.host,
    required this.port,
    required this.tlsMode,
    required this.source,
    this.url,
    this.username,
  });

  final MailDiscoveredProtocol protocol;
  final String host;
  final int port;
  final MailDiscoveredTlsMode tlsMode;
  final MailDiscoverySource source;

  /// Full HTTPS endpoint URL for HTTP-based protocols (EWS, ActiveSync,
  /// CalDAV, CardDAV, JMAP).
  final Uri? url;

  /// Suggested username (with `%EMAILADDRESS%` / `%EMAILLOCALPART%` expanded).
  final String? username;
}

/// Aggregated discovery result for an email address.
final class MailDiscoveryResult {
  MailDiscoveryResult({
    required this.emailAddress,
    required this.domain,
    this.displayName,
    required List<MailDiscoveredEndpoint> endpoints,
    required Set<MailDiscoverySource> sourcesConsulted,
  }) : endpoints = List.unmodifiable(endpoints),
       sourcesConsulted = Set.unmodifiable(sourcesConsulted);

  final String emailAddress;
  final String domain;
  final String? displayName;
  final List<MailDiscoveredEndpoint> endpoints;
  final Set<MailDiscoverySource> sourcesConsulted;

  /// Discovery hints are never silently trusted with credentials.
  bool get requiresUserConfirmation => true;
}

/// Validates an email address for account discovery and returns its normalized
/// `(localPart, domain)` pair, or `null` if invalid.
({String localPart, String domain})? parseDiscoveryEmail(String emailAddress) {
  final trimmed = emailAddress.trim();
  if (trimmed.length > 320 || trimmed.contains(RegExp(r'[\x00-\x20\x7f]'))) {
    return null;
  }
  final at = trimmed.indexOf('@');
  if (at <= 0 || at != trimmed.lastIndexOf('@') || at >= trimmed.length - 1) {
    return null;
  }
  final local = trimmed.substring(0, at);
  final domain = trimmed.substring(at + 1).toLowerCase();
  if (!RegExp(
    r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$',
  ).hasMatch(domain)) {
    return null;
  }
  return (localPart: local, domain: domain);
}

String? _expandTemplate(
  String? template,
  String email,
  String local,
  String domain,
) {
  if (template == null) return null;
  final t = template.trim();
  if (t.isEmpty) return null;
  return t
      .replaceAll('%EMAILADDRESS%', email)
      .replaceAll('%EMAILLOCALPART%', local)
      .replaceAll('%EMAILDOMAIN%', domain);
}

bool _validHost(String host) =>
    host.isNotEmpty &&
    host.length <= 253 &&
    RegExp(
      r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$',
    ).hasMatch(host);

/// Parses a Mozilla / Thunderbird Autoconfig v1.1 XML document into discovered
/// TLS-only endpoints. Plaintext (`socketType == plain`) entries are ignored.
({String? displayName, List<MailDiscoveredEndpoint> endpoints})
parseThunderbirdAutoconfigXml(String xml, {required String emailAddress}) {
  final parts = parseDiscoveryEmail(emailAddress);
  if (parts == null) {
    return (displayName: null, endpoints: const []);
  }
  final doc = XmlDocument.parse(xml);
  final provider = doc.findAllElements('emailProvider').firstOrNull;
  if (provider == null) {
    return (displayName: null, endpoints: const []);
  }
  final displayName = provider
      .findElements('displayName')
      .firstOrNull
      ?.innerText
      .trim();

  final endpoints = <MailDiscoveredEndpoint>[];
  void parseServer(XmlElement el, {required bool outgoing}) {
    final type = (el.getAttribute('type') ?? '').toLowerCase();
    final protocol = switch (type) {
      'imap' when !outgoing => MailDiscoveredProtocol.imap,
      'pop3' when !outgoing => MailDiscoveredProtocol.pop3,
      'smtp' when outgoing => MailDiscoveredProtocol.smtp,
      'exchange' => MailDiscoveredProtocol.ews,
      _ => null,
    };
    if (protocol == null) return;

    final host = el.findElements('hostname').firstOrNull?.innerText.trim();
    final portText = el.findElements('port').firstOrNull?.innerText.trim();
    final socketType =
        (el.findElements('socketType').firstOrNull?.innerText.trim() ?? '')
            .toUpperCase();
    final port = int.tryParse(portText ?? '');
    if (host == null ||
        !_validHost(host) ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return;
    }
    final tlsMode = switch (socketType) {
      'SSL' || 'TLS' =>
        protocol == MailDiscoveredProtocol.ews
            ? MailDiscoveredTlsMode.https
            : MailDiscoveredTlsMode.implicitTls,
      'STARTTLS' => MailDiscoveredTlsMode.startTls,
      _ => null,
    };
    if (tlsMode == null) return; // Refuse plaintext entries.

    final username = _expandTemplate(
      el.findElements('username').firstOrNull?.innerText,
      emailAddress.trim(),
      parts.localPart,
      parts.domain,
    );
    final ewsUrl = el.findElements('ewsURL').firstOrNull?.innerText.trim();
    Uri? url;
    if (ewsUrl != null && ewsUrl.isNotEmpty) {
      final candidate = Uri.tryParse(ewsUrl);
      if (candidate != null &&
          candidate.scheme == 'https' &&
          candidate.userInfo.isEmpty &&
          !candidate.hasFragment &&
          _validHost(candidate.host)) {
        url = candidate;
      }
    }
    endpoints.add(
      MailDiscoveredEndpoint(
        protocol: protocol,
        host: host.toLowerCase(),
        port: port,
        tlsMode: tlsMode,
        source: MailDiscoverySource.autoconfigXml,
        url: url,
        username: username,
      ),
    );
  }

  for (final el in provider.findElements('incomingServer')) {
    parseServer(el, outgoing: false);
  }
  for (final el in provider.findElements('outgoingServer')) {
    parseServer(el, outgoing: true);
  }
  return (
    displayName: displayName == null || displayName.isEmpty
        ? null
        : displayName,
    endpoints: List.unmodifiable(endpoints),
  );
}

/// Parses an Exchange Autodiscover v2 JSON payload (`{"Protocol":..., "Url":...}`).
/// Only verified HTTPS URLs without embedded credentials or fragments are accepted.
MailDiscoveredEndpoint? parseAutodiscoverV2Json(
  String jsonBody, {
  required MailDiscoveredProtocol protocol,
  required String emailAddress,
}) {
  final decoded = jsonDecode(jsonBody);
  if (decoded is! Map<String, Object?>) return null;
  final rawUrl = decoded['Url'] ?? decoded['url'];
  if (rawUrl is! String || rawUrl.trim().isEmpty || rawUrl.length > 2048) {
    return null;
  }
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      !_validHost(uri.host)) {
    return null;
  }
  return MailDiscoveredEndpoint(
    protocol: protocol,
    host: uri.host.toLowerCase(),
    port: uri.hasPort ? uri.port : 443,
    tlsMode: MailDiscoveredTlsMode.https,
    source: MailDiscoverySource.autodiscoverV2,
    url: uri,
    username: emailAddress.trim(),
  );
}

/// Converts a single RFC 6186 / RFC 6764 DNS SRV record (`target`, `port`) for
/// [service] (e.g. `_imaps._tcp`, `_submissions._tcp`, `_caldavs._tcp`,
/// `_carddavs._tcp`, `_jmap._tcp`) into a [MailDiscoveredEndpoint].
MailDiscoveredEndpoint? parseSrvRecordHint({
  required String service,
  required String target,
  required int port,
  required String emailAddress,
}) {
  final cleanTarget = target.endsWith('.')
      ? target.substring(0, target.length - 1).trim().toLowerCase()
      : target.trim().toLowerCase();
  if (cleanTarget.isEmpty ||
      cleanTarget == '.' ||
      !_validHost(cleanTarget) ||
      port < 1 ||
      port > 65535) {
    return null;
  }
  final mapped = switch (service.toLowerCase()) {
    '_imaps._tcp' => (
      MailDiscoveredProtocol.imap,
      MailDiscoveredTlsMode.implicitTls,
      null,
    ),
    '_submissions._tcp' => (
      MailDiscoveredProtocol.smtp,
      MailDiscoveredTlsMode.implicitTls,
      null,
    ),
    '_caldavs._tcp' => (
      MailDiscoveredProtocol.caldav,
      MailDiscoveredTlsMode.https,
      Uri(
        scheme: 'https',
        host: cleanTarget,
        port: port,
        path: '/.well-known/caldav',
      ),
    ),
    '_carddavs._tcp' => (
      MailDiscoveredProtocol.carddav,
      MailDiscoveredTlsMode.https,
      Uri(
        scheme: 'https',
        host: cleanTarget,
        port: port,
        path: '/.well-known/carddav',
      ),
    ),
    '_jmap._tcp' => (
      MailDiscoveredProtocol.jmap,
      MailDiscoveredTlsMode.https,
      Uri(
        scheme: 'https',
        host: cleanTarget,
        port: port,
        path: '/.well-known/jmap',
      ),
    ),
    _ => null,
  };
  if (mapped == null) return null;
  return MailDiscoveredEndpoint(
    protocol: mapped.$1,
    host: cleanTarget,
    port: port,
    tlsMode: mapped.$2,
    source: MailDiscoverySource.dnsSrv,
    url: mapped.$3,
    username: emailAddress.trim(),
  );
}
