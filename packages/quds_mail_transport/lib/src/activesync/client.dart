import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import '../ews/configuration.dart';
import 'policy.dart';
import 'wbxml.dart';

typedef EasFolder = ({String id, String name, int type});
typedef EasChange = ({String id, EasElement? data});
typedef EasPage = ({String key, bool more, List<EasChange> changes});
typedef EasPingFolder = ({String id, String itemClass});
typedef EasPingResult = ({
  int status,
  List<String> changedFolderIds,
  int? heartbeatSeconds,
  int? maxFolders,
});
typedef EasOofMessage = ({bool enabled, String body, bool html});
typedef EasOofSettings = ({
  int state,
  DateTime? startTime,
  DateTime? endTime,
  EasOofMessage? internal,
  EasOofMessage? externalKnown,
  EasOofMessage? externalUnknown,
});
typedef _EasEnrollment = ({String key, Duration? inactivityLock});

/// Reusable incremental SyncKey + item snapshot cache for one ActiveSync folder.
final class EasSnapshotCache {
  static const int _maxPersistedItems = 5000;
  static const int _maxPersistedBytes = 4 * 1024 * 1024;

  String? syncKey;
  int? filterType;
  final Map<String, EasElement> items = {};

  void clear() {
    syncKey = null;
    filterType = null;
    items.clear();
  }

  /// Serializes the SyncKey and WBXML-encoded items for optional disk caching.
  /// Returns `null` when empty or over the persistence size budget.
  String? encode() {
    final key = syncKey;
    if (key == null || key.isEmpty || items.length > _maxPersistedItems) {
      return null;
    }
    final encodedItems = <String, String>{};
    for (final entry in items.entries) {
      encodedItems[entry.key] = base64Encode(encodeEas(entry.value));
    }
    final payload = jsonEncode({
      'v': 1,
      'syncKey': key,
      'filterType': filterType,
      'items': encodedItems,
    });
    return payload.length <= _maxPersistedBytes ? payload : null;
  }

  /// Restores a previously serialized snapshot cache. Returns `false` if the
  /// stored payload is malformed or incompatible.
  bool hydrate(String raw, {int maxDepth = 64, int maxNodes = 100000}) {
    if (raw.isEmpty || raw.length > _maxPersistedBytes) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?> || decoded['v'] != 1) return false;
      final key = decoded['syncKey'];
      final filter = decoded['filterType'];
      final rawItems = decoded['items'];
      if (key is! String ||
          key.isEmpty ||
          (filter != null && filter is! int) ||
          rawItems is! Map<String, Object?> ||
          rawItems.length > _maxPersistedItems) {
        return false;
      }
      final parsed = <String, EasElement>{};
      for (final entry in rawItems.entries) {
        final b64 = entry.value;
        if (b64 is! String || b64.isEmpty) return false;
        parsed[entry.key] = decodeEas(
          base64Decode(b64),
          maxDepth: maxDepth,
          maxNodes: maxNodes,
        );
      }
      syncKey = key;
      filterType = filter as int?;
      items
        ..clear()
        ..addAll(parsed);
      return true;
    } on Object {
      return false;
    }
  }
}

final class EasException implements Exception {
  const EasException(
    this.code, {
    this.httpStatus,
    this.protocolStatus,
    this.requiredDeviceInactivityLock,
    this.mutationMayHaveOccurred = false,
  });
  final MailProblemCode code;
  final int? httpStatus;
  final int? protocolStatus;
  final Duration? requiredDeviceInactivityLock;
  final bool mutationMayHaveOccurred;
}

/// One verified HTTPS origin, with a separate non-spoofed ActiveSync device
/// identity. Requests do not follow redirects.
final class EasTransport {
  EasTransport(this.configuration, this.credentials, this.limits)
    : deviceId = sha256
          .convert(
            utf8.encode(
              jsonEncode([
                'CrispOffice ActiveSync',
                Platform.localHostname,
                Platform.environment['USERNAME'] ??
                    Platform.environment['USER'],
                configuration.endpoint.toString(),
                configuration.account.value,
              ]),
            ),
          )
          .toString()
          .substring(0, 32) {
    limits.validate();
    if (!configuration.usesActiveSync ||
        (configuration.authentication != MailEwsAuthentication.basic &&
            configuration.authentication != MailEwsAuthentication.bearer) ||
        (configuration.authentication == MailEwsAuthentication.basic &&
            configuration.domain.contains(':'))) {
      throw ArgumentError(
        'ActiveSync requires an explicit HTTPS endpoint with Basic or Bearer authentication.',
      );
    }
  }

  final MailEwsConfiguration configuration;
  final MailCredentialStore credentials;
  final MailEwsLimits limits;
  final String deviceId;
  static final _pending = <String, Future<void>>{};
  static final _policies = <String, _EasEnrollment>{};

  /// Clears in-memory provisioned PolicyKeys (e.g. on sign-out or tests).
  static void clearCachedPolicies() => _policies.clear();

  Future<T> run<T>(
    MailOperationLease lease,
    Future<T> Function(EasSession) read, {
    Duration? timeout,
    bool exclusive = true,
  }) async {
    final effectiveTimeout = timeout ?? limits.operationTimeout;
    if (lease.account != configuration.account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    lease.checkCurrent();
    Future<void>? previous;
    Completer<void>? finished;
    if (exclusive) {
      previous = _pending[deviceId];
      finished = Completer<void>();
      _pending[deviceId] = finished.future;
    }
    try {
      await previous;
      lease.checkCurrent();
      final result = await credentials.load(configuration.credential);
      lease.checkCurrent();
      if (result case MailFailure(:final problem)) {
        throw EasException(problem.code);
      }
      final record = (result as MailSuccess<MailCredentialRecord?>).value;
      if (record == null || record.reference != configuration.credential) {
        throw const EasException(MailProblemCode.authenticationRequired);
      }
      final bytes = record.opaqueData.bytes;
      if (bytes.isEmpty || bytes.length > limits.maxCredentialBytes) {
        throw const EasException(MailProblemCode.invalidInput);
      }
      final secret = utf8.decode(bytes);
      if (secret.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        throw const EasException(MailProblemCode.invalidInput);
      }
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionTimeout = limits.operationTimeout
        ..idleTimeout = effectiveTimeout;
      final timer = Timer.periodic(limits.cancellationPollInterval, (_) {
        if (!lease.isCurrent) client.close(force: true);
      });
      final deadline = Timer(effectiveTimeout, () => client.close(force: true));
      final session = EasSession(this, client, lease, secret);
      try {
        final value = await read(session).timeout(effectiveTimeout);
        lease.checkCurrent();
        return value;
      } on EasException catch (error) {
        if (session.mutationStarted && !error.mutationMayHaveOccurred) {
          throw EasException(
            error.code,
            httpStatus: error.httpStatus,
            protocolStatus: error.protocolStatus,
            requiredDeviceInactivityLock: error.requiredDeviceInactivityLock,
            mutationMayHaveOccurred: true,
          );
        }
        rethrow;
      } on IOException {
        lease.checkCurrent();
        throw EasException(
          MailProblemCode.unavailable,
          mutationMayHaveOccurred: session.mutationStarted,
        );
      } on TimeoutException {
        lease.checkCurrent();
        throw EasException(
          MailProblemCode.unavailable,
          mutationMayHaveOccurred: session.mutationStarted,
        );
      } finally {
        timer.cancel();
        deadline.cancel();
        client.close(force: true);
      }
    } finally {
      if (finished != null) {
        if (identical(_pending[deviceId], finished.future)) {
          _pending.remove(deviceId);
        }
        finished.complete();
      }
    }
  }
}

final class EasSession {
  EasSession(this.transport, this._client, this._lease, this._secret);

  final EasTransport transport;
  final HttpClient _client;
  final MailOperationLease _lease;
  final String _secret;
  Duration? _verifiedLock;
  bool _mutationStarted = false;
  bool get mutationStarted => _mutationStarted;
  MailEwsLimits get limits => transport.limits;

  static const policyType = 'MS-EAS-Provisioning-WBXML';

  Future<_EasEnrollment> _provision() async {
    final response = await _post(
      'Provision',
      EasElement(0xe05, [
        EasElement(0x1216, [
          EasElement(0x1208, [
            EasElement.value(0x1217, 'CrispOffice'),
            EasElement.value(0x121a, Platform.operatingSystem),
            EasElement.value(0x1220, 'CrispOffice ActiveSync'),
          ]),
        ]),
        EasElement(0xe06, [
          EasElement(0xe07, [EasElement.value(0xe08, policyType)]),
        ]),
      ]),
    );
    final policy = _readPolicy(response);
    if (policy.text(0xe0b) == '2') return (key: '0', inactivityLock: null);
    checkStatus(policy.text(0xe0b));
    final requirements = readEasPolicy(policy.child(0xe0a)?.child(0xe0d));
    if (requirements == null) {
      throw const EasException(
        MailProblemCode.permissionDenied,
        protocolStatus: 139,
      );
    }
    final temporaryKey = _validatedPolicyKey(policy.text(0xe09));
    await _verifyLock(requirements.inactivityLock);
    final accepted = _readPolicy(
      await _post(
        'Provision',
        EasElement(0xe05, [
          EasElement(0xe06, [
            EasElement(0xe07, [
              EasElement.value(0xe08, policyType),
              EasElement.value(0xe09, temporaryKey),
              EasElement.value(0xe0b, '1'),
            ]),
          ]),
        ]),
      ),
    );
    checkStatus(accepted.text(0xe0b));
    return (
      key: _validatedPolicyKey(accepted.text(0xe09)),
      inactivityLock: requirements.inactivityLock,
    );
  }

  Future<void> _verifyLock(Duration? timeout) async {
    if (timeout == null || timeout == _verifiedLock) return;
    final verify = transport.configuration.verifyActiveSyncInactivityLock;
    final compliant = verify != null && await verify(timeout);
    _lease.checkCurrent();
    if (!compliant) {
      throw EasException(
        MailProblemCode.permissionDenied,
        requiredDeviceInactivityLock: timeout,
      );
    }
    _verifiedLock = timeout;
  }

  static String _validatedPolicyKey(String? value) {
    final key = int.tryParse(value ?? '');
    if (key == null ||
        key <= 0 ||
        key > 0xffffffff ||
        key.toString() != value) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    return key.toString();
  }

  static EasElement _readPolicy(EasElement? response) {
    if (response?.child(0xe0c) != null || response?.child(0xe3b) != null) {
      throw const EasException(MailProblemCode.permissionDenied);
    }
    if (response?.tag != 0xe05) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    checkStatus(response?.text(0xe0b));
    final policy = response?.child(0xe06)?.child(0xe07);
    if (policy == null || policy.text(0xe08) != policyType) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    return policy;
  }

  String _policyStoreKey(String deviceId) => 'policy:$deviceId';

  String _snapshotStoreKey(String folder) =>
      'snapshot:${transport.deviceId}:$folder';

  Future<_EasEnrollment?> _loadPolicy(String deviceId) async {
    final cached = EasTransport._policies[deviceId];
    if (cached != null) return cached;
    final store = transport.configuration.activeSyncStateStore;
    if (store == null) return null;
    try {
      final raw = await store.read(_policyStoreKey(deviceId));
      _lease.checkCurrent();
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?> || decoded['v'] != 1) return null;
      final key = _validatedPolicyKey(decoded['key'] as String?);
      final lockSeconds = decoded['lockSeconds'];
      if (lockSeconds != null && (lockSeconds is! int || lockSeconds <= 0)) {
        return null;
      }
      final enrollment = (
        key: key,
        inactivityLock: lockSeconds == null
            ? null
            : Duration(seconds: lockSeconds as int),
      );
      EasTransport._policies[deviceId] = enrollment;
      return enrollment;
    } on Object {
      return null;
    }
  }

  Future<void> _savePolicy(String deviceId, _EasEnrollment enrollment) async {
    if (enrollment.key == '0') return;
    EasTransport._policies[deviceId] = enrollment;
    final store = transport.configuration.activeSyncStateStore;
    if (store == null) return;
    try {
      await store.write(
        _policyStoreKey(deviceId),
        jsonEncode({
          'v': 1,
          'key': enrollment.key,
          'lockSeconds': enrollment.inactivityLock?.inSeconds,
        }),
      );
    } on Object {
      // Cache persistence is best-effort; never fail an ActiveSync operation.
    }
  }

  Future<void> _clearPolicy(String deviceId) async {
    EasTransport._policies.remove(deviceId);
    final store = transport.configuration.activeSyncStateStore;
    if (store == null) return;
    try {
      await store.delete(_policyStoreKey(deviceId));
    } on Object {
      // Best-effort cache cleanup.
    }
  }

  Future<EasElement?> command(
    String command,
    EasElement envelope, {
    bool mutation = false,
  }) async {
    final deviceId = transport.deviceId;
    var policy = await _loadPolicy(deviceId);
    if (mutation && policy == null) {
      // Enroll before transmitting a non-idempotent mutation so a 449/142
      // challenge cannot leave the server outcome uncertain.
      final next = await _provision();
      if (next.key != '0') {
        await _savePolicy(deviceId, next);
        policy = next;
      }
    }
    await _verifyLock(policy?.inactivityLock);
    try {
      return await _post(
        command,
        envelope,
        key: policy?.key ?? '0',
        mutation: mutation,
      );
    } on EasException catch (error) {
      if (mutation ||
          (error.httpStatus != 449 &&
              !const {142, 143, 144}.contains(error.protocolStatus))) {
        rethrow;
      }
      await _clearPolicy(deviceId);
      final next = await _provision();
      if (next.key != '0') await _savePolicy(deviceId, next);
      return _post(command, envelope, key: next.key);
    }
  }

  Future<EasElement?> _post(
    String command,
    EasElement envelope, {
    String key = '0',
    bool mutation = false,
  }) async {
    _lease.checkCurrent();
    final configuration = transport.configuration;
    final user =
        configuration.domain.isEmpty ||
            configuration.username.contains(r'\') ||
            configuration.username.contains('@')
        ? configuration.username
        : '${configuration.domain}\\${configuration.username}';
    final uri = configuration.endpoint.replace(
      queryParameters: {
        'Cmd': command,
        'User': user,
        'DeviceId': transport.deviceId,
        'DeviceType': 'CrispOffice',
      },
    );
    final body = encodeEas(envelope);
    if (body.length > limits.maxRequestBytes) {
      throw const EasException(MailProblemCode.quotaExceeded);
    }
    final request = await _client.postUrl(uri);
    _lease.checkCurrent();
    request
      ..followRedirects = false
      ..contentLength = body.length;
    final authHeader =
        configuration.authentication == MailEwsAuthentication.bearer
        ? () {
            if (_secret.contains(RegExp(r'[\x00-\x20\x7f]'))) {
              throw const EasException(MailProblemCode.invalidInput);
            }
            return 'Bearer $_secret';
          }()
        : 'Basic ${base64Encode(utf8.encode('$user:$_secret'))}';
    request.headers
      ..set(HttpHeaders.authorizationHeader, authHeader)
      ..set(HttpHeaders.contentTypeHeader, 'application/vnd.ms-sync.wbxml')
      ..set(HttpHeaders.userAgentHeader, 'CrispOffice ActiveSync')
      ..set('MS-ASProtocolVersion', '16.1')
      ..set('X-MS-PolicyKey', key);
    if (mutation) _mutationStarted = true;
    request.add(body);
    final response = await request.close();
    _lease.checkCurrent();
    switch (response.statusCode) {
      case HttpStatus.ok:
        break;
      case HttpStatus.unauthorized:
        throw const EasException(MailProblemCode.authenticationRequired);
      case HttpStatus.forbidden:
      case 449:
        throw EasException(
          MailProblemCode.permissionDenied,
          httpStatus: response.statusCode,
        );
      case 429:
      case HttpStatus.serviceUnavailable:
        throw const EasException(MailProblemCode.unavailable);
      default:
        throw const EasException(MailProblemCode.providerFailure);
    }
    if (response.contentLength > limits.maxResponseBytes) {
      throw const EasException(MailProblemCode.quotaExceeded);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      _lease.checkCurrent();
      if (bytes.length + chunk.length > limits.maxResponseBytes) {
        throw const EasException(MailProblemCode.quotaExceeded);
      }
      bytes.add(chunk);
    }
    if (bytes.isEmpty) return null;
    if (response.headers.contentType?.mimeType !=
        'application/vnd.ms-sync.wbxml') {
      throw const EasException(MailProblemCode.providerFailure);
    }
    final root = decodeEas(
      bytes.takeBytes(),
      maxDepth: limits.maxXmlDepth,
      maxNodes: limits.maxXmlNodes,
    );
    final statusTag = switch (command) {
      'FolderSync' ||
      'FolderCreate' ||
      'FolderDelete' ||
      'FolderUpdate' => 0x70c,
      'Sync' => 0x0e,
      'MeetingResponse' => 0x80b,
      'Ping' => 0xd07,
      'Settings' => 0x1206,
      'ItemOperations' => 0x140d,
      'Search' => 0x0f0c,
      'MoveItems' => 0x050b,
      'SendMail' || 'SmartForward' || 'SmartReply' => 0x1512,
      _ => null,
    };
    if (statusTag != null) {
      final status = root.text(statusTag);
      if (const {'142', '143', '144'}.contains(status)) checkStatus(status);
    }
    return root;
  }

  static void checkStatus(String? status) {
    if (status == '1') return;
    throw EasException(switch (status) {
      '126' ||
      '127' ||
      '129' ||
      '130' ||
      '139' ||
      '140' ||
      '141' ||
      '142' ||
      '143' ||
      '144' => MailProblemCode.permissionDenied,
      _ => MailProblemCode.providerFailure,
    }, protocolStatus: int.tryParse(status ?? ''));
  }

  Future<List<EasFolder>> folders() async {
    final root = await command(
      'FolderSync',
      EasElement(0x716, [EasElement.value(0x712, '0')]),
    );
    checkStatus(root?.text(0x70c));
    final changes = root?.child(0x70e)?.children ?? const [];
    if (changes.length > limits.maxMailboxes + 1) {
      throw const EasException(MailProblemCode.quotaExceeded);
    }
    final ids = <String>{};
    return [
      for (final node in changes.where((node) => node.tag == 0x70f))
        (
          id: requiredValue(node.text(0x708), ids: ids),
          name: requiredValue(node.text(0x707)),
          type: int.tryParse(node.text(0x70a) ?? '') ?? 0,
        ),
    ];
  }

  Future<String> _folderSyncKey() async {
    final root = await command(
      'FolderSync',
      EasElement(0x716, [EasElement.value(0x712, '0')]),
    );
    checkStatus(root?.text(0x70c));
    final key = requiredValue(root?.text(0x712));
    if (key == '0') throw const EasException(MailProblemCode.providerFailure);
    return key;
  }

  /// Creates a new mailbox folder via FolderCreate (code page 7).
  Future<String> createFolder({
    required String parentId,
    required String displayName,
    required int type,
  }) async {
    if (parentId.isEmpty || displayName.trim().isEmpty || type <= 0) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final syncKey = await _folderSyncKey();
    final root = await command(
      'FolderCreate',
      EasElement(0x713, [
        EasElement.value(0x712, syncKey),
        EasElement.value(0x709, parentId),
        EasElement.value(0x707, displayName.trim()),
        EasElement.value(0x70a, type.toString()),
      ]),
      mutation: true,
    );
    final status = root?.text(0x70c);
    if (status == '2' || status == '9') {
      throw const EasException(
        MailProblemCode.conflict,
        mutationMayHaveOccurred: true,
      );
    }
    checkStatus(status);
    return requiredValue(root?.text(0x708));
  }

  /// Renames or moves an existing folder via FolderUpdate (code page 7).
  Future<void> updateFolder({
    required String serverId,
    required String parentId,
    required String displayName,
  }) async {
    if (serverId.isEmpty || parentId.isEmpty || displayName.trim().isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final syncKey = await _folderSyncKey();
    final root = await command(
      'FolderUpdate',
      EasElement(0x715, [
        EasElement.value(0x712, syncKey),
        EasElement.value(0x708, serverId),
        EasElement.value(0x709, parentId),
        EasElement.value(0x707, displayName.trim()),
      ]),
      mutation: true,
    );
    final status = root?.text(0x70c);
    if (status == '2' || status == '4' || status == '9') {
      throw const EasException(
        MailProblemCode.conflict,
        mutationMayHaveOccurred: true,
      );
    }
    checkStatus(status);
  }

  /// Deletes a user-created folder via FolderDelete (code page 7).
  Future<void> deleteFolder({required String serverId}) async {
    if (serverId.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final syncKey = await _folderSyncKey();
    final root = await command(
      'FolderDelete',
      EasElement(0x714, [
        EasElement.value(0x712, syncKey),
        EasElement.value(0x708, serverId),
      ]),
      mutation: true,
    );
    final status = root?.text(0x70c);
    if (status == '3' || status == '4' || status == '9') {
      throw const EasException(
        MailProblemCode.conflict,
        mutationMayHaveOccurred: true,
      );
    }
    checkStatus(status);
  }

  /// Holds an ActiveSync Ping push connection (code page 13) until changes
  /// occur or [heartbeatSeconds] expires.
  Future<EasPingResult> ping(
    List<EasPingFolder> folders, {
    int heartbeatSeconds = 480,
  }) async {
    if (folders.isEmpty || heartbeatSeconds < 60 || heartbeatSeconds > 3540) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final root = await command(
      'Ping',
      EasElement(0xd05, [
        EasElement.value(0xd08, heartbeatSeconds.toString()),
        EasElement(0xd09, [
          for (final folder in folders)
            EasElement(0xd0a, [
              EasElement.value(0xd0b, folder.id),
              EasElement.value(0xd0c, folder.itemClass),
            ]),
        ]),
      ]),
    );
    final status = int.tryParse(root?.text(0xd07) ?? '');
    if (status == null) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    if (status != 1 &&
        status != 2 &&
        status != 5 &&
        status != 6 &&
        status != 7) {
      checkStatus(status.toString());
    }
    final changed = <String>[
      for (final node in root?.child(0xd09)?.children ?? const <EasElement>[])
        if (node.tag == 0xd0a)
          if (node.content != null)
            utf8.decode(node.content!, allowMalformed: true).trim()
          else if (node.text(0xd0b) case final id?)
            id.trim(),
    ].where((id) => id.isNotEmpty).toList();
    return (
      status: status,
      changedFolderIds: changed,
      heartbeatSeconds: int.tryParse(root?.text(0xd08) ?? ''),
      maxFolders: int.tryParse(root?.text(0xd0d) ?? ''),
    );
  }

  /// Sends an Accept (1), Tentative (2), or Decline (3) MeetingResponse
  /// (code page 8) and returns the resulting Calendar item ID when present.
  Future<String?> respondToMeeting({
    required String folderId,
    required String requestId,
    required int userResponse,
    String? instanceId,
  }) async {
    if (folderId.isEmpty ||
        requestId.isEmpty ||
        userResponse < 1 ||
        userResponse > 3) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final root = await command(
      'MeetingResponse',
      EasElement(0x807, [
        EasElement(0x809, [
          EasElement.value(0x80c, userResponse.toString()),
          EasElement.value(0x806, folderId),
          EasElement.value(0x808, requestId),
          if (instanceId != null && instanceId.isNotEmpty)
            EasElement.value(0x80e, instanceId),
        ]),
      ]),
      mutation: true,
    );
    final result = root?.child(0x80a);
    final status = result?.text(0x80b) ?? root?.text(0x80b);
    if (status == '2' || status == '3') {
      throw const EasException(
        MailProblemCode.conflict,
        mutationMayHaveOccurred: true,
      );
    }
    checkStatus(status);
    final calendarId = result?.text(0x805);
    return calendarId != null && calendarId.isNotEmpty ? calendarId : null;
  }

  /// Sends a SmartReply (code page 21, 0x1507) or SmartForward (0x1506)
  /// referencing an existing server message so Exchange can attach originals.
  Future<void> sendSmartCompose({
    required bool forward,
    required String clientId,
    required String sourceFolderId,
    required String sourceItemId,
    required Uint8List mime,
    bool saveInSentItems = true,
    bool replaceMime = false,
  }) async {
    if (clientId.isEmpty ||
        sourceFolderId.isEmpty ||
        sourceItemId.isEmpty ||
        mime.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final root = await command(
      forward ? 'SmartForward' : 'SmartReply',
      EasElement(forward ? 0x1506 : 0x1507, [
        EasElement.value(0x1511, clientId),
        if (saveInSentItems) const EasElement(0x1508),
        if (replaceMime) const EasElement(0x1509),
        EasElement(0x150b, [
          EasElement.value(0x150c, sourceFolderId),
          EasElement.value(0x150d, sourceItemId),
        ]),
        EasElement.opaque(0x1510, mime),
      ]),
      mutation: true,
    );
    if (root != null) {
      final status = root.text(0x1512);
      if (status != null) checkStatus(status);
    }
  }

  /// Fetches one binary attachment by its AirSyncBase FileReference via
  /// ItemOperations (code page 20).
  Future<({Uint8List bytes, String? contentType})> fetchAttachment(
    String fileReference, {
    int? maxBytes,
  }) async {
    if (fileReference.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final root = await command(
      'ItemOperations',
      EasElement(0x1405, [
        EasElement(0x1406, [
          EasElement.value(0x1407, 'Mailbox'),
          EasElement.value(0x1111, fileReference),
        ]),
      ]),
    );
    checkStatus(root?.text(0x140d));
    final fetch = root?.child(0x140e)?.child(0x1406);
    final fetchStatus = fetch?.text(0x140d);
    if (fetchStatus == '6' || fetchStatus == '8') {
      throw const EasException(MailProblemCode.conflict);
    }
    checkStatus(fetchStatus);
    final props = fetch?.child(0x140b);
    final dataNode = props?.child(0x140c);
    final content = dataNode?.content;
    if (content == null) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    final bytes = dataNode!.opaque
        ? content
        : Uint8List.fromList(
            base64Decode(
              utf8
                  .decode(content, allowMalformed: true)
                  .replaceAll(RegExp(r'\s+'), ''),
            ),
          );
    if (maxBytes != null && bytes.length > maxBytes) {
      throw const EasException(MailProblemCode.quotaExceeded);
    }
    return (bytes: bytes, contentType: props?.text(0x1117));
  }

  /// Reads mailbox Out-of-Office (OOF) settings via Settings (code page 18).
  Future<EasOofSettings> readOofSettings({bool html = false}) async {
    final root = await command(
      'Settings',
      EasElement(0x1205, [
        EasElement(0x1209, [
          EasElement(0x1207, [
            EasElement.value(0x1213, html ? 'HTML' : 'Text'),
          ]),
        ]),
      ]),
    );
    checkStatus(root?.text(0x1206));
    final oof = root?.child(0x1209);
    checkStatus(oof?.text(0x1206));
    final get = oof?.child(0x1207);
    final state = int.tryParse(get?.text(0x120a) ?? '') ?? 0;
    final startTime = DateTime.tryParse(get?.text(0x120b) ?? '')?.toUtc();
    final endTime = DateTime.tryParse(get?.text(0x120c) ?? '')?.toUtc();
    EasOofMessage? internal;
    EasOofMessage? externalKnown;
    EasOofMessage? externalUnknown;
    for (final msg in get?.children ?? const <EasElement>[]) {
      if (msg.tag != 0x120d) continue;
      final parsed = (
        enabled: msg.text(0x1211) == '1',
        body: msg.text(0x1212) ?? '',
        html: msg.text(0x1213)?.toUpperCase() == 'HTML',
      );
      if (msg.child(0x120e) != null) internal = parsed;
      if (msg.child(0x120f) != null) externalKnown = parsed;
      if (msg.child(0x1210) != null) externalUnknown = parsed;
    }
    return (
      state: state,
      startTime: startTime,
      endTime: endTime,
      internal: internal,
      externalKnown: externalKnown,
      externalUnknown: externalUnknown,
    );
  }

  /// Updates mailbox Out-of-Office (OOF) settings via Settings (code page 18).
  Future<void> updateOofSettings(EasOofSettings settings) async {
    if (settings.state < 0 || settings.state > 2) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    String fmtIso(DateTime dt) {
      final u = dt.toUtc();
      String p2(int n) => n.toString().padLeft(2, '0');
      String p4(int n) => n.toString().padLeft(4, '0');
      return '${p4(u.year)}-${p2(u.month)}-${p2(u.day)}T'
          '${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}.000Z';
    }

    EasElement buildMsg(int scopeTag, EasOofMessage msg) => EasElement(0x120d, [
      EasElement(scopeTag),
      EasElement.value(0x1211, msg.enabled ? '1' : '0'),
      if (msg.enabled) ...[
        EasElement.value(0x1212, msg.body),
        EasElement.value(0x1213, msg.html ? 'HTML' : 'Text'),
      ],
    ]);

    final root = await command(
      'Settings',
      EasElement(0x1205, [
        EasElement(0x1209, [
          EasElement(0x1208, [
            EasElement.value(0x120a, settings.state.toString()),
            if (settings.state == 2 && settings.startTime != null)
              EasElement.value(0x120b, fmtIso(settings.startTime!)),
            if (settings.state == 2 && settings.endTime != null)
              EasElement.value(0x120c, fmtIso(settings.endTime!)),
            if (settings.internal case final msg?) buildMsg(0x120e, msg),
            if (settings.externalKnown case final msg?) buildMsg(0x120f, msg),
            if (settings.externalUnknown case final msg?) buildMsg(0x1210, msg),
          ]),
        ]),
      ]),
      mutation: true,
    );
    checkStatus(root?.text(0x1206));
    final oof = root?.child(0x1209);
    if (oof != null) checkStatus(oof.text(0x1206));
  }

  Future<EasPage> sync(
    String folder,
    String? key,
    int limit, {
    bool headersOnly = false,
    int? filterType,
  }) async {
    Future<EasPage> request(String key, {required bool changes}) async {
      final root = await command(
        'Sync',
        EasElement(5, [
          EasElement(0x1c, [
            EasElement(0x0f, [
              EasElement.value(0x0b, key),
              EasElement.value(0x12, folder),
              if (changes) ...[
                const EasElement(0x13),
                EasElement.value(0x15, limit.toString()),
              ],
              if (filterType != null || (changes && headersOnly))
                EasElement(0x17, [
                  if (filterType != null)
                    EasElement.value(0x18, filterType.toString()),
                  if (changes && headersOnly)
                    EasElement(0x1105, [
                      EasElement.value(0x1106, '1'),
                      EasElement.value(0x1107, '0'),
                    ]),
                ]),
            ]),
          ]),
        ]),
      );
      if (root == null && changes) {
        return (key: key, more: false, changes: const <EasChange>[]);
      }
      final status = root?.text(0x0e);
      if (status != null) checkStatus(status);
      final collection = root?.child(0x1c)?.child(0x0f);
      final collectionStatus = collection?.text(0x0e);
      if (collectionStatus == '3') {
        throw const EasException(MailProblemCode.conflict);
      }
      checkStatus(collectionStatus);
      final returnedFolder = collection?.text(0x12);
      if (returnedFolder != null && returnedFolder != folder) {
        throw const EasException(MailProblemCode.providerFailure);
      }
      final next = requiredValue(collection?.text(0x0b));
      if (next == '0') {
        throw const EasException(MailProblemCode.providerFailure);
      }
      final commands = collection?.child(0x16)?.children ?? const [];
      if (commands.length > limit) {
        throw const EasException(MailProblemCode.quotaExceeded);
      }
      return (
        key: next,
        more: collection?.child(0x14) != null,
        changes: [
          for (final node in commands)
            if (const {7, 8, 9, 0x21}.contains(node.tag))
              (
                id: requiredValue(node.text(0x0d)),
                data: node.tag == 7 || node.tag == 8
                    ? node.child(0x1d) ??
                          (throw const EasException(
                            MailProblemCode.providerFailure,
                          ))
                    : null,
              ),
        ],
      );
    }

    final current = key ?? (await request('0', changes: false)).key;
    return request(current, changes: true);
  }

  /// Obtains a fresh server SyncKey for [folder] without fetching items.
  Future<String> initialSyncKey(String folder) async {
    final root = await command(
      'Sync',
      EasElement(5, [
        EasElement(0x1c, [
          EasElement(0x0f, [
            EasElement.value(0x0b, '0'),
            EasElement.value(0x12, folder),
          ]),
        ]),
      ]),
    );
    final status = root?.text(0x0e);
    if (status != null) checkStatus(status);
    final collection = root?.child(0x1c)?.child(0x0f);
    checkStatus(collection?.text(0x0e));
    final next = requiredValue(collection?.text(0x0b));
    if (next == '0') throw const EasException(MailProblemCode.providerFailure);
    return next;
  }

  /// Applies a single Sync Add/Change/Delete command on [folder].
  /// Returns the server-assigned ServerId for Add, or the target ServerId.
  Future<({String syncKey, String? serverId})> mutateCollection(
    String folder,
    EasElement commandNode, {
    bool deletesAsMoves = true,
  }) async {
    final key = await initialSyncKey(folder);
    final root = await command(
      'Sync',
      EasElement(5, [
        EasElement(0x1c, [
          EasElement(0x0f, [
            EasElement.value(0x0b, key),
            EasElement.value(0x12, folder),
            if (!deletesAsMoves) EasElement.value(0x1e, '0'),
            EasElement(0x16, [commandNode]),
          ]),
        ]),
      ]),
      mutation: true,
    );
    if (root == null) {
      return (syncKey: key, serverId: commandNode.text(0x0d));
    }
    final status = root.text(0x0e);
    if (status != null) checkStatus(status);
    final collection = root.child(0x1c)?.child(0x0f);
    if (collection == null) {
      return (syncKey: key, serverId: commandNode.text(0x0d));
    }
    final colStatus = collection.text(0x0e);
    if (colStatus == '3' || colStatus == '7') {
      throw const EasException(
        MailProblemCode.conflict,
        mutationMayHaveOccurred: true,
      );
    }
    if (colStatus != null) checkStatus(colStatus);
    final responses = collection.child(0x06);
    String? returnedId = commandNode.text(0x0d);
    if (responses != null) {
      for (final entry in responses.children) {
        final itemStatus = entry.text(0x0e);
        if (itemStatus == '8' || itemStatus == '7') {
          throw const EasException(
            MailProblemCode.conflict,
            mutationMayHaveOccurred: true,
          );
        }
        if (itemStatus != null) checkStatus(itemStatus);
        final sid = entry.text(0x0d);
        if (sid != null && sid.isNotEmpty) returnedId = sid;
      }
    }
    final nextKey = collection.text(0x0b) ?? key;
    final store = transport.configuration.activeSyncStateStore;
    if (store != null) {
      try {
        await store.delete(_snapshotStoreKey(folder));
      } on Object {
        // Best-effort snapshot invalidation after collection mutation.
      }
    }
    return (syncKey: nextKey, serverId: returnedId);
  }

  /// Moves a single item between folders via MoveItems (code page 5).
  Future<String?> moveItem({
    required String sourceFolder,
    required String sourceId,
    required String destinationFolder,
  }) async {
    final root = await command(
      'MoveItems',
      EasElement(0x505, [
        EasElement(0x506, [
          EasElement.value(0x507, sourceId),
          EasElement.value(0x508, sourceFolder),
          EasElement.value(0x509, destinationFolder),
        ]),
      ]),
      mutation: true,
    );
    final response = root?.child(0x50a);
    final status = response?.text(0x50b);
    // MoveItems status 3 = success.
    if (status != '3') {
      throw EasException(
        status == '1'
            ? MailProblemCode.conflict
            : status == '2' || status == '4'
            ? MailProblemCode.invalidInput
            : MailProblemCode.providerFailure,
        protocolStatus: int.tryParse(status ?? ''),
        mutationMayHaveOccurred: true,
      );
    }
    return response?.text(0x50c);
  }

  Future<Map<String, EasElement>> snapshot(String folder, {int? filterType}) =>
      incrementalSnapshot(
        folder,
        cache: EasSnapshotCache(),
        filterType: filterType,
      );

  /// Incrementally updates [cache] for [folder] using its stored SyncKey when
  /// [filterType] matches, falling back to a full SyncKey=0 resync on expiry.
  /// When [persist] is `true` and the configuration provides an
  /// [ActiveSyncStateStore], hydrates from disk on cold start and writes back
  /// updated snapshots across restarts.
  Future<Map<String, EasElement>> incrementalSnapshot(
    String folder, {
    required EasSnapshotCache cache,
    int? filterType,
    bool persist = false,
  }) async {
    final store = persist ? transport.configuration.activeSyncStateStore : null;
    final storeKey = store != null ? _snapshotStoreKey(folder) : null;
    if (store != null && storeKey != null && cache.syncKey == null) {
      try {
        final raw = await store.read(storeKey);
        _lease.checkCurrent();
        if (raw != null) {
          cache.hydrate(
            raw,
            maxDepth: limits.maxXmlDepth,
            maxNodes: limits.maxXmlNodes,
          );
        }
      } on Object {
        // Ignore unreadable/corrupt disk snapshots and perform a full sync.
      }
    }

    Future<Map<String, EasElement>> runFrom(String? startKey) async {
      var key = startKey;
      for (var index = 0; index < 20; index++) {
        final page = await sync(
          folder,
          key,
          limits.maxPageSize.clamp(1, 100),
          filterType: filterType,
        );
        for (final change in page.changes) {
          if (change.data case final data?) {
            cache.items[change.id] = data;
          } else {
            cache.items.remove(change.id);
          }
        }
        if (!page.more) {
          cache.syncKey = page.key;
          cache.filterType = filterType;
          if (store != null && storeKey != null) {
            try {
              final encoded = cache.encode();
              if (encoded != null) {
                await store.write(storeKey, encoded);
              } else {
                await store.delete(storeKey);
              }
            } on Object {
              // Best-effort snapshot persistence.
            }
          }
          return Map<String, EasElement>.unmodifiable(cache.items);
        }
        if (key == page.key) {
          throw const EasException(MailProblemCode.providerFailure);
        }
        key = page.key;
      }
      throw const EasException(MailProblemCode.quotaExceeded);
    }

    if (cache.syncKey != null && cache.filterType == filterType) {
      try {
        return await runFrom(cache.syncKey);
      } on EasException catch (error) {
        if (error.code != MailProblemCode.conflict) rethrow;
        cache.clear();
        if (store != null && storeKey != null) {
          try {
            await store.delete(storeKey);
          } on Object {
            // Best-effort cleanup of expired SyncKey snapshot.
          }
        }
      }
    } else {
      cache.clear();
    }
    return runFrom(null);
  }
}

String requiredValue(String? value, {Set<String>? ids}) {
  if (value == null ||
      value.isEmpty ||
      value.length > 1024 ||
      value.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
      (!(ids?.add(value) ?? true))) {
    throw const EasException(MailProblemCode.providerFailure);
  }
  return value;
}
