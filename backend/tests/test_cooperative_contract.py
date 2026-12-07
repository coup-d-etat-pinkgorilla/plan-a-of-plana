import json
from copy import deepcopy
from pathlib import Path
import unittest
from jsonschema import Draft202012Validator
from core.cooperative_input import validate_section
ROOT=Path(__file__).resolve().parents[2]
SCHEMA=json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
FIXTURE=json.loads((ROOT/'contracts/fixtures/scanner_cooperative_sections_v1.json').read_bytes())

class ContractTests(unittest.TestCase):
    def test_seven_scenarios_match_wire_schema_and_monotonic_events(self):
        validator=Draft202012Validator(SCHEMA)
        self.assertEqual({'approved','declined','expired','cancelled','input_interrupted','duplicate_answer','generation_changed'},{x['name'] for x in FIXTURE['cases']})
        for case in FIXTURE['cases']:
            previous=0
            for message in case['timeline']:
                with self.subTest(case=case['name'],kind=message.get('type'),payload=message.get('payload',{}).get('event_kind')):
                    validator.validate(message)
                    if message['type']=='event':
                        self.assertEqual(previous+1,message['payload']['sequence']);previous+=1
                        if 'input_section' in message['payload']:validate_section(message['payload']['input_section'])
    def test_extra_missing_wrong_state_and_v1_planner_are_rejected(self):
        validator=Draft202012Validator(SCHEMA)
        section=next(x for x in FIXTURE['cases'][0]['timeline'] if x.get('payload',{}).get('event_kind')=='input_section_active')
        for mutation in ('extra','missing','wrong_state','wrong_limit'):
            bad=deepcopy(section)
            if mutation=='extra':bad['payload']['input_section']['extra']=1
            if mutation=='missing':del bad['payload']['input_section']['max_active_ms']
            if mutation=='wrong_state':bad['payload']['event_kind']='input_section_ended'
            if mutation=='wrong_limit':bad['payload']['input_section']['max_active_ms']=30001
            with self.subTest(mutation=mutation):self.assertFalse(validator.is_valid(bad))
        failure=dict(version=1,action='key',stage='focus',target_class='unity',foreground=dict(same_process=False,same_root=False,window_class='planner'),hit=None)
        reference={'$ref':'#/$defs/inputFailure','$defs':SCHEMA['$defs']}
        self.assertFalse(Draft202012Validator(reference).is_valid(failure));failure['version']=2
        self.assertTrue(Draft202012Validator(reference).is_valid(failure))
    def test_approval_response_precedes_active_and_duplicate_does_not_emit(self):
        for case in FIXTURE['cases']:
            messages=case['timeline'];active=[i for i,x in enumerate(messages) if x.get('payload',{}).get('event_kind')=='input_section_active']
            if active:
                approved=next(i for i,x in enumerate(messages) if x['type']=='response' and x['payload'].get('reason')=='approved')
                self.assertLess(approved,active[0]);self.assertEqual(1,len(active))
            if case['name'] in {'declined','expired','cancelled'}:self.assertEqual([],active)
            self.assertEqual(1,sum(x.get('payload',{}).get('event_kind')=='input_section_ended' for x in messages))

if __name__=='__main__':unittest.main()
