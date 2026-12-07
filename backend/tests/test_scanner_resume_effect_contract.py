"""SF1R full-envelope schema and negotiated-history contract."""
from copy import deepcopy
import json
from pathlib import Path
import unittest
from jsonschema import Draft202012Validator

ROOT=Path(__file__).resolve().parents[2]
SCHEMA=json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
FIXTURE=json.loads((ROOT/'contracts/fixtures/scanner_resume_effect_sf1r_v1.json').read_bytes())

class ResumeEffectContractTests(unittest.TestCase):
    def setUp(self):self.validator=Draft202012Validator(SCHEMA)
    def test_full_envelopes_and_session_history(self):
        Draft202012Validator.check_schema(SCHEMA)
        for case in FIXTURE['cases']:
            events=[]
            for message in case['timeline']:
                with self.subTest(case=case['name'],method=message['method']):
                    self.validator.validate(message)
                    p=message['payload']
                    if message['type']=='event':
                        self.assertEqual(len(events)+1,p['sequence']);events.append(message)
                    if message['method']=='scanner.session.snapshot':self.assertEqual(events,p['events'])
                    if not case['opted_in']:
                        self.assertNotIn('resume_effect',json.dumps(message));self.assertNotIn('resume_effect_version',json.dumps(message))
    def test_invalid_start_negotiation(self):
        start=FIXTURE['cases'][0]['timeline'][0]
        for value in [None,True,False,0,2,'1']:
            bad=deepcopy(start);bad['payload']['resume_effect_version']=value
            self.assertFalse(self.validator.is_valid(bad),value)
        for action in ['missing_policy','tactical']:
            bad=deepcopy(start)
            if action=='missing_policy':del bad['payload']['input_policy']
            else:bad['payload']['scan_kind']='tactical_lobby'
            self.assertFalse(self.validator.is_valid(bad),action)
    def test_effect_cannot_escape_pause_or_enum(self):
        case=FIXTURE['cases'][0]['timeline']
        for message in case:
            if message['type']!='request' and (message['payload'].get('control_state') in ['running','pause_requested'] or message['payload'].get('event_kind')=='resumed'):
                bad=deepcopy(message);bad['payload']['resume_effect']='terminal'
                self.assertFalse(self.validator.is_valid(bad))
        paused=next(m for m in case if m['payload'].get('event_kind')=='paused')
        for value in [None,'active',1,False]:
            bad=deepcopy(paused);bad['payload']['resume_effect']=value
            self.assertFalse(self.validator.is_valid(bad))
    def test_snapshot_requires_effect_and_version_together(self):
        paused=next(m for m in FIXTURE['cases'][0]['timeline'] if m['method']=='scanner.session.snapshot' and m['payload']['control_state']=='paused')
        for key in ['resume_effect','resume_effect_version','input_policy']:
            bad=deepcopy(paused);del bad['payload'][key]
            self.assertFalse(self.validator.is_valid(bad),key)
        running=deepcopy(FIXTURE['cases'][0]['timeline'][-1]);del running['payload']['resume_effect_version']
        self.assertFalse(self.validator.is_valid(running),'legacy snapshot must not carry opted-in history')
    def test_rejected_resume_retains_effect_then_success_clears(self):
        for case in FIXTURE['cases']:
            replies=[m['payload'] for m in case['timeline'] if m['type']=='response' and m['method']=='scanner.session.resume']
            self.assertEqual(False,replies[0]['accepted']);self.assertEqual(True,replies[1]['accepted'])
            if case['opted_in']:self.assertIn(replies[0]['resume_effect'],['continue','reapprove','terminal','unknown'])
            self.assertNotIn('resume_effect',replies[1]);self.assertNotIn('resume_effect',case['timeline'][-1]['payload'])

if __name__=='__main__':unittest.main()
