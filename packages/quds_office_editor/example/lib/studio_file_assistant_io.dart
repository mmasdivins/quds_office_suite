import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;

import 'studio_assistant_tools.dart';

Future<StudioAssistantTools?> pickStudioAssistantWorkspace({
  required bool Function() isCurrent,
  bool allowCreate = false,
}) async {
  final directory = await FilePicker.platform.getDirectoryPath();
  if (directory == null || !isCurrent()) return null;
  return studioAssistantWorkspace(
    directory,
    isCurrent: isCurrent,
    allowCreate: allowCreate,
  );
}

StudioAssistantTools studioAssistantWorkspace(
  String directory, {
  required bool Function() isCurrent,
  bool allowCreate = false,
}) {
  late final DocMcpServer server;
  server = DocMcpServer(
    root: directory,
    write: allowCreate,
    extraTools: [
      DocMcpTool(
        'office_list_files',
        'List up to 200 regular files in the chosen workspace directory.',
        const {'type': 'object', 'additionalProperties': false},
        (_) async {
          final files = <String>[];
          var visited = 0;
          await for (final entry in Directory(
            server.root,
          ).list(followLinks: false)) {
            if (++visited > 200) break;
            if (entry is File) files.add(path.basename(entry.path));
          }
          files.sort();
          return DocOutcome({'files': files, 'truncated': visited > 200});
        },
      ),
    ],
  );
  return StudioAssistantTools(
    descriptors: (server.listTools()['tools']! as List)
        .cast<Map<String, Object?>>(),
    isCurrent: isCurrent,
    automaticReadTools: const {
      'office_list_files',
      'office_info',
      'office_extract',
      'office_inspect',
      'office_find',
      'office_check',
      'office_diff',
      'office_operations',
      'office_pdf_page',
      'office_macro_compile',
    },
    call: (name, args) async {
      if (!isCurrent()) {
        return {'isError': true, 'error': 'The workspace is no longer active.'};
      }
      final result = await server.callTool(name, args);
      return {
        'isError': result['isError'],
        'result': result['structuredContent'],
        if (result['content'] case final List content when content.length > 1)
          'warnings': content.skip(1).toList(),
      };
    },
  );
}
