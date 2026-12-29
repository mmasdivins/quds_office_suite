#!/usr/bin/env python3
"""Tell whether a check already passed for exactly these files.

Merging a pull request that was up to date gives `main` the files that the pull
request was tested with. Testing them again takes three quarters of an hour of
runners that other changes wait for. Prints `true` only if the pushed commit is
the merge of a pull request, has the same tree as its head, and the check passed
there. Whenever something is unclear or fails, it prints `false`.

    GITHUB_REPOSITORY=owner/name python3 tool/ci/tested.py --check Studio
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from urllib.parse import quote


def git(*arguments):
    return subprocess.run(
        ['git', *arguments], check=True, capture_output=True, text=True).stdout.strip()


def api(path):
    return json.loads(subprocess.run(
        ['gh', 'api', f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"],
        check=True, capture_output=True, text=True, timeout=60).stdout)


def tested(commit, tree, check, api=api):
    for pull in api(f'commits/{commit}/pulls'):
        if not pull.get('merged_at') or pull.get('merge_commit_sha') != commit:
            continue
        head = pull['head']['sha']
        if api(f'git/commits/{head}')['tree']['sha'] != tree:
            continue
        runs = [run for run in api(
                    f'commits/{head}/check-runs?filter=latest&check_name={quote(check)}'
                )['check_runs'] if run['app']['slug'] == 'github-actions']
        # Two runs of that name, one of them not passed: test again.
        if runs and all(run['conclusion'] == 'success' for run in runs):
            return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', required=True, help='name of the job')
    parser.add_argument('--commit', default='HEAD')
    options = parser.parse_args()
    try:
        commit = git('rev-parse', options.commit)
        result = tested(commit, git('rev-parse', f'{commit}^{{tree}}'), options.check)
    except (KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(f'{type(error).__name__}: testing again', file=sys.stderr)
        result = False
    print('true' if result else 'false')


if __name__ == '__main__':
    main()
