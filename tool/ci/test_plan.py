import re
import subprocess
import sys
import unittest
from pathlib import Path

from plan import LIGHT, plan, read_packages
from tested import tested

PACKAGES = read_packages(Path(__file__).resolve().parents[2])

FIDELITY = Path(__file__).resolve().parents[2] / 'packages/quds_office_engine/tool/fidelity'


def jobs(*files, **options):
    chosen = plan(files, PACKAGES, **options)
    return {name for name, value in chosen.items() if value}, chosen['packages'].split()


class PlanTest(unittest.TestCase):
    def test_known_packages_exist(self):
        self.assertLessEqual(set(LIGHT), PACKAGES.keys())

    def test_documentation_runs_nothing(self):
        self.assertEqual(jobs('docs/a.md', 'README.md', 'packages/quds_mail_core/README.md'),
                         (set(), []))

    def test_studio_change_does_not_run_the_editor(self):
        self.assertEqual(jobs('packages/quds_office_editor/example/lib/a.dart'),
                         ({'studio'}, []))

    def test_dependents_are_included(self):
        chosen, packages = jobs('packages/quds_mail_transport/lib/a.dart')
        self.assertEqual(chosen, {'studio', 'packages', 'hosted_mcp'})
        self.assertEqual(packages,
                         ['quds_mail_transport', 'quds_tasks_store', 'crispoffice_cli'])

    def test_engine_change_runs_every_user_of_the_engine(self):
        chosen, _ = jobs('packages/quds_office_engine/lib/src/word/a.dart')
        self.assertLessEqual({'engine', 'editor', 'studio', 'report_studio'}, chosen)
        self.assertIn('hosted_mcp', chosen)

    def test_hosted_mcp_runs_alone(self):
        self.assertEqual(jobs('tool/hosted-mcp/smoke.py'), ({'hosted_mcp'}, []))

    def test_shared_files_run_everything(self):
        everything = jobs(full=True)
        for file in ('pubspec.lock', 'pubspec.yaml', '.github/workflows/ci.yml', 'tool/ci/plan.py',
                     '.github/actions/prepare/action.yml'):
            self.assertEqual(jobs(file), everything)
        self.assertEqual(jobs('pubspec.yaml', workspace_only=True), (set(), []))

    def test_every_part_belongs_to_a_job(self):
        workflow = (Path(__file__).resolve().parents[2] / '.github/workflows/ci.yml').read_text()
        parts = ' '.join(re.findall(r'^\s+parts: (.+)$', workflow, re.M)).split()
        self.assertEqual(set(parts), plan([], PACKAGES).keys())

    def test_every_job_names_its_own_check(self):
        workflow = (Path(__file__).resolve().parents[2] / '.github/workflows/ci.yml').read_text()
        blocks = re.split(r'^  (?=\w+:\n)', workflow.split('\njobs:\n')[1], flags=re.M)
        checked = 0
        for block in blocks:
            check = re.search(r'^\s+check: (.+)$', block, re.M)
            if check:
                checked += 1
                self.assertEqual(check[1], re.search(r'^    name: (.+)$', block, re.M)[1])
        self.assertEqual(checked, 4)


class TestedTest(unittest.TestCase):
    PULL = {'merged_at': 'x', 'merge_commit_sha': 'merge', 'head': {'sha': 'head'}}

    def ask(self, pull=PULL, tree='tree', conclusions=('success',), app='github-actions'):
        answers = {
            'commits/merge/pulls': [pull],
            'git/commits/head': {'tree': {'sha': 'tree'}},
            'commits/head/check-runs?filter=latest&check_name=Dart%20packages': {
                'check_runs': [{'conclusion': c, 'app': {'slug': app}} for c in conclusions]},
        }
        return tested('merge', tree, 'Dart packages', api=answers.__getitem__)

    def test_the_same_files_are_not_tested_twice(self):
        self.assertTrue(self.ask())

    def test_anything_else_is_tested(self):
        self.assertFalse(self.ask(tree='other'))
        self.assertFalse(self.ask(conclusions=()))
        for conclusion in ('failure', 'skipped', 'cancelled', None):
            self.assertFalse(self.ask(conclusions=(conclusion,)))
        self.assertFalse(self.ask(conclusions=('success', 'failure')))
        self.assertFalse(self.ask(app='another'))
        self.assertFalse(self.ask(pull={**self.PULL, 'merged_at': None}))
        self.assertFalse(self.ask(pull={**self.PULL, 'merge_commit_sha': 'other'}))


class FidelityTest(unittest.TestCase):
    def test_the_lists_of_the_fidelity_workflow_can_be_read(self):
        # That workflow runs after the merge only; its first step reads them.
        sys.path.insert(0, str(FIDELITY))
        try:
            from inventory import load_manifest
        finally:
            sys.path.pop(0)
        for name, package in (
            ('output_manifest.json', 'quds_office_engine'),
            ('editor_output_manifest.json', 'quds_office_editor'),
        ):
            self.assertTrue(load_manifest(FIDELITY / name, package=package).paths)
        subprocess.run(
            [sys.executable, str(FIDELITY / 'feature_matrix.py'), 'list'],
            check=True, stdout=subprocess.DEVNULL)


if __name__ == '__main__':
    unittest.main()
