import 'package:quds_mail_core/quds_mail_core.dart';

import '../../ews/contacts.dart';
import '../configuration.dart';
import 'provider.dart';

/// Connects directly to an HTTPS CardDAV server (RFC 6352) using host-owned
/// credentials. Nothing is sent until an operation is requested with a lease.
EwsContactProvider createCardDavContactProvider({
  required CardDavConfiguration configuration,
  required MailCredentialStore credentialStore,
  CardDavLimits limits = const CardDavLimits(),
}) => NativeCardDavContactProvider(
  configuration: configuration,
  credentialStore: credentialStore,
  limits: limits,
);
