import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';

import 'crypto_engine.dart';

/// Why a message could not be protected. Such a message is never sent as is.
enum MailProtectionProblem {
  /// No own key for the sender's address.
  signingKey,

  /// No certificate or public key for the recipient.
  recipientKey,

  /// Encryption works for one recipient at a time.
  severalRecipients,
}

final class MailProtectionException implements Exception {
  const MailProtectionException(this.problem);
  final MailProtectionProblem problem;

  @override
  String toString() => 'MailProtectionException(${problem.name})';
}

/// Signs and/or encrypts the finished message [plainMime].
///
/// The content with all attachments becomes the protected part. The other
/// headers stay outside as they are, so the visible recipients, the thread and
/// the message identity do not change. Hidden recipients are never written.
///
/// Throws [MailProtectionException] when a key is missing. There is no
/// way for a caller to get the unprotected message back in that case.
Uint8List protectMailMime({
  required Uint8List plainMime,
  required MailCryptoKeyring keyring,
  required String sender,
  required List<String> recipients,
  MailDraftProtection signMode = MailDraftProtection.none,
  MailDraftProtection encryptMode = MailDraftProtection.none,
}) {
  if (signMode == MailDraftProtection.none &&
      encryptMode == MailDraftProtection.none) {
    return plainMime;
  }
  Never fail(MailProtectionProblem problem) =>
      throw MailProtectionException(problem);
  if (encryptMode != MailDraftProtection.none &&
      {for (final value in recipients) value.toLowerCase()}.length != 1) {
    fail(MailProtectionProblem.severalRecipients);
  }
  final (:outer, :entity) = _splitContentHeaders(plainMime);
  var payload = entity;
  switch (signMode) {
    case MailDraftProtection.none:
      break;
    case MailDraftProtection.smime:
      final identity = keyring.smimeIdentities
          .where((id) => _sameAddress(id.certificate.identity, sender))
          .firstOrNull;
      if (identity == null) fail(MailProtectionProblem.signingKey);
      payload = signSmimeMime(payload, identity: identity);
    case MailDraftProtection.pgp:
      final identity = keyring.pgpIdentities
          .where((id) => _sameAddress(id.publicKey.userId, sender))
          .firstOrNull;
      if (identity == null) fail(MailProtectionProblem.signingKey);
      payload = signOpenPgpMime(payload, identity: identity);
  }
  switch (encryptMode) {
    case MailDraftProtection.none:
      break;
    case MailDraftProtection.smime:
      final certificate = keyring.trustedCertificates
          .where((item) => _sameAddress(item.identity, recipients.first))
          .firstOrNull;
      if (certificate == null) fail(MailProtectionProblem.recipientKey);
      payload = encryptSmimeMime(payload, recipientCert: certificate);
    case MailDraftProtection.pgp:
      final key = keyring.pgpPublicKeys
          .where((item) => _sameAddress(item.userId, recipients.first))
          .firstOrNull;
      if (key == null) fail(MailProtectionProblem.recipientKey);
      payload = encryptOpenPgpMime(payload, recipientKey: key);
  }
  return (BytesBuilder(copy: false)
        ..add(outer)
        ..add(payload))
      .toBytes();
}

/// Whether [wire] was protected by [protectMailMime]. Such a message
/// must leave exactly as it is; a provider may not compose it anew.
bool isMailMimeProtected(MailBytes wire) {
  final (:outer, entity: _) = _splitContentHeaders(
    wire.bytes,
    contentOutside: true,
  );
  final type = RegExp(
    r'^content-type:\s*([^;\s]+)',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(latin1.decode(outer))?.group(1)?.toLowerCase();
  return const {
    'multipart/signed',
    'multipart/encrypted',
    'application/pkcs7-mime',
  }.contains(type);
}

/// A user id is an address or `Name <address>`. A part of a longer address
/// must not match.
bool _sameAddress(String identity, String address) {
  final start = identity.lastIndexOf('<');
  final end = identity.lastIndexOf('>');
  final own = start >= 0 && end > start
      ? identity.substring(start + 1, end)
      : identity;
  return address.trim().isNotEmpty &&
      own.trim().toLowerCase() == address.trim().toLowerCase();
}

/// Divides a message with CRLF line ends into the headers that stay outside
/// and the content with its own headers.
({Uint8List outer, Uint8List entity}) _splitContentHeaders(
  Uint8List mime, {
  bool contentOutside = false,
}) {
  var end = -1;
  for (var i = 0; i + 3 < mime.length; i++) {
    if (mime[i] == 13 &&
        mime[i + 1] == 10 &&
        mime[i + 2] == 13 &&
        mime[i + 3] == 10) {
      end = i;
      break;
    }
  }
  if (end < 0) throw const FormatException('Message without headers.');
  final outer = StringBuffer();
  final content = StringBuffer();
  var inContent = false;
  var skipped = false;
  for (final line in latin1.decode(mime.sublist(0, end)).split('\r\n')) {
    if (!line.startsWith(' ') && !line.startsWith('\t')) {
      final name = line.split(':').first.trim().toLowerCase();
      inContent = !contentOutside && name.startsWith('content-');
      // The protected part writes its own MIME-Version.
      skipped = name == 'mime-version';
    }
    if (!skipped) (inContent ? content : outer).write('$line\r\n');
  }
  return (
    outer: latin1.encode(outer.toString()),
    entity:
        (BytesBuilder(copy: false)
              ..add(latin1.encode('$content\r\n'))
              ..add(Uint8List.sublistView(mime, end + 4)))
            .toBytes(),
  );
}
