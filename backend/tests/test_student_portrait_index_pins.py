"""The student portrait index chain names the student catalog it ships with.

Gate 13 (2026-11-29) stopped on metadata_changed across 26 tests because a catalog edit (two KR favorite flags) landed
without the five pins that follow the catalog's hash. This test names that one cause and the tool that fixes it
(tools/repin_student_portrait_index.py). Read only, except a scratch copy of the six files.
"""
import json
from pathlib import Path
import shutil
import tempfile
import unittest

from tools import repin_student_portrait_index as repin

BACKEND = Path(__file__).resolve().parents[1]
FILES = (repin.CATALOG, repin.INDEX, repin.RECEIPT, repin.RECOGNITION, repin.RECIPE, repin.RENDERER)


class PortraitIndexChainTests(unittest.TestCase):
    def test_the_chain_matches_the_student_catalog(self):
        self.assertEqual(repin.check(), [], 'after a student catalog edit run "python -m '
                         'tools.repin_student_portrait_index" from backend/, then re-run the student scanner goldens')

    def test_a_catalog_edit_without_the_chain_is_named_and_repinned(self):
        with tempfile.TemporaryDirectory(prefix='ba-portrait-chain-') as name:
            copy = Path(name)
            for relative in FILES:
                (copy / relative).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(BACKEND / relative, copy / relative)
            catalog = json.loads((copy / repin.CATALOG).read_bytes())
            student = sorted(catalog['students'])[0]
            catalog['students'][student]['has_favorite_item_kr'] = (
                'no' if catalog['students'][student].get('has_favorite_item_kr') == 'yes' else 'yes')
            (copy / repin.CATALOG).write_bytes(json.dumps(catalog, ensure_ascii=False, indent=2).encode() + b'\n')
            problems = repin.check(copy)
            self.assertEqual(len(problems), 1, problems)
            self.assertIn('pins catalog', problems[0])
            before = {relative: (copy / relative).read_bytes() for relative in FILES}
            preview = repin.repin(copy, write=False)
            self.assertEqual({relative: (copy / relative).read_bytes() for relative in FILES}, before)
            changed = repin.repin(copy)
            self.assertEqual(changed, preview)
            self.assertEqual(sorted(changed), sorted(set(FILES) - {repin.CATALOG}))
            self.assertEqual(repin.check(copy), [])
            self.assertEqual(repin.repin(copy), {})  # a second run finds nothing to do


if __name__ == '__main__':
    unittest.main()
