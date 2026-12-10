"""MMC 12-08 fix candidate (metadata manager scenarios (나) and (다), CM 02:10): the students tab's legacy editor
(metadata.save) keeps the field its form does not show and does not switch a student's server.

(나) saving the U1 values through the screen path dropped kr_scan_portrait_available from 8 students (the form shows
the editable fields only and the save replaced the whole record). (다) unticking JP-only on the screen made kokoro and
kotone kr_release 'released' (not the release date) beside the catalog's server_availability: the write R-37 blocked
for metadata.server.set (CM 2026-11-25). Each case runs `python -m tools.developer_tools` on a copy of the catalog
with a temporary user folder.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from core.runtime_paths import resolve_metadata_catalog_path
from tools.developer_tools import EDITABLE_FIELDS, JP_ONLY_EDIT_BLOCKED

BACKEND = Path(__file__).resolve().parents[1]


def filled(record: dict) -> dict:
    return {key: value for key, value in record.items() if value not in (None, '', [])}


class LegacyEditorSaveTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp(prefix='mmc-save-'))
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.catalog = self.folder / 'student_catalog.json'
        shutil.copyfile(resolve_metadata_catalog_path(), self.catalog)

    def call(self, method: str, params: dict) -> dict:
        env = {key: value for key, value in os.environ.items() if not key.startswith(('BA_PLANNER_', 'BA_CLIENT_'))}
        env.update(BA_PLANNER_USER_DIR=str(self.folder / 'user'), BA_PLANNER_METADATA_PATH=str(self.catalog),
                   PYTHONIOENCODING='utf-8')
        done = subprocess.run([sys.executable, '-B', '-m', 'tools.developer_tools'], cwd=BACKEND, env=env,
                              input=json.dumps({'version': 1, 'method': method, 'params': params}),
                              capture_output=True, text=True, encoding='utf-8', timeout=120)
        return json.loads(done.stdout)

    def save(self, student_id: str, jp_only: bool | None = None) -> dict:
        shown = self.call('metadata.get', {'student_id': student_id})['result']
        fields = {key: value for key, value in shown['metadata'].items() if key in EDITABLE_FIELDS}
        return self.call('metadata.save', {'student_id': student_id, 'metadata': fields,
                                           'jp_only': shown['jp_only'] if jp_only is None else jp_only})

    def test_a_save_keeps_the_field_the_form_does_not_show(self):
        before = self.call('metadata.get', {'student_id': 'anna'})['result']['metadata']  # B1 (1.0.1): kokoro's flag is true now; anna (JP-only) keeps false
        self.assertIs(False, before.get('kr_scan_portrait_available'))
        reply = self.save('anna')
        self.assertTrue(reply['ok'], reply.get('error'))
        after = reply['result']['metadata']
        self.assertIs(False, after.get('kr_scan_portrait_available'))
        self.assertEqual(filled(before), filled(after))

    def test_the_jp_only_tick_of_an_existing_student_is_refused_like_the_server_switch(self):
        for student_id in ('azusa_racer', 'aru'):
            with self.subTest(student=student_id):
                shown = self.call('metadata.get', {'student_id': student_id})['result']
                raw = self.catalog.read_bytes()
                reply = self.save(student_id, jp_only=not shown['jp_only'])
                self.assertFalse(reply['ok'])
                self.assertEqual({'type': 'PermissionError', 'message': JP_ONLY_EDIT_BLOCKED}, reply['error'])
                self.assertEqual(raw, self.catalog.read_bytes())


if __name__ == '__main__':
    unittest.main()
