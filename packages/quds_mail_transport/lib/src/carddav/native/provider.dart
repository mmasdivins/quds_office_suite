import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:xml/xml.dart';

import '../../ews/contacts.dart';
import '../configuration.dart';
import '../vcard.dart';

const _davNs = 'DAV:';
const _cardNs = 'urn:ietf:params:xml:ns:carddav';

final class _CardDavError implements Exception {
  const _CardDavError(this.code, {this.mutationMayHaveOccurred = false});
  final MailProblemCode code;
  final bool mutationMayHaveOccurred;
}

/// Native RFC 6352 CardDAV client implementing [EwsContactProvider].
final class NativeCardDavContactProvider implements EwsContactProvider {
  NativeCardDavContactProvider({
    required this.configuration,
    required this.credentialStore,
    this.limits = const CardDavLimits(),
  }) {
    limits.validate();
  }

  final CardDavConfiguration configuration;
  final MailCredentialStore credentialStore;
  final CardDavLimits limits;

  List<Uri>? _addressbooks;
  final _rawCards = <String, String>{};
  final _uids = <String, String>{};
  final _cachedContacts = <String, EwsContact>{};

  @override
  MailAccountId get account => configuration.account;

  Future<MailResult<T>> _run<T>(
    MailOperationLease lease,
    Future<T> Function(HttpClient client, String authHeader) action,
  ) async {
    if (lease.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    try {
      lease.checkCurrent();
      final credRes = await credentialStore.load(configuration.credential);
      lease.checkCurrent();
      if (credRes case MailFailure(:final problem)) {
        return MailFailure(problem);
      }
      final record = (credRes as MailSuccess<MailCredentialRecord?>).value;
      if (record == null || record.reference != configuration.credential) {
        return const MailFailure(
          MailProblem(MailProblemCode.authenticationRequired),
        );
      }
      final bytes = record.opaqueData.bytes;
      if (bytes.isEmpty || bytes.length > limits.maxCredentialBytes) {
        return const MailFailure(MailProblem(MailProblemCode.invalidInput));
      }
      final secret = utf8.decode(bytes);
      if (secret.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        return const MailFailure(MailProblem(MailProblemCode.invalidInput));
      }
      final authHeader =
          'Basic ${base64.encode(utf8.encode('${configuration.username}:$secret'))}';
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionTimeout = limits.operationTimeout
        ..idleTimeout = limits.operationTimeout;
      final timer = Timer.periodic(limits.cancellationPollInterval, (_) {
        if (!lease.isCurrent) client.close(force: true);
      });
      final deadline = Timer(
        limits.operationTimeout,
        () => client.close(force: true),
      );
      try {
        final value = await action(
          client,
          authHeader,
        ).timeout(limits.operationTimeout);
        lease.checkCurrent();
        return MailSuccess(value);
      } finally {
        timer.cancel();
        deadline.cancel();
        client.close(force: true);
      }
    } on MailCancelled catch (error) {
      return MailFailure(
        MailProblem(
          error.reason == MailCancellationReason.user
              ? MailProblemCode.cancelled
              : MailProblemCode.staleOperation,
        ),
      );
    } on _CardDavError catch (e) {
      return MailFailure(
        MailProblem(e.code, mutationMayHaveOccurred: e.mutationMayHaveOccurred),
      );
    } on TimeoutException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on IOException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on Object {
      return const MailFailure(MailProblem(MailProblemCode.providerFailure));
    }
  }

  bool _sameOrigin(Uri candidate) =>
      candidate.scheme == 'https' &&
      candidate.host.toLowerCase() ==
          configuration.endpoint.host.toLowerCase() &&
      candidate.port == configuration.endpoint.port;

  Uri _resolveHref(Uri base, String href) {
    final resolved = base.resolve(href.trim());
    if (!_sameOrigin(resolved)) {
      throw const _CardDavError(MailProblemCode.providerFailure);
    }
    return resolved;
  }

  Future<({int status, String body, HttpHeaders headers, Uri finalUri})> _send(
    HttpClient client,
    String authHeader,
    String method,
    Uri uri, {
    String? body,
    Map<String, String> headers = const {},
    bool allowRedirect = false,
    bool mutation = false,
  }) async {
    var current = uri;
    for (var hop = 0; ; hop++) {
      if (!_sameOrigin(current)) {
        throw const _CardDavError(MailProblemCode.providerFailure);
      }
      final request = await client.openUrl(method, current);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, authHeader);
      request.headers.set(HttpHeaders.userAgentHeader, 'CrispOffice CardDAV');
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (body != null) {
        final payload = utf8.encode(body);
        request.contentLength = payload.length;
        request.add(payload);
      }
      final response = await request.close();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (builder.length + chunk.length > limits.maxResponseBytes) {
          throw _CardDavError(
            MailProblemCode.quotaExceeded,
            mutationMayHaveOccurred: mutation,
          );
        }
        builder.add(chunk);
      }
      final code = response.statusCode;
      if (allowRedirect &&
          const {301, 302, 307, 308}.contains(code) &&
          hop < 3) {
        final loc = response.headers.value(HttpHeaders.locationHeader);
        if (loc != null && loc.isNotEmpty) {
          current = _resolveHref(current, loc);
          continue;
        }
      }
      if (code == 401) {
        throw _CardDavError(
          MailProblemCode.authenticationRequired,
          mutationMayHaveOccurred: mutation,
        );
      }
      if (code == 403) {
        throw _CardDavError(
          MailProblemCode.permissionDenied,
          mutationMayHaveOccurred: mutation,
        );
      }
      if (code == 412 || code == 404 || code == 409) {
        throw _CardDavError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: mutation,
        );
      }
      final text = utf8.decode(builder.takeBytes(), allowMalformed: true);
      return (
        status: code,
        body: text,
        headers: response.headers,
        finalUri: current,
      );
    }
  }

  Future<List<Uri>> _discoverAddressbooks(
    HttpClient client,
    String authHeader,
  ) async {
    final cached = _addressbooks;
    if (cached != null && cached.isNotEmpty) return cached;

    final start =
        configuration.endpoint.path.isEmpty ||
            configuration.endpoint.path == '/'
        ? configuration.endpoint.replace(path: '/.well-known/carddav')
        : configuration.endpoint;

    // Step 1: PROPFIND Depth:0 on start URL to check if it is already an
    // addressbook or yields current-user-principal / addressbook-home-set.
    const rootPropfind =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
        '<d:prop>'
        '<d:resourcetype/>'
        '<d:current-user-principal/>'
        '<c:addressbook-home-set/>'
        '</d:prop></d:propfind>';
    ({int status, String body, HttpHeaders headers, Uri finalUri})? rootRes;
    try {
      rootRes = await _send(
        client,
        authHeader,
        'PROPFIND',
        start,
        body: rootPropfind,
        headers: const {
          'Depth': '0',
          'Content-Type': 'application/xml; charset=utf-8',
        },
        allowRedirect: true,
      );
    } on _CardDavError catch (e) {
      if (e.code != MailProblemCode.conflict ||
          start == configuration.endpoint) {
        rethrow;
      }
    }
    if ((rootRes == null || rootRes.status != 207) &&
        start != configuration.endpoint) {
      rootRes = await _send(
        client,
        authHeader,
        'PROPFIND',
        configuration.endpoint,
        body: rootPropfind,
        headers: const {
          'Depth': '0',
          'Content-Type': 'application/xml; charset=utf-8',
        },
        allowRedirect: true,
      );
    }
    if (rootRes == null || rootRes.status != 207) {
      throw const _CardDavError(MailProblemCode.providerFailure);
    }

    final rootDoc = XmlDocument.parse(rootRes.body);
    if (_hasAddressbookResourceType(rootDoc)) {
      _addressbooks = [rootRes.finalUri];
      return _addressbooks!;
    }

    var homeUri = _firstHrefIn(
      rootDoc,
      rootRes.finalUri,
      'addressbook-home-set',
      _cardNs,
    );

    if (homeUri == null) {
      final principalUri = _firstHrefIn(
        rootDoc,
        rootRes.finalUri,
        'current-user-principal',
        _davNs,
      );
      if (principalUri != null) {
        const principalPropfind =
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
            '<d:prop><c:addressbook-home-set/></d:prop></d:propfind>';
        final pRes = await _send(
          client,
          authHeader,
          'PROPFIND',
          principalUri,
          body: principalPropfind,
          headers: const {
            'Depth': '0',
            'Content-Type': 'application/xml; charset=utf-8',
          },
          allowRedirect: true,
        );
        if (pRes.status == 207) {
          homeUri = _firstHrefIn(
            XmlDocument.parse(pRes.body),
            pRes.finalUri,
            'addressbook-home-set',
            _cardNs,
          );
        }
      }
    }

    final targetHome = homeUri ?? rootRes.finalUri;
    const listPropfind =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
        '<d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>';
    final listRes = await _send(
      client,
      authHeader,
      'PROPFIND',
      targetHome,
      body: listPropfind,
      headers: const {
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      allowRedirect: true,
    );
    if (listRes.status != 207) {
      throw const _CardDavError(MailProblemCode.providerFailure);
    }

    final listDoc = XmlDocument.parse(listRes.body);
    final books = <Uri>[];
    final seen = <String>{};
    for (final response in listDoc.findAllElements(
      'response',
      namespaceUri: _davNs,
    )) {
      if (!_hasAddressbookResourceType(response)) continue;
      final href = response
          .findElements('href', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      if (href == null || href.isEmpty) continue;
      final uri = _resolveHref(listRes.finalUri, href);
      if (seen.add(uri.toString())) books.add(uri);
    }
    if (books.isEmpty) {
      throw const _CardDavError(MailProblemCode.unavailable);
    }
    _addressbooks = List.unmodifiable(books);
    return _addressbooks!;
  }

  bool _hasAddressbookResourceType(XmlNode node) =>
      node.findAllElements('addressbook', namespaceUri: _cardNs).isNotEmpty;

  Uri? _firstHrefIn(
    XmlDocument doc,
    Uri base,
    String localName,
    String namespace,
  ) {
    for (final prop in doc.findAllElements(
      localName,
      namespaceUri: namespace,
    )) {
      final href = prop
          .findAllElements('href', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      if (href != null && href.isNotEmpty) {
        return _resolveHref(base, href);
      }
    }
    return null;
  }

  static const _multigetBatchSize = 50;

  /// Lists contact hrefs and ETags in [bookUri] via `PROPFIND Depth: 1`, then
  /// fetches missing or changed vCards in bounded `addressbook-multiget`
  /// batches (RFC 6352 §8.7). Falls back to `addressbook-query` when the server
  /// does not return child resources or rejects `addressbook-multiget`.
  Future<List<EwsContact>> _syncAddressbook(
    HttpClient client,
    String authHeader,
    Uri bookUri, {
    required int remainingBudget,
  }) async {
    if (remainingBudget <= 0) return const [];
    const etagPropfind =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:">'
        '<d:prop><d:getetag/><d:resourcetype/></d:prop>'
        '</d:propfind>';
    final propRes = await _send(
      client,
      authHeader,
      'PROPFIND',
      bookUri,
      body: etagPropfind,
      headers: const {
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
    );
    if (propRes.status != 207) {
      return _fetchAddressbookContacts(client, authHeader, bookUri);
    }

    final doc = XmlDocument.parse(propRes.body);
    final bookPath = bookUri.path.endsWith('/')
        ? bookUri.path
        : '${bookUri.path}/';
    final entries = <({String rawHref, Uri uri, String? etag})>[];
    for (final response in doc.findAllElements(
      'response',
      namespaceUri: _davNs,
    )) {
      if (response
          .findAllElements('collection', namespaceUri: _davNs)
          .isNotEmpty) {
        continue;
      }
      final href = response
          .findElements('href', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      if (href == null || href.isEmpty) continue;
      final uri = _resolveHref(bookUri, href);
      final normalized = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
      if (normalized == bookPath) continue;
      final etag = response
          .findAllElements('getetag', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      entries.add((
        rawHref: href,
        uri: uri,
        etag: etag == null || etag.isEmpty ? null : etag,
      ));
      if (entries.length >= remainingBudget) break;
    }
    if (entries.isEmpty) {
      return const [];
    }

    final results = <EwsContact>[];
    final toFetch = <String>[];
    for (final entry in entries) {
      final id = entry.uri.toString();
      final cached = _cachedContacts[id];
      if (cached != null &&
          entry.etag != null &&
          cached.revision == entry.etag) {
        results.add(cached);
      } else {
        toFetch.add(entry.rawHref);
      }
    }

    for (var i = 0; i < toFetch.length; i += _multigetBatchSize) {
      final end = (i + _multigetBatchSize).clamp(0, toFetch.length);
      final batch = toFetch.sublist(i, end);
      final hrefXml = batch
          .map((href) => '<d:href>${_xmlEscape(href)}</d:href>')
          .join();
      final multigetBody =
          '<?xml version="1.0" encoding="utf-8"?>'
          '<c:addressbook-multiget xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
          '<d:prop><d:getetag/><c:address-data/></d:prop>'
          '$hrefXml'
          '</c:addressbook-multiget>';
      final res = await _send(
        client,
        authHeader,
        'REPORT',
        bookUri,
        body: multigetBody,
        headers: const {
          'Depth': '1',
          'Content-Type': 'application/xml; charset=utf-8',
        },
      );
      if (res.status != 207) {
        return _fetchAddressbookContacts(client, authHeader, bookUri);
      }
      results.addAll(_parseMultiStatusContacts(res.body, bookUri));
    }
    return results;
  }

  Future<List<EwsContact>> _fetchAddressbookContacts(
    HttpClient client,
    String authHeader,
    Uri bookUri, {
    String? filterQuery,
  }) async {
    final filterXml = filterQuery == null || filterQuery.trim().isEmpty
        ? ''
        : () {
            final escaped = _xmlEscape(filterQuery.trim());
            return '<c:filter test="anyof">'
                '<c:prop-filter name="FN">'
                '<c:text-match collation="i;unicode-casemap" match-type="contains">$escaped</c:text-match>'
                '</c:prop-filter>'
                '<c:prop-filter name="EMAIL">'
                '<c:text-match collation="i;unicode-casemap" match-type="contains">$escaped</c:text-match>'
                '</c:prop-filter>'
                '<c:prop-filter name="ORG">'
                '<c:text-match collation="i;unicode-casemap" match-type="contains">$escaped</c:text-match>'
                '</c:prop-filter>'
                '</c:filter>';
          }();
    final reportBody =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<c:addressbook-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:carddav">'
        '<d:prop><d:getetag/><c:address-data/></d:prop>'
        '$filterXml'
        '</c:addressbook-query>';

    final res = await _send(
      client,
      authHeader,
      'REPORT',
      bookUri,
      body: reportBody,
      headers: const {
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
    );
    if (res.status != 207) {
      throw const _CardDavError(MailProblemCode.providerFailure);
    }
    return _parseMultiStatusContacts(res.body, bookUri);
  }

  List<EwsContact> _parseMultiStatusContacts(String xml, Uri baseUri) {
    final doc = XmlDocument.parse(xml);
    final contacts = <EwsContact>[];
    for (final response in doc.findAllElements(
      'response',
      namespaceUri: _davNs,
    )) {
      final href = response
          .findElements('href', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      final cardData = response
          .findAllElements('address-data', namespaceUri: _cardNs)
          .firstOrNull
          ?.innerText;
      if (href == null ||
          href.isEmpty ||
          cardData == null ||
          cardData.trim().isEmpty) {
        continue;
      }
      final uri = _resolveHref(baseUri, href);
      final etag = response
          .findAllElements('getetag', namespaceUri: _davNs)
          .firstOrNull
          ?.innerText
          .trim();
      final parsed = parseVCard(cardData);
      final id = uri.toString();
      _rawCards[id] = cardData;
      if (parsed.uid != null) _uids[id] = parsed.uid!;
      final contact = EwsContact(
        id: id,
        revision: etag == null || etag.isEmpty ? null : etag,
        fields: parsed.fields,
      );
      _cachedContacts[id] = contact;
      contacts.add(contact);
      if (contacts.length >= limits.maxContacts) break;
    }
    return contacts;
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) =>
      _run(lease, (client, authHeader) async {
        final books = await _discoverAddressbooks(client, authHeader);
        final all = <String, EwsContact>{};
        for (final book in books) {
          final remaining = limits.maxContacts - all.length;
          if (remaining <= 0) break;
          for (final c in await _syncAddressbook(
            client,
            authHeader,
            book,
            remainingBudget: remaining,
          )) {
            if (c.id != null) all[c.id!] = c;
            if (all.length >= limits.maxContacts) break;
          }
          if (all.length >= limits.maxContacts) break;
        }
        final sorted = all.values.toList()
          ..sort(
            (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
          );
        return List.unmodifiable(sorted);
      });

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed.length > 255) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _run(lease, (client, authHeader) async {
      final books = await _discoverAddressbooks(client, authHeader);
      final lower = trimmed.toLowerCase();
      final matches = <String, EwsContact>{};
      for (final book in books) {
        if (matches.length >= limits.maxContacts) break;
        try {
          for (final c in await _fetchAddressbookContacts(
            client,
            authHeader,
            book,
            filterQuery: trimmed,
          ).timeout(const Duration(seconds: 6))) {
            if (c.id != null) matches[c.id!] = c;
            if (matches.length >= limits.maxContacts) break;
          }
        } on Object catch (error) {
          if (error is _CardDavError &&
              (error.code == MailProblemCode.authenticationRequired ||
                  error.code == MailProblemCode.permissionDenied)) {
            rethrow;
          }
          // Some CardDAV servers reject or stall on text-match filters;
          // fall back to local matching over ETag-synced contacts.
          final all = await _syncAddressbook(
            client,
            authHeader,
            book,
            remainingBudget: limits.maxContacts - matches.length,
          );
          for (final c in all) {
            if (c.label.toLowerCase().contains(lower) ||
                c.emails.any((e) => e.toLowerCase().contains(lower)) ||
                (c[EwsContactField.company]?.toLowerCase().contains(lower) ??
                    false)) {
              if (c.id != null) matches[c.id!] = c;
              if (matches.length >= limits.maxContacts) break;
            }
          }
        }
      }
      final sorted = matches.values.toList()
        ..sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        );
      return List.unmodifiable(sorted);
    });
  }

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async {
    if (fields.values.every((v) => v.trim().isEmpty)) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _run(lease, (client, authHeader) async {
      final books = await _discoverAddressbooks(client, authHeader);
      final base = books.first;
      final basePath = base.path.endsWith('/') ? base.path : '${base.path}/';
      final uid = _newUid();
      final target = base.replace(path: '$basePath$uid.vcf');
      final vcard = serializeVCard(fields, uid: uid);
      final res = await _send(
        client,
        authHeader,
        'PUT',
        target,
        body: vcard,
        headers: const {
          'Content-Type': 'text/vcard; charset=utf-8',
          'If-None-Match': '*',
        },
        mutation: true,
      );
      if (res.status < 200 || res.status >= 300) {
        throw const _CardDavError(
          MailProblemCode.providerFailure,
          mutationMayHaveOccurred: true,
        );
      }
      final etag = res.headers.value(HttpHeaders.etagHeader)?.trim();
      final id = target.toString();
      _rawCards[id] = vcard;
      _uids[id] = uid;
      final created = EwsContact(id: id, revision: etag, fields: fields);
      _cachedContacts[id] = created;
      return created;
    });
  }

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async {
    final id = observed.id;
    if (id == null ||
        id.isEmpty ||
        fields.values.every((v) => v.trim().isEmpty)) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    final target = Uri.tryParse(id);
    if (target == null || !_sameOrigin(target)) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _run(lease, (client, authHeader) async {
      final existingRaw = _rawCards[id];
      final uid = _uids[id] ?? _newUid();
      final vcard = serializeVCard(fields, uid: uid, existingRaw: existingRaw);
      final headers = <String, String>{
        'Content-Type': 'text/vcard; charset=utf-8',
        if (observed.revision != null && observed.revision!.isNotEmpty)
          'If-Match': observed.revision!,
      };
      final res = await _send(
        client,
        authHeader,
        'PUT',
        target,
        body: vcard,
        headers: headers,
        mutation: true,
      );
      if (res.status < 200 || res.status >= 300) {
        throw const _CardDavError(
          MailProblemCode.providerFailure,
          mutationMayHaveOccurred: true,
        );
      }
      final etag = res.headers.value(HttpHeaders.etagHeader)?.trim();
      _rawCards[id] = vcard;
      _uids[id] = uid;
      final updated = EwsContact(id: id, revision: etag, fields: fields);
      _cachedContacts[id] = updated;
      return updated;
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async {
    final id = observed.id;
    if (id == null || id.isEmpty) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    final target = Uri.tryParse(id);
    if (target == null || !_sameOrigin(target)) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _run(lease, (client, authHeader) async {
      final headers = <String, String>{
        if (observed.revision != null && observed.revision!.isNotEmpty)
          'If-Match': observed.revision!,
      };
      final res = await _send(
        client,
        authHeader,
        'DELETE',
        target,
        headers: headers,
        mutation: true,
      );
      if (res.status < 200 || res.status >= 300) {
        throw const _CardDavError(
          MailProblemCode.providerFailure,
          mutationMayHaveOccurred: true,
        );
      }
      _rawCards.remove(id);
      _uids.remove(id);
      _cachedContacts.remove(id);
      return MailUnit.value;
    });
  }
}

String _xmlEscape(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _newUid() {
  final rng = Random.secure();
  final hex = List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
