import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'credentials/secure_storage_macos_keychain.dart';
import 'studio_credential_storage.dart';
import 'studio_ews_credentials.dart';
import 'studio_mail_account_navigation.dart';
import 'studio_mail_draft_store.dart';
import 'studio_mail_ews_credentials.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_productivity_accounts.dart';

final class StudioOrganizerExchangeRoute {
  const StudioOrganizerExchangeRoute(
    this.identity,
    this.username,
    this.domain,
    this.authentication,
    this._readPassword,
  );

  final StudioMailDraftAccount identity;
  final String username;
  final String domain;
  final MailEwsAuthentication authentication;
  final Future<String?> Function() _readPassword;

  Future<String?> readPassword() => _readPassword();

  static TaskAccountId taskIdFor(StudioMailDraftAccount identity) =>
      TaskAccountId(identity.account.value, provider: 'ews');

  TaskAccountId get taskId => taskIdFor(identity);

  Map<String, Object?> get taskRecord => {
    'id': taskId.value,
    'provider': 'ews',
    'label': identity.sender,
    'login': username,
    'domain': domain,
    'mailbox': identity.sender,
    'url': identity.endpoint,
    'services': ['mail', 'calendar', 'tasks'],
  };

  MailEwsConfiguration configuration(MailCredentialReference reference) =>
      MailEwsConfiguration(
        account: reference.account,
        endpoint: Uri.parse(identity.endpoint),
        username: username,
        domain: domain,
        credential: reference,
        authentication: authentication,
        verifyActiveSyncInactivityLock: verifyStudioExchangeInactivityLock,
        activeSyncStateStore: studioActiveSyncStateStore,
        mailboxAddress: identity.sender,
      );
}

final _liveExchange = <String, StudioOrganizerExchangeRoute>{};
final studioOrganizerExchangeChanges = ValueNotifier<int>(0);

/// The Mail session owns the credential and revokes access when it closes.
void Function() registerStudioOrganizerExchange(
  StudioOrganizerExchangeRoute route,
) {
  final id = route.identity.account.value;
  _liveExchange[id] = route;
  scheduleMicrotask(() => studioOrganizerExchangeChanges.value++);
  return () {
    if (identical(_liveExchange[id], route)) {
      _liveExchange.remove(id);
      scheduleMicrotask(() => studioOrganizerExchangeChanges.value++);
    }
  };
}

Future<Map<TaskAccountId, StudioOrganizerExchangeRoute>>
loadStudioOrganizerExchange(
  StudioCredentialStorage storage,
  StudioTaskAccountCatalog catalog, {
  StudioMailLocalAccountStore? directory,
}) async {
  final store = directory;
  final revision = storage.revision;
  final covered = <String>{};
  for (final entry in catalog.records.entries) {
    final row = entry.value;
    final mailbox = studioExchangeMailbox(row);
    if (entry.key.provider != 'ews' || mailbox == null) continue;
    try {
      covered.add(
        StudioMailDraftAccount(
          provider: 'ews',
          endpoint: row['url'] as String,
          login: jsonEncode([row['domain'] ?? '', row['login']]),
          sender: mailbox,
        ).account.value,
      );
    } on Object {
      // The service's discovery path handles invalid saved connections.
    }
  }
  final result = <TaskAccountId, StudioOrganizerExchangeRoute>{
    for (final route in _liveExchange.values)
      if (!covered.contains(route.identity.account.value))
        route.taskId: StudioOrganizerExchangeRoute(
          route.identity,
          route.username,
          route.domain,
          route.authentication,
          () async {
            final id = route.identity.account.value;
            if (!identical(_liveExchange[id], route)) return null;
            final password = await route.readPassword();
            return identical(_liveExchange[id], route) ? password : null;
          },
        ),
  };
  if (store == null) return result;
  final List<StudioMailAccountNavigationTarget> local;
  try {
    local = StudioMailAccountNavigationTarget.targetsFromRecords(
      await store.load(),
    );
  } on Object {
    return result;
  }
  for (final target in local) {
    final identity = target.identity;
    if (target.provider != MailProviderKind.ews ||
        covered.contains(identity.account.value)) {
      continue;
    }
    final id = TaskAccountId(identity.account.value, provider: 'ews');
    if (result.containsKey(id)) continue;
    final credentials = StudioMailEwsCredentials(storage);
    for (final method in [
      MailEwsAuthentication.ntlm,
      MailEwsAuthentication.basic,
    ]) {
      Future<String?> password() async {
        if (storage.revision != revision) return null;
        try {
          // A routine refresh may read available credentials. Unlocking a
          // vault remains an explicit action.
          return await withoutStudioKeychainPrompt(() async {
            final snapshot = await credentials.open(identity, method);
            if (storage.revision != revision) return null;
            return snapshot.password;
          });
        } on Object {
          return null;
        }
      }

      if (await password() != null) {
        result[id] = StudioOrganizerExchangeRoute(
          identity,
          target.ewsLogin!,
          target.ewsDomain!,
          method,
          password,
        );
        break;
      }
    }
  }
  if (storage.revision != revision) return {};
  return result;
}
