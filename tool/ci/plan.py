#!/usr/bin/env python3
"""Choose the parts of CI for a change.

A part runs when one of its packages changed, or when a workspace package that it
depends on changed. Every CI job asks for its own parts: a planning job before
them would have to wait for a runner first, and then all others again. Locally:

    python3 tool/ci/plan.py --base origin/main
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess

# Pure Dart packages that share one runner, in the order they are tested.
LIGHT = [
    'quds_mail_core', 'quds_mail_mime', 'quds_mail_store', 'quds_mail_transport',
    'quds_tasks_core', 'quds_tasks_graph', 'quds_tasks_caldav', 'quds_tasks_store',
    'crispoffice_credentials', 'crispoffice_doc', 'crispoffice_cli', 'crisp_diacritics',
    'crisp_marker',
]
JOBS = {
    'engine': {'quds_office_engine', 'legacy_doc_parser'},
    'editor': {'quds_office_editor'},
    'studio': {'quds_office_studio'},
    'report_studio': {'quds_report_studio'},
}
CREDENTIALS = re.compile(r'packages/crispoffice_(cli|credentials)/')
HOSTED_MCP = re.compile(r'tool/hosted-mcp/')
# A change here can affect every part.
GLOBAL = re.compile(
    r'(pubspec\.lock|analysis_options\.yaml|\.fvmrc|\.github/workflows/ci\.yml'
    r'|\.github/actions/prepare/.*|tool/ci/.*)$')


def read_packages(root: Path):
    """Map package name to its directory and the packages it depends on."""
    found = {}
    for folder in ('packages', 'apps'):
        for path in (root / folder).rglob('pubspec.yaml'):
            if {'build', 'ephemeral'} & set(path.parts):
                continue  # generated copies of plugins
            text = path.read_text(encoding='utf-8')
            name = re.search(r'^name:\s*(\S+)', text, re.M)
            sections = re.findall(
                r'^(?:dev_)?dependencies:\n((?:[ #].*\n|\n)*)', text + '\n', re.M)
            found[name[1]] = (
                path.parent.relative_to(root).as_posix() + '/',
                set(re.findall(r'^  (\w+):', ''.join(sections), re.M)))
    return {name: (directory, uses & found.keys())
            for name, (directory, uses) in found.items()}


def affected(files, packages):
    """Changed packages plus everything that depends on them."""
    result = set()
    for file in files:
        # The Studio app is nested in the editor package: take the closest one.
        owners = [name for name, (directory, _) in packages.items()
                  if file.startswith(directory)]
        if owners and not file.endswith('.md'):
            result.add(max(owners, key=lambda name: len(packages[name][0])))
    while True:
        more = {name for name, (_, uses) in packages.items() if uses & result}
        if more <= result:
            return result
        result |= more


def plan(files, packages, workspace_only=False, full=False):
    full = full or any(GLOBAL.match(file) for file in files) or (
        'pubspec.yaml' in files and not workspace_only)
    names = set(packages) if full else affected(files, packages)
    jobs = {job: bool(wanted & names) for job, wanted in JOBS.items()}
    jobs['credentials'] = full or any(CREDENTIALS.match(file) for file in files)
    jobs['hosted_mcp'] = 'crispoffice_cli' in names or any(
        HOSTED_MCP.match(file) for file in files)
    jobs['packages'] = ' '.join(name for name in LIGHT if name in names)
    return jobs


def git(*arguments):
    return subprocess.run(
        ['git', *arguments], check=True, capture_output=True, encoding='utf-8').stdout


def changed(base):
    files = git('diff', '--name-only', '--no-renames', base, 'HEAD').splitlines()
    # Registering a package in the workspace changes no other package.
    workspace_only = False
    if 'pubspec.yaml' in files:
        lines = [line for line in git('diff', '-U0', base, 'HEAD', '--', 'pubspec.yaml').splitlines()
                 if re.match(r'[+-](?![+-])', line)]
        workspace_only = all(re.match(r'[+-]  - (packages|apps)/', line) for line in lines)
    return files, workspace_only


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', help='compare HEAD with this commit')
    parser.add_argument('--full', action='store_true')
    parser.add_argument('--parts', default='', help='set "run" if one of these is affected')
    options = parser.parse_args()
    files, workspace_only = ([], False) if options.full else changed(options.base or 'HEAD^1')
    jobs = plan(files, read_packages(Path.cwd()), workspace_only, options.full)
    if parts := options.parts.split():
        jobs['run'] = any(jobs[part] for part in parts)
    print(f'{len(files)} files changed')
    print(json.dumps(jobs, indent=2))
    if output := os.environ.get('GITHUB_OUTPUT'):
        with open(output, 'a', encoding='utf-8') as sink:
            for job, value in jobs.items():
                sink.write(f'{job}={str(value).lower()}\n')


if __name__ == '__main__':
    main()
