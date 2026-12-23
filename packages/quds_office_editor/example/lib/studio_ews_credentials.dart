import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:quds_mail_core/quds_mail_core.dart';

export 'studio_activesync_state_store_stub.dart'
    if (dart.library.io) 'studio_activesync_state_store_native.dart';

bool get studioSupportsExchangeDevicePolicies => !kIsWeb;

const _exchangePolicy = MethodChannel('crispoffice/exchange-policy');

Future<bool> verifyStudioExchangeInactivityLock(Duration timeout) =>
    _exchangeDeviceLock('checkInactivityLock', timeout);

Future<bool> applyStudioExchangeInactivityLock(Duration timeout) =>
    _exchangeDeviceLock('applyInactivityLock', timeout);

Future<bool> _exchangeDeviceLock(String method, Duration timeout) async {
  if (!studioSupportsExchangeDevicePolicies) return false;
  try {
    return await _exchangePolicy.invokeMethod<bool>(
          method,
          timeout.inSeconds,
        ) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

final class StudioEwsCredentials implements MailCredentialStore {
  const StudioEwsCredentials(this.reference, this.readPassword);

  final MailCredentialReference reference;
  final FutureOr<String?> Function() readPassword;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference request,
  ) async {
    final secret =
        request.account == reference.account && request.key == reference.key
        ? await readPassword()
        : null;
    return MailSuccess(
      secret == null
          ? null
          : MailCredentialRecord(
              reference: reference,
              opaqueData: MailBytes(Uint8List.fromList(utf8.encode(secret))),
            ),
    );
  }

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailFailure(MailProblem(MailProblemCode.unsupported));
}
