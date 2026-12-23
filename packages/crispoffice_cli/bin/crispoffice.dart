import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runCrispOffice(arguments);
}
