"""Attribute-first routing and conservative authority with synthetic inputs."""

import json
import hashlib
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event, RLock
from types import SimpleNamespace
import unittest
from student_roster_reference import expected_student_forms
from unittest.mock import Mock, patch

from PIL import Image
from core.student_name_matcher import NameMatch, StudentNameMatcher

from core.student_attribute_filter import AXES, build_candidates
from core.student_identity_recovery import StudentIdentity, StudentIdentityRecognizer
from core.scanner_matchers import StudentMatcherAdapter
from core.scanner_matchers import Match, TemplateMatcher
from core import recognition_thresholds as rt

SYNTHETIC_RESULTS = []


def row(**overrides):
    return dict(attack_type='explosive', defense_type='light', role='supporter',
                position='front', combat_class='striker') | overrides


class AttributeCandidateTests(unittest.TestCase):
    def test_catalog_cache_refreshes_after_same_size_replacement_and_missing_file(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "catalog.json"
            raw = b'{"version":1,"students":{"mika":{"role":"dealer"}},"forms":{}}'
            path.write_bytes(raw)
            stamp = path.stat()
            with patch("core.student_attribute_filter.resolve_metadata_catalog_path", return_value=path):
                def read():
                    return build_candidates({"role": "dealer"})

                original = read().evidence()
                path.write_bytes(raw.replace(b"dealer", b"healer"))
                os.utime(path, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
                self.assertNotEqual(original["metadata_sha256"], read().metadata_sha256)
                path.unlink()
                self.assertEqual("metadata_unavailable", read().fallback_reason)
                path.write_bytes(raw)
                self.assertEqual(original, read().evidence())

    def test_versioned_spec_matches_axes_and_unchanged_thresholds(self):
        spec=json.loads((Path(__file__).parents[1]/'assets/recognition/spec/student-attribute-prefilter-v1.json').read_text(encoding='utf-8'))
        self.assertEqual(list(AXES),spec['axes'])
        self.assertEqual(1,spec['version'])
        self.assertEqual(2,spec['evidence_schema_version'])
        measurement=spec['attribute_measurement']
        self.assertEqual(.90,rt.value(measurement['score_threshold_name']))
        self.assertEqual(.10,rt.value(measurement['margin_threshold_name']))
        self.assertFalse(spec['authority']['name_authoritative'])
    def test_all_requested_axes_are_separate_intersection_constraints(self):
        attrs = row()
        rows = {'target': row(), 'outfit': row(attack_type='mystic')}
        alternatives = {'attack_type': 'mystic', 'defense_type': 'heavy',
                        'role': 'dealer', 'position': 'back', 'combat_class': 'special'}
        rows.update({axis: row(**{axis: value}) for axis, value in alternatives.items()})
        result = build_candidates(attrs, metadata=rows)
        self.assertEqual(frozenset({'target'}), result.after)
        self.assertEqual(set(AXES), set(result.used))
        for axis in AXES:
            with self.subTest(axis=axis):
                one = build_candidates({axis: attrs[axis]}, metadata=rows)
                self.assertNotIn(axis, one.after)
                self.assertIn('target', one.after)

    def test_unknown_and_unsupported_values_do_not_exclude(self):
        result = build_candidates({'role': 'special', 'position': 'unknown',
                                   'attack_type': None, 'arbitrary': 'front'},
                                  metadata={'a': row(), 'b': row(role='dealer')})
        self.assertEqual(result.before, result.after)
        self.assertEqual({}, result.used)
        self.assertEqual('no_reliable_attributes', result.fallback_reason)

    def test_role_is_not_combat_class(self):
        rows = {'a': row(), 'b': row(combat_class='special'), 'c': row(role='dealer')}
        self.assertEqual({'a', 'b'}, set(build_candidates({'role': 'supporter'}, metadata=rows).after))
        self.assertEqual({'b'}, set(build_candidates({'combat_class': 'special'}, metadata=rows).after))

    def test_missing_used_metadata_retains_form_even_with_another_mismatch(self):
        rows = {'a': row(role=None, position='back'), 'b': row(), 'new': {}}
        result = build_candidates({'role': 'supporter', 'position': 'front'}, metadata=rows)
        self.assertEqual(set(rows), set(result.after))
        self.assertTrue(any(issue['reason']=='metadata_missing_or_invalid' for issue in result.issues))

    def test_joint_unknown_metadata_exception_is_not_single_axis_intersection(self):
        for missing in (True, False):
            with self.subTest(missing=missing):
                rows={'x':row(role='supporter',position=None if missing else 'back'),
                      'y':row(role='dealer',position='middle'),
                      'z':row(role='dealer',position='back')}
                catalog=None if missing else {'students':rows | {'x':row(role='supporter',position='middle')}, 'forms':{}}
                role_only=build_candidates({'role':'dealer'},metadata=rows,canonical_catalog=catalog)
                joint=build_candidates({'role':'dealer','position':'middle'},metadata=rows,canonical_catalog=catalog)
                self.assertEqual({'y','z'},set(role_only.after))
                self.assertEqual({'x','y'},set(joint.after))
                note=joint.evidence()
                self.assertEqual(2,note['evidence_schema_version'])
                self.assertEqual(['y','z'],note['axis_candidates']['role']['candidate_refs'])
                self.assertEqual(['x','y'],note['axis_candidates']['position']['candidate_refs'])
                self.assertEqual(['y'],note['axis_intersection_refs'])
                self.assertEqual(['x'],note['conservative_override_refs'])
                self.assertEqual(['x','y'],note['proposed_refs'])
                expected=hashlib.sha256(json.dumps(['y','z']).encode('utf-8')).hexdigest()
                self.assertEqual(expected,note['axis_candidates']['role']['candidate_set_sha256'])
                self.assertFalse(note['axis_candidates']['combat_class']['used'])
                self.assertEqual(['x','y','z'],note['axis_candidates']['combat_class']['candidate_refs'])

    def test_canonical_conflict_retains_candidate_and_is_reported(self):
        rows = {'a': row(role='dealer'), 'b': row()}
        catalog = {'students': {'a': row(), 'b': row()}, 'forms': {}}
        result = build_candidates({'role': 'supporter'}, metadata=rows, canonical_catalog=catalog)
        self.assertEqual({'a', 'b'}, set(result.after))
        self.assertIn({'student_ref':'a', 'axis':'role', 'reason':'metadata_conflict'}, result.issues)

    def test_empty_intersection_explicitly_falls_back_to_full_universe(self):
        result = build_candidates({'attack_type':'mystic'}, metadata={'a':row(), 'b':row()})
        self.assertEqual(result.before, result.after)
        self.assertEqual('empty_intersection', result.fallback_reason)
        self.assertEqual(0, result.evidence()['proposed_after_count'])
        self.assertEqual(2, result.evidence()['effective_after_count'])
        self.assertEqual([],result.evidence()['proposed_refs'])
        self.assertEqual([],result.evidence()['axis_candidates']['attack_type']['candidate_refs'])
        self.assertEqual(['a','b'],result.evidence()['effective_refs'])

    def test_missing_additional_canonical_form_is_not_treated_as_base_metadata(self):
        rows={'hoshino_battle':row(), 'hoshino_battle#2':row()}
        result=build_candidates({'role':'dealer'},metadata=rows,
            canonical_catalog={'students':{'hoshino_battle':row()},'forms':{}})
        self.assertIn('hoshino_battle#2',result.after)
        self.assertTrue(any(i.get('student_ref')=='hoshino_battle#2' and
                            i['reason']=='canonical_metadata_missing_or_invalid' for i in result.issues))

    def test_public_metadata_form_overrides_and_outfits_are_distinct(self):
        result = build_candidates({'role':'dealer', 'position':'front', 'attack_type':'mystic'})
        self.assertNotIn('hoshino_battle', result.after)
        self.assertIn('hoshino_battle#2', result.after)
        self.assertNotIn('hoshino_swimsuit', result.after)
        self.assertEqual(expected_student_forms() | {'kokoro', 'kotone'}, result.before)  # B1 (1.0.1): KR scan portraits
        self.assertFalse(result.issues)
        self.assertEqual((2,), StudentIdentityRecognizer.matching_forms('hoshino_battle', {'role':'dealer'}))
        self.assertEqual((1,2), StudentIdentityRecognizer.matching_forms('shun_swimsuit', {'role':'dealer'}))

    def test_invalid_or_missing_metadata_snapshot_disables_exclusion(self):
        for error in (OSError('missing public metadata'), ValueError('invalid public metadata')):
            with self.subTest(error=type(error).__name__), patch(
                'core.student_attribute_filter.resolve_metadata_catalog_path',
                return_value=SimpleNamespace(read_bytes=Mock(side_effect=error)),
            ):
                result = build_candidates({'role':'dealer'})
                self.assertEqual(result.before, result.after)
                self.assertEqual('metadata_unavailable', result.fallback_reason)


class AttributeRuntimeTests(unittest.TestCase):
    def setUp(self):
            self.reader = StudentIdentityRecognizer(SimpleNamespace(region_for_purpose=lambda *_a:{}))
            self.addCleanup(self.reader.close)
            self.region = dict(x1=0, y1=0, x2=1, y2=1)
            self.matcher = object.__new__(TemplateMatcher)
            self.matcher._lock = RLock()
            self.matcher.user_templates = {}
            self.matcher.templates = []
            self.scores = {}
            for i, (sid, score) in enumerate([('a',.96),('b',.87),('c',.70)], 1):
                image = Image.new('RGB',(8,8),(i,0,0))
                self.addCleanup(image.close)
                self.matcher.templates.append((sid,image))
                self.scores[i] = score
            scoring = patch('core.scanner_matching.image_similarity',
                            side_effect=lambda _actual,template:self.scores[template.getpixel((0,0))[0]])
            scoring.start();self.addCleanup(scoring.stop)
            self.rows = {'a':row(), 'b':row(role='dealer'), 'c':row(role='dealer')}

    def fixture_attributes(self, attributes):
            self.reader.last_attribute_observations={axis:{
                'value':attributes.get(axis),'confidence':.95 if axis in attributes else None,
                'score':.95 if axis in attributes else None,'margin':.20 if axis in attributes else None,
                'confidence_kind':'synthetic_controlled_template_similarity',
                'roi_id':'basic_attribute_'+axis,'roi_geometry':dict(self.region),
                'accepted':axis in attributes,'reason':'accepted' if axis in attributes else 'unknown_or_low_confidence',
            } for axis in AXES}
            return attributes

    def identify(self, attributes, frame=None):
            candidates = build_candidates(attributes, metadata=self.rows)
            with patch.object(self.reader,'attributes',side_effect=lambda _f:self.fixture_attributes(attributes)), patch(
                'core.student_identity_recovery.build_candidates',return_value=candidates,
            ):
                if frame is not None:
                    result = self.reader.identify(frame,self.matcher,self.region,lambda s:s,.82,.04)
                else:
                    with Image.new('RGB',(16,16)) as image:
                        result = self.reader.identify(image,self.matcher,self.region,lambda s:s,.82,.04)
                SYNTHETIC_RESULTS.append({
                    'test': self.id(), 'ground_truth': 'a', 'attributes': attributes,
                    'before_count': len(candidates.before), 'after_count': len(candidates.after),
                    'prefilter_recall': 'a' in candidates.after,
                    'truth_excluded_by_high_confidence_fixture': 'a' not in candidates.after,
                    'final_student_ref': result.student_ref if result else None,
                    'final_status': 'unconfirmed' if result is None else 'correct' if result.student_ref=='a' else 'wrong',
                    'filter_evidence': self.reader.last_filter_evidence,
                    'scope':'synthetic controlled matcher scores; not a native-image performance gate',
                })
                return result

    def test_attributes_then_restricted_actual_match_then_global_guard(self):
            events=[]
            candidates=build_candidates(row(),metadata=self.rows)
            original=self.matcher.match
            def match(image,**kwargs):
                events.append(('match',kwargs.get('allowed_identities')))
                return original(image,**kwargs)
            def attributes(_frame):events.append(('attributes',None));return row()
            with Image.new('RGB',(16,16)) as frame, patch.object(self.reader,'attributes',side_effect=attributes), \
                 patch.object(self.matcher,'match',side_effect=match), \
                 patch('core.student_identity_recovery.build_candidates',return_value=candidates):
                result=self.reader.identify(frame,self.matcher,self.region,lambda s:s,.82,.04)
            self.assertEqual([('attributes',None),('match',{'a'}),('match',None)],events)
            self.assertEqual(StudentIdentity('a',.96,.96-.87),result)
            self.assertEqual(frozenset({'a'}),self.reader.last_name_candidates)
            note=self.reader.last_filter_evidence
            self.assertEqual((3,1),(note['portrait_before_count'],note['portrait_after_count']))
            self.assertGreater(note['conditional_match']['margin'],note['global_match']['margin'])

    def test_confident_wrong_attribute_restores_excluded_global_winner(self):
            result=self.identify({'role':'dealer'})
            self.assertEqual('a',result.student_ref)
            self.assertEqual(.96-.87,result.margin)
            self.assertIsNone(self.reader.last_name_candidates)
            self.assertEqual('global_winner_excluded',self.reader.last_filter_evidence['fallback_reason'])
            self.assertEqual('b',self.reader.last_filter_evidence['conditional_match']['student_ref'])
            self.assertEqual(.95,self.reader.last_filter_evidence['attribute_observations']['role']['confidence'])

    def test_single_filtered_candidate_cannot_inflate_authoritative_margin(self):
            self.scores[2]=.95
            self.assertIsNone(self.identify({'role':'supporter'}))
            note=self.reader.last_filter_evidence
            self.assertEqual(.96,note['conditional_match']['margin'])
            self.assertFalse(note['conditional_match']['runner_exists'])
            self.assertIsNone(note['conditional_match']['runner_margin'])
            self.assertTrue(note['global_match']['runner_exists'])
            self.assertAlmostEqual(.01,note['global_match']['runner_margin'])
            self.assertLess(note['global_match']['margin'],.04)
            self.assertEqual('global_portrait_unconfirmed',note['fallback_reason'])
            self.assertTrue(note['initial_candidate_filter_applied'])
            self.assertFalse(note['final_candidate_filter_applied'])
            self.assertTrue(note['portrait_filter_applied'])
            self.assertTrue(note['attribute_observations']['role']['initial_exclusion_applied'])
            self.assertFalse(note['attribute_observations']['role']['exclusion_applied'])

    def test_retained_unknown_form_cannot_be_confirmed_from_singleton(self):
            self.matcher.templates[0]=('hoshino_battle',self.matcher.templates[0][1])
            self.matcher.templates[1]=('hoshino_battle_1',self.matcher.templates[1][1])
            self.scores.update({1:.90,2:.895})
            candidates=build_candidates({'role':'dealer'},metadata={
                'hoshino_battle':row(role='tanker'), 'hoshino_battle#2':row(role=None), 'c':row(role='dealer')})
            canonical=lambda s:{'hoshino_battle_1':'hoshino_battle#2'}.get(s,s)
            with Image.new('RGB',(16,16)) as frame, \
                 patch.object(self.reader,'attributes',return_value={'role':'dealer'}), \
                 patch('core.student_identity_recovery.build_candidates',return_value=candidates):
                self.assertIsNone(self.reader.identify(frame,self.matcher,self.region,canonical,.82,.04))
            self.assertEqual('form_metadata_unconfirmed',self.reader.last_filter_evidence['fallback_reason'])
            self.assertIsNone(self.reader.last_name_candidates)

    def test_unknown_and_empty_intersection_use_unrestricted_actual_search(self):
            for attrs in ({}, {'attack_type':'sonic'}):
                with self.subTest(attrs=attrs), patch.object(self.matcher,'match',wraps=self.matcher.match) as match:
                    result=self.identify(attrs)
                    self.assertEqual('a',result.student_ref)
                    match.assert_called_once()
                    self.assertNotIn('allowed_identities',match.call_args.kwargs)
                    self.assertIsNone(self.reader.last_name_candidates)

    def test_attribute_read_failure_falls_back_without_changing_illustration(self):
            with Image.new('RGB',(16,16)) as frame, patch.object(self.reader,'attributes',side_effect=OSError('fixture failure')):
                result=self.reader.identify(frame,self.matcher,self.region,lambda s:s,.82,.04)
            self.assertEqual('a',result.student_ref)
            self.assertEqual('attribute_read_failed',self.reader.last_filter_evidence['fallback_reason'])

    def test_empty_candidate_reason_survives_unconfirmed_global_portrait(self):
        self.scores[2]=.95
        self.assertIsNone(self.identify({'attack_type':'sonic'}))
        note=self.reader.last_filter_evidence
        self.assertEqual('empty_intersection',note['initial_fallback_reason'])
        self.assertEqual('global_portrait_unconfirmed',note['final_fallback_reason'])
        self.assertEqual(note['final_fallback_reason'],note['fallback_reason'])
        self.assertEqual(['empty_intersection','global_portrait_unconfirmed'],
                         [r['reason'] for r in note['fallback_history']])
        self.assertEqual([],note['proposed_refs'])
        self.assertEqual(['a','b','c'],note['effective_refs'])
        self.assertFalse(note['initial_candidate_filter_applied'])
        self.assertFalse(note['final_candidate_filter_applied'])
        self.assertFalse(note['portrait_filter_applied'])
        observation=note['attribute_observations']['attack_type']
        self.assertEqual('empty_intersection',observation['initial_application_reason'])
        self.assertEqual('global_portrait_unconfirmed',observation['application_reason'])

    def test_match_runner_diagnostics_preserve_legacy_values_and_equality(self):
        with Image.new('RGB',(16,16)) as frame:
            singleton=self.matcher.match(frame,allowed_identities={'a'})
            self.assertEqual(Match('a',.96,.96),singleton)
            self.assertFalse(singleton.runner_exists)
            self.assertIsNone(singleton.runner_margin)
            full=self.matcher.match(frame)
            self.assertEqual(Match('a',.96,.96-.87),full)
            self.assertTrue(full.runner_exists)
            self.assertEqual(full.margin,full.runner_margin)
            self.matcher.user_templates={'sample':('a',self.matcher.templates[0][1])}
            preferred=self.matcher.match(frame,allowed_identities={'a'},prefer_user=True)
            self.assertEqual(Match('a',.96,.96,'user_confirmed'),preferred)
            self.assertFalse(preferred.runner_exists)
            self.assertIsNone(preferred.runner_margin)
        self.assertIsNone(Match('a',.96,.96).runner_exists)

    def test_actual_attribute_classifier_keeps_thresholds_and_reads_every_axis(self):
        self.reader.regions={f'basic_attribute_{axis}':self.region for axis in AXES}
        for i,axis in enumerate(AXES):
            for token,score in [('supporter' if axis=='role' else row()[axis],.95),('other',.75)]:
                image=Image.new('RGB',(1,1),(round(score*100),0,0))
                self.reader.templates[axis+':'+token]=image
        score=lambda _crop,t:t.getpixel((0,0))[0]/100
        with Image.new('RGB',(16,16)) as frame, \
             patch('core.student_identity_recovery.ncc_signed_lanczos',side_effect=score), \
             patch('core.student_identity_recovery.color_similarity',side_effect=score):
            self.assertEqual(row(),self.reader.attributes(frame))
            self.reader.templates['role:supporter'].putpixel((0,0),(89,0,0))
            self.assertNotIn('role',self.reader.attributes(frame))
            self.reader.templates['role:supporter'].putpixel((0,0),(95,0,0))
            self.reader.templates['role:other'].putpixel((0,0),(90,0,0))
            self.assertNotIn('role',self.reader.attributes(frame))
        self.assertEqual(set(AXES),set(self.reader.last_attribute_observations))
        self.assertFalse(self.reader.last_attribute_observations['role']['accepted'])
        for axis,note in self.reader.last_attribute_observations.items():
            self.assertEqual('basic_attribute_'+axis,note['roi_id'])
            self.assertIsInstance(note['confidence'],float)

    def name_matcher(self,variant='c0'):
        matcher=StudentNameMatcher(Path('synthetic-unused-font.ttf'),names={'a':'A','b':'B','c':'C'},variant=variant,layout_engine='BASIC')
        matcher._load=lambda:None
        mask=Image.new('1',(12,8));self.addCleanup(mask.close)
        for point in [(3,3),(4,3),(3,4),(4,4)]:mask.putpixel(point,1)
        actual,count=matcher._bits(mask,(1280,128))
        matcher.spec={'placeholder':'synthetic'}
        matcher.roi=lambda _size:((0,0,12,8),1)
        matcher.white_mask=lambda *_a:mask.copy()
        # B is the best label, while illustration A remains authoritative.
        matcher._render=lambda *_a:{'a':[(actual & (actual-1),count-1)],'b':[(actual,count)],'c':[(0,0)]}
        return matcher

    def test_name_search_receives_candidates_and_does_not_leak_between_calls(self):
        for variant in ('c0','c5','c6'):
            with self.subTest(variant=variant), Image.new('RGB',(1280,720)) as frame:
                matcher=self.name_matcher(variant)
                result=matcher.match(frame,allowed_student_refs={'a#2'})
                self.assertEqual('a',result.student_ref)
                self.assertEqual(['a'],matcher.last_candidate_scope['candidate_ids'])
                self.assertFalse(matcher.last_candidate_scope['full_catalog_gate_comparable'])
                if variant!='c0':
                    self.assertEqual(matcher.last_candidate_scope,matcher.last_v2_evidence['candidate_scope'])
                self.assertEqual('candidate_empty',matcher.match(frame,allowed_student_refs=set()).status)
                self.assertEqual('b',matcher.match(frame).student_ref)
                self.assertIsNone(matcher.last_candidate_scope)

    def test_name_singleton_runner_diagnostics_are_additive_and_shadow_only(self):
        for variant in ('c0','c5','c6'):
            with self.subTest(variant=variant), Image.new('RGB',(1280,720)) as frame:
                matcher=self.name_matcher(variant)
                singleton=matcher.match(frame,allowed_student_refs={'a'})
                self.assertEqual(singleton.score,singleton.margin)
                self.assertFalse(singleton.runner_exists)
                self.assertIsNone(singleton.runner_margin)
                self.assertEqual(NameMatch(singleton.student_ref,singleton.score,singleton.margin,
                                          singleton.status,singleton.runner_up),singleton)
                full=matcher.match(frame)
                self.assertTrue(full.runner_exists)
                self.assertEqual(full.margin,full.runner_margin)
                evidence=matcher.compare(frame,StudentIdentity('a',.96,.09),allowed_student_refs={'a'})
                note=json.loads(evidence['note'])
                self.assertEqual(2,note['evidence_schema_version'])
                self.assertFalse(note['runner_exists'])
                self.assertIsNone(note['runner_margin'])
                self.assertEqual(singleton.margin,note['margin'])
                self.assertFalse(note['authoritative'])

    def test_fallback_name_scope_records_full_set_but_keeps_new_cohort_separate(self):
        with Image.new('RGB',(1280,720)) as frame:
            evidence=self.name_matcher().compare(frame,StudentIdentity('a',.96,.09),
                prefilter_evidence={'fallback':True,'fallback_reason':'global_winner_excluded'})
        note=json.loads(evidence['note'])
        self.assertEqual(['a','b','c'],note['candidate_scope']['candidate_ids'])
        self.assertEqual((3,3),(note['candidate_scope']['before_count'],note['candidate_scope']['after_count']))
        self.assertEqual('full_catalog',note['candidate_scope']['margin_scope'])
        self.assertFalse(note['candidate_scope']['historical_gate_eligible'])
        self.assertFalse(note['authoritative'])

    def test_actual_adapter_pipeline_passes_same_candidates_and_preserves_authority(self):
        self.rows['b']=row();candidates=build_candidates({'role':'supporter'},metadata=self.rows)
        adapter=object.__new__(StudentMatcherAdapter)
        adapter.capture=SimpleNamespace(wait_stable=lambda *_a:Image.new('RGB',(1280,720)))
        adapter.entry_recovery=None;adapter._panel_recovery=Mock(return_value=None)
        adapter.identity_recognizer=self.reader;adapter.matcher=self.matcher
        adapter.texture_region=self.region;adapter.threshold=.82;adapter.margin=.04
        adapter._canonical_student_ref=lambda s:s
        adapter.name_matcher=self.name_matcher()
        adapter._basic_crops=lambda frame:SimpleNamespace(source_size=frame.size,close=frame.close)
        adapter._activate_numeric_samples=Mock()
        adapter._read_growth_fields=Mock(return_value=({},None))
        adapter._resolve_weapon=Mock(return_value=[]);adapter._resolve_equipment=Mock()
        adapter._numeric_groups=Mock(return_value={})
        adapter.equipment_recognizer=SimpleNamespace(last_binary_shadow={},last_generated_binary_shadow={},last_position_binary_shadow={})
        with patch.object(self.reader,'attributes',return_value={'role':'supporter'}), \
             patch('core.student_identity_recovery.build_candidates',return_value=candidates):
            result=adapter._scan_current({},Event(),Mock())[0]
        self.assertEqual('a',result['payload']['student_id'])
        self.assertEqual('student_texture_template',result['payload']['provenance']['student_id'])
        notes={e['source']:json.loads(e['note']) for e in result['evidence'] if e['source'] in {'student_name_shadow','student_attribute_prefilter'}}
        self.assertEqual(['a','b'],notes['student_name_shadow']['candidate_scope']['candidate_ids'])
        self.assertEqual('b',notes['student_name_shadow']['name'])
        self.assertFalse(notes['student_name_shadow']['authoritative'])
        self.assertFalse(notes['student_name_shadow']['agrees'])
        self.assertEqual(1,len(notes['student_attribute_prefilter']['capture_attempts']))
