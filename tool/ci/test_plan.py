import unittest
from pathlib import Path

from plan import LIGHT, plan, read_packages

PACKAGES = read_packages(Path(__file__).resolve().parents[2])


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
        self.assertEqual(chosen, {'studio', 'packages'})
        self.assertEqual(packages,
                         ['quds_mail_transport', 'quds_tasks_store', 'crispoffice_cli'])

    def test_engine_change_runs_every_user_of_the_engine(self):
        chosen, _ = jobs('packages/quds_office_engine/lib/src/word/a.dart')
        self.assertLessEqual({'engine', 'editor', 'studio', 'report_studio'}, chosen)
        self.assertNotIn('pdf', chosen)
        self.assertIn('pdf', jobs('packages/quds_office_engine/lib/src/pdf/a.dart')[0])

    def test_shared_files_run_everything(self):
        everything = jobs(full=True)
        for file in ('pubspec.lock', 'pubspec.yaml', '.github/workflows/ci.yml', 'tool/ci/plan.py'):
            self.assertEqual(jobs(file), everything)
        self.assertEqual(jobs('pubspec.yaml', workspace_only=True), (set(), []))


if __name__ == '__main__':
    unittest.main()
