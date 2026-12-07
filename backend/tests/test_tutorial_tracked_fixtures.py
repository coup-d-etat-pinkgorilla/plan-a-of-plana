from copy import deepcopy
import base64
import hashlib
import json
from pathlib import Path
import unittest

from jsonschema import Draft202012Validator
from core.tutorial_dataset import tutorial_dataset

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / 'contracts/fixtures/tutorial_practice'


class TrackedTutorialFixtureTests(unittest.TestCase):
    def test_current_tracked_dataset_is_the_actual_runtime_seed_and_replay_input(self):
        current = json.loads((FIXTURES / 'dataset-v4.json').read_bytes())
        self.assertEqual(current, tutorial_dataset())
        previous = json.loads((FIXTURES / 'dataset-v3.json').read_bytes())
        expected_current = deepcopy(previous)
        expected_current['content_revision'] = 4
        labels = {case['before']['display_name']: case['display_name_kr'] for case in
                  json.loads((ROOT/'backend/tests/fixtures/inventory_names_kr_v1.json').read_bytes())['rows']}
        def translate(value):
            if isinstance(value, dict):
                for key, item in value.items():
                    if key in {'display_name', 'name'} and isinstance(item, str) and item in labels:
                        value[key] = labels[item]
                    else:
                        translate(item)
            elif isinstance(value, list):
                for item in value: translate(item)
        translate(expected_current)
        self.assertEqual(current, expected_current)
        historical = json.loads((FIXTURES / 'dataset-v2.json').read_bytes())
        expected = deepcopy(historical)
        expected['content_revision'] = 3
        for row in expected['previous_students'] + [e['student'] for e in expected['student_examples']]:
            if row['student_id'] == 'maki':
                row['values'].update(skill2=1, skill3=1)
        self.assertEqual(previous, expected)

    def test_historical_inputs_are_preserved_without_a_debug_directory_dependency(self):
        for filename, digest in (
            ('dataset-v1.json', '61652a3b2492d3e61a5e9f0f8eee1ce8020649ac0cba33d1fe120f9e5dcfc37b'),
            ('dataset-v2.json', 'ec7be3e59d8b979cb4145fe4ece5cb7d5b5eb3fa7168842b010e5ea825a71dd3'),
        ):
            self.assertEqual(hashlib.sha256((FIXTURES / filename).read_bytes()).hexdigest(), digest)

    def test_replay_evidence_is_the_same_labeled_synthetic_png(self):
        raw = (FIXTURES / 'yuuka-fallback-evidence.json').read_bytes()
        self.assertEqual(raw, (ROOT / 'backend/data/tutorial/v1/yuuka-fallback-evidence.json').read_bytes())
        evidence = json.loads(raw)
        self.assertIn('synthetic', evidence['note'].lower())
        self.assertEqual(base64.b64decode(evidence['details']['crop_png_base64'], validate=True),
                         (FIXTURES / 'yuuka-synthetic-basic-info.png').read_bytes())
