import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crispoffice_device_policy.dart';

import 'package:path/path.dart' as p;
import 'package:quds_office_engine/quds_office_automation.dart';

import 'ai_origin.dart';
import 'cite.dart';
import 'commands.dart';
import 'contract.dart';
import 'convert.dart';
import 'create.dart';
import 'check.dart';
import 'compare.dart';
import 'merge.dart';
import 'zotero.dart';
import 'edit.dart';
import 'find.dart';
import 'operations.dart';
import 'pdf_page.dart';
import 'limits.dart';
import 'macro_source.dart';
import 'read.dart';
import 'render.dart';
import 'split_join.dart';
import 'word_render.dart';

/// A tool that only reads.
typedef _Handler = Future<DocOutcome> Function(Map<String, Object?> arguments);

final class _Tool {
  const _Tool(
    this.name,
    this.description,
    this.schema,
    this.handler, {
    this.writes = false,
  });
  final String name;
  final String description;
  final Map<String, Object?> schema;
  final _Handler handler;
  final bool writes;
}

/// Extra tools registered by later phases (creation, VBA).
typedef DocMcpToolFactory = List<DocMcpTool> Function(DocMcpServer server);

/// A tool contributed from outside this file.
final class DocMcpTool {
  const DocMcpTool(
    this.name,
    this.description,
    this.schema,
    this.handler, {
    this.writes = false,
  });
  final String name;
  final String description;
  final Map<String, Object?> schema;
  final Future<DocOutcome> Function(Map<String, Object?> arguments) handler;
  final bool writes;
}

/// The `crispoffice mcp` server: the `doc` commands as MCP tools, on files
/// below one workspace root.
final class DocMcpServer {
  DocMcpServer({
    required String root,
    this.write = false,
    this.allowOverwrite = false,
    this.allowNetwork = false,
    this.splitWorkspace = false,
    DocLimits? limits,
    this.fontFiles = const [],
    List<DocMcpTool> extraTools = const [],
  }) : limits = limits ?? DocLimits.defaults(),
       root = _canonicalRoot(root) {
    if (crispOfficeAiAndMcpRestricted) {
      throw const DocException(
        DocErrorCode.permissionDenied,
        'MCP is disabled by your device administrator.',
      );
    }
    _tools = [
      for (final tool in _builtIn())
        if (allowNetwork || !_networkTools.contains(tool.name)) tool,
      for (final tool in extraTools)
        _Tool(
          tool.name,
          tool.description,
          tool.schema,
          tool.handler,
          writes: tool.writes,
        ),
    ];
  }

  /// The canonical workspace root. No path may lead outside it.
  final String root;

  /// Whether the tools that write are offered.
  final bool write;

  /// Whether a write tool can explicitly replace an existing output.
  final bool allowOverwrite;
  final bool allowNetwork;

  /// For hosts that mount separate input and output directories.
  final bool splitWorkspace;
  static const _networkTools = {'office_zotero', 'office_cite'};
  static final _windowsDevice = RegExp(
    r'^(?:con|prn|aux|nul|conin\$|conout\$|com[1-9¹²³]|lpt[1-9¹²³])$',
    caseSensitive: false,
  );

  final DocLimits limits;
  final List<String> fontFiles;
  late final List<_Tool> _tools;

  late final _session = McpToolSession(
    serverName: 'crispoffice-doc',
    instructions: [
      'Use paths relative to the workspace root. Discover available tools '
          'with tools/list.',
      if (splitWorkspace)
        'Read approved inputs under inputs/. Use outputs/ for new files '
            'and for reading earlier results.',
      if (write) ...[
        'Write tools produce separate outputs.',
        if (allowOverwrite)
          'Replacing an output requires force.'
        else
          'Use new output paths.',
        'Call office_inspect before office_apply and pass its revision '
            'as expectRevision.',
      ] else
        'This workspace is read-only.',
      'Use office_macro_compile for inline macro source and office_validate '
          'to check a plan on a copy. Embedded macros are never run.',
    ].join(' '),
    listTools: listTools,
    callTool: callTool,
  );

  /// Handles one JSON-RPC message, or returns null for notifications.
  Future<Map<String, Object?>?> handleMessage(Object? message) =>
      _session.handleMessage(message);

  static String _canonicalRoot(String root) {
    final directory = Directory(root);
    if (!directory.existsSync()) {
      throw DocException(
        DocErrorCode.usage,
        'The root $root is not a directory.',
      );
    }
    return p.normalize(directory.resolveSymbolicLinksSync());
  }

  /// `tools/list`.
  Map<String, Object?> listTools() => {
    'tools': [
      for (final tool in _tools)
        if (write || !tool.writes)
          {
            'name': tool.name,
            'description': tool.description,
            'inputSchema': _toolSchema(tool),
            'annotations': {
              'readOnlyHint': !tool.writes,
              'destructiveHint':
                  tool.writes &&
                  allowOverwrite &&
                  (tool.schema['properties'] as Map?)?.containsKey('force') ==
                      true,
              'idempotentHint': !tool.writes,
              'openWorldHint': _networkTools.contains(tool.name),
            },
          },
    ],
  };

  Map<String, Object?> _toolSchema(_Tool tool) {
    final properties = tool.schema['properties'];
    if (allowOverwrite ||
        properties is! Map ||
        !properties.containsKey('force')) {
      return tool.schema;
    }
    return {
      ...tool.schema,
      'properties': {...properties}..remove('force'),
    };
  }

  /// `tools/call`.
  Future<Map<String, Object?>> callTool(
    String name,
    Map<String, Object?> arguments,
  ) async {
    final tool = _tools.where((t) => t.name == name).firstOrNull;
    if (tool == null || (tool.writes && !write)) {
      if (tool != null) {
        return _error(
          const DocException(
            DocErrorCode.permissionDenied,
            'This tool writes files. Start the server with --write.',
          ),
        );
      }
      throw McpProtocolException(-32602, 'Unknown tool: $name');
    }
    if (tool.writes && !allowOverwrite && arguments['force'] == true) {
      return _error(
        const DocException(
          DocErrorCode.permissionDenied,
          'This workspace can only create new outputs.',
        ),
      );
    }
    try {
      if (crispOfficeAiAndMcpRestricted) {
        throw const DocException(
          DocErrorCode.permissionDenied,
          'MCP is disabled by your device administrator.',
        );
      }
      final outcome = await tool.handler(arguments);
      return _success(outcome);
    } on DocException catch (error) {
      return _error(error);
    } on Object catch (error) {
      return _error(classifyDocError(error));
    }
  }

  static Map<String, Object?> _success(DocOutcome outcome) {
    final result = outcome.result;
    final summary = switch (result['text']) {
      final String text when text.isNotEmpty => text,
      _ => jsonEncode(result),
    };
    return {
      'content': [
        {'type': 'text', 'text': summary},
        for (final warning in outcome.warnings)
          {'type': 'text', 'text': 'Warning: ${warning.message}'},
      ],
      'structuredContent': result,
      'isError': false,
    };
  }

  static Map<String, Object?> _error(DocException error) => {
    'content': [
      {'type': 'text', 'text': '${error.code.code}: ${error.message}'},
    ],
    'structuredContent': {'error': error.toJson()},
    'isError': true,
  };

  /// The absolute path for [value], an argument relative to [root].
  ///
  /// Absolute paths, `..` and symbolic links that lead outside the root are
  /// refused with `path_outside_root`. With [output], the file need not exist
  /// but its folder must, inside the root.
  String resolve(Object? value, {String name = 'path', bool output = false}) {
    if (value is! String || value.trim().isEmpty) {
      throw DocException(DocErrorCode.usage, '$name must be a relative path.');
    }
    final outside = DocException(
      DocErrorCode.pathOutsideRoot,
      '$name must stay inside the workspace root.',
      detail: {name: value},
    );
    if (value.contains('\u0000') ||
        p.isAbsolute(value) ||
        p.windows.isAbsolute(value) ||
        value.startsWith('/') ||
        value.startsWith(r'\') ||
        RegExp(r'^[A-Za-z]:').hasMatch(value)) {
      throw outside;
    }
    final segments = value.split(RegExp(r'[/\\]'));
    if (segments.contains('..')) throw outside;
    if (Platform.isWindows &&
        segments.any(
          (segment) =>
              segment.contains(':') ||
              segment.endsWith('.') ||
              segment.endsWith(' ') ||
              _windowsDevice.hasMatch(segment.split('.').first.trimRight()),
        )) {
      throw outside;
    }
    final joined = p.normalize(p.join(root, value));
    if (!_inside(joined)) throw outside;
    if (splitWorkspace && !_insideExchange(joined, output: output)) {
      throw outside;
    }
    final type = FileSystemEntity.typeSync(joined, followLinks: false);
    if (type == FileSystemEntityType.link ||
        type != FileSystemEntityType.notFound) {
      // Existing paths, links included, must resolve inside the root.
      try {
        final real = p.normalize(File(joined).resolveSymbolicLinksSync());
        if (!_inside(real) ||
            (splitWorkspace && !_insideExchange(real, output: output))) {
          throw outside;
        }
      } on FileSystemException {
        // A dangling link names nothing readable; refuse it for writing.
        if (type == FileSystemEntityType.link) throw outside;
      }
    }
    final parent = Directory(p.dirname(joined));
    if (parent.existsSync()) {
      final real = p.normalize(parent.resolveSymbolicLinksSync());
      if ((!_inside(real) && real != root) ||
          (splitWorkspace &&
              !p.equals(real, root) &&
              !_insideExchange(real, output: output))) {
        throw outside;
      }
    } else if (output) {
      throw DocException(
        DocErrorCode.outputFailed,
        'The folder of $name does not exist.',
        detail: {name: value},
      );
    }
    return joined;
  }

  bool _insideExchange(String path, {required bool output}) {
    final inputs = p.join(root, 'inputs');
    final outputs = p.join(root, 'outputs');
    return p.equals(outputs, path) ||
        p.isWithin(outputs, path) ||
        (!output && (p.equals(inputs, path) || p.isWithin(inputs, path)));
  }

  bool _inside(String path) {
    final a = Platform.isWindows ? path.toLowerCase() : path;
    final b = Platform.isWindows ? root.toLowerCase() : root;
    return a == b || p.isWithin(b, a);
  }

  /// [outcome] with `output` given relative to the root, as it was asked for.
  static DocOutcome relative(DocOutcome outcome, String asked) => DocOutcome({
    ...outcome.result,
    if (outcome.result.containsKey('output')) 'output': asked,
  }, outcome.warnings);

  List<_Tool> _builtIn() => [
    _Tool(
      'office_macro_compile',
      'Compile inline native JSON or bounded Excel, Word or PowerPoint VBA '
          'into an inspectable plan. No document is opened or changed. '
          'Use office_validate with the resulting macro before applying it.',
      docMacroCompileSchema(),
      (args) =>
          runLimited(() => docCompileMacroTool(args), timeout: limits.timeout),
    ),
    _Tool(
      'office_version',
      'Report the CrispOffice document contract and engine version.',
      _object(const {}),
      (_) async => docVersion(),
    ),
    _Tool(
      'office_pdf_page',
      'Read searchable PDF text on one physical page in reading order.',
      _object(
        {
          'path': _pathSchema,
          'page': {'type': 'integer', 'minimum': 1},
          'maxChars': {'type': 'integer', 'minimum': 1, 'maximum': 12000},
        },
        required: ['path', 'page'],
      ),
      (a) => docPdfPage(
        resolve(a['path']),
        page: _int(a, 'page') ?? 0,
        maxChars: _int(a, 'maxChars') ?? 12000,
        limits: limits,
      ),
    ),
    _Tool(
      'office_ai_origin',
      'Verify self-declared CrispOffice AI-origin records in DOCX, ODT or '
          'portable JSON bundles. Reports matching, changedOrUnbound, absent, '
          'malformed or unsupported. Matching hashes do not authenticate '
          'the declaration; absent records do not prove human authorship. '
          'No network requests are made.',
      _object(
        {
          'path': _pathSchema,
          'includeRecords': {
            'type': 'boolean',
            'default': false,
            'description': 'Include parsed declarations without document text.',
          },
        },
        required: ['path'],
      ),
      (a) => docAiOrigin(
        resolve(a['path']),
        limits: limits,
        includeRecords: a['includeRecords'] == true,
      ),
    ),
    _Tool(
      'office_info',
      'Tell what a document is (detected by content), whether it is encrypted '
          'or stores macros, and how many paragraphs, tables, sheets, slides '
          'or pages it has.',
      _object({'path': _pathSchema}, required: ['path']),
      (a) => docInfo(resolve(a['path']), limits: limits),
    ),
    _Tool(
      'office_extract',
      'Return the text of a DOCX, DOC, RTF, ODT, XLSX, XLS, ODS, PPTX, ODP or '
          'PDF file as markdown (headings, lists, tables, links, footnotes), '
          'plain text, or JSON blocks.',
      _object(
        {
          'path': _pathSchema,
          'as': {
            'type': 'string',
            'enum': ['markdown', 'text', 'json'],
            'default': 'markdown',
          },
          'maxChars': {'type': 'integer', 'minimum': 1},
          'sheets': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Sheet names to keep.',
          },
          'range': {
            'type': 'string',
            'description': 'A1 range applied to each sheet, such as A1:F50.',
          },
          'slides': {
            'type': 'array',
            'items': {'type': 'integer', 'minimum': 1},
            'description': 'One-based slide numbers to keep.',
          },
          'include': {
            'type': 'array',
            'items': {
              'type': 'string',
              'enum': ['notes', 'comments', 'headers', 'footnotes'],
            },
            'description': 'Extra content. Default: notes and footnotes.',
          },
        },
        required: ['path'],
      ),
      (a) => docExtract(
        resolve(a['path']),
        limits: limits,
        options: ExtractOptions(
          format: _string(a, 'as') ?? 'markdown',
          maxChars: _int(a, 'maxChars'),
          sheets: _strings(a, 'sheets'),
          range: _string(a, 'range'),
          slides: _ints(a, 'slides')?.toSet(),
          includes: switch (_strings(a, 'include')) {
            null => DocIncludes.standard,
            final names => DocIncludes.parse(
              names,
              (bad) => throw DocException(
                DocErrorCode.usage,
                'Unknown include value "$bad".',
              ),
            ),
          },
        ),
      ),
    ),
    _Tool(
      'office_inspect',
      'Show the addressable structure of a DOCX, XLSX or PPTX file '
          '(paragraphs, tables, sheets, shapes) with the indexes that '
          'operations use, and its revision for office_apply.',
      _object(
        {
          'path': _pathSchema,
          'maxItems': {
            'type': 'integer',
            'minimum': 1,
            'default': docInspectItems,
          },
        },
        required: ['path'],
      ),
      (a) => docInspect(
        resolve(a['path']),
        maxItems: _int(a, 'maxItems') ?? docInspectItems,
        limits: limits,
      ),
    ),
    _Tool(
      'office_find',
      'Find text in a Word, ODT or spreadsheet file: literal or regex, whole '
          'words, and for Word only where it has given formatting (bold, '
          'italic, font, color, highlight, style, heading). Matches carry the '
          'paragraph and offsets that replaceText and runFormat take. Without '
          '"find", returns ranges if match is set or lists the formats in use.',
      _object(
        {
          'path': _pathSchema,
          'find': {'type': 'string'},
          'regex': {'type': 'boolean'},
          'matchCase': {'type': 'boolean'},
          'wholeWord': {'type': 'boolean'},
          'scope': {
            'type': 'string',
            'enum': ['body', 'notes', 'headers', 'comments', 'all'],
          },
          'match': {
            'type': 'object',
            'description':
                'Formatting filter: bold, italic, underline, strike, font, size, '
                'color, highlight, style, paragraphStyle, heading.',
          },
          'limit': {'type': 'integer', 'minimum': 1, 'default': 200},
        },
        required: ['path'],
      ),
      (a) {
        final match = a['match'];
        if (match != null && match is! Map) {
          throw const DocException(
            DocErrorCode.invalidArgument,
            'match must be an object.',
          );
        }
        return docFind(
          resolve(a['path']),
          find: _string(a, 'find'),
          regex: a['regex'] == true,
          matchCase: a['matchCase'] == true,
          wholeWord: a['wholeWord'] == true,
          scope: _string(a, 'scope') ?? 'body',
          match: match == null
              ? const {}
              : Map<String, Object?>.from(match as Map),
          limit: _int(a, 'limit') ?? 200,
          limits: limits,
        );
      },
    ),
    _Tool(
      'office_check',
      'Check a Word, ODT or spreadsheet file for problems to fix before '
          'handing it on: unfilled {{placeholders}}, broken cross-references, '
          'empty headings, broken citations, formula errors after '
          'recalculation, broken names, images without alt text, pending '
          'tracked changes. Issues carry a suggested fix operation when '
          'there is one.',
      _object({'path': _pathSchema}, required: ['path']),
      (a) => docCheck(resolve(a['path']), limits: limits),
    ),
    _Tool(
      'office_diff',
      'Compare two documents (any readable format): a line diff of their '
          'extracted text, and under `structure` what changed besides text '
          '(heading outline, styles in use, tables, pictures, notes, '
          'comments, sections, sheets, names, charts, slides) as '
          'path/before/after entries.',
      _object(
        {
          'before': _pathSchema,
          'after': _pathSchema,
          'structure': {
            'type': 'boolean',
            'description': 'List structural changes (default true).',
          },
        },
        required: ['before', 'after'],
      ),
      (a) => docDiff(
        resolve(a['before'], name: 'before'),
        resolve(a['after'], name: 'after'),
        structure: a['structure'] != false,
        limits: limits,
      ),
    ),
    _Tool(
      'office_compare',
      'Write a redline: a copy of BEFORE (DOCX) in which every difference to '
          'AFTER (any Word document) is a tracked change: words, paragraphs, '
          'paragraph styles and character formatting. Accepting all changes '
          'gives AFTER. With `reviewed` (several copies of BEFORE), all '
          'reviewers\' changes are merged into one document under their '
          'names, with clashes listed in `conflicts`.',
      _object(
        {
          'before': _pathSchema,
          'after': _pathSchema,
          'reviewed': {
            'type': 'array',
            'items': _pathSchema,
            'minItems': 1,
            'maxItems': 20,
            'description': 'Instead of after: several changed copies.',
          },
          'output': _outputSchema,
          'authors': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'One author per copy (default: file names).',
          },
          'author': {
            'type': 'string',
            'description': 'Author of the changes (default CrispOffice).',
          },
          'force': _forceSchema,
        },
        required: ['before', 'output'],
      ),
      (a) async {
        final reviewed = a['reviewed'];
        final copies = <String>[
          if (a['after'] != null) resolve(a['after'], name: 'after'),
          if (reviewed is List)
            for (final path in reviewed) resolve(path, name: 'reviewed'),
        ];
        final authors = a['authors'];
        return relative(
          await docConsolidate(
            resolve(a['before'], name: 'before'),
            copies,
            output: resolve(a['output'], name: 'output', output: true),
            authors: authors is List
                ? authors.whereType<String>().toList()
                : [?_string(a, 'author')],
            force: a['force'] == true,
            limits: limits,
          ),
          a['output']! as String,
        );
      },
      writes: true,
    ),
    _Tool(
      'office_merge',
      'Mail merge: fill a Word template ({{name}} placeholders, «name» tokens, '
          'MERGEFIELD fields) once per record. Records come from a JSON array '
          'file, or CSV/XLSX with a header row. Give `output` for one document '
          'with a page per record, or `outputDirectory` for a file per record '
          'named after `nameField`.',
      _object(
        {
          'path': _pathSchema,
          'data': _pathSchema,
          'output': _outputSchema,
          'outputDirectory': {
            'type': 'string',
            'description': 'An existing folder, relative to the root.',
          },
          'nameField': {'type': 'string'},
          'allowMissing': {'type': 'boolean', 'default': false},
          'force': _forceSchema,
        },
        required: ['path', 'data'],
      ),
      (a) async {
        final directory = a['outputDirectory'] == null
            ? null
            : resolve(
                a['outputDirectory'],
                name: 'outputDirectory',
                output: true,
              );
        final outcome = await docMerge(
          resolve(a['path']),
          data: resolve(a['data'], name: 'data'),
          output: a['output'] == null
              ? null
              : resolve(a['output'], name: 'output', output: true),
          outputDirectory: directory,
          nameField: _string(a, 'nameField'),
          allowMissing: a['allowMissing'] == true,
          force: a['force'] == true,
          limits: limits,
        );
        final outputs = outcome.result['outputs'];
        return DocOutcome({
          ...outcome.result,
          if (a['output'] != null) 'output': a['output'],
          // Report the files as the caller named the folder, not the root.
          if (outputs is List)
            'outputs': [
              for (final path in outputs.cast<String>())
                p.posix.join(a['outputDirectory']! as String, p.basename(path)),
            ],
        }, outcome.warnings);
      },
      writes: true,
    ),
    _Tool(
      'office_zotero',
      'Look up Zotero items by key in the Zotero app on this computer '
          '(library "local", its local API on) or a zotero.org library '
          '("users/ID", "groups/ID"; ZOTERO_API_KEY in the server\'s '
          'environment for private ones), rendered with a CSL style. Returns '
          '`citation` ({items, text}) to pass to docx.citationInsert and '
          '`bibliography` text for docx.bibliographyInsert/Update.',
      _object(
        {
          'keys': {
            'type': 'array',
            'items': {'type': 'string'},
            'minItems': 1,
            'maxItems': 50,
          },
          'library': {'type': 'string', 'default': 'local'},
          'style': {'type': 'string', 'default': 'apa'},
          'locale': {'type': 'string', 'default': 'en-US'},
          'locator': {'type': 'string'},
        },
        required: ['keys'],
      ),
      (a) {
        final keys = a['keys'];
        if (keys is! List || keys.any((k) => k is! String)) {
          throw const DocException(
            DocErrorCode.usage,
            'keys must be a list of Zotero item keys.',
          );
        }
        return docZoteroLookup(
          ZoteroSource.parse(
            _string(a, 'library') ?? 'local',
            apiKey: Platform.environment['ZOTERO_API_KEY'],
          ),
          keys.cast<String>(),
          style: _string(a, 'style') ?? 'apa',
          locale: _string(a, 'locale') ?? 'en-US',
          locator: _string(a, 'locator'),
        );
      },
    ),
    _Tool(
      'office_cite',
      'Look up Zotero items, insert a native Word citation into a new DOCX or ODT '
          'file, and optionally refresh the bibliography.',
      _object(
        {
          'path': _pathSchema,
          'output': _outputSchema,
          'keys': {
            'type': 'array',
            'minItems': 1,
            'maxItems': 50,
            'items': {'type': 'string'},
          },
          'paragraph': {'type': 'integer', 'minimum': 0},
          'offset': {'type': 'integer', 'minimum': 0},
          'library': {'type': 'string', 'default': 'local'},
          'style': {'type': 'string', 'default': 'apa'},
          'locale': {'type': 'string', 'default': 'en-US'},
          'locator': {'type': 'string'},
          'bibliography': {'type': 'boolean'},
          'force': _forceSchema,
        },
        required: ['path', 'output', 'keys', 'paragraph'],
      ),
      (a) async {
        final keys = _strings(a, 'keys');
        final paragraph = _int(a, 'paragraph');
        final offset = _int(a, 'offset');
        if (keys == null ||
            keys.isEmpty ||
            keys.length > 50 ||
            paragraph == null ||
            paragraph < 0 ||
            (offset != null && offset < 0)) {
          throw const DocException(
            DocErrorCode.invalidArgument,
            'Specify Zotero item keys and nonnegative paragraph and offset indexes.',
          );
        }
        return relative(
          await docCite(
            resolve(a['path']),
            output: resolve(a['output'], name: 'output', output: true),
            source: ZoteroSource.parse(
              _string(a, 'library') ?? 'local',
              apiKey: Platform.environment['ZOTERO_API_KEY'],
            ),
            keys: keys,
            paragraph: paragraph,
            offset: offset,
            style: _string(a, 'style') ?? 'apa',
            locale: _string(a, 'locale') ?? 'en-US',
            locator: _string(a, 'locator'),
            bibliography: a['bibliography'] == true,
            force: a['force'] == true,
            limits: limits,
          ),
          a['output']! as String,
        );
      },
      writes: true,
    ),
    _Tool(
      'office_render',
      'Draw one page of a DOCX, DOC, RTF, ODT, XLSX, XLS, ODS, PPTX or PDF '
          'file as a PNG image, to look at its layout. Word files are laid '
          'out as PDF export would print them; a slide is a page.',
      _object(
        {
          'path': _pathSchema,
          'output': {
            ..._outputSchema,
            'description':
                'The new .png file, relative to the workspace '
                'root. It must not exist unless force is true.',
          },
          'page': {
            'type': 'integer',
            'minimum': 1,
            'default': 1,
            'description': 'The page or slide, counted from 1.',
          },
          'dpi': {
            'type': 'number',
            'minimum': docRenderMinDpi,
            'maximum': docRenderMaxDpi,
            'default': 96,
          },
          'force': _forceSchema,
        },
        required: ['path', 'output'],
      ),
      (a) async => relative(
        await docRender(
          resolve(a['path']),
          output: resolve(a['output'], name: 'output', output: true),
          page: _int(a, 'page') ?? 1,
          dpi: switch (a['dpi']) {
            null => 96,
            final num value => value.toDouble(),
            _ => throw const DocException(
              DocErrorCode.usage,
              'dpi must be a number.',
            ),
          },
          force: a['force'] == true,
          limits: limits,
        ),
        a['output']! as String,
      ),
      writes: true,
    ),
    _Tool(
      'office_split',
      'Split a Word document (DOCX, DOC or ODT) into one file per part, '
          'written to an existing folder: parts start at each heading 1 '
          '(by "heading1", default), heading 1 or 2 ("heading2"), section '
          '("section") or page break ("pagebreak"). Each part keeps the '
          'styles, lists, headers, notes and comments of the input. Files are '
          'named <stem>-01-<slug of heading>.',
      _object(
        {
          'path': _pathSchema,
          'outputDirectory': {
            'type': 'string',
            'description': 'An existing folder, relative to the root.',
          },
          'by': {
            'type': 'string',
            'enum': docSplitModes,
            'default': 'heading1',
          },
          'namePattern': {
            'type': 'string',
            'description':
                'File names with {stem}, {n} (part number) and {slug} '
                '(default $docSplitNamePattern).',
          },
          'force': _forceSchema,
        },
        required: ['path', 'outputDirectory'],
      ),
      (a) async {
        final outcome = await docSplit(
          resolve(a['path']),
          outputDirectory: resolve(
            a['outputDirectory'],
            name: 'outputDirectory',
            output: true,
          ),
          by: _string(a, 'by') ?? 'heading1',
          namePattern: _string(a, 'namePattern') ?? docSplitNamePattern,
          force: a['force'] == true,
          limits: limits,
        );
        final outputs = outcome.result['outputs'];
        return DocOutcome({
          ...outcome.result,
          // Report the files as the caller named the folder, not the root.
          if (outputs is List)
            'outputs': [
              for (final path in outputs.cast<String>())
                p.posix.join(a['outputDirectory']! as String, p.basename(path)),
            ],
        }, outcome.warnings);
      },
      writes: true,
    ),
    _Tool(
      'office_join',
      'Append Word documents (DOCX, DOC or ODT) to the first and write the '
          'result. Each starts in a new section with its own page setup, or '
          'after a page break with `pageBreak`. Lists keep their numbering, '
          'missing styles are copied (the first document wins on a clash), '
          'and footnotes, comments, tracked changes and bookmarks are '
          'renumbered.',
      _object(
        {
          'paths': {
            'type': 'array',
            'items': _pathSchema,
            'minItems': 2,
            'maxItems': docJoinMaxInputs,
          },
          'output': _outputSchema,
          'pageBreak': {'type': 'boolean', 'default': false},
          'force': _forceSchema,
        },
        required: ['paths', 'output'],
      ),
      (a) async {
        final paths = a['paths'];
        if (paths is! List || paths.length < 2) {
          throw const DocException(
            DocErrorCode.invalidArgument,
            'paths must list at least two documents.',
          );
        }
        return relative(
          await docJoin(
            [for (final path in paths) resolve(path, name: 'paths')],
            output: resolve(a['output'], name: 'output', output: true),
            pageBreak: a['pageBreak'] == true,
            force: a['force'] == true,
            limits: limits,
          ),
          a['output']! as String,
        );
      },
      writes: true,
    ),
    _Tool(
      'office_operations',
      'List the edit operations for docx, xlsx or pptx with a JSON Schema for '
          'each one. Use them as plan steps: {"tool": "docx.<op>", '
          '"arguments": {...}}.',
      _object({
        'format': {
          'type': 'string',
          'enum': ['docx', 'xlsx', 'pptx'],
        },
        'namesOnly': {'type': 'boolean', 'default': false},
      }),
      (a) async => docOperations(
        format: _string(a, 'format'),
        namesOnly: a['namesOnly'] == true,
      ),
    ),
    _Tool(
      'office_validate',
      'Run a plan on a copy of a DOCX, XLSX or PPTX file and report whether '
          'every step works. Nothing is written.',
      _object(
        {
          'path': _pathSchema,
          'plan': _planSchema,
          'parameters': _parametersSchema,
        },
        required: ['path', 'plan'],
      ),
      (a) => docValidate(
        resolve(a['path']),
        plan: _plan(a['plan']),
        parameters: _parameters(a['parameters']),
        limits: limits,
      ),
    ),
    _Tool(
      'office_apply',
      'Run a plan on a DOCX, XLSX or PPTX file and write the result to a new '
          'file. If any step fails, nothing is written. The input never '
          'changes.',
      _object(
        {
          'path': _pathSchema,
          'output': _outputSchema,
          'plan': _planSchema,
          'parameters': _parametersSchema,
          'expectRevision': {
            'type': 'string',
            'description': 'The revision from office_inspect.',
          },
          'force': _forceSchema,
        },
        required: ['path', 'output', 'plan'],
      ),
      (a) async => relative(
        await docApply(
          resolve(a['path']),
          output: resolve(a['output'], name: 'output', output: true),
          plan: _plan(a['plan']),
          parameters: _parameters(a['parameters']),
          expectRevision: _string(a, 'expectRevision'),
          force: a['force'] == true,
          limits: limits,
        ),
        a['output']! as String,
      ),
      writes: true,
    ),
    _Tool(
      'office_convert',
      'Write a document in another format, chosen by the output extension: '
          'doc/dot/rtf to docx, docx/doc/rtf/odt to pdf, odt and docx to each '
          'other, any Word document to a self-contained html page, xlsx/xls/ods '
          'to csv, xls/ods to xlsx, pptx to odp.',
      _object(
        {'path': _pathSchema, 'output': _outputSchema, 'force': _forceSchema},
        required: ['path', 'output'],
      ),
      (a) async => relative(
        await docConvert(
          resolve(a['path']),
          output: resolve(a['output'], name: 'output', output: true),
          force: a['force'] == true,
          fontFiles: fontFiles,
          limits: limits,
        ),
        a['output']! as String,
      ),
      writes: true,
    ),
    _Tool(
      'office_create',
      'Create a new document: DOCX from markdown (headings, paragraphs, '
          'bold, italic, links, nested lists, tables, footnotes [^1]), XLSX '
          'from CSV or [{sheet, rows}], or PPTX from [{title, bullets, notes}]. '
          'Give exactly one of markdown, rows or outline.',
      _object(
        {
          'output': _outputSchema,
          'markdown': {'type': 'string', 'description': 'Markdown for a DOCX.'},
          'rows': {
            'description':
                'CSV text, or [{"sheet": "Name", "rows": [[...]]}] for an XLSX.',
            'type': ['string', 'array'],
          },
          'outline': {
            'type': 'array',
            'description': 'Slides for a PPTX.',
            'items': {
              'type': 'object',
              'properties': {
                'title': {'type': 'string'},
                'bullets': {
                  'type': 'array',
                  'items': {'type': 'string'},
                },
                'notes': {'type': 'string'},
              },
              'required': ['title'],
            },
          },
          'template': {
            'type': 'string',
            'description':
                'A DOCX or DOTX below the root whose styles the new DOCX uses.',
          },
          'force': _forceSchema,
        },
        required: ['output'],
      ),
      (a) async {
        final given = [
          for (final key in ['markdown', 'rows', 'outline'])
            if (a[key] != null) key,
        ];
        if (given.length != 1) {
          throw const DocException(
            DocErrorCode.usage,
            'Give exactly one of markdown, rows or outline.',
          );
        }
        final kind = DocCreateSource.values.byName(given.single);
        final value = a[given.single];
        return relative(
          await docCreate(
            output: resolve(a['output'], name: 'output', output: true),
            kind: kind,
            source: value is String ? value : jsonEncode(value),
            template: a['template'] == null
                ? null
                : resolve(a['template'], name: 'template'),
            force: a['force'] == true,
            limits: limits,
          ),
          a['output']! as String,
        );
      },
      writes: true,
    ),
    _Tool(
      'office_vba',
      'Compile VBA source (a bounded subset of Excel, Word or PowerPoint VBA) '
          'and run it on a copy of a DOCX, XLSX or PPTX file, written to a new '
          'file. Macros stored in documents are never run.',
      _object(
        {
          'path': _pathSchema,
          'output': _outputSchema,
          'source': {'type': 'string', 'description': 'The VBA module source.'},
          'dialect': {
            'type': 'string',
            'enum': ['excel', 'word', 'powerpoint'],
            'description': 'Defaults to the one that fits the document.',
          },
          'entry': {'type': 'string', 'default': 'Main'},
          'expectRevision': {
            'type': 'string',
            'description': 'The revision from office_inspect.',
          },
          'force': _forceSchema,
        },
        required: ['path', 'output', 'source'],
      ),
      (a) async => relative(
        await docVba(
          resolve(a['path']),
          output: resolve(a['output'], name: 'output', output: true),
          source: _string(a, 'source') ?? '',
          dialect: _string(a, 'dialect'),
          entry: _string(a, 'entry') ?? 'Main',
          expectRevision: _string(a, 'expectRevision'),
          force: a['force'] == true,
          limits: limits,
        ),
        a['output']! as String,
      ),
      writes: true,
    ),
  ];
}

const _pathSchema = {
  'type': 'string',
  'description': 'A file path relative to the workspace root.',
};

const _outputSchema = {
  'type': 'string',
  'description':
      'The new file, relative to the workspace root. It must not exist '
      'unless force is true, and must not be the input.',
};

const _forceSchema = {
  'type': 'boolean',
  'default': false,
  'description': 'Replace the output if it exists.',
};

const _planSchema = {
  'type': 'object',
  'description':
      'A plan: {"version": 1, "name": "...", "format": "docx"|"xlsx"|"pptx", '
      '"steps": [{"tool": "docx.replaceText", "arguments": {...}}]}. See '
      'office_operations for the tools and their arguments. An '
      'ExcelLLMAddin steering task {"ops": [{"op": "set_value", ...}]} is '
      'accepted too; its "assert" ops are checked before anything is written.',
};

const _parametersSchema = {
  'type': 'object',
  'description': 'Literal values for any parameters declared in the plan.',
};

Map<String, Object?> _parameters(Object? value) => switch (value) {
  null => const {},
  final Map<String, Object?> values => values,
  _ => throw const DocException(
    DocErrorCode.usage,
    'parameters must be an object.',
  ),
};

Map<String, Object?> _object(
  Map<String, Object?> properties, {
  List<String> required = const [],
}) => {
  'type': 'object',
  'properties': properties,
  'required': required,
  'additionalProperties': false,
};

String? _string(Map<String, Object?> a, String key) => switch (a[key]) {
  null => null,
  final String value => value,
  _ => throw DocException(DocErrorCode.usage, '$key must be a string.'),
};

int? _int(Map<String, Object?> a, String key) => switch (a[key]) {
  null => null,
  final int value => value,
  final double value when value == value.roundToDouble() => value.toInt(),
  _ => throw DocException(DocErrorCode.usage, '$key must be an integer.'),
};

List<String>? _strings(Map<String, Object?> a, String key) => switch (a[key]) {
  null => null,
  final List<Object?> list when list.every((e) => e is String) =>
    list.cast<String>(),
  _ => throw DocException(
    DocErrorCode.usage,
    '$key must be a list of strings.',
  ),
};

List<int>? _ints(Map<String, Object?> a, String key) => switch (a[key]) {
  null => null,
  final List<Object?> list when list.every((e) => e is int) => list.cast<int>(),
  _ => throw DocException(
    DocErrorCode.usage,
    '$key must be a list of integers.',
  ),
};

String _plan(Object? value) => switch (value) {
  final Map<String, Object?> plan => jsonEncode(plan),
  final String plan => plan,
  _ => throw const DocException(DocErrorCode.usage, 'plan must be an object.'),
};

/// Runs [server] over newline-delimited JSON-RPC on [input] and [output], one
/// request at a time, until [input] ends.
Future<void> serveDocMcp(
  DocMcpServer server, {
  Stream<List<int>>? input,
  IOSink? output,
}) async {
  final sink = output ?? stdout;
  const maxMessage = 4 * 1024 * 1024;
  await for (final line in _lines(input ?? stdin, maxMessage)) {
    Map<String, Object?>? response;
    if (line == null) {
      response = McpToolSession.protocolError(-32600, 'Request is too large');
    } else {
      Object? request;
      try {
        request = jsonDecode(utf8.decode(line));
      } on FormatException {
        response = McpToolSession.protocolError(-32700, 'Invalid JSON');
      }
      response ??= await server.handleMessage(request);
    }
    if (response != null) sink.writeln(jsonEncode(response));
    await sink.flush();
  }
}

Stream<Uint8List?> _lines(Stream<List<int>> input, int limit) async* {
  final line = BytesBuilder(copy: false);
  var oversized = false;
  await for (final chunk in input) {
    var start = 0;
    while (start < chunk.length) {
      final newline = chunk.indexOf(10, start);
      final end = newline < 0 ? chunk.length : newline;
      if (!oversized) {
        if (line.length + end - start > limit) {
          line.clear();
          oversized = true;
        } else {
          line.add(chunk.sublist(start, end));
        }
      }
      if (newline >= 0) {
        final bytes = line.takeBytes();
        if (oversized) {
          yield null;
        } else if (bytes.any((b) => b != 13 && b != 32)) {
          yield bytes;
        }
        oversized = false;
      }
      start = newline < 0 ? chunk.length : newline + 1;
    }
  }
  if (oversized) {
    yield null;
  } else if (line.length > 0) {
    yield line.takeBytes();
  }
}
