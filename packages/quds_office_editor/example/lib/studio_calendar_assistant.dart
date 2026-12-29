import 'dart:convert';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'studio_assistant_tools.dart';
import 'studio_strings.dart';

typedef StudioCalendarCli =
    Future<({int code, Object? result, String error})> Function(
      List<String> arguments,
      DateTime now,
    );

Future<({int code, Object? result, String error})> _run(
  List<String> arguments,
  DateTime now,
) async {
  final out = StringBuffer();
  final errors = StringBuffer();
  final code = await runCrispOffice(
    ['--json', ...arguments],
    output: out,
    errors: errors,
    now: () => now,
    askPassword: ({required create}) => throw const CliException(
      'Unlock the credential store through CrispOffice Connections first.',
    ),
  );
  final text = out.toString().trim();
  return (
    code: code,
    result: text.isEmpty ? null : jsonDecode(text),
    error: errors.toString().trim(),
  );
}

/// Opens a fixed-account session. Account selection and file access stay in
/// Studio chrome, and the language model cannot choose another credential store.
Future<void> showStudioCalendarAssistant(
  BuildContext context, {
  required bool Function() isCurrent,
  required StudioLanguage language,
}) async {
  final text = StudioStrings(language).productivity;
  final snapshot = DateTime.now();
  final listing = await _run(['accounts', 'list'], snapshot);
  if (!context.mounted || !isCurrent()) return;
  final accounts = switch (listing.result) {
    final List rows => [
      for (final row in rows.whereType<Map>())
        if (row['id'] is String &&
            row['label'] is String &&
            (row['provider'] == 'ews' || row['provider'] == 'caldav') &&
            (row['services'] as List?)?.contains('calendar') == true)
          (id: row['id']! as String, label: row['label']! as String),
    ],
    _ => <({String id, String label})>[],
  };
  if (accounts.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          text(
            'No saved calendar account is available in the selected credential store.',
          ),
        ),
      ),
    );
    return;
  }
  var account = accounts.first.id;
  String? root;
  final selected = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(text('Calendar assistant tools')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text(
                'Choose a saved account. Each tool request and result is reviewed. Choose a folder to enable iCalendar file exchange.',
              ),
            ),
            DropdownButton<String>(
              value: account,
              isExpanded: true,
              items: [
                for (final entry in accounts)
                  DropdownMenuItem(value: entry.id, child: Text(entry.label)),
              ],
              onChanged: (id) => update(() => account = id ?? account),
            ),
            TextButton(
              onPressed: () async {
                final picked = await FilePicker.platform.getDirectoryPath();
                if (context.mounted && picked != null) {
                  update(() => root = picked);
                }
              },
              child: Text(root ?? text('Choose iCalendar folder')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(text('Open assistant')),
          ),
        ],
      ),
    ),
  );
  if (selected != true || !context.mounted || !isCurrent()) return;
  final label = accounts.firstWhere((entry) => entry.id == account).label;
  await showStudioAssistantTools(
    context,
    title: text('Calendar assistant · {}').replaceFirst('{}', label),
    language: language,
    tools: studioCalendarAssistantTools(
      account: account,
      localRoot: root,
      now: snapshot,
      isCurrent: isCurrent,
      reviewBatch: (preview) async {
        if (!context.mounted || !isCurrent()) return false;
        return await showDialog<bool>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: Text(
                  text('Apply calendar batch · {}').replaceFirst('{}', label),
                ),
                scrollable: true,
                content: SelectableText(
                  const JsonEncoder.withIndent('  ').convert(preview),
                ),
                actions: [
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(
                      MaterialLocalizations.of(dialog).cancelButtonLabel,
                    ),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(text('Apply batch')),
                  ),
                ],
              ),
            ) ==
            true;
      },
    ),
  );
}

const _range = ['from', 'to'];
const _filter = [..._range, 'tag', 'title', 'id'];
const _eventFields = [
  'title',
  'date',
  'through',
  'start',
  'end',
  'tag',
  'location',
  'description',
];
const _options = <String, (String, List<String>)>{
  'calendars': ('List calendars for the selected saved account.', []),
  'tags': ('List calendar category tags in a date range.', _range),
  'list': ('List calendar events by date, tag, title, or identifier.', _filter),
  'add': ('Preview and add an all-day or timed appointment.', _eventFields),
  'edit': (
    'Edit an event by identifier and day.',
    ['id', 'on', ..._eventFields],
  ),
  'delete': (
    'Preview matching events and ask for confirmation before deleting.',
    _filter,
  ),
  'import': (
    'Preview iCalendar entries and import them after confirmation.',
    ['file', 'from', 'until', 'tag'],
  ),
  'export': (
    'Export matching events to a new iCalendar file.',
    ['file', ..._filter],
  ),
  'holidays': (
    'Preview and add selected Baden-Württemberg holiday sets.',
    [..._range, 'tag', 'set'],
  ),
};

StudioAssistantTools studioCalendarAssistantTools({
  required String account,
  required String? localRoot,
  required DateTime now,
  required bool Function() isCurrent,
  required Future<bool> Function(Object? preview) reviewBatch,
  StudioCalendarCli invoke = _run,
}) {
  final workspace = localRoot == null ? null : DocMcpServer(root: localRoot);
  final allowed = {
    for (final entry in _options.entries)
      if (workspace != null || !entry.value.$2.contains('file'))
        'calendar_${entry.key}': entry,
  };
  late final StudioAssistantTools tools;
  tools = StudioAssistantTools(
    isCurrent: isCurrent,
    descriptors: [
      for (final tool in allowed.entries)
        {
          'name': tool.key,
          'description': tool.value.value.$1,
          'inputSchema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              if (tool.value.key != 'calendars') 'calendar': {'type': 'string'},
              for (final option in tool.value.value.$2)
                option: {'type': 'string'},
            },
            'required': [
              if (tool.value.value.$2.contains('file')) 'file',
              if (tool.value.key == 'edit') ...['id', 'on'],
              if (tool.value.key == 'add') 'title',
            ],
          },
        },
    ],
    call: (name, arguments) async {
      if (!tools.isCurrent()) {
        return {'isError': true, 'error': 'Calendar scope closed.'};
      }
      final tool = allowed[name];
      if (tool == null) {
        return {'isError': true, 'error': 'Unknown calendar tool.'};
      }
      final command = tool.key;
      final options = {
        if (command != 'calendars') 'calendar',
        ...tool.value.$2,
      };
      if (arguments.entries.any(
        (entry) => !options.contains(entry.key) || entry.value is! String,
      )) {
        return {'isError': true, 'error': 'Invalid calendar arguments.'};
      }
      final relativePath = arguments['file'] as String?;
      if (tool.value.$2.contains('file') &&
          (relativePath == null ||
              !relativePath.toLowerCase().endsWith('.ics'))) {
        return {'isError': true, 'error': 'Choose a relative .ics file path.'};
      }
      final file = relativePath == null
          ? null
          : workspace!.resolve(relativePath, output: command == 'export');
      Future<String?> fingerprint() async => command != 'import'
          ? null
          : sha256
                .convert(readInputFile(file!, maxBytes: 8 * 1024 * 1024))
                .toString();
      final input = await fingerprint();
      final argv = [
        'calendar',
        command,
        '--account=$account',
        for (final entry in arguments.entries)
          if (entry.key != 'file') '--${entry.key}=${entry.value}',
      ];
      final batch = const {
        'add',
        'delete',
        'import',
        'holidays',
      }.contains(command);
      String? deleteRevision;
      if (batch) {
        final previewArgs = [
          ...argv,
          if (command != 'delete') '--dry-run',
          ?file,
        ];
        final preview = await invoke(previewArgs, now);
        if (preview.code != 0) return _outcome(preview, file, relativePath);
        if (command == 'delete') {
          final result = preview.result;
          if (result is! Map || result['revision'] is! String) {
            return {
              'isError': true,
              'error': 'Calendar deletion needs a current preview revision.',
            };
          }
          deleteRevision = result['revision'] as String;
        }
        final previewJson = jsonEncode(preview.result);
        if (previewJson.length > 24000) {
          return {
            'isError': true,
            'error':
                'The preview is too large to review. Choose a narrower batch.',
          };
        }
        if (!tools.isCurrent() ||
            !await reviewBatch(preview.result) ||
            !tools.isCurrent()) {
          return {'applied': false};
        }
        final updated = await invoke(previewArgs, now);
        if (!tools.isCurrent() ||
            updated.code != 0 ||
            jsonEncode(updated.result) != previewJson ||
            input != await fingerprint()) {
          return {
            'isError': true,
            'error': 'Calendar or import file changed during review.',
          };
        }
      }
      if (!tools.isCurrent()) {
        return {'isError': true, 'error': 'Calendar scope closed.'};
      }
      final result = await invoke([
        ...argv,
        if (deleteRevision != null) ...[
          '--yes',
          '--expect-revision=$deleteRevision',
        ],
        ?file,
      ], now);
      return _outcome(result, file, relativePath);
    },
  );
  return tools;
}

Map<String, Object?> _outcome(
  ({int code, Object? result, String error}) outcome,
  String? absolute,
  String? relative,
) {
  final result = outcome.result;
  final error = outcome.error;
  return {
    'isError': outcome.code != 0,
    'result': absolute != null && result is Map && result['file'] == absolute
        ? {...result, 'file': relative}
        : result,
    if (error.isNotEmpty)
      'error': absolute == null ? error : error.replaceAll(absolute, relative!),
  };
}
