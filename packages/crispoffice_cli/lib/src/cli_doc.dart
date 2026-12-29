part of 'cli.dart';

/// Ends a `doc` command with the exit code of its contract.
final class _DocExit implements Exception {
  const _DocExit(this.code);
  final int code;
}

/// A `doc` command: one call into the shared core, printed as one JSON
/// envelope with `--json`, or for people without it.
abstract class _DocCommand extends _Command {
  _DocCommand(super.context);

  /// The limits every reading command accepts.
  void addLimits() {
    argParser
      ..addOption('max-bytes', help: 'Lower the input size limit (bytes).')
      ..addOption('timeout-ms', help: 'Lower the time limit (milliseconds).');
  }

  Future<DocOutcome> execute();

  /// Prints [outcome] for people.
  void describe(DocOutcome outcome);

  DocLimits get limits => DocLimits.lowered(
    maxBytes: _integer('max-bytes'),
    timeoutMs: _integer('timeout-ms'),
    maxSteps: argParser.options.containsKey('max-steps')
        ? _integer('max-steps')
        : null,
  );

  int? _integer(String name) {
    if (!argParser.options.containsKey(name)) return null;
    final value = option(name);
    if (value == null) return null;
    final parsed = int.tryParse(value.trim());
    if (parsed == null) {
      throw DocException(DocErrorCode.usage, '--$name must be a number.');
    }
    return parsed;
  }

  /// The text of `--NAME FILE`, or stdin for `-`.
  Future<String> textOption(String name) async {
    final value = option(name);
    if (value == null || value.isEmpty) {
      throw DocException(DocErrorCode.usage, '--$name FILE or - is required.');
    }
    if (value == '-') return context.readStdin();
    return readTextFile(value);
  }

  Map<String, Object?> readMacroParameters() {
    final path = option('parameters');
    if (path == null) return const {};
    try {
      final values = jsonDecode(readTextFile(path));
      if (values is Map<String, Object?>) return values;
    } on FormatException {
      // Use the ordinary document error envelope.
    }
    throw const DocException(
      DocErrorCode.usage,
      '--parameters must name a file containing a JSON object.',
    );
  }

  /// The single positional input.
  String get input {
    final rest = argResults!.rest;
    if (rest.length != 1) {
      throw DocException(
        DocErrorCode.usage,
        'Expected exactly one input file, got ${rest.length}.',
      );
    }
    return rest.single;
  }

  @override
  Future<void> run() async {
    try {
      final outcome = await execute();
      if (asJson) {
        context.out.writeln(jsonEncode(outcome.envelope(name)));
      } else {
        describe(outcome);
        for (final warning in outcome.warnings) {
          context.errors.writeln('warning: ${warning.message}');
        }
      }
    } on DocException catch (error) {
      if (asJson) {
        context.out.writeln(jsonEncode(docFailure(name, error)));
      } else {
        context.errors.writeln('crispoffice doc $name: ${error.message}');
      }
      throw _DocExit(error.exitCode);
    }
  }
}

final class _DocVersion extends _DocCommand {
  _DocVersion(super.context);
  @override
  final name = 'version';
  @override
  final description = 'Show the document contract and engine version.';

  @override
  Future<DocOutcome> execute() async => docVersion();

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    context.out
      ..writeln('Contract: ${result['contract']}')
      ..writeln('Version:  ${result['version']}')
      ..writeln('Engine:   ${result['engineVersion']}');
    if (result['gitHash'] case final String hash) {
      context.out.writeln('Commit:   $hash');
    }
  }
}

final class _DocPolicy extends _DocCommand {
  _DocPolicy(super.context);
  @override
  final name = 'policy';
  @override
  final description = 'Show whether the device restricts AI and MCP access.';

  @override
  Future<DocOutcome> execute() async =>
      DocOutcome({'aiAndMcpRestricted': crispOfficeAiAndMcpRestricted});

  @override
  void describe(DocOutcome outcome) {
    final restricted = outcome.result['aiAndMcpRestricted'] == true;
    context.out.writeln(
      restricted
          ? 'AI and MCP are restricted on this device.'
          : 'No device restriction on AI and MCP is active.',
    );
  }
}

final class _DocInfo extends _DocCommand {
  _DocInfo(super.context) {
    addLimits();
  }
  @override
  final name = 'info';
  @override
  final description = 'Show what a document is and how much it holds.';
  @override
  String get invocation => 'crispoffice doc info IN';

  @override
  Future<DocOutcome> execute() => docInfo(input, limits: limits);

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    final counts = result['counts']! as Map<String, Object?>;
    context.out
      ..writeln('Kind:       ${result['kind']} (by ${result['detectedBy']})')
      ..writeln('Size:       ${result['bytes']} bytes')
      ..writeln('Encrypted:  ${result['encrypted'] == true ? 'yes' : 'no'}')
      ..writeln(
        'Macros:     ${result['hasEmbeddedMacros'] == true ? 'stored (never run)' : 'none'}',
      );
    for (final entry in counts.entries) {
      if (entry.value != 0) {
        context.out.writeln(
          '${'${entry.key[0].toUpperCase()}${entry.key.substring(1)}:'.padRight(12)}${entry.value}',
        );
      }
    }
  }
}

final class _DocOrigin extends _DocCommand {
  _DocOrigin(super.context) {
    argParser.addFlag(
      'records',
      negatable: false,
      help: 'Include parsed AI-origin declarations without document text.',
    );
    addLimits();
  }
  @override
  final name = 'origin';
  @override
  final description =
      'Verify self-declared AI-origin records in DOCX, ODT or JSON bundles.';
  @override
  String get invocation => 'crispoffice doc origin IN [--records]';

  @override
  Future<DocOutcome> execute() => docAiOrigin(
    input,
    limits: limits,
    includeRecords: argResults!.flag('records'),
  );

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    context.out
      ..writeln('AI-origin status: ${result['status']}')
      ..writeln(result['text']);
    if (result['records'] case final Map<String, Object?> records) {
      context.out.writeln(const JsonEncoder.withIndent('  ').convert(records));
    }
  }
}

final class _DocPdfPage extends _DocCommand {
  _DocPdfPage(super.context) {
    argParser
      ..addOption(
        'page',
        defaultsTo: '1',
        help: 'One-based physical page number.',
      )
      ..addOption(
        'max-chars',
        defaultsTo: '12000',
        help: 'Maximum text length.',
      );
    addLimits();
  }

  @override
  final name = 'pdf-page';
  @override
  final description = 'Read one PDF page in reading order.';
  @override
  String get invocation => 'crispoffice doc pdf-page IN [--page N]';
  @override
  Future<DocOutcome> execute() => docPdfPage(
    input,
    page: int.tryParse(option('page') ?? '') ?? 0,
    maxChars: int.tryParse(option('max-chars') ?? '') ?? 0,
    limits: limits,
  );
  @override
  void describe(DocOutcome outcome) =>
      context.out.writeln(outcome.result['text']);
}

final class _DocExtract extends _DocCommand {
  _DocExtract(super.context) {
    argParser
      ..addOption(
        'as',
        allowed: ['text', 'markdown', 'json'],
        defaultsTo: 'markdown',
        help: 'Output form.',
      )
      ..addOption('max-chars', help: 'Cut the text after this many characters.')
      ..addOption('sheets', help: 'Only these sheets, comma-separated.')
      ..addOption('range', help: 'Only this A1 range of each sheet.')
      ..addOption('slides', help: 'Only these slides, such as 1-5 or 2,4.')
      ..addOption(
        'include',
        help:
            'Extra content: notes,comments,headers,footnotes. '
            'Default: notes,footnotes.',
      );
    addLimits();
  }
  @override
  final name = 'extract';
  @override
  final description = 'Print the text of a document as markdown, text or JSON.';
  @override
  String get invocation => 'crispoffice doc extract IN [options]';

  @override
  Future<DocOutcome> execute() {
    final include = option('include');
    final slides = option('slides');
    final sheets = option('sheets');
    return docExtract(
      input,
      limits: limits,
      options: ExtractOptions(
        format: option('as') ?? 'markdown',
        maxChars: _integer('max-chars'),
        sheets: sheets?.split(',').where((s) => s.trim().isNotEmpty).toList(),
        range: option('range'),
        slides: slides == null ? null : _slideNumbers(slides),
        includes: include == null
            ? DocIncludes.standard
            : DocIncludes.parse(
                include.split(','),
                (bad) => throw DocException(
                  DocErrorCode.usage,
                  'Unknown --include value "$bad". '
                  'Use notes, comments, headers or footnotes.',
                ),
              ),
      ),
    );
  }

  @override
  void describe(DocOutcome outcome) {
    context.out.writeln(outcome.result['text']);
    if (outcome.result['truncated'] == true) {
      context.errors.writeln('(cut at --max-chars)');
    }
  }
}

/// `1-5`, `2,4` or `1-3,7`.
Set<int> _slideNumbers(String value) {
  final numbers = <int>{};
  for (final part in value.split(',')) {
    final clean = part.trim();
    if (clean.isEmpty) continue;
    final range = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(clean);
    final single = int.tryParse(clean);
    if (range != null) {
      final from = int.parse(range[1]!);
      final to = int.parse(range[2]!);
      if (from < 1 || to < from || to - from > 10000) {
        throw DocException(DocErrorCode.usage, 'Invalid slide range "$clean".');
      }
      for (var n = from; n <= to; n++) {
        numbers.add(n);
      }
    } else if (single != null && single >= 1) {
      numbers.add(single);
    } else {
      throw DocException(DocErrorCode.usage, 'Invalid slide number "$clean".');
    }
  }
  if (numbers.isEmpty) {
    throw const DocException(DocErrorCode.usage, '--slides is empty.');
  }
  return numbers;
}

/// A command that writes `-o OUT`.
abstract class _DocWriteCommand extends _DocCommand {
  _DocWriteCommand(super.context) {
    argParser
      ..addOption('output', abbr: 'o', help: 'The new file to write.')
      ..addFlag('force', negatable: false, help: 'Replace OUT if it exists.');
  }

  String get output {
    final value = option('output');
    if (value == null || value.trim().isEmpty) {
      throw const DocException(DocErrorCode.usage, '-o OUT is required.');
    }
    return value;
  }

  bool get force => argResults!.flag('force');

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    context.out.writeln('Wrote ${result['output']}');
    final limitations = result['limitations'];
    if (limitations is List && limitations.isNotEmpty) {
      context.out.writeln('Not kept: ${limitations.join(', ')}');
    }
  }
}

final class _DocInspect extends _DocCommand {
  _DocInspect(super.context) {
    argParser.addOption(
      'max-items',
      help: 'Keep at most this many items per list (default $docInspectItems).',
    );
    addLimits();
  }
  @override
  final name = 'inspect';
  @override
  final description =
      'Show the paragraphs, tables, sheets or shapes that operations address.';
  @override
  String get invocation => 'crispoffice doc inspect IN';

  @override
  Future<DocOutcome> execute() => docInspect(
    input,
    maxItems: _integer('max-items') ?? docInspectItems,
    limits: limits,
  );

  @override
  void describe(DocOutcome outcome) => context.out.writeln(
    const JsonEncoder.withIndent('  ').convert(outcome.result),
  );
}

final class _DocValidate extends _DocCommand {
  _DocValidate(super.context) {
    argParser
      ..addOption('plan', help: 'The plan as a JSON file, or - for stdin.')
      ..addOption(
        'parameters',
        help: 'JSON file with declared parameter values.',
      )
      ..addOption('max-steps', help: 'Lower the step limit.');
    addLimits();
  }
  @override
  final name = 'validate';
  @override
  final description = 'Check a plan against a document without writing.';
  @override
  String get invocation => 'crispoffice doc validate IN --plan FILE|-';

  @override
  Future<DocOutcome> execute() async => docValidate(
    input,
    plan: await textOption('plan'),
    parameters: readMacroParameters(),
    limits: limits,
  );

  @override
  void describe(DocOutcome outcome) => context.out.writeln(
    'The plan is valid: ${outcome.result['steps']} steps.',
  );
}

final class _DocApply extends _DocWriteCommand {
  _DocApply(super.context) {
    argParser
      ..addOption('plan', help: 'The plan as a JSON file, or - for stdin.')
      ..addOption(
        'parameters',
        help: 'JSON file with declared parameter values.',
      )
      ..addOption(
        'expect-revision',
        help: 'Fail if the input no longer has this revision from inspect.',
      )
      ..addOption('max-steps', help: 'Lower the step limit.');
    addLimits();
  }
  @override
  final name = 'apply';
  @override
  final description = 'Run a plan and write the result to a new file.';
  @override
  String get invocation => 'crispoffice doc apply IN -o OUT --plan FILE|-';

  @override
  Future<DocOutcome> execute() async => docApply(
    input,
    output: output,
    plan: await textOption('plan'),
    parameters: readMacroParameters(),
    expectRevision: option('expect-revision'),
    force: force,
    limits: limits,
  );
}

final class _DocConvert extends _DocWriteCommand {
  _DocConvert(super.context) {
    argParser.addMultiOption(
      'font',
      help: 'TrueType font for PDF output (default: system fonts).',
    );
    addLimits();
  }
  @override
  final name = 'convert';
  @override
  final description = 'Write a document in another format, named by OUT.';
  @override
  String get invocation => 'crispoffice doc convert IN -o OUT';

  @override
  Future<DocOutcome> execute() => docConvert(
    input,
    output: output,
    force: force,
    fontFiles: argResults!.multiOption('font'),
    limits: limits,
  );
}

final class _DocOperations extends _DocCommand {
  _DocOperations(super.context) {
    argParser
      ..addOption('format', allowed: ['docx', 'xlsx', 'pptx'])
      ..addFlag('names-only', negatable: false, help: 'Only the names.');
  }
  @override
  final name = 'operations';
  @override
  final description = 'List edit operations with a JSON Schema for each.';

  @override
  Future<DocOutcome> execute() async => docOperations(
    format: option('format'),
    namesOnly: argResults!.flag('names-only'),
  );

  @override
  void describe(DocOutcome outcome) {
    for (final MapEntry(key: format, value: operations)
        in outcome.result.entries) {
      context.out.writeln('$format:');
      if (operations is List) {
        for (final name in operations) {
          context.out.writeln('  $name');
        }
      } else if (operations is Map) {
        for (final MapEntry(key: name, value: entry) in operations.entries) {
          context.out.writeln(
            '  ${'$name'.padRight(28)}${(entry as Map)['description']}',
          );
        }
      }
    }
  }
}

/// `crispoffice mcp`: the document commands as an MCP stdio server.
final class _Mcp extends _Command {
  _Mcp(super.context) {
    argParser
      ..addOption('root', help: 'The workspace folder. Paths stay inside it.')
      ..addFlag(
        'write',
        negatable: false,
        help: 'Offer the tools that write new files.',
      )
      ..addFlag(
        'allow-overwrite',
        negatable: false,
        help:
            'With --write, allow a tool to replace a distinct output when it passes force.',
      )
      ..addFlag(
        'allow-network',
        negatable: false,
        help: 'Opt in to the Zotero network tools.',
      )
      ..addFlag(
        'productivity',
        negatable: false,
        help:
            'Opt in to read-only Mail, Calendar, Contacts, Tasks, and Notes MCP tools.',
      )
      ..addFlag(
        'split-workspace',
        negatable: false,
        help: 'Read inputs/ and outputs/. Create files under outputs/.',
      )
      ..addOption('max-bytes', help: 'Lower the input size limit (bytes).')
      ..addOption('timeout-ms', help: 'Lower the time limit (milliseconds).')
      ..addMultiOption('font', help: 'TrueType font for PDF output.');
  }
  @override
  final name = 'mcp';
  @override
  final description =
      'Serve the document commands over MCP (stdio), below --root.';

  @override
  Future<void> run() async {
    final root = option('root');
    if (root == null || root.trim().isEmpty) {
      usageException('--root is required.');
    }
    final write = argResults!.flag('write');
    final allowOverwrite = argResults!.flag('allow-overwrite');
    if (allowOverwrite && !write) {
      usageException('--allow-overwrite requires --write.');
    }
    int? number(String name) {
      final value = option(name);
      if (value == null) return null;
      return int.tryParse(value) ?? usageException('--$name must be a number.');
    }

    final productivity = argResults!.flag('productivity');
    final DocMcpServer server;
    try {
      server = DocMcpServer(
        root: root,
        write: write,
        allowOverwrite: allowOverwrite,
        allowNetwork: argResults!.flag('allow-network'),
        splitWorkspace: argResults!.flag('split-workspace'),
        limits: DocLimits.lowered(
          maxBytes: number('max-bytes'),
          timeoutMs: number('timeout-ms'),
        ),
        fontFiles: argResults!.multiOption('font'),
        extraTools: productivity ? _buildProductivityMcpTools(context) : const [],
      );
    } on DocException catch (error) {
      usageException(error.message);
    }
    final mode = switch ((write, allowOverwrite)) {
      (true, true) => 'overwrite enabled',
      (true, false) => 'create-only',
      _ => 'read-only',
    };
    final scope = productivity ? '$mode + productivity' : mode;
    context.errors.writeln('crispoffice mcp: serving ${server.root} ($scope)');
    await serveDocMcp(server);
  }
}

final class _DocCreate extends _DocWriteCommand {
  _DocCreate(super.context) {
    argParser
      ..addOption('from-markdown', help: 'Markdown file, or - (DOCX).')
      ..addOption(
        'from-rows',
        help: 'CSV or JSON [{sheet, rows}], or - (XLSX).',
      )
      ..addOption(
        'from-outline',
        help: 'JSON [{title, bullets, notes}], or - (PPTX).',
      )
      ..addOption('template', help: 'DOCX or DOTX whose styles to use.');
    addLimits();
  }
  @override
  final name = 'create';
  @override
  final description =
      'Create a DOCX, XLSX or PPTX from markdown, rows or an outline.';
  @override
  String get invocation =>
      'crispoffice doc create -o OUT --from-markdown|--from-rows|--from-outline FILE|-';

  @override
  Future<DocOutcome> execute() async {
    if (argResults!.rest.isNotEmpty) {
      throw const DocException(
        DocErrorCode.usage,
        'create takes no input file; use --from-markdown, --from-rows or '
        '--from-outline.',
      );
    }
    final given = [
      for (final source in DocCreateSource.values)
        if (option('from-${source.name}') != null) source,
    ];
    if (given.length != 1) {
      throw const DocException(
        DocErrorCode.usage,
        'Give exactly one of --from-markdown, --from-rows or --from-outline.',
      );
    }
    final kind = given.single;
    final value = option('from-${kind.name}')!;
    return docCreate(
      output: output,
      kind: kind,
      source: value == '-'
          ? await context.readStdin()
          : readTextFile(value, maxBytes: docCreateSourceLimit),
      template: option('template'),
      force: force,
      limits: limits,
    );
  }
}

final class _DocCompileMacro extends _DocCommand {
  _DocCompileMacro(super.context) {
    argParser
      ..addOption('format', allowed: ['docx', 'xlsx', 'pptx'], mandatory: true)
      ..addOption(
        'language',
        allowed: ['quds-json', 'vba-excel', 'vba-word', 'vba-powerpoint'],
        defaultsTo: 'quds-json',
      )
      ..addOption('source', help: 'Source file or - for stdin.')
      ..addOption('entry', defaultsTo: 'Main')
      ..addOption('timeout-ms', help: 'Lower the compilation time limit.');
  }

  @override
  final name = 'compile-macro';
  @override
  final description = 'Compile explicit source into a native macro plan.';

  @override
  Future<DocOutcome> execute() async {
    if (argResults!.rest.isNotEmpty) {
      throw const DocException(
        DocErrorCode.usage,
        'Pass source with --source.',
      );
    }
    final source = {
      'format': option('format'),
      'language': option('language'),
      'source': await textOption('source'),
      'entryPoint': option('entry'),
    };
    return runLimited(() => docCompileMacro(source), timeout: limits.timeout);
  }

  @override
  void describe(DocOutcome outcome) => context.out.writeln(
    const JsonEncoder.withIndent('  ').convert(outcome.result['macro']),
  );
}

final class _DocVba extends _DocWriteCommand {
  _DocVba(super.context) {
    argParser
      ..addOption('source', help: 'The VBA module (.bas), or - for stdin.')
      ..addOption('dialect', allowed: ['excel', 'word', 'powerpoint'])
      ..addOption('entry', defaultsTo: 'Main', help: 'The Sub to run.')
      ..addOption(
        'expect-revision',
        help: 'Fail if the input no longer has this revision from inspect.',
      )
      ..addOption('max-steps', help: 'Lower the step limit.');
    addLimits();
  }
  @override
  final name = 'vba';
  @override
  final description =
      'Run VBA source on a copy of a document. Stored macros never run.';
  @override
  String get invocation => 'crispoffice doc vba IN -o OUT --source FILE|-';

  @override
  Future<DocOutcome> execute() async => docVba(
    input,
    output: output,
    source: await textOption('source'),
    dialect: option('dialect'),
    entry: option('entry') ?? 'Main',
    expectRevision: option('expect-revision'),
    force: force,
    limits: limits,
  );
}

final class _DocFind extends _DocCommand {
  _DocFind(super.context) {
    argParser
      ..addOption(
        'find',
        abbr: 'f',
        help: 'The text, or a pattern with --regex.',
      )
      ..addFlag('regex', negatable: false)
      ..addFlag('match-case', negatable: false)
      ..addFlag('whole-word', negatable: false)
      ..addOption(
        'scope',
        allowed: ['body', 'notes', 'headers', 'comments', 'all'],
        defaultsTo: 'body',
      )
      ..addOption(
        'match',
        help: 'Formatting filter as JSON, e.g. \'{"bold": true}\'.',
      )
      ..addOption('limit', help: 'At most this many matches (default 200).');
    addLimits();
  }
  @override
  final name = 'find';
  @override
  final description =
      'Find text or styled ranges. Omit --find and --match to list formats in use.';
  @override
  String get invocation => 'crispoffice doc find IN [--find TEXT]';

  @override
  Future<DocOutcome> execute() {
    final raw = option('match');
    Map<String, Object?> match = const {};
    if (raw != null) {
      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        throw const DocException(DocErrorCode.usage, '--match is not JSON.');
      }
      if (decoded is! Map) {
        throw const DocException(
          DocErrorCode.usage,
          '--match must be an object.',
        );
      }
      match = Map<String, Object?>.from(decoded);
    }
    return docFind(
      input,
      find: option('find'),
      regex: argResults!.flag('regex'),
      matchCase: argResults!.flag('match-case'),
      wholeWord: argResults!.flag('whole-word'),
      scope: option('scope') ?? 'body',
      match: match,
      limit: _integer('limit') ?? 200,
      limits: limits,
    );
  }

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    final formats = result['formats'];
    if (formats is List) {
      for (final format in formats) {
        context.out.writeln(jsonEncode(format));
      }
      return;
    }
    for (final match in result['matches']! as List) {
      final m = match! as Map;
      final where = m.containsKey('cell')
          ? '${m['sheet']}!${m['cell']}'
          : [
              if (m['story'] != null) '${m['story']}',
              if (m['note'] != null) 'note ${m['note']}',
              if (m['section'] != null) 'section ${m['section']}',
              if (m['comment'] != null) 'comment ${m['comment']}',
              '¶${m['paragraph']}:${m['start']}-${m['end']}',
            ].join(' ');
      context.out.writeln('$where\t${m['context'] ?? m['value']}');
    }
    if (result['truncated'] == true) {
      context.errors.writeln('More matches were found; raise --limit.');
    }
  }
}

final class _DocDiff extends _DocCommand {
  _DocDiff(super.context) {
    argParser.addFlag(
      'structure',
      defaultsTo: true,
      help:
          'Also list structural changes: headings, styles, tables, '
          'pictures, notes, sheets, names, charts, slides.',
    );
    addLimits();
  }
  @override
  final name = 'diff';
  @override
  final description = 'Compare the text and structure of two documents.';
  @override
  String get invocation => 'crispoffice doc diff BEFORE AFTER';

  @override
  Future<DocOutcome> execute() {
    final rest = argResults!.rest;
    if (rest.length != 2) {
      throw const DocException(
        DocErrorCode.usage,
        'diff takes two files: BEFORE AFTER.',
      );
    }
    return docDiff(
      rest[0],
      rest[1],
      structure: argResults!.flag('structure'),
      limits: limits,
    );
  }

  @override
  void describe(DocOutcome outcome) {
    context.out.write(outcome.result['diff']! as String);
    final structure = outcome.result['structure'];
    if (structure is List && structure.isNotEmpty) {
      context.out.writeln('Structure:');
      for (final change in structure.whereType<Map<Object?, Object?>>()) {
        context.out.writeln(
          '  ${change['path']}: ${jsonEncode(change['before'])} → '
          '${jsonEncode(change['after'])}',
        );
      }
    }
  }
}

final class _DocCompare extends _DocWriteCommand {
  _DocCompare(super.context) {
    argParser.addMultiOption(
      'author',
      help:
          'Author of the tracked changes; with several changed copies, one '
          'per copy (default: CrispOffice, or the file names).',
    );
    addLimits();
  }
  @override
  final name = 'compare';
  @override
  final description =
      'Write BEFORE with every difference to AFTER as a tracked change; '
      'with several copies, merge all reviewers into one document.';
  @override
  String get invocation => 'crispoffice doc compare BEFORE AFTER... -o OUT';

  @override
  Future<DocOutcome> execute() {
    final rest = argResults!.rest;
    if (rest.length < 2) {
      throw const DocException(
        DocErrorCode.usage,
        'compare takes BEFORE and at least one changed copy.',
      );
    }
    final authors = argResults!.multiOption('author');
    return docConsolidate(
      rest.first,
      rest.sublist(1),
      output: output,
      authors: authors.isEmpty ? null : authors,
      force: force,
      limits: limits,
    );
  }
}

final class _DocMerge extends _DocCommand {
  _DocMerge(super.context) {
    argParser
      ..addOption(
        'data',
        help:
            'Records: a JSON array of objects, or CSV/XLSX with a header row.',
      )
      ..addOption('output', abbr: 'o', help: 'One document with all records.')
      ..addOption('out-dir', help: 'A folder for one document per record.')
      ..addOption('name-field', help: 'The field that names each file.')
      ..addFlag(
        'allow-missing',
        negatable: false,
        help: 'Leave placeholders without data instead of failing.',
      )
      ..addFlag('force', negatable: false, help: 'Replace existing files.');
    addLimits();
  }
  @override
  final name = 'merge';
  @override
  final description =
      'Fill a Word template once per record ({{name}}, «name», MERGEFIELD).';
  @override
  String get invocation =>
      'crispoffice doc merge TEMPLATE --data FILE (-o OUT | --out-dir DIR)';

  @override
  Future<DocOutcome> execute() {
    final data = option('data');
    if (data == null) {
      throw const DocException(DocErrorCode.usage, '--data FILE is required.');
    }
    return docMerge(
      input,
      data: data,
      output: option('output'),
      outputDirectory: option('out-dir'),
      nameField: option('name-field'),
      allowMissing: argResults!.flag('allow-missing'),
      force: argResults!.flag('force'),
      limits: limits,
    );
  }

  @override
  void describe(DocOutcome outcome) {
    final result = outcome.result;
    if (result['output'] != null) {
      context.out.writeln('Wrote ${result['output']}');
    } else {
      for (final path in result['outputs']! as List) {
        context.out.writeln('Wrote $path');
      }
    }
  }
}

void _addZoteroOptions(ArgParser parser) {
  parser
    ..addMultiOption(
      'item',
      help: 'A Zotero item key (repeat or separate with commas).',
    )
    ..addOption(
      'library',
      defaultsTo: 'local',
      help:
          'local (the Zotero app, local API on), local:PORT, users/ID or '
          'groups/ID (zotero.org; ZOTERO_API_KEY for private libraries).',
    )
    ..addOption('style', defaultsTo: 'apa', help: 'CSL style id.')
    ..addOption('locale', defaultsTo: 'en-US', help: 'CSL locale.')
    ..addOption('locator', help: 'Page or other locator, such as "12".');
}

ZoteroSource _zoteroSource(String library) =>
    ZoteroSource.parse(library, apiKey: Platform.environment['ZOTERO_API_KEY']);

final class _DocZotero extends _DocCommand {
  _DocZotero(super.context) {
    _addZoteroOptions(argParser);
  }
  @override
  final name = 'zotero';
  @override
  final description =
      'Look up Zotero items: citation arguments and bibliography text.';
  @override
  String get invocation => 'crispoffice doc zotero --item KEY [--style apa]';

  @override
  Future<DocOutcome> execute() => docZoteroLookup(
    _zoteroSource(option('library')!),
    argResults!.multiOption('item'),
    style: option('style')!,
    locale: option('locale')!,
    locator: option('locator'),
  );

  @override
  void describe(DocOutcome outcome) {
    final citation = outcome.result['citation']! as Map;
    context.out
      ..writeln(citation['text'])
      ..writeln()
      ..writeln(outcome.result['bibliography']);
  }
}

final class _DocCite extends _DocWriteCommand {
  _DocCite(super.context) {
    _addZoteroOptions(argParser);
    argParser
      ..addOption('paragraph', help: 'Paragraph index from inspect.')
      ..addOption('offset', help: 'Character offset (default: the end).')
      ..addFlag(
        'bibliography',
        negatable: false,
        help: 'Also write the bibliography of every cited item.',
      );
    addLimits();
  }
  @override
  final name = 'cite';
  @override
  final description = 'Insert a Zotero citation looked up from a library.';
  @override
  String get invocation =>
      'crispoffice doc cite IN -o OUT --item KEY --paragraph N';

  @override
  Future<DocOutcome> execute() {
    int? number(String name) {
      final value = option(name);
      if (value == null) return null;
      final parsed = int.tryParse(value);
      if (parsed == null || parsed < 0) {
        throw DocException(
          DocErrorCode.usage,
          '--$name must be a whole number.',
        );
      }
      return parsed;
    }

    final paragraph = number('paragraph');
    if (paragraph == null) {
      throw const DocException(DocErrorCode.usage, '--paragraph is required.');
    }
    return docCite(
      input,
      output: output,
      source: _zoteroSource(option('library')!),
      keys: argResults!.multiOption('item'),
      paragraph: paragraph,
      offset: number('offset'),
      style: option('style')!,
      locale: option('locale')!,
      locator: option('locator'),
      bibliography: argResults!.flag('bibliography'),
      force: force,
      limits: limits,
    );
  }
}

final class _DocCheck extends _DocCommand {
  _DocCheck(super.context) {
    addLimits();
  }
  @override
  final name = 'check';
  @override
  final description =
      'Report problems to fix (placeholders, broken references, formula errors).';
  @override
  String get invocation => 'crispoffice doc check IN';

  @override
  Future<DocOutcome> execute() => docCheck(input, limits: limits);

  @override
  void describe(DocOutcome outcome) {
    final issues = outcome.result['issues']! as List;
    if (issues.isEmpty) context.out.writeln('No problems found.');
    for (final issue in issues) {
      final i = issue! as Map;
      context.out.writeln('${i['severity']}\t${i['code']}\t${i['message']}');
    }
  }
}

final class _DocRender extends _DocWriteCommand {
  _DocRender(super.context) {
    argParser
      ..addOption('page', help: 'The page or slide, counted from 1.')
      ..addOption('dpi', help: 'Resolution (default 96, 24 to 400).');
    addLimits();
  }
  @override
  final name = 'render';
  @override
  final description = 'Draw one page of a document or PDF as a PNG image.';
  @override
  String get invocation =>
      'crispoffice doc render IN -o OUT.png [--page N] [--dpi 96]';

  @override
  Future<DocOutcome> execute() {
    final page = option('page');
    final dpi = option('dpi');
    final pageNumber = page == null ? 1 : int.tryParse(page.trim());
    final dpiValue = dpi == null ? 96.0 : double.tryParse(dpi.trim());
    if (pageNumber == null) {
      throw const DocException(DocErrorCode.usage, '--page must be a number.');
    }
    if (dpiValue == null) {
      throw const DocException(DocErrorCode.usage, '--dpi must be a number.');
    }
    return docRender(
      input,
      output: output,
      page: pageNumber,
      dpi: dpiValue,
      force: force,
      limits: limits,
    );
  }

  @override
  void describe(DocOutcome outcome) {
    final r = outcome.result;
    context.out.writeln(
      'Wrote ${r['output']}: page ${r['page']} of ${r['pages']}, '
      '${r['width']}x${r['height']} px at ${r['dpi']} dpi',
    );
  }
}

final class _DocSplit extends _DocCommand {
  _DocSplit(super.context) {
    argParser
      ..addOption('out-dir', help: 'An existing folder for the parts.')
      ..addOption(
        'by',
        allowed: docSplitModes,
        defaultsTo: 'heading1',
        help: 'Where a part starts.',
      )
      ..addOption(
        'name-pattern',
        defaultsTo: docSplitNamePattern,
        help: 'File names: {stem} (input name), {n} (part number), {slug}.',
      )
      ..addFlag('force', negatable: false, help: 'Replace existing files.');
    addLimits();
  }
  @override
  final name = 'split';
  @override
  final description =
      'Write one Word file per heading, section or page break, each with '
      'the full formatting of the input.';
  @override
  String get invocation =>
      'crispoffice doc split IN --out-dir DIR '
      '[--by heading1|heading2|section|pagebreak]';

  @override
  Future<DocOutcome> execute() {
    final directory = option('out-dir');
    if (directory == null || directory.trim().isEmpty) {
      throw const DocException(
        DocErrorCode.usage,
        '--out-dir DIR is required.',
      );
    }
    return docSplit(
      input,
      outputDirectory: directory,
      by: option('by') ?? 'heading1',
      namePattern: option('name-pattern') ?? docSplitNamePattern,
      force: argResults!.flag('force'),
      limits: limits,
    );
  }

  @override
  void describe(DocOutcome outcome) {
    for (final path in outcome.result['outputs']! as List) {
      context.out.writeln('Wrote $path');
    }
  }
}

final class _DocJoin extends _DocWriteCommand {
  _DocJoin(super.context) {
    argParser
      ..addFlag(
        'page-break',
        negatable: false,
        help: 'Start each document on a new page in the same section.',
      )
      ..addFlag(
        'section-break',
        negatable: false,
        help:
            'Start each document in a new section with its own page setup '
            '(the default).',
      );
    addLimits();
  }
  @override
  final name = 'join';
  @override
  final description =
      'Append Word documents to the first, keeping their lists, styles, '
      'notes, comments and tracked changes.';
  @override
  String get invocation =>
      'crispoffice doc join A B [C…] -o OUT [--page-break|--section-break]';

  @override
  Future<DocOutcome> execute() {
    final rest = argResults!.rest;
    if (rest.length < 2) {
      throw const DocException(
        DocErrorCode.usage,
        'join takes at least two documents.',
      );
    }
    final pageBreak = argResults!.flag('page-break');
    if (pageBreak && argResults!.flag('section-break')) {
      throw const DocException(
        DocErrorCode.usage,
        'Give --page-break or --section-break, not both.',
      );
    }
    return docJoin(
      rest,
      output: output,
      pageBreak: pageBreak,
      force: force,
      limits: limits,
    );
  }
}

final class _DocZoteroLibrary extends _DocCommand {
  _DocZoteroLibrary(super.context) {
    addLimits();
    argParser
      ..addFlag(
        'verify',
        negatable: false,
        help: 'Report archive checks and counts as JSON.',
      )
      ..addOption(
        'compare',
        help:
            'Compare against a second ZIP and report changed keys and fields.',
      )
      ..addOption(
        'collection',
        help: 'Include direct members of this collection key.',
      )
      ..addMultiOption('item', help: 'Select these Zotero item keys.')
      ..addFlag(
        'csl',
        negatable: false,
        help: 'Produce CSL JSON for the citation editor.',
      )
      ..addOption(
        'output',
        help: 'Create a new ZIP or, with --csl, a JSON file.',
      );
  }

  @override
  final name = 'zotero-library';
  @override
  final description =
      'Verify and filter a portable CrispZotLib archive offline.';
  @override
  String get invocation =>
      'crispoffice doc zotero-library FILE.zip [--verify | --compare OTHER.zip] [--collection KEY] [--item KEY] [--csl] [--output FILE]';
  @override
  Future<DocOutcome> execute() => docZoteroLibrary(
    input,
    collection: option('collection'),
    keys: argResults!.multiOption('item'),
    output: option('output'),
    csl: argResults!.flag('csl'),
    verify: argResults!.flag('verify'),
    compare: option('compare'),
    limits: limits,
  );

  @override
  void describe(DocOutcome outcome) {
    final data = outcome.result;
    if (data.containsKey('archiveVerified') || data.containsKey('changes')) {
      context.out.writeln(jsonEncode(data));
      return;
    }
    if (data.containsKey('itemsCsl')) {
      context.out.write(jsonEncode(data['itemsCsl']));
      return;
    }
    context.out.writeln(
      '${(data['items']! as List<Object?>).length} records, ${data['attachments']} attachments, ${data['notes']} notes, ${data['annotations']} annotations, ${data['unresolved']} unresolved',
    );
    for (final row
        in (data['collections']! as List<Object?>)
            .cast<Map<String, dynamic>>()) {
      context.out.writeln('${row['key']}  ${row['name']}');
    }
    if (data['output'] != null) context.out.writeln(data['output']);
  }
}
