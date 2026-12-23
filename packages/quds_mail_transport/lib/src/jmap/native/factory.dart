import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../../ews/calendar.dart';
import '../../ews/contacts.dart';
import '../configuration.dart';
import 'contacts_calendar.dart';
import 'provider.dart';

/// Creates a native JMAP (RFC 8620/8621) Mail provider over verified HTTPS.
MailJmapProvider createMailJmapProvider({
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailJmapLimits limits = const MailJmapLimits(),
}) => NativeMailJmapProvider(
  configuration: configuration,
  credentialStore: credentialStore,
  codec: codec,
  limits: limits,
);

/// Creates a native JMAP Contacts (RFC 9610) provider over verified HTTPS.
EwsContactProvider createJmapContactProvider({
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailJmapLimits limits = const MailJmapLimits(),
}) => NativeJmapContactProvider(
  configuration: configuration,
  credentialStore: credentialStore,
  limits: limits,
);

/// Creates a native JMAP Calendars (RFC 8984) reader/writer over verified HTTPS.
EwsCalendarWriter createJmapCalendarReader({
  required TaskAccountId taskAccount,
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailJmapLimits limits = const MailJmapLimits(),
}) => NativeJmapCalendarReader(
  taskAccount: taskAccount,
  configuration: configuration,
  credentialStore: credentialStore,
  limits: limits,
);
