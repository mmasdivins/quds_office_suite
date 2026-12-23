import 'package:quds_mail_core/quds_mail_core.dart';

import 'configuration.dart';

/// Web fallback: browser builds cannot perform direct Autoconfig / Autodiscover
/// / DNS SRV probes due to CORS and socket restrictions.
Future<MailResult<MailDiscoveryResult>> discoverMailServer({
  required String emailAddress,
  Duration timeout = const Duration(seconds: 10),
  bool queryAutoconfig = true,
  bool queryAutodiscover = true,
  bool includeOutlookAutodiscover = true,
  bool querySrv = false,
}) async => const MailFailure(
  MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
);
