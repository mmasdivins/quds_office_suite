import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';

import '../configuration.dart';

/// HTTPS-only mail/calendar/contacts server discovery (Thunderbird Autoconfig
/// XML, Exchange Autodiscover v2 JSON, and optional RFC 6186/6764 DNS SRV).
///
/// Discovery **never** transmits passwords or `Authorization` headers, refuses
/// HTTP downgrades, bounds response sizes, and returns candidate endpoints that
/// require explicit user confirmation before any credential is sent.
Future<MailResult<MailDiscoveryResult>> discoverMailServer({
  required String emailAddress,
  Duration timeout = const Duration(seconds: 10),
  bool queryAutoconfig = true,
  bool queryAutodiscover = true,
  bool includeOutlookAutodiscover = true,
  bool querySrv = false,
}) async {
  final parts = parseDiscoveryEmail(emailAddress);
  if (parts == null ||
      timeout <= Duration.zero ||
      timeout > const Duration(seconds: 60)) {
    return const MailFailure(MailProblem(MailProblemCode.invalidInput));
  }
  final domain = parts.domain;
  final encodedEmail = Uri.encodeQueryComponent(emailAddress.trim());
  final encodedPathEmail = Uri.encodeComponent(emailAddress.trim());

  final endpoints = <MailDiscoveredEndpoint>[];
  final sources = <MailDiscoverySource>{};
  String? displayName;

  final client = HttpClient()
    ..connectionTimeout = timeout
    ..idleTimeout = timeout;

  try {
    if (queryAutoconfig) {
      sources.add(MailDiscoverySource.autoconfigXml);
      final candidates = [
        Uri.parse(
          'https://autoconfig.$domain/mail/config-v1.1.xml?emailaddress=$encodedEmail',
        ),
        Uri.parse(
          'https://$domain/.well-known/autoconfig/mail/config-v1.1.xml',
        ),
      ];
      for (final uri in candidates) {
        final body = await _fetchHttps(client, uri, timeout: timeout);
        if (body == null) continue;
        try {
          final parsed = parseThunderbirdAutoconfigXml(
            body,
            emailAddress: emailAddress,
          );
          if (parsed.endpoints.isNotEmpty) {
            displayName ??= parsed.displayName;
            endpoints.addAll(parsed.endpoints);
            break;
          }
        } on Object {
          // Ignore malformed provider XML and continue to next candidate.
        }
      }
    }

    if (queryAutodiscover) {
      sources.add(MailDiscoverySource.autodiscoverV2);
      final hosts = [
        'autodiscover.$domain',
        if (includeOutlookAutodiscover) 'autodiscover-s.outlook.com',
      ];
      for (final proto in const [
        (name: 'ActiveSync', kind: MailDiscoveredProtocol.activeSync),
        (name: 'EWS', kind: MailDiscoveredProtocol.ews),
      ]) {
        for (final host in hosts) {
          final uri = Uri.parse(
            'https://$host/autodiscover/autodiscover.json/v1.0/$encodedPathEmail?Protocol=${proto.name}',
          );
          final body = await _fetchHttps(client, uri, timeout: timeout);
          if (body == null) continue;
          try {
            final ep = parseAutodiscoverV2Json(
              body,
              protocol: proto.kind,
              emailAddress: emailAddress,
            );
            if (ep != null) {
              endpoints.add(ep);
              break;
            }
          } on Object {
            // Ignore malformed JSON.
          }
        }
      }
    }

    if (querySrv) {
      sources.add(MailDiscoverySource.dnsSrv);
      for (final service in const [
        '_imaps._tcp',
        '_submissions._tcp',
        '_caldavs._tcp',
        '_carddavs._tcp',
        '_jmap._tcp',
      ]) {
        final records = await _lookupSrv('$service.$domain', timeout: timeout);
        for (final rec in records) {
          final ep = parseSrvRecordHint(
            service: service,
            target: rec.target,
            port: rec.port,
            emailAddress: emailAddress,
          );
          if (ep != null) endpoints.add(ep);
        }
      }
    }
  } finally {
    client.close(force: true);
  }

  // Deduplicate identical (protocol, host, port, url) entries while preserving order.
  final unique = <MailDiscoveredEndpoint>[];
  final seen = <String>{};
  for (final ep in endpoints) {
    final key = '${ep.protocol.name}|${ep.host}|${ep.port}|${ep.url ?? ''}';
    if (seen.add(key)) unique.add(ep);
  }

  return MailSuccess(
    MailDiscoveryResult(
      emailAddress: emailAddress.trim(),
      domain: domain,
      displayName: displayName,
      endpoints: unique,
      sourcesConsulted: sources,
    ),
  );
}

const _maxDiscoveryBytes = 256 * 1024;

Future<String?> _fetchHttps(
  HttpClient client,
  Uri startUri, {
  required Duration timeout,
}) async {
  var current = startUri;
  try {
    for (var hop = 0; hop < 3; hop++) {
      if (current.scheme != 'https' || current.userInfo.isNotEmpty) {
        return null;
      }
      final req = await client.getUrl(current).timeout(timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'CrispOffice Discovery');
      req.headers.set(
        HttpHeaders.acceptHeader,
        'application/xml, application/json, text/xml;q=0.9',
      );
      final res = await req.close().timeout(timeout);
      if (const {301, 302, 307, 308}.contains(res.statusCode)) {
        await res.drain<void>().timeout(timeout);
        final loc = res.headers.value(HttpHeaders.locationHeader);
        if (loc == null || loc.isEmpty) return null;
        final next = current.resolve(loc);
        if (next.scheme != 'https' || next.userInfo.isNotEmpty) return null;
        current = next;
        continue;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        if (builder.length + chunk.length > _maxDiscoveryBytes) return null;
        builder.add(chunk);
      }
      if (res.statusCode != 200) return null;
      return utf8.decode(builder.takeBytes(), allowMalformed: true);
    }
  } on Object {
    return null;
  }
  return null;
}

Future<List<({String target, int port})>> _lookupSrv(
  String fqdn, {
  required Duration timeout,
}) async {
  if (!Platform.isMacOS && !Platform.isLinux) return const [];
  try {
    final result = await Process.run('dig', [
      '+short',
      '+time=3',
      '+tries=1',
      'SRV',
      fqdn,
    ]).timeout(timeout);
    if (result.exitCode != 0) return const [];
    final out = result.stdout is String ? result.stdout as String : '';
    final records = <({int priority, int weight, String target, int port})>[];
    for (final line in out.split('\n')) {
      final tokens = line.trim().split(RegExp(r'\s+'));
      if (tokens.length != 4) continue;
      final priority = int.tryParse(tokens[0]);
      final weight = int.tryParse(tokens[1]);
      final port = int.tryParse(tokens[2]);
      final target = tokens[3];
      if (priority == null || weight == null || port == null) continue;
      records.add((
        priority: priority,
        weight: weight,
        target: target,
        port: port,
      ));
    }
    records.sort((a, b) => a.priority.compareTo(b.priority));
    return [for (final r in records) (target: r.target, port: r.port)];
  } on Object {
    return const [];
  }
}
