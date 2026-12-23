import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../../activesync/client.dart';
import '../../activesync/mail.dart';
import '../../activesync/organizer.dart';
import '../calendar.dart';
import '../configuration.dart';
import '../contacts.dart';
import '../notes.dart';
import '../tasks.dart';
import 'provider.dart';

/// Connects directly to Exchange Server EWS using host-owned credentials.
/// Nothing is sent until a provider operation is requested with a current lease.
MailEwsProvider createMailEwsProvider({
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailEwsLimits limits = const MailEwsLimits(),
}) => configuration.usesActiveSync
    ? ActiveSyncMailProvider(
        EasTransport(configuration, credentialStore, limits),
        codec,
      )
    : NativeMailEwsProvider(
        configuration: configuration,
        credentialStore: credentialStore,
        codec: codec,
        limits: limits,
      );

/// Creates a task connection. The caller must opt in to deletion because
/// Exchange servers can accept DeleteItem without enforcing its ChangeKey.
EwsTaskProvider createEwsTaskReader({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(),
  bool enableWrites = false,
  bool enableDeletes = false,
}) => configuration.usesActiveSync
    ? ActiveSyncTasks(
        account,
        EasTransport(configuration, credentialStore, limits),
        enableWrites: enableWrites,
        enableDeletes: enableDeletes,
      )
    : NativeEwsTaskReader(
        account: account,
        enableWrites: enableWrites,
        enableDeletes: enableDeletes,
        connection: NativeMailEwsProvider(
          configuration: configuration,
          credentialStore: credentialStore,
          codec: const QudsMimeCodec(),
          limits: limits,
        ),
      );

/// Uses the existing EWS transport and a host-owned account session.
EwsCalendarReader createEwsCalendarReader({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 512),
  bool enableDeletes = false,
}) => configuration.usesActiveSync
    ? ActiveSyncCalendarReader(
        account,
        EasTransport(configuration, credentialStore, limits),
        canDeleteAppointments: enableDeletes,
      )
    : NativeEwsCalendarReader(
        account: account,
        canDeleteAppointments: enableDeletes,
        connection: NativeMailEwsProvider(
          configuration: configuration,
          credentialStore: credentialStore,
          codec: const QudsMimeCodec(),
          limits: limits,
        ),
      );

/// Contacts of one mailbox and its organization's directory.
EwsContactProvider createEwsContactProvider({
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 250),
}) => configuration.usesActiveSync
    ? ActiveSyncContacts(EasTransport(configuration, credentialStore, limits))
    : NativeEwsContactProvider(
        NativeMailEwsProvider(
          configuration: configuration,
          credentialStore: credentialStore,
          codec: const QudsMimeCodec(),
          limits: limits,
        ),
      );

/// Notes notebooks and sticky notes of one Exchange mailbox (ActiveSync or EWS).
EwsNotesProvider createEwsNotesProvider({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 100),
}) => configuration.usesActiveSync
    ? ActiveSyncNotesReader(
        account,
        EasTransport(configuration, credentialStore, limits),
      )
    : NativeEwsNotesReader(
        account: account,
        connection: NativeMailEwsProvider(
          configuration: configuration,
          credentialStore: credentialStore,
          codec: const QudsMimeCodec(),
          limits: limits,
        ),
      );
