import hashlib
import json
from pathlib import Path
import unittest

from core.client_character_refs import character_id
from core.student_stats_catalog import load_student_stat_catalog


class ShunCostumeRefsTests(unittest.TestCase):
    def test_two_reviewed_forms_resolve_to_separate_jp_rows(self):
        path = Path(__file__).resolve().parents[1]/'data/metadata/v1/client-character-refs.json'
        self.assertEqual([character_id('shun_swimsuit', n, path=path) for n in (1,2)], [10143,10144])
        catalog = load_student_stat_catalog()
        self.assertTrue({10143,10144}.issubset(catalog.students))
        refs = json.loads(path.read_bytes())
        canonical = json.dumps(refs['students'], ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode()
        self.assertEqual(hashlib.sha256(canonical).hexdigest(), refs['provenance']['form_id_map_sha256'])
