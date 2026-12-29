#!/usr/bin/env python3
"""Runs the office macros on the Dart VM and compiled to JavaScript.

Every tool/macros/web_*_smoke.dart must succeed on both, and what it prints must
be the same, as must the results of the shared language cases in
test/fixtures/vba_conformance. Compiling takes most of the time, so all of them
are compiled as one program.
"""
import base64
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import subprocess
import sys
import time

ENGINE = Path(__file__).resolve().parents[2] / 'packages/quds_office_engine'
OUT = ENGINE / 'build/macros'
# The example that a smoke program gets, where its name does not say it:
# WORD_LISTS_BAS_BASE64 is example/macros/word_lists.bas.
EXAMPLES = {
    'WORD_CELL_FORMAT': 'word_table_formatting',
    'WORD_CELL_PARAGRAPHS': 'word_table_paragraphs',
    'WORD_CELL_PREFIX': 'word_table_prefix',
    'WORD_CELL_SUFFIX': 'word_table_suffix',
    'WORD_CELL_TEXT': 'word_table_text_controls',
    'WORD_MID_ASSIGNMENT': 'word_fixed_width_labels',
    'WORD_NUMERIC': 'word_numeric_report',
    'WORD_POSITION': 'word_font_position',
    'WORD_PROOFING': 'word_proofing_controls',
    'WORD_SPLIT': 'word_split_report',
    'WORD_TABLE': 'word_table_report',
    'WORD_TEXT': 'word_text_report',
}
# The cases that web_vba_mid_assignment_smoke.dart brings to all three programs.
MID_ASSIGNMENT = 'mid_assignment_v1'


def encoded(path):
    return base64.b64encode(path.read_bytes()).decode()


def write_program():
    """One Dart program that runs all, and the definitions it needs."""
    smokes = sorted(path.stem for path in (ENGINE / 'tool/macros').glob('web_*smoke.dart'))
    suites = sorted(path for path in (ENGINE / 'test/fixtures/vba_conformance').glob('*.json')
                    if path.stem != MID_ASSIGNMENT)
    defines = {'VBA_CONFORMANCE_BASE64': encoded(
        ENGINE / f'test/fixtures/vba_conformance/{MID_ASSIGNMENT}.json')}
    for smoke in smokes:
        source = (ENGINE / f'tool/macros/{smoke}.dart').read_text(encoding='utf-8')
        for name in re.findall(r"fromEnvironment\(\s*'(\w+)_BAS_BASE64'", source):
            example = EXAMPLES.get(name, name.lower())
            defines[f'{name}_BAS_BASE64'] = encoded(ENGINE / f'example/macros/{example}.bas')
    lines = [
        "import 'dart:async';", "import 'dart:convert';",
        "import '../../test/support/vba_conformance.dart';",
        "import '../../tool/macros/web_vba_split_conformance.dart' show splitSuites;",
        *(f"import '../../tool/macros/{smoke}.dart' as {smoke};" for smoke in smokes),
        'String _json(VbaConformanceSuite suite) =>',
        '    canonicalVbaConformanceJson(runVbaConformanceSuite(suite));',
        'String _suite(String encoded) =>',
        '    _json(VbaConformanceSuite.parse(utf8.decode(base64Decode(encoded))));',
        # The same cases in Word, Excel and PowerPoint.
        'String _split(String encoded) =>',
        "    '[${splitSuites(utf8.decode(base64Decode(encoded))).map(_json).join(',')}]';",
        'Future<void> _run(String name, FutureOr<Object?> Function() body) async {',
        "  print('=== $name');",
        '  try {', '    final result = await body();', '    if (result is String) print(result);',
        "    print('=== ok');",
        '  } catch (error, stack) {', "    print('=== failed: $error\\n$stack');", '  }', '}',
        'Future<void> main() async {',
        # A main without a Future result is a statement here.
        *(f"  await _run('{smoke}', () async {{ await (({smoke}.main as Function)() as Object?); return null; }});"
          for smoke in smokes),
        *(f"  await _run('{path.stem}', () => "
          f"{'_split' if path.stem == 'split_v1' else '_suite'}('{encoded(path)}'));"
          for path in suites),
        "  print('=== end');", '}',
    ]
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / 'all.dart').write_text('\n'.join(lines), encoding='utf-8')
    return [f'-D{name}={value}' for name, value in defines.items()], smokes, suites


def run(command):
    start = time.monotonic()
    result = subprocess.run(command, cwd=ENGINE, capture_output=True, encoding='utf-8')
    print(f'{" ".join(command[:2])[:20]}: {time.monotonic() - start:.0f} s', flush=True)
    if result.returncode:
        sys.exit(f'{result.stdout[-3000:]}\n{result.stderr[-3000:]}')
    return result.stdout


def sections(output):
    """Map each program to what it printed. All of them must have ended."""
    if not output.endswith('=== end\n'):
        sys.exit(f'The run stopped early:\n{output[-3000:]}')
    found = {}
    for match in re.finditer(r'^=== (\w+)\n((?:(?!^=== ).*\n)*)=== (ok|failed.*\n(?:(?!^=== ).*\n)*)',
                             output, re.M):
        found[match[1]] = (match[3] == 'ok', match[2], match[3])
    return found


def same(one, other):
    if one == other:
        return True
    try:  # 1.0 is written as 1 in JavaScript.
        return json.loads(one) == json.loads(other)
    except ValueError:
        return False


def main():
    defines, smokes, suites = write_program()
    program = 'build/macros/all.dart'
    script = 'build/macros/all.js'

    def in_javascript():
        run(['dart', 'compile', 'js', '-O1', *defines, program, '-o', script])
        return run(['node', '-e', 'globalThis.self = globalThis; require(process.argv[1])', f'./{script}'])

    with ThreadPoolExecutor() as pool:
        vm = pool.submit(run, ['dart', *defines, program])
        js = pool.submit(in_javascript)
        vm, js = sections(vm.result()), sections(js.result())
    failures = 0
    names = [*smokes, *(path.stem for path in suites)]
    for name in names:
        problems = [f'{where}: {result[name][2]}' for where, result in (('VM', vm), ('JavaScript', js))
                    if not result[name][0]]
        if not problems and not same(vm[name][1], js[name][1]):
            problems = ['the VM and JavaScript differ']
        if not problems and name not in smokes and not vm[name][1].strip():
            problems = ['no output']
        if problems:
            failures += 1
            print(f'::error::Office macros, {name}: ' + '\n'.join(problems))
    print(f'{len(names) - failures} of {len(names)} macro programs passed')
    sys.exit(bool(failures))


if __name__ == '__main__':
    main()
