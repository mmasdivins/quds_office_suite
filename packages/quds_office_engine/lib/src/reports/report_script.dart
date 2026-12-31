/// Report scripts: small programs that run while a report is printed.
///
/// The statements look like C# or JavaScript; every expression in them is a
/// report expression ([ReportExpression]). Scripts see the data, the
/// variables and the elements of the report and nothing else: they cannot
/// read files, open connections, or run without end.
///
/// ```js
/// // Report script: runs first. Its functions and variables can be used in
/// // the other scripts and in {{ }}.
/// var running = 0;
/// function level(amount) {
///   if (amount > 1000) { return 'high'; }
///   return 'normal';
/// }
///
/// // "Before print" of a text element
/// if (item.total < 0) { this.color = '#C00000'; this.bold = true; }
///
/// // "After print" of the detail band
/// running += item.total;
/// ```
///
/// In a report that inherits from another one, a script replaces that of the
/// base for the same element, band, or function. `base()` runs the replaced
/// one ([ReportScriptRuntime.baseFunction]).
library;

import 'report_expression.dart';
import 'report_expression_engine.dart';
import 'report_inheritance.dart';
import 'report_template.dart';
import 'report_units.dart';
import 'report_value.dart';

/// A script that cannot be read, or that failed while it ran.
class ReportScriptException implements Exception {
  /// ReportScriptException API.
  const ReportScriptException(this.message, this.line);

  /// message API.
  final String message;

  /// 1-based line in the script.
  final int line;

  @override
  String toString() => 'Line $line: $message';
}

/// A function of a report script.
class ReportScriptFunction {
  ReportScriptFunction._(this.name, this.parameters, this._body, this.source);

  /// name API.
  final String name;

  /// Parameter names.
  final List<String> parameters;

  /// Text of the function.
  final String source;

  final List<_Stmt> _body;

  late final bool _callsBase = _callsBaseIn(_body);
}

/// Whether [body] calls [ReportScriptRuntime.baseFunction].
bool _callsBaseIn(List<_Stmt> body) =>
    ReportScriptCode._expressionsOf(body).any(
      ((ReportExpr, int) e) => ReportExpression.functions(
        e.$1,
      ).any((String f) => f.toLowerCase() == ReportScriptRuntime.baseFunction),
    );

/// A parsed script.
class ReportScriptCode {
  ReportScriptCode._(this.functions, this._body, this.main);

  /// Parses [source]; throws [ReportScriptException].
  ///
  /// Only the report script may declare functions ([allowFunctions]).
  factory ReportScriptCode.parse(String source, {bool allowFunctions = true}) =>
      _ScriptParser(source, allowFunctions: allowFunctions).parse();

  /// Functions by lower-case name.
  final Map<String, ReportScriptFunction> functions;

  /// The text without its functions.
  final String main;

  final List<_Stmt> _body;

  late final bool _callsBase = _callsBaseIn(_body);

  /// Every expression in the script, with its line.
  Iterable<(ReportExpr, int)> get expressions sync* {
    yield* _expressionsOf(_body);
    for (final ReportScriptFunction f in functions.values) {
      yield* _expressionsOf(f._body);
    }
  }

  /// Whether the script reads the page number or the page count.
  bool get usesPaging => expressions.any(
    ((ReportExpr, int) e) => ReportExpression.usesPaging(e.$1),
  );

  /// [source] with spaces instead of its comments; offsets stay the same.
  static String withoutComments(String source) =>
      _ScriptParser.blankComments(source);

  /// Why [source] is not a script, or null.
  static ReportScriptException? check(
    String source, {
    bool allowFunctions = true,
  }) {
    try {
      ReportScriptCode.parse(source, allowFunctions: allowFunctions);
      return null;
    } on ReportScriptException catch (e) {
      return e;
    }
  }

  static Iterable<(ReportExpr, int)> _expressionsOf(List<_Stmt> body) sync* {
    for (final _Stmt s in body) {
      final int line = s.line;
      switch (s) {
        case _Var(:final ReportExpr? value):
          if (value != null) {
            yield (value, line);
          }
        case _Assign(:final ReportExpr target, :final ReportExpr value):
          yield (target, line);
          yield (value, line);
        case _Eval(:final ReportExpr value):
          yield (value, line);
        case _If():
          yield (s.condition, line);
          yield* _expressionsOf(s.then);
          yield* _expressionsOf(s.otherwise);
        case _Loop():
          yield* _expressionsOf(s.start);
          if (s.condition case final ReportExpr c) {
            yield (c, line);
          }
          yield* _expressionsOf(s.step);
          yield* _expressionsOf(s.body);
        case _ForEach():
          yield (s.list, line);
          yield* _expressionsOf(s.body);
        case _Return(:final ReportExpr? value):
          if (value != null) {
            yield (value, line);
          }
        case _Jump():
          break;
      }
    }
  }
}

// ------------------------------------------------------------------ syntax

sealed class _Stmt {
  const _Stmt(this.line);

  final int line;
}

class _Var extends _Stmt {
  const _Var(super.line, this.name, this.value);

  final String name;
  final ReportExpr? value;
}

class _Assign extends _Stmt {
  const _Assign(super.line, this.target, this.op, this.value);

  final ReportExpr target;

  /// Null for `=`.
  final ReportBinaryOp? op;
  final ReportExpr value;
}

class _Eval extends _Stmt {
  const _Eval(super.line, this.value);

  final ReportExpr value;
}

class _If extends _Stmt {
  const _If(super.line, this.condition, this.then, this.otherwise);

  final ReportExpr condition;
  final List<_Stmt> then;
  final List<_Stmt> otherwise;
}

/// `while` and `for (;;)`.
class _Loop extends _Stmt {
  const _Loop(super.line, this.start, this.condition, this.step, this.body);

  final List<_Stmt> start;
  final ReportExpr? condition;
  final List<_Stmt> step;
  final List<_Stmt> body;
}

class _ForEach extends _Stmt {
  const _ForEach(super.line, this.name, this.list, this.body);

  final String name;
  final ReportExpr list;
  final List<_Stmt> body;
}

class _Return extends _Stmt {
  const _Return(super.line, this.value);

  final ReportExpr? value;
}

/// `break` and `continue`.
class _Jump extends _Stmt {
  const _Jump(super.line, {required this.exit});

  final bool exit;
}

class _ScriptParser {
  _ScriptParser(this.source, {required this.allowFunctions})
    : text = blankComments(source);

  final String source;

  /// [source] with spaces instead of comments, so that offsets agree.
  final String text;
  final bool allowFunctions;
  int _i = 0;
  int _loops = 0;

  static const String _name = r'[A-Za-z_\u00C0-\uFFFF][\w\u00C0-\uFFFF]*';
  static final RegExp _word = RegExp(_name);
  static final RegExp _declaration = RegExp('^\\s*(?:var|let)\\s+($_name)\\s*');
  static final RegExp _each = RegExp(
    '^\\s*(?:(?:var|let)\\s+)?($_name)\\s+in\\s',
  );
  static final RegExp _increment = RegExp(r'^(.*?)(\+\+|--)\s*$', dotAll: true);

  static const Set<String> _reserved = <String>{
    'item', 'row', 'record', 'data', 'system', 'variables', 'vars', 'group', //
    'this', 'band', 'true', 'false', 'null', 'and', 'or', 'not', 'in', //
    'var', 'let', 'if', 'else', 'while', 'for', 'foreach', 'return', //
    'break', 'continue', 'function',
  };

  static String blankComments(String s) {
    final StringBuffer out = StringBuffer();
    var i = 0;
    while (i < s.length) {
      final String c = s[i];
      if (c == '"' || c == "'") {
        final int end = _stringEnd(s, i);
        out.write(s.substring(i, end));
        i = end;
      } else if (s.startsWith('//', i) || s.startsWith('/*', i)) {
        final int found = s.startsWith('//', i)
            ? s.indexOf('\n', i)
            : s.indexOf('*/', i + 2);
        final int end = found < 0
            ? s.length
            : (s.startsWith('//', i) ? found : found + 2);
        out.write(s.substring(i, end).replaceAll(RegExp(r'[^\n]'), ' '));
        i = end;
      } else {
        out.write(c);
        i++;
      }
    }
    return out.toString();
  }

  /// Offset after the string that starts at [from].
  static int _stringEnd(String s, int from) {
    var i = from + 1;
    while (i < s.length && s[i] != s[from]) {
      i += s[i] == r'\' ? 2 : 1;
    }
    return i + 1 > s.length ? s.length : i + 1;
  }

  int _line(int offset) =>
      '\n'.allMatches(text.substring(0, offset.clamp(0, text.length))).length +
      1;

  Never _fail(String message, [int? at]) =>
      throw ReportScriptException(message, _line(at ?? _i));

  ReportScriptCode parse() {
    final Map<String, ReportScriptFunction> functions =
        <String, ReportScriptFunction>{};
    final List<_Stmt> body = <_Stmt>[];
    final StringBuffer main = StringBuffer();
    var copied = 0;
    while (!_atEnd) {
      final int start = _i;
      if (_peekWord() != 'function') {
        body.addAll(_statement());
        continue;
      }
      if (!allowFunctions) {
        _fail('Functions belong in the report script');
      }
      final ReportScriptFunction f = _function();
      final String key = f.name.toLowerCase();
      if (functions.containsKey(key)) {
        _fail('Function "${f.name}" is declared twice', start);
      }
      functions[key] = f;
      main.write(source.substring(copied, start));
      copied = _i;
    }
    main.write(source.substring(copied));
    return ReportScriptCode._(functions, body, main.toString().trim());
  }

  void _space() {
    while (_i < text.length && text[_i].trim().isEmpty) {
      _i++;
    }
  }

  bool get _atEnd {
    _space();
    return _i >= text.length;
  }

  String? _peekWord() {
    _space();
    return _word.matchAsPrefix(text, _i)?[0];
  }

  void _expect(String c) {
    _space();
    if (!text.startsWith(c, _i)) {
      _fail(
        'Expected "$c" but found '
        '"${_i < text.length ? _peekWord() ?? text[_i] : 'end'}"',
      );
    }
    _i += c.length;
  }

  String _newName(String name, int at) {
    if (_reserved.contains(name.toLowerCase())) {
      _fail('"$name" is a reserved name', at);
    }
    return name;
  }

  ReportScriptFunction _function() {
    final int start = _i;
    _i += 'function'.length;
    final String? name = _peekWord();
    if (name == null) {
      _fail('A function needs a name');
    }
    if (QudsExpressionEngine.isBuiltIn(name) ||
        ReportScriptRuntime.logFunction == name.toUpperCase()) {
      _fail('"$name" is a function of the reports');
    }
    if (name.toLowerCase() == ReportScriptRuntime.baseFunction) {
      _fail('"$name" is a reserved name');
    }
    _newName(name, _i);
    _i += name.length;
    _expect('(');
    final int open = _i;
    final String list = _until(')');
    _expect(')');
    final List<String> parameters = <String>[
      if (list.trim().isNotEmpty)
        for (final String p in list.split(','))
          if (_word.stringMatch(p.trim()) == p.trim() && p.trim().isNotEmpty)
            _newName(p.trim(), open)
          else
            _fail('"${p.trim()}" is not a parameter name', open),
    ];
    final int loops = _loops;
    _loops = 0;
    final List<_Stmt> body = _block();
    _loops = loops;
    return ReportScriptFunction._(
      name,
      parameters,
      body,
      source.substring(start, _i),
    );
  }

  List<_Stmt> _block() {
    _expect('{');
    final List<_Stmt> out = <_Stmt>[];
    while (true) {
      if (_atEnd) {
        _fail('Expected "}" but found "end"');
      }
      if (text[_i] == '}') {
        _i++;
        return out;
      }
      out.addAll(_statement());
    }
  }

  List<_Stmt> _loopBody() {
    _loops++;
    final List<_Stmt> body = _statement();
    _loops--;
    return body;
  }

  /// One statement; a block is the list of its statements.
  List<_Stmt> _statement() {
    if (_atEnd) {
      _fail('A statement is missing');
    }
    final int start = _i;
    final int line = _line(start);
    if (text[_i] == '{') {
      return _block();
    }
    if (text[_i] == ';') {
      _i++;
      return const <_Stmt>[];
    }
    final String? word = _peekWord();
    switch (word) {
      case 'if':
        _i += 2;
        final ReportExpr condition = _condition();
        final List<_Stmt> then = _statement();
        List<_Stmt> otherwise = const <_Stmt>[];
        if (_peekWord() == 'else') {
          _i += 4;
          otherwise = _statement();
        }
        return <_Stmt>[_If(line, condition, then, otherwise)];
      case 'while':
        _i += 5;
        final ReportExpr condition = _condition();
        return <_Stmt>[
          _Loop(line, const <_Stmt>[], condition, const <_Stmt>[], _loopBody()),
        ];
      case 'for' || 'foreach':
        _i += word!.length;
        return <_Stmt>[_for(line)];
      case 'function':
        _fail('A function cannot be inside of another statement');
      case 'else':
        _fail('"else" without "if"');
    }
    final String code = _until(';}');
    final int end = _i;
    if (_i < text.length && text[_i] == ';') {
      _i++;
    }
    switch (word) {
      case 'return':
        final String value = code.substring(6);
        return <_Stmt>[
          _Return(
            line,
            value.trim().isEmpty ? null : _expression(value, start + 6),
          ),
        ];
      case 'break' || 'continue':
        if (code.trim() != word) {
          _fail('Expected ";" after "$word"', start);
        }
        if (_loops == 0) {
          _fail('"$word" is only for loops', start);
        }
        return <_Stmt>[_Jump(line, exit: word == 'break')];
    }
    if (code.trim().isEmpty) {
      _fail('Unexpected "${end < text.length ? text[end] : 'end'}"', end);
    }
    return _simple(code, start);
  }

  _Stmt _for(int line) {
    _expect('(');
    final int open = _i;
    final String head = _until(')');
    _expect(')');
    final RegExpMatch? each = _each.firstMatch(head);
    if (each != null) {
      return _ForEach(
        line,
        _newName(each[1]!, open),
        _expression(head.substring(each.end), open + each.end),
        _loopBody(),
      );
    }
    final List<(String, int)> parts = <(String, int)>[];
    var at = open;
    final int end = _i;
    while (true) {
      _i = at;
      final String part = _until(';)');
      parts.add((part, at));
      at = _i + 1;
      if (_i >= end - 1) {
        break;
      }
    }
    _i = end;
    if (parts.length != 3) {
      _fail('Expected "for (start; condition; step)"', open);
    }
    List<_Stmt> simple((String, int) p) =>
        p.$1.trim().isEmpty ? const <_Stmt>[] : _simple(p.$1, p.$2);
    return _Loop(
      line,
      simple(parts[0]),
      parts[1].$1.trim().isEmpty ? null : _expression(parts[1].$1, parts[1].$2),
      simple(parts[2]),
      _loopBody(),
    );
  }

  ReportExpr _condition() {
    _expect('(');
    final int open = _i;
    final String code = _until(')');
    _expect(')');
    return _expression(code, open);
  }

  /// Text up to one of [stops] outside of strings and brackets.
  String _until(String stops) {
    final int start = _i;
    var depth = 0;
    while (_i < text.length) {
      final String c = text[_i];
      if (depth == 0 && stops.contains(c)) {
        break;
      }
      if (c == '"' || c == "'") {
        _i = _stringEnd(text, _i);
        continue;
      }
      if (c == '(' || c == '[') {
        depth++;
      } else if (c == ')' || c == ']') {
        depth--;
      }
      _i++;
    }
    return text.substring(start, _i);
  }

  /// Declaration, assignment, or call in [code], which starts at [at].
  List<_Stmt> _simple(String code, int at) {
    final int first = at + code.length - code.trimLeft().length;
    final int line = _line(first);
    final RegExpMatch? declared = _declaration.firstMatch(code);
    if (declared != null) {
      final String name = _newName(declared[1]!, first);
      final String rest = code.substring(declared.end);
      if (rest.isEmpty) {
        return <_Stmt>[_Var(line, name, null)];
      }
      if (!rest.startsWith('=')) {
        _fail('Expected "=" after "$name"', first);
      }
      return <_Stmt>[
        _Var(line, name, _expression(rest.substring(1), at + declared.end + 1)),
      ];
    }
    final RegExpMatch? step = _increment.firstMatch(code);
    if (step != null) {
      return <_Stmt>[
        _Assign(
          line,
          _target(step[1]!, at),
          step[2] == '++' ? ReportBinaryOp.add : ReportBinaryOp.subtract,
          const ReportLiteralExpr(ReportNumber(1)),
        ),
      ];
    }
    final (int, int)? sign = _assignment(code);
    if (sign == null) {
      final ReportExpr value = _expression(code, at);
      if (value is! ReportCallExpr) {
        _fail('This does nothing; assign it or call a function', first);
      }
      return <_Stmt>[_Eval(line, value)];
    }
    final (int from, int to) = sign;
    return <_Stmt>[
      _Assign(line, _target(code.substring(0, from), at), switch (code[from]) {
        '+' => ReportBinaryOp.add,
        '-' => ReportBinaryOp.subtract,
        '*' => ReportBinaryOp.multiply,
        '/' => ReportBinaryOp.divide,
        _ => null,
      }, _expression(code.substring(to), at + to)),
    ];
  }

  /// Start and end of the assignment operator in [code].
  static (int, int)? _assignment(String code) {
    var depth = 0;
    for (int i = 0; i < code.length; i++) {
      final String c = code[i];
      if (c == '"' || c == "'") {
        i = _stringEnd(code, i) - 1;
      } else if (c == '(' || c == '[') {
        depth++;
      } else if (c == ')' || c == ']') {
        depth--;
      } else if (c == '=' && depth == 0) {
        final String before = i == 0 ? '' : code[i - 1];
        if (code.startsWith('==', i) || '!<>'.contains(before) && i > 0) {
          return null;
        }
        return i > 0 && '+-*/'.contains(before) ? (i - 1, i + 1) : (i, i + 1);
      }
    }
    return null;
  }

  ReportExpr _target(String code, int at) {
    final ReportExpr e = _expression(code, at);
    ReportExpr root = e;
    while (true) {
      switch (root) {
        case ReportMemberExpr(:final ReportExpr target):
          root = target;
        case ReportIndexExpr(:final ReportExpr target):
          root = target;
        case ReportIdentifierExpr(:final String name)
            when e is! ReportIndexExpr:
          if (const <String>{
            'item', 'row', 'record', 'data', 'system', 'group', 'parent', //
          }.contains(name.toLowerCase())) {
            _fail('The data cannot be changed', at);
          }
          return e;
        default:
          _fail('"${code.trim()}" cannot be changed', at);
      }
    }
  }

  ReportExpr _expression(String code, int at) {
    try {
      return ReportExpression.parse(code).root;
    } on ReportExpressionException catch (e) {
      _fail(e.message, at + (e.position ?? 0));
    }
  }
}

// ----------------------------------------------------------------- running

typedef _Vars = Map<String, ReportValue>;

/// State of the scripts at one moment ([ReportScriptRuntime.save]).
typedef ReportScriptState = ({
  Map<String, ReportValue> globals,
  Map<String, ReportValue> variables,
});

enum _Next { go, stop, leave, exit }

/// What [ReportScriptRuntime.baseFunction] runs in the scripts of a report
/// that inherits: those that they replaced, over all its bases.
class _Bases {
  _Bases(this.template, this._parse);

  final ReportTemplate template;

  /// Reads a script; null when it is wrong.
  final ReportScriptCode? Function(String source, {required bool functions})
  _parse;

  /// The base first, then the base of the base.
  late final List<ReportBase> _levels = <ReportBase>[
    for (ReportBase? b = template.base; b != null; b = b.base) b,
  ];

  late final List<ReportScriptCode> _reports = <ReportScriptCode>[
    for (final ReportBase b in _levels)
      if (_parse(b.template.script, functions: true)
          case final ReportScriptCode code)
        code,
  ];

  /// The functions of [own], the report script, and those it inherits.
  Map<String, ReportScriptFunction> functions(
    ReportScriptCode? own,
  ) => <String, ReportScriptFunction>{
    for (final ReportScriptCode code in _reports.reversed) ...code.functions,
    ...?own?.functions,
  };

  List<ReportScriptFunction> ofFunction(ReportScriptFunction f) =>
      _replaced(f.source, <ReportScriptFunction>[
        for (final ReportScriptCode code in _reports)
          if (code.functions[f.name.toLowerCase()]
              case final ReportScriptFunction g)
            g,
      ]);

  List<ReportScriptFunction> ofReport(ReportScriptCode own) =>
      _replaced(own.main, <ReportScriptFunction>[
        for (final ReportScriptCode code in _reports) _piece(code, code.main),
      ]);

  /// For the script [source] that [owner], a band or an element, has as
  /// [property].
  List<ReportScriptFunction> ofEvent(
    Object owner,
    String property,
    String source,
  ) => _replaced(source, <ReportScriptFunction>[
    for (final ReportBase b in _levels)
      if (b.scriptOf(template, owner, property) case final String s)
        if (_parse(s, functions: false) case final ReportScriptCode code)
          _piece(code, s),
  ]);

  static ReportScriptFunction _piece(ReportScriptCode code, String source) =>
      ReportScriptFunction._(
        ReportScriptRuntime.baseFunction,
        const <String>[],
        code._body,
        source,
      );

  /// [above] without the reports that left the script as it was.
  static List<ReportScriptFunction> _replaced(
    String own,
    List<ReportScriptFunction> above,
  ) {
    final List<ReportScriptFunction> out = <ReportScriptFunction>[];
    String last = own.trim();
    for (final ReportScriptFunction f in above) {
      final String source = f.source.trim();
      if (source != last) {
        out.add(f);
      }
      last = source;
    }
    return out;
  }
}

/// What [ReportScriptRuntime.baseFunction] runs where it is now, and the
/// parameters of the function that calls it.
typedef _Level = ({List<ReportScriptFunction> above, List<String> parameters});

/// A mistake in a script that shows without running it.
class ReportScriptProblem {
  /// ReportScriptProblem API.
  const ReportScriptProblem(this.path, this.line, this.message, {this.owner});

  /// Path of the script, as in [ReportScriptRuntime.of].
  final String path;

  /// 1-based line in the script.
  final int line;

  /// message API.
  final String message;

  /// The band or element that has the script; null for the report script.
  /// Several detail bands have the same [path].
  final Object? owner;

  @override
  String toString() => 'Line $line: $message';
}

/// Looks for mistakes in the scripts of [template].
class _ScriptCheck {
  _ScriptCheck(this.template, this.knowsFunction);

  final ReportTemplate template;
  final bool Function(String name) knowsFunction;
  final List<ReportScriptProblem> out = <ReportScriptProblem>[];

  Map<String, ReportScriptFunction> _functions =
      const <String, ReportScriptFunction>{};
  Set<String> _globals = const <String>{};
  Set<String> _locals = const <String>{};
  String _path = '';

  late final _Bases _bases = _Bases(template, (
    String source, {
    required bool functions,
  }) {
    try {
      return ReportScriptCode.parse(source, allowFunctions: functions);
    } on ReportScriptException {
      // The check of the base report tells.
      return null;
    }
  });

  /// What `base()` runs in the script that is checked.
  List<ReportScriptFunction> _above = const <ReportScriptFunction>[];

  /// What `this` is. Null in the report script, where a function is called
  /// by other scripts.
  Object? _self;
  ReportBand? _band;
  bool _inFunction = false;

  static const Set<String> _data = <String>{
    'item', 'row', 'record', 'data', 'system', 'variables', 'vars', 'var', //
    'group', 'parent', 'column',
  };

  List<ReportScriptProblem> run() {
    final List<(String, ReportScriptCode, Object?, ReportBand?)> scripts =
        <(String, ReportScriptCode, Object?, ReportBand?)>[];
    _functions = _bases.functions(null);
    for (final (String path, String source, Object? self, ReportBand? band)
        in ReportScriptRuntime.withOwners(template)) {
      try {
        final ReportScriptCode code = ReportScriptCode.parse(
          source,
          allowFunctions: band == null,
        );
        scripts.add((path, code, self, band));
        if (band == null) {
          _functions = _bases.functions(code);
          _globals = _declaredWithBase(code._body, _bases.ofReport(code));
        }
      } on ReportScriptException catch (e) {
        out.add(ReportScriptProblem(path, e.line, e.message, owner: self));
      }
    }
    for (final (
          String path,
          ReportScriptCode code,
          Object? self,
          ReportBand? band,
        )
        in scripts) {
      _path = path;
      _self = self;
      _band = band;
      _inFunction = false;
      _locals = _declared(code._body);
      _above = band == null
          ? _bases.ofReport(code)
          : _bases.ofEvent(
              self!,
              path.substring(path.lastIndexOf('@') + 1),
              code.main,
            );
      _body(code._body);
      _inFunction = true;
      for (final ReportScriptFunction f in code.functions.values) {
        _locals = <String>{
          for (final String p in f.parameters) p.toLowerCase(),
          ..._declared(f._body),
        };
        _above = _bases.ofFunction(f);
        _body(f._body);
      }
    }
    return out;
  }

  static Iterable<_Stmt> _all(List<_Stmt> body) sync* {
    for (final _Stmt s in body) {
      yield s;
      switch (s) {
        case _If():
          yield* _all(s.then);
          yield* _all(s.otherwise);
        case _Loop():
          yield* _all(s.start);
          yield* _all(s.step);
          yield* _all(s.body);
        case _ForEach():
          yield* _all(s.body);
        case _Var() || _Assign() || _Eval() || _Return() || _Jump():
          break;
      }
    }
  }

  static Set<String> _declared(List<_Stmt> body) => <String>{
    for (final _Stmt s in _all(body))
      if (s is _Var)
        s.name.toLowerCase()
      else if (s is _ForEach)
        s.name.toLowerCase(),
  };

  /// The variables of the report script [body] and, where it calls
  /// `base()`, those of the scripts [above] it.
  static Set<String> _declaredWithBase(
    List<_Stmt> body,
    List<ReportScriptFunction> above,
  ) => <String>{
    ..._declared(body),
    if (above.isNotEmpty && _callsBaseIn(body))
      ..._declaredWithBase(above.first._body, above.sublist(1)),
  };

  void _add(int line, String message) {
    if (!out.any(
      (ReportScriptProblem p) =>
          p.path == _path &&
          identical(p.owner, _self) &&
          p.line == line &&
          p.message == message,
    )) {
      out.add(ReportScriptProblem(_path, line, message, owner: _self));
    }
  }

  void _body(List<_Stmt> body) {
    for (final (ReportExpr e, int line) in ReportScriptCode._expressionsOf(
      body,
    )) {
      _expression(e, line);
    }
    for (final _Stmt s in _all(body)) {
      if (s is _Assign) {
        _target(s.target, s.line);
      }
    }
  }

  bool _isVariable(String key) =>
      _locals.contains(key) || _globals.contains(key);

  void _expression(ReportExpr e, int line) {
    switch (e) {
      case ReportMemberExpr(:final ReportExpr target, :final String name):
        if (target is ReportIdentifierExpr) {
          _member(target.name, name, line);
        }
        _expression(target, line);
      case ReportIndexExpr(:final ReportExpr target, :final ReportExpr index):
        _expression(target, line);
        _expression(index, line);
      case ReportUnaryExpr(:final ReportExpr operand):
        _expression(operand, line);
      case ReportBinaryExpr(:final ReportExpr left, :final ReportExpr right):
        _expression(left, line);
        _expression(right, line);
      case ReportConditionalExpr():
        _expression(e.condition, line);
        _expression(e.whenTrue, line);
        _expression(e.whenFalse, line);
      case ReportCallExpr(
        :final String name,
        :final List<ReportExpr> arguments,
      ):
        final bool base =
            name.toLowerCase() == ReportScriptRuntime.baseFunction;
        final ReportScriptFunction? f = base
            ? _above.firstOrNull
            : _functions[name.toLowerCase()];
        if (base && (f == null || f.source.trim().isEmpty)) {
          _add(line, ReportScriptRuntime._nothingAbove(template));
        } else if (f == null) {
          if (name != ReportScriptRuntime.logFunction && !knowsFunction(name)) {
            _add(line, 'Unknown function $name()');
          }
        } else if (arguments.length > f.parameters.length) {
          _add(
            line,
            '${base ? name.toLowerCase() : f.name}() takes '
            '${f.parameters.length} values, '
            'not ${arguments.length}',
          );
        }
        for (final ReportExpr a in arguments) {
          _expression(a, line);
        }
      case ReportLiteralExpr() || ReportIdentifierExpr():
        break;
    }
  }

  /// A property that is read. Data may have the name of an element, so only
  /// `this` and `band` are certain.
  void _member(String object, String name, int line) {
    final String key = object.toLowerCase();
    if (_isVariable(key) || (key != 'this' && key != 'band')) {
      return;
    }
    final Object? found = _object(key);
    if (found == null) {
      if (!_inFunction) {
        _add(line, 'There is no "$key" in the report script');
      }
    } else if (!ReportScriptRuntime.hasProperty(found, name)) {
      _add(line, '"$object" has no property "$name"');
    }
  }

  void _target(ReportExpr target, int line) {
    switch (target) {
      case ReportIdentifierExpr(:final String name):
        if (_isVariable(name.toLowerCase())) {
          return;
        }
        final bool ofReport = template.variables.any(
          (ReportVariable v) => v.name.toLowerCase() == name.toLowerCase(),
        );
        _add(
          line,
          ofReport
              ? 'To change the variable, write "Variables.$name = …"'
              : '"$name" is not declared; write "var $name = …"',
        );
      case ReportMemberExpr(
            target: ReportIdentifierExpr(name: final String object),
            :final String name,
          )
          when !_data.contains(object.toLowerCase()):
        final String key = object.toLowerCase();
        final Object? found = _object(key);
        if (found == null) {
          if (key != 'this' && key != 'band') {
            _add(line, 'There is no element "$object"');
          }
        } else if (!ReportScriptRuntime.hasProperty(found, name)) {
          _add(line, '"$object" has no property "$name"');
        } else if (name.toLowerCase() == 'name' ||
            (found is ReportTableElement && name.toLowerCase() == 'cells')) {
          _add(line, '"$object" has no "$name" to change');
        }
      case ReportMemberExpr(
            target: ReportIndexExpr(
              target: ReportMemberExpr(
                target: ReportIdentifierExpr(name: final String object),
                name: final String part,
              ),
              :final ReportExpr index,
            ),
            :final String name,
          )
          when part.toLowerCase() == 'cells':
        final Object? table = _object(object.toLowerCase());
        if (table is! ReportTableElement) {
          if (table != null || !_inFunction) {
            _add(line, 'There is no table "$object"');
          }
          return;
        }
        if (index case ReportLiteralExpr(
          value: ReportNumber(:final num value),
        ) when value < 0 || value >= table.cells.length) {
          _add(line, '"$object" has cells 0 to ${table.cells.length - 1}');
        }
        if (!ReportScriptRuntime.cellProperties.contains(name.toLowerCase())) {
          _add(line, 'A cell has no "$name" to change');
        }
      default:
        final List<String> path =
            ReportExpression.dottedPath(target)?.split('.') ?? <String>[''];
        if (path.length < 2 || !ReportScriptRuntime._isVariables(path.first)) {
          _add(line, '"${path.join('.')}" cannot be changed');
        }
    }
  }

  Object? _object(String key) {
    if (key == 'this') {
      return _self;
    }
    if (key == 'band') {
      return _band;
    }
    for (final ReportElement e in _band?.elements ?? const <ReportElement>[]) {
      if (e.name?.toLowerCase() == key) {
        return e;
      }
    }
    final ReportElement? e = template.elementNamed(key)?.$2;
    if (e != null) {
      return e;
    }
    final ReportBandKind? kind = ReportBandKind.fromXml(key);
    return kind == null ? null : template.band(kind);
  }
}

/// Runs the scripts of one report while it is laid out.
///
/// Changes that a script makes to its own band or to an element of it are
/// for that print only: the next row starts from the design again. Changes
/// to other bands stay until the end of the report, as do all of those made
/// by the report script.
class ReportScriptRuntime implements ReportNames {
  /// [template] is changed by the scripts, so it must be a copy.
  ReportScriptRuntime({
    required this.template,
    required this.engine,
    required this.warnings,
    this.strict = false,
    this.maxSteps = defaultMaxSteps,
    this.report,
  });

  /// For another design page of a report: the scripts of the report, whose
  /// functions and variables this page has too.
  final ReportScriptRuntime? report;

  /// Statements and calls that the scripts of a report may run by default.
  static const int defaultMaxSteps = 5000000;

  /// `LOG(value)` adds a message to the warnings of the report.
  static const String logFunction = 'LOG';

  /// `base()` runs the script of the base report that this one replaces: that
  /// of the same element, band, or function. In a function, `base(values)`
  /// gives its result; without values, it gets those of the function.
  static const String baseFunction = 'base';

  static String _nothingAbove(ReportTemplate t) => t.base == null
      ? 'base() is for reports that inherit from another one'
      : 'The base report has no script here';

  /// The functions that the scripts and texts of [t] can call: those of its
  /// report script and of its bases.
  static Iterable<ReportScriptFunction> functionsOf(ReportTemplate t) {
    ReportScriptCode? parse(String source, {bool functions = true}) {
      try {
        return ReportScriptCode.parse(source, allowFunctions: functions);
      } on ReportScriptException {
        return null;
      }
    }

    return _Bases(
      t,
      (String source, {required bool functions}) =>
          parse(source, functions: functions),
    ).functions(parse(t.script)).values;
  }

  static const String _mainName = 'Report script';
  static const int _maxDepth = 64;
  static const int _maxText = 1 << 20;

  /// template API.
  final ReportTemplate template;

  /// engine API.
  final QudsExpressionEngine engine;

  /// Failures and messages of the scripts are added here.
  final List<String> warnings;

  /// Throw on failures instead of adding them to [warnings].
  final bool strict;

  /// maxSteps API.
  final int maxSteps;

  final Map<String, ReportScriptCode?> _parsed = <String, ReportScriptCode?>{};
  final Map<String, ReportScriptFunction> _functions =
      <String, ReportScriptFunction>{};
  late final _Vars _globals = report?._globals ?? <String, ReportValue>{};
  final List<_Vars?> _frames = <_Vars?>[];
  final Set<String> _reported = <String>{};
  int _steps = 0;
  int _at = 0;
  Object? _self;
  _Level? _level;
  late final _Bases _bases = _Bases(
    template,
    (String source, {required bool functions}) =>
        _script(source, 'Script of the base report', functions: functions),
  );

  /// The design of the bands that [before] copied.
  final Expando<ReportBand> _designs = Expando<ReportBand>();

  /// Band that is printing.
  ReportBand? current;

  /// The column of each element that prints once for each column of the data.
  Expando<ReportColumnInfo>? columns;

  ReportScope _in(ReportElement e, ReportScope scope) {
    final ReportColumnInfo? column = columns?[e];
    return column == null ? scope : scope.copyWith(column: column);
  }

  /// [printing] takes the place of [band], as returned by [before].
  void replace(ReportBand band, ReportBand printing) {
    _designs[printing] = _designs[band] ?? band;
    current = printing;
  }
  ReportScriptCode? _main;
  ReportScope _scope = ReportScope(
    data: ReportRecord.empty,
    variables: ReportRecord.empty,
    system: ReportSystemInfo(now: DateTime.fromMillisecondsSinceEpoch(0)),
  );
  ReportValue _result = ReportNull.instance;

  /// Whether [t] has any script.
  static bool usedBy(ReportTemplate t) =>
      t.script.trim().isNotEmpty || t.bands.any(_scripted);

  static bool _has(String? s) => s != null && s.trim().isNotEmpty;

  static bool _scripted(ReportBand b) =>
      _has(b.beforePrint) ||
      _has(b.afterPrint) ||
      b.elements.any(
        (ReportElement e) => _has(e.beforePrint) || _has(e.afterPrint),
      );

  /// Every script of [t] with the diagnostic path it is reported at.
  static Iterable<(String path, String source)> of(ReportTemplate t) =>
      withOwners(
        t,
      ).map(((String, String, Object?, ReportBand?) s) => (s.$1, s.$2));

  /// [of], with the element or band that has the script, and the band it
  /// prints in. Both are null for the report script.
  static Iterable<(String path, String source, Object? owner, ReportBand? band)>
  withOwners(ReportTemplate t) sync* {
    if (_has(t.script)) {
      yield ('Script', t.script, null, null);
    }
    for (final ReportBand b in t.bands) {
      final String bp = 'Bands/${b.kind.xmlName}';
      if (_has(b.beforePrint)) {
        yield ('$bp@beforePrint', b.beforePrint!, b, b);
      }
      if (_has(b.afterPrint)) {
        yield ('$bp@afterPrint', b.afterPrint!, b, b);
      }
      for (int i = 0; i < b.elements.length; i++) {
        final ReportElement e = b.elements[i];
        final String ep = '$bp/${e.displayName}[$i]';
        if (_has(e.beforePrint)) {
          yield ('$ep@beforePrint', e.beforePrint!, e, b);
        }
        if (_has(e.afterPrint)) {
          yield ('$ep@afterPrint', e.afterPrint!, e, b);
        }
      }
    }
  }

  /// Mistakes in the scripts of [t] that show without running them: wrong
  /// syntax, unknown functions, elements, and properties, and variables that
  /// are not declared. [knowsFunction] tells the functions of the reports.
  static List<ReportScriptProblem> check(
    ReportTemplate t, {
    bool Function(String name) knowsFunction = QudsExpressionEngine.isBuiltIn,
  }) => _ScriptCheck(t, knowsFunction).run();

  /// Reads the report script, so that its functions can be called.
  void load() {
    if (_has(template.script)) {
      _main = _script(template.script, _mainName, functions: true);
    }
    _functions
      ..addAll(report?._functions ?? const <String, ReportScriptFunction>{})
      ..addAll(_bases.functions(_main));
  }

  /// Runs the report script.
  void start(ReportScope scope) {
    // The host may still use the records it gave as variables.
    restore(save(scope), scope);
    final ReportScriptCode? script = _main;
    if (script != null) {
      _run(
        script,
        _mainName,
        scope,
        null,
        null,
        frame: _globals,
        above: script._callsBase ? _bases.ofReport(script) : null,
      );
    }
  }

  /// Runs the script of [design] before it prints. Returns the band to
  /// print: a copy that the scripts can change.
  ReportBand before(ReportBand design, ReportScope scope) {
    final ReportBand band = _scripted(design) ? design.copy() : design;
    _designs[band] = design;
    current = band;
    _event(band.beforePrint, 'before', band, band, scope);
    return band;
  }

  /// Runs the scripts of the elements of [band] before they print.
  void beforeElements(ReportBand band, ReportScope scope) {
    for (final ReportElement e in band.elements) {
      if (e is! ReportTableElement) {
        _event(e.beforePrint, 'before', e, band, _in(e, scope));
      }
    }
  }

  /// Runs what comes after [band], as returned by [before], was printed.
  void after(ReportBand band, ReportScope scope) {
    for (final ReportElement e in band.elements) {
      if (e is! ReportTableElement &&
          _has(e.afterPrint) &&
          _shown(e.visibleWhen, _in(e, scope))) {
        _event(e.afterPrint, 'after', e, band, _in(e, scope));
      }
    }
    _event(band.afterPrint, 'after', band, band, scope);
  }

  /// Runs the script of [table], which is in [band], before one of its rows.
  /// Returns the table to print the row with, or null to leave it out.
  ReportTableElement? beforeRow(
    ReportTableElement table,
    ReportBand band,
    ReportScope scope,
  ) {
    current = band;
    if (!_has(table.beforePrint)) {
      return table;
    }
    final ReportTableElement row = table.clone(keepId: true);
    _event(row.beforePrint, 'before', row, band, scope);
    return row.visibleWhen == table.visibleWhen ||
            _shown(row.visibleWhen, scope)
        ? row
        : null;
  }

  /// Runs the script of [table] after one of its rows.
  void afterRow(ReportTableElement table, ReportBand band, ReportScope scope) =>
      _event(table.afterPrint, 'after', table, band, scope);

  /// The variables as they are now.
  ReportScriptState save(ReportScope scope) => (
    globals: Map<String, ReportValue>.of(_globals),
    variables: _copy(scope.variables.fields),
  );

  /// Puts the variables back as they were at [state].
  void restore(ReportScriptState state, ReportScope scope) {
    _globals
      ..clear()
      ..addAll(state.globals);
    scope.variables.fields
      ..clear()
      ..addAll(_copy(state.variables));
  }

  static _Vars _copy(_Vars fields) => <String, ReportValue>{
    for (final MapEntry<String, ReportValue> e in fields.entries)
      e.key: switch (e.value) {
        ReportRecord(:final Map<String, ReportValue> fields) => ReportRecord(
          _copy(fields),
        ),
        final ReportValue v => v,
      },
  };

  bool _shown(String? when, ReportScope scope) {
    if (!_has(when)) {
      return true;
    }
    try {
      return _designValue(when!, scope).truthy;
    } on ReportExpressionException {
      // Printing the element reports it.
      return true;
    }
  }

  /// Value of [source] of the design, which does not see local variables.
  ReportValue _designValue(String source, ReportScope scope) {
    _frames.add(null);
    try {
      return source.contains('{{')
          ? engine.valueOf(ReportTemplateText.parse(source), scope)
          : engine.evaluateSource(source, scope);
    } finally {
      _frames.removeLast();
    }
  }

  void _event(
    String? source,
    String when,
    Object self,
    ReportBand? band,
    ReportScope scope,
  ) {
    if (!_has(source)) {
      return;
    }
    final String owner = switch (self) {
      ReportElement() => self.displayName,
      ReportBand() => self.kind.xmlName,
      _ => '',
    };
    final String where = 'Script of $owner ($when print)';
    final ReportScriptCode? script = _script(source!, where, functions: false);
    if (script != null) {
      _run(
        script,
        where,
        scope,
        self,
        band,
        frame: <String, ReportValue>{},
        above: script._callsBase
            ? _bases.ofEvent(
                self is ReportBand ? _designs[self] ?? self : self,
                '${when}Print',
                source,
              )
            : null,
      );
    }
  }

  ReportScriptCode? _script(
    String source,
    String where, {
    required bool functions,
  }) => _parsed.putIfAbsent(source, () {
    try {
      return ReportScriptCode.parse(source, allowFunctions: functions);
    } on ReportScriptException catch (e) {
      _failed(where, e);
      return null;
    }
  });

  void _failed(String where, ReportScriptException e) {
    final String message = '$where, line ${e.line}: ${e.message}';
    if (strict) {
      throw ReportExpressionException(message);
    }
    // The same script fails for each row: say it once.
    if (_reported.add(message)) {
      warnings.add(message);
    }
  }

  void _run(
    ReportScriptCode script,
    String where,
    ReportScope scope,
    Object? self,
    ReportBand? band, {
    required _Vars frame,
    List<ReportScriptFunction>? above,
  }) {
    if (_steps > maxSteps) {
      return;
    }
    _scope = scope;
    _level = above == null
        ? null
        : (above: above, parameters: const <String>[]);
    _self = self;
    final ReportBand? outer = current;
    current = band;
    _frames.add(frame);
    try {
      _block(script._body);
    } on ReportScriptException catch (e) {
      _failed(where, e);
    } on ReportExpressionException catch (e) {
      _failed(where, ReportScriptException(e.message, _at));
    } finally {
      _frames.removeLast();
      _self = null;
      _level = null;
      current = outer;
    }
  }

  Never _fail(String message) => throw ReportScriptException(message, _at);

  void _step() {
    if (++_steps > maxSteps) {
      _fail('The scripts run for too long; they were stopped');
    }
  }

  ReportValue _eval(ReportExpr e) => engine.evaluateRoot(e, _scope);

  _Next _block(List<_Stmt> body) {
    for (final _Stmt s in body) {
      final _Next next = _execute(s);
      if (next != _Next.go) {
        return next;
      }
    }
    return _Next.go;
  }

  _Next _execute(_Stmt s) {
    _at = s.line;
    _step();
    switch (s) {
      case _Var():
        _frames.last![s.name.toLowerCase()] = s.value == null
            ? ReportNull.instance
            : _limited(_eval(s.value!));
      case _Assign():
        ReportValue value = _eval(s.value);
        if (s.op case final ReportBinaryOp op) {
          final ReportValue old = _eval(s.target);
          value = _eval(
            ReportBinaryExpr(
              op,
              // An empty variable counts from 0, or from an empty text.
              ReportLiteralExpr(
                old.isNull && value is! ReportText
                    ? const ReportNumber(0)
                    : old,
              ),
              ReportLiteralExpr(value),
            ),
          );
        }
        _at = s.line;
        _assign(s.target, _limited(value));
      case _Eval():
        _eval(s.value);
      case _If():
        return _block(_eval(s.condition).truthy ? s.then : s.otherwise);
      case _Loop():
        _block(s.start);
        while (s.condition == null || _eval(s.condition!).truthy) {
          final _Next next = _block(s.body);
          if (next == _Next.exit) {
            return next;
          }
          if (next == _Next.leave) {
            break;
          }
          _block(s.step);
          _at = s.line;
          _step();
        }
      case _ForEach():
        final ReportValue list = _eval(s.list);
        final List<ReportValue> items = switch (list) {
          ReportList(:final List<ReportValue> items) => items,
          ReportNull() => const <ReportValue>[],
          _ => <ReportValue>[list],
        };
        for (final ReportValue v in items) {
          _step();
          _frames.last![s.name.toLowerCase()] = v;
          final _Next next = _block(s.body);
          if (next == _Next.exit) {
            return next;
          }
          if (next == _Next.leave) {
            break;
          }
        }
      case _Return():
        _result = s.value == null ? ReportNull.instance : _eval(s.value!);
        return _Next.exit;
      case _Jump():
        return s.exit ? _Next.leave : _Next.stop;
    }
    return _Next.go;
  }

  ReportValue _limited(ReportValue v) {
    if (v is ReportText && v.value.length > _maxText) {
      _fail('The text is too long');
    }
    return v;
  }

  // ---------------------------------------------------------------- names

  @override
  ReportValue? name(String name) {
    final String key = name.toLowerCase();
    final _Vars? frame = _frames.isEmpty ? null : _frames.last;
    return frame?[key] ?? _globals[key];
  }

  @override
  ReportValue? member(String object, String name, ReportScope scope) {
    if (_frames.isEmpty || _frames.last == null || this.name(object) != null) {
      return null;
    }
    final Object? target = _object(object);
    return target == null ? null : _access(target, name.toLowerCase(), null);
  }

  @override
  ReportValue? call(
    String name,
    List<ReportValue> arguments,
    ReportScope scope,
  ) {
    if (name == logFunction) {
      warnings.add(
        arguments.map((ReportValue v) => engine.formatter.display(v)).join(' '),
      );
      return ReportNull.instance;
    }
    if (name.toLowerCase() == baseFunction) {
      return _callBase(arguments, scope);
    }
    final ReportScriptFunction? f = _functions[name.toLowerCase()];
    return f == null
        ? null
        : _invoke(
            f,
            arguments,
            scope,
            f._callsBase ? _basesOf(f).ofFunction(f) : null,
          );
  }

  _Bases _basesOf(ReportScriptFunction f) =>
      report != null &&
          identical(report!._functions[f.name.toLowerCase()], f)
      ? report!._basesOf(f)
      : _bases;

  ReportValue? _callBase(List<ReportValue> arguments, ReportScope scope) {
    final _Level? level = _level;
    final _Vars? frame = _frames.lastOrNull;
    if (level == null || frame == null) {
      return null;
    }
    if (level.above.isEmpty) {
      throw ReportExpressionException(_nothingAbove(template));
    }
    final ReportScriptFunction f = level.above.first;
    return _invoke(
      f,
      arguments.isEmpty
          ? <ReportValue>[
              for (final String p in level.parameters.take(f.parameters.length))
                frame[p.toLowerCase()] ?? ReportNull.instance,
            ]
          : arguments,
      scope,
      level.above.sublist(1),
      // The report script of the base declares its variables for all scripts.
      frame: identical(frame, _globals) ? _globals : null,
      name: baseFunction,
    );
  }

  /// Runs [f]. [above] is what `base()` runs in it.
  ReportValue _invoke(
    ReportScriptFunction f,
    List<ReportValue> arguments,
    ReportScope scope,
    List<ReportScriptFunction>? above, {
    _Vars? frame,
    String? name,
  }) {
    final String called = name ?? f.name;
    if (arguments.length > f.parameters.length) {
      throw ReportExpressionException(
        '$called() takes ${f.parameters.length} values, '
        'not ${arguments.length}',
      );
    }
    if (_frames.length >= _maxDepth) {
      throw ReportExpressionException('$called() calls itself too often');
    }
    final int line = _at;
    final ReportScope outer = _scope;
    final _Level? level = _level;
    _scope = scope;
    _level = above == null ? null : (above: above, parameters: f.parameters);
    _frames.add(
      frame ??
          <String, ReportValue>{
            for (int i = 0; i < f.parameters.length; i++)
              f.parameters[i].toLowerCase(): i < arguments.length
                  ? arguments[i]
                  : ReportNull.instance,
          },
    );
    try {
      _result = ReportNull.instance;
      final _Next next = _block(f._body);
      final ReportValue result = _result;
      _result = ReportNull.instance;
      return next == _Next.exit ? result : ReportNull.instance;
    } on ReportScriptException catch (e) {
      throw ReportExpressionException(
        '${e.message} ($called(), line ${e.line})',
      );
    } on ReportExpressionException catch (e) {
      if (e.message.contains('(), line ')) {
        rethrow;
      }
      throw ReportExpressionException('${e.message} ($called(), line $_at)');
    } finally {
      _frames.removeLast();
      _scope = outer;
      _level = level;
      _at = line;
    }
  }

  Object? _object(String name) {
    final String key = name.toLowerCase();
    if (key == 'this') {
      return _self;
    }
    if (key == 'band') {
      return current;
    }
    // Of the elements that print in each column, the one in this column.
    final int? column = _scope.column?.index;
    ReportElement? first;
    for (final ReportElement e
        in current?.elements ?? const <ReportElement>[]) {
      if (e.name?.toLowerCase() == key) {
        if (column == null || columns?[e]?.index == column) {
          return e;
        }
        first ??= e;
      }
    }
    if (first != null) {
      return first;
    }
    final ReportElement? e = template.elementNamed(name)?.$2;
    if (e != null) {
      return e;
    }
    final ReportBandKind? kind = ReportBandKind.fromXml(name);
    return kind == null ? null : template.band(kind);
  }

  void _assign(ReportExpr target, ReportValue value) {
    switch (target) {
      case ReportIdentifierExpr(:final String name):
        final String key = name.toLowerCase();
        final _Vars frame = _frames.last!;
        if (frame.containsKey(key)) {
          frame[key] = value;
        } else if (_globals.containsKey(key)) {
          _globals[key] = value;
        } else {
          _fail(
            _scope.variables.field(name) == null
                ? '"$name" is not declared; write "var $name = …"'
                : 'To change the variable, write "Variables.$name = …"',
          );
        }
        return;
      case ReportMemberExpr(
            target: ReportIdentifierExpr(name: final String object),
            :final String name,
          )
          when !_isVariables(object):
        final Object? found = _object(object);
        if (found == null) {
          _fail('There is no element "$object"');
        }
        if (_access(found, name.toLowerCase(), value) == null) {
          _fail('"$object" has no "$name" to change');
        }
        return;
      case ReportMemberExpr(
            target: ReportIndexExpr(
              target: ReportMemberExpr(
                target: ReportIdentifierExpr(name: final String object),
                name: final String part,
              ),
              :final ReportExpr index,
            ),
            :final String name,
          )
          when part.toLowerCase() == 'cells':
        final Object? table = _object(object);
        if (table is! ReportTableElement) {
          _fail('There is no table "$object"');
        }
        final int? i = _eval(index).asNumber?.toInt();
        if (i == null || i < 0 || i >= table.cells.length) {
          _fail('"$object" has cells 0 to ${table.cells.length - 1}');
        }
        if (_cell(table.cells[i], name.toLowerCase(), value) == null) {
          _fail('A cell has no "$name" to change');
        }
        return;
      default:
        final List<String> path =
            ReportExpression.dottedPath(target)?.split('.') ?? <String>[''];
        if (path.length > 1 && _isVariables(path.first)) {
          _setVariable(path.sublist(1), value);
          return;
        }
        _fail('"${path.join('.')}" cannot be changed');
    }
  }

  static bool _isVariables(String name) =>
      const <String>{'variables', 'vars', 'var'}.contains(name.toLowerCase());

  void _setVariable(List<String> path, ReportValue value) {
    _Vars at = _scope.variables.fields;
    String key(String name) => at.keys.firstWhere(
      (String k) => k.toLowerCase() == name.toLowerCase(),
      orElse: () => name,
    );
    for (final String folder in path.take(path.length - 1)) {
      final String k = key(folder);
      final ReportValue? next = at[k];
      if (next is ReportRecord) {
        at = next.fields;
      } else {
        final _Vars fields = <String, ReportValue>{};
        at[k] = ReportRecord(fields);
        at = fields;
      }
    }
    at[key(path.last)] = value;
  }

  // ----------------------------------------------------------- properties

  /// Reads property [key] of [o], or changes it to [v]. Null when there is
  /// no such property.
  ReportValue? _access(Object o, String key, ReportValue? v) {
    ReportValue length(double now, void Function(double) set) {
      if (v == null) {
        return ReportNumber(
          double.parse((now / template.unit.points).toStringAsFixed(4)),
        );
      }
      final double? points = v is ReportText
          ? ReportUnits.tryParse(v.value, defaultUnit: template.unit)
          : v.asNumber == null
          ? null
          : v.asNumber! * template.unit.points;
      if (points == null || !points.isFinite) {
        _fail('"${v.displayText}" is not a length');
      }
      set(points);
      return v;
    }

    ReportValue number(double? now, void Function(double) set) {
      if (v == null) {
        return ReportValue.from(now);
      }
      final num? n = v.asNumber;
      if (n == null || !n.isFinite) {
        _fail('"${v.displayText}" is not a number');
      }
      set(n.toDouble());
      return v;
    }

    ReportValue flag(bool? now, void Function(bool) set) {
      if (v == null) {
        return ReportBool(now ?? false);
      }
      set(v.truthy);
      return v;
    }

    ReportValue text(String? now, void Function(String?) set) {
      if (v == null) {
        return ReportValue.from(now);
      }
      set(v.isNull ? null : v.displayText);
      return v;
    }

    ReportValue color(String? now, void Function(String?) set) =>
        v == null || v.isNull
        ? text(now, set)
        : text(now, (String? s) => set(_color(s!)));

    ReportValue choice<T extends Enum>(
      List<T> values,
      T now,
      void Function(T) set,
    ) {
      if (v == null) {
        return ReportText(now.name);
      }
      final T? found = reportEnumByName(values, v.displayText);
      if (found == null) {
        _fail(
          '"${v.displayText}" is none of '
          '${values.map((T x) => x.name).join(', ')}',
        );
      }
      set(found);
      return v;
    }

    ReportValue sides(Set<ReportBorderSide> now) {
      if (v == null) {
        return ReportText(
          now.isEmpty
              ? 'none'
              : now.map((ReportBorderSide x) => x.name).join(' '),
        );
      }
      final Set<ReportBorderSide> next = <ReportBorderSide>{};
      for (final String name in v.displayText.trim().split(RegExp(r'[\s,]+'))) {
        final ReportBorderSide? side = reportEnumByName(
          ReportBorderSide.values,
          name,
        );
        if (side != null) {
          next.add(side);
        } else if (name.toLowerCase() == 'all') {
          next.addAll(ReportBorderSide.values);
        } else if (name.isNotEmpty && name.toLowerCase() != 'none') {
          _fail('"$name" is not a side: left, top, right, bottom, all or none');
        }
      }
      now
        ..clear()
        ..addAll(next);
      return v;
    }

    ReportValue content(
      String now,
      String? format,
      void Function(String) set, {
      required bool typed,
    }) {
      if (v != null) {
        set(_literal(v));
        return v;
      }
      final ReportValue value = now.contains('{{')
          ? _designValue(now, _scope)
          : ReportText(now);
      return typed ? value : ReportText(engine.formatter.format(value, format));
    }

    if (o is ReportBand) {
      return switch (key) {
        'visible' => flag(
          v == null && _shown(o.visibleWhen, _scope),
          (bool b) => o.visibleWhen = b ? null : 'false',
        ),
        'height' => length(o.height, (double d) => o.height = d),
        'rowheight' => length(
          o.rowHeight ?? o.height,
          (double d) => o.rowHeight = d,
        ),
        'background' => color(o.background, (String? s) => o.background = s),
        'newpagebefore' => flag(
          o.newPageBefore,
          (bool b) => o.newPageBefore = b,
        ),
        'newpageafter' => flag(o.newPageAfter, (bool b) => o.newPageAfter = b),
        'keeptogether' => flag(o.keepTogether, (bool b) => o.keepTogether = b),
        _ => null,
      };
    }
    final ReportElement e = o as ReportElement;
    switch (key) {
      case 'name' when v == null:
        return ReportText(e.name ?? '');
      case 'visible':
        return flag(
          v == null && _shown(e.visibleWhen, _scope),
          (bool b) => e.visibleWhen = b ? null : 'false',
        );
      case 'x' || 'left':
        return length(e.x, (double d) => e.x = d);
      case 'y' || 'top':
        return length(e.y, (double d) => e.y = d);
      case 'width':
        return length(e.width, (double d) => e.width = d);
      case 'height':
        return length(e.height, (double d) => e.height = d);
    }
    return switch (e) {
      ReportTextElement() => switch (key) {
        'text' || 'value' => content(e.plainText, e.format, (String s) {
          e
            ..text = s
            ..runs.clear();
        }, typed: key == 'value'),
        'format' => text(e.format, (String? s) => e.format = s),
        'color' => color(e.style.color, (String? s) => e.style.color = s),
        'fontfamily' => text(
          e.style.fontFamily,
          (String? s) => e.style.fontFamily = s,
        ),
        'fontsize' => number(
          e.style.fontSize ?? template.defaultFontSize,
          (double d) => e.style.fontSize = d,
        ),
        'bold' => flag(e.style.bold, (bool b) => e.style.bold = b),
        'italic' => flag(e.style.italic, (bool b) => e.style.italic = b),
        'underline' => flag(
          e.style.underline,
          (bool b) => e.style.underline = b,
        ),
        'background' => color(e.background, (String? s) => e.background = s),
        'bordercolor' => color(e.borderColor, (String? s) => e.borderColor = s),
        'borderwidth' => number(e.borderWidth, (double d) => e.borderWidth = d),
        'bordersides' => sides(e.borderSides),
        'align' => choice(
          ReportTextAlign.values,
          e.align,
          (ReportTextAlign a) => e.align = a,
        ),
        'verticalalign' => choice(
          ReportVerticalAlign.values,
          e.verticalAlign,
          (ReportVerticalAlign a) => e.verticalAlign = a,
        ),
        'editable' => flag(e.editable, (bool b) => e.editable = b),
        'hidezeros' => flag(e.hideZeros, (bool b) => e.hideZeros = b),
        'markup' => flag(e.markup, (bool b) => e.markup = b),
        'rotation' => number(
          e.rotation.toDouble(),
          (double d) => e.rotation = reportRotation(d),
        ),
        _ => null,
      },
      ReportImageElement() => switch (key) {
        'source' => content(
          e.source,
          null,
          (String s) => e.source = s,
          typed: true,
        ),
        'background' => color(e.background, (String? s) => e.background = s),
        'bordercolor' => color(e.borderColor, (String? s) => e.borderColor = s),
        'borderwidth' => number(e.borderWidth, (double d) => e.borderWidth = d),
        'bordersides' => sides(e.borderSides),
        _ => null,
      },
      ReportWordElement() => switch (key) {
        'source' => content(
          e.source,
          null,
          (String s) => e.source = s,
          typed: true,
        ),
        'background' => color(e.background, (String? s) => e.background = s),
        'bordercolor' => color(e.borderColor, (String? s) => e.borderColor = s),
        'borderwidth' => number(e.borderWidth, (double d) => e.borderWidth = d),
        'bordersides' => sides(e.borderSides),
        _ => null,
      },
      ReportBarcodeElement() => switch (key) {
        'data' || 'value' => content(
          e.data,
          null,
          (String s) => e.data = s,
          typed: false,
        ),
        'showtext' => flag(e.showText, (bool b) => e.showText = b),
        'color' => color(e.color, (String? s) => e.color = s),
        'background' => color(e.background, (String? s) => e.background = s),
        _ => null,
      },
      ReportShapeElement() => switch (key) {
        'color' => color(e.strokeColor, (String? s) => e.strokeColor = s),
        'fill' || 'background' => color(e.fill, (String? s) => e.fill = s),
        'strokewidth' => number(e.strokeWidth, (double d) => e.strokeWidth = d),
        'editable' => flag(e.editable, (bool b) => e.editable = b),
        'checked' => flag(
          v == null &&
              _has(e.checkedWhen) &&
              _designValue(e.checkedWhen!, _scope).truthy,
          (bool b) => e.checkedWhen = '$b',
        ),
        _ => null,
      },
      ReportTableElement() => switch (key) {
        'cells' when v == null => ReportList(<ReportValue>[
          for (final ReportTableCell c in e.cells)
            ReportRecord(<String, ReportValue>{
              for (final String k in cellProperties)
                k: _cell(c, k, null) ?? ReportNull.instance,
            }),
        ]),
        'background' when v != null => () {
          for (final ReportTableCell c in e.cells) {
            _cell(c, key, v);
          }
          return v;
        }(),
        'color' => color(e.color, (String? s) => e.color = s),
        'bold' when v != null => () {
          for (final ReportTableCell c in e.cells) {
            c.bold = v.truthy;
          }
          return v;
        }(),
        'fontfamily' => text(e.fontFamily, (String? s) => e.fontFamily = s),
        'fontsize' => number(
          e.fontSize ?? template.defaultFontSize,
          (double d) => e.fontSize = d,
        ),
        'bordercolor' => color(e.borderColor, (String? s) => e.borderColor = s),
        _ => null,
      },
      ReportChartElement() => switch (key) {
        'title' => content(
          e.title,
          null,
          (String s) => e.title = s,
          typed: false,
        ),
        'background' => color(e.background, (String? s) => e.background = s),
        _ => null,
      },
      ReportCrosstabElement() || ReportSubreportElement() => null,
    };
  }

  ReportValue? _cell(ReportTableCell c, String key, ReportValue? v) {
    switch (key) {
      case 'text' || 'value':
        if (v != null) {
          c
            ..field = null
            ..text = _literal(v);
          return v;
        }
        final ReportValue value = _designValue(c.template, _scope);
        return key == 'value' || !c.template.contains('{{')
            ? value
            : ReportText(engine.formatter.format(value, c.format));
      case 'format':
        if (v != null) {
          c.format = v.isNull ? null : v.displayText;
        }
        return ReportValue.from(c.format);
      case 'color':
        if (v != null) {
          c.color = v.isNull ? null : _color(v.displayText);
        }
        return ReportValue.from(c.color);
      case 'background':
        if (v != null) {
          c.background = v.isNull ? null : _color(v.displayText);
        }
        return ReportValue.from(c.background);
      case 'bold':
        if (v != null) {
          c.bold = v.truthy;
        }
        return ReportBool(c.bold ?? false);
      case 'italic':
        if (v != null) {
          c.italic = v.truthy;
        }
        return ReportBool(c.italic ?? false);
    }
    return null;
  }

  /// Whether scripts can read or change [name] of [object], an element or a
  /// band. Knows the other names of the properties too (`left` for `x`).
  static bool hasProperty(Object object, String name) {
    final String key = name.toLowerCase();
    if (propertiesOf(object).any((String p) => p.toLowerCase() == key)) {
      return true;
    }
    return switch (object) {
      ReportBand() => false,
      ReportElement() =>
        const <String>{
              'name', 'visible', 'x', 'y', 'left', 'top', 'width', 'height', //
            }.contains(key) ||
            (key == 'value' && object is ReportBarcodeElement) ||
            (key == 'background' && object is ReportShapeElement),
      _ => false,
    };
  }

  /// Names of the properties of a table cell.
  static const List<String> cellProperties = <String>[
    'text', 'value', 'format', 'color', 'background', 'bold', 'italic', //
  ];

  static const List<String> _common = <String>[
    'visible', 'x', 'y', 'width', 'height', //
  ];

  /// Names of the properties that scripts can use on [object], an element or
  /// a band; for completion.
  static List<String> propertiesOf(Object? object) => switch (object) {
    ReportBand() => const <String>[
      'visible', 'height', 'rowHeight', 'background', 'newPageBefore', //
      'newPageAfter', 'keepTogether',
    ],
    ReportTextElement() => const <String>[
      'text', 'value', ..._common, 'color', 'background', 'bold', 'italic', //
      'underline', 'fontSize', 'fontFamily', 'format', 'align',
      'verticalAlign', 'borderColor', 'borderWidth', 'borderSides',
      'editable', 'hideZeros', 'markup', 'rotation',
    ],
    ReportImageElement() || ReportWordElement() => const <String>[
      'source', ..._common, 'background', 'borderColor', 'borderWidth', //
      'borderSides',
    ],
    ReportBarcodeElement() => const <String>[
      'data', ..._common, 'showText', 'color', 'background', //
    ],
    ReportShapeElement() => const <String>[
      ..._common, 'color', 'fill', 'strokeWidth', 'editable', 'checked', //
    ],
    ReportTableElement() => const <String>[
      'cells', 'visible', 'color', 'background', 'bold', 'fontSize', //
      'fontFamily', 'borderColor',
    ],
    ReportChartElement() => const <String>['title', ..._common, 'background'],
    ReportElement() => _common,
    _ => const <String>[],
  };

  String _color(String raw) {
    final bool named = template.colors.keys.any(
      (String k) => k.toLowerCase() == raw.trim().toLowerCase(),
    );
    if (!named && ReportColor.tryParse(raw) == null) {
      _fail('"$raw" is not a color');
    }
    return raw.trim();
  }

  /// Template text that prints [v] as it is; numbers and dates keep their
  /// type for formats and Excel.
  static String _literal(ReportValue v) => switch (v) {
    ReportNumber(:final num value) when value.isFinite =>
      '{{${v.displayText}}}',
    ReportDate(:final DateTime value)
        when value.hour == 0 && value.minute == 0 && value.second == 0 =>
      '{{DATE(${value.year}, ${value.month}, ${value.day})}}',
    _ => v.displayText.replaceAll('{{', "{{'{{'}}"),
  };
}
