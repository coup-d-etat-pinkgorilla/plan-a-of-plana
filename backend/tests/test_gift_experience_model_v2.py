"""CM-approved expectations are frozen inputs, distinct from measured UI categories."""
from copy import deepcopy
import ast
import json
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest

from jsonschema import Draft202012Validator

from core.canonical_metadata import CanonicalMetadataCatalog
from tools.gift_experience_model import (
    GIFT_SOURCE_FILE, ROSTER_FILE, authorize_model, reviewed_roster_extension,
    source_model_sha256, validate_model,
)
from tools.metadata_store_preview import digest
from tools.metadata_store_regenerate import load_frozen_gifts, render_gift_source

ROOT = Path(__file__).parents[2]


class GiftExperienceModelV2Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.model = json.loads((ROOT/'backend/data/metadata/v1/gift-exp-frozen-v2.json').read_bytes())
        cls.catalog = CanonicalMetadataCatalog.from_payload(json.loads(
            (ROOT/'backend/data/metadata/v1/student_catalog.json').read_bytes()))
        module=ast.parse((ROOT/'backend/core/gift_meta_data.py').read_text(encoding='utf-8-sig'))
        cls.gifts=next(ast.literal_eval(n.value) for n in module.body if isinstance(n,ast.AnnAssign)
                       and getattr(n.target,'id',None)=='GIFT_ITEMS')
        source = json.loads((ROOT/'docs/tactic-editor/evidence/gift-affinity-jp-1.73.0.json').read_bytes())
        cls.names = {number: name for name, number in source['d_enumComparison']['Tag']['jp'].items()}
        cls.extension = json.loads((ROOT/'backend/data/metadata/v1'/ROSTER_FILE).read_bytes())
        cls.academy = {row['characterId']: row for row in source['a_characterAcademyTags']['rows']}

    def validate(self, model=None):
        extension = self.extension if self.catalog.students.keys() != self.model['affinities'].keys() else None
        return validate_model(self.model if model is None else model,self.catalog,self.gifts,self.names,
                              roster_extension=extension)

    def test_approved_expected_pairs_cover_265_students_and_52_unchanged_bases(self):
        checked = self.validate()
        historical = checked.get('roster_extension', {}).get('historical_pairs', checked['pairs_verified'])
        self.assertEqual((13780,4137,0), (historical,checked['legacy_pair_changes'],checked['base_value_changes']))
        self.assertEqual(['BC','Bc','ew'],checked['common_tags'])
        self.assertEqual({'multiplier':2,'expOne':120},self.model['affinities']['airi']['5100'])
        self.assertEqual({'multiplier':3,'expOne':180},self.model['affinities']['airi']['5104'])

    def expanded_catalog(self):
        payload = deepcopy(self.catalog.to_payload())
        for sid, spec in self.extension['students'].items():
            payload['students'].setdefault(sid, {'display_name': sid, 'group': sid, 'template_name': sid + '.png'})
            row = self.academy[spec['characterId']]
            payload['gift_affinities'].setdefault(sid, {
                'preferred_tags': row['favorItemTagNames'], 'unique_tags': row['favorItemUniqueTagNames']})
        return CanonicalMetadataCatalog.from_payload(payload)

    def test_reviewed_additions_preserve_the_historical_migration_count(self):
        catalog = self.expanded_catalog()
        summary = validate_model(self.model,catalog,self.gifts,self.names,roster_extension=self.extension)
        self.assertEqual(14040, summary['pairs_verified'])
        self.assertEqual(4137, summary['legacy_pair_changes'])
        self.assertEqual(260, summary['roster_extension']['additional_pairs'])
        self.assertEqual(13780, summary['roster_extension']['historical_pairs'])
        for sid in self.extension['students']:
            self.assertEqual(52, len(self.extension['students'][sid]['affinities']))
        with self.assertRaisesRegex(ValueError, 'student identities'):
            validate_model(self.model,catalog,self.gifts,self.names)
        broken = deepcopy(self.extension)
        broken['students']['ibuki_swimsuit']['affinities']['5000']['expOne'] += 1
        with self.assertRaisesRegex(ValueError, 'base and additions'):
            validate_model(self.model,catalog,self.gifts,self.names,roster_extension=broken)
        catalog.gift_affinities['ibuki_swimsuit'] = {'preferred_tags': [], 'unique_tags': []}
        with self.assertRaisesRegex(ValueError, 'expected pair differs: ibuki_swimsuit'):
            validate_model(self.model,catalog,self.gifts,self.names,roster_extension=self.extension)
        catalog.students.pop('ibuki_swimsuit')
        with self.assertRaisesRegex(ValueError, 'student identities'):
            validate_model(self.model,catalog,self.gifts,self.names,roster_extension=self.extension)

    def test_extension_requires_matching_source_and_explicit_character_binding(self):
        catalog = self.expanded_catalog()
        source = self.extension['source']
        extract = {'version_id': source['versionId'], 'files': {GIFT_SOURCE_FILE: source['giftSourceSha256']}}
        reader = SimpleNamespace(extracts={('jp','gift-affinity'): extract})
        mapping = {'students': {sid: {'row_id': r['characterId']} for sid,r in self.extension['students'].items()}}
        selected = reviewed_roster_extension(self.model,catalog,reader,mapping,self.academy)
        self.assertEqual(selected,self.extension)
        mapping['students']['ibuki_swimsuit']['row_id'] = mapping['students']['iroha_swimsuit']['row_id']
        with self.assertRaisesRegex(ValueError, 'character binding'):
            reviewed_roster_extension(self.model,catalog,reader,mapping,self.academy)
        extract['files'][GIFT_SOURCE_FILE] = '0'*64
        with self.assertRaisesRegex(ValueError, 'source differs'):
            reviewed_roster_extension(self.model,catalog,reader,mapping,self.academy)

    def test_base_pair_identity_common_and_migration_drift_fail_closed(self):
        mutations = [
            lambda m: m['gifts']['5100'].update(exp_value=120),
            lambda m: m['affinities']['airi']['5100'].update(expOne=60),
            lambda m: m['affinities']['airi']['5100'].update(multiplier=True),
            lambda m: m['affinities'].pop('airi'),
            lambda m: m['affinities']['airi'].pop('5100'),
            lambda m: m.update(commonFavorItemTags=[True,109,513]),
            lambda m: m.update(commonFavorItemTagNames=['BC']),
            lambda m: m['migration'].update(changedPairs=4136),
            lambda m: m['migration'].update(baseValueChanges=1),
            lambda m: m['modelSources'][0].update(path='C:/private/source.json'),
        ]
        for index, mutate in enumerate(mutations):
            model = deepcopy(self.model);mutate(model)
            with self.subTest(index=index),self.assertRaises(ValueError):self.validate(model)

    def test_explicit_flag_is_required_only_for_the_one_time_v1_transition(self):
        with self.assertRaisesRegex(ValueError,'requires --allow'):authorize_model(self.model,None,False)
        self.assertTrue(authorize_model(self.model,None,True))
        self.assertFalse(authorize_model(self.model,digest(self.model),False))
        with self.assertRaisesRegex(ValueError,'one-time'):authorize_model(self.model,digest(self.model),True)
        with self.assertRaises(ValueError):authorize_model(self.model,'0'*64,False)
        with self.assertRaises(ValueError):authorize_model(self.model,None,1)
        with self.assertRaises(ValueError):authorize_model({'schemaVersion':1},None,True)
        with self.assertRaisesRegex(ValueError,'downgrade'):authorize_model({'schemaVersion':1},digest(self.model),False)

    def test_loader_retains_base_guard_even_when_migration_is_explicit(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'legacy.py';path.write_text(render_gift_source(self.gifts),encoding='utf-8')
            with self.assertRaisesRegex(ValueError,'requires --allow'):load_frozen_gifts(path,self.model)
            self.assertEqual(self.gifts,load_frozen_gifts(path,self.model,allow_gift_model_v2_migration=True))
            bad=deepcopy(self.model);bad['gifts']['5100']['exp_value']=120
            with self.assertRaisesRegex(ValueError,'experience differs'):
                load_frozen_gifts(path,bad,allow_gift_model_v2_migration=True)

    def test_generated_common_input_and_model_pin_make_subsequent_regeneration_idempotent(self):
        checked=self.validate();source=render_gift_source(self.gifts,model=checked)
        namespace={};exec(compile(source,'<generated-test>','exec'),namespace)
        self.assertEqual(self.gifts,namespace['GIFT_ITEMS'])
        self.assertEqual(('BC','Bc','ew'),namespace['COMMON_FAVOR_ITEM_TAGS'])
        self.assertEqual(2,namespace['GIFT_MODEL_VERSION'])
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'v2.py';path.write_text(source,encoding='utf-8')
            self.assertEqual(digest(self.model),source_model_sha256(path))
            self.assertEqual(self.gifts,load_frozen_gifts(path,self.model))
            with self.assertRaisesRegex(ValueError,'one-time'):
                load_frozen_gifts(path,self.model,allow_gift_model_v2_migration=True)

    def test_v2_snapshot_matches_its_versioned_schema(self):
        schema=json.loads((ROOT/'backend/data/metadata/v1/gift-exp-frozen-v2.schema.json').read_bytes())
        Draft202012Validator.check_schema(schema)
        Draft202012Validator(schema).validate(self.model)


if __name__ == '__main__':
    unittest.main()
