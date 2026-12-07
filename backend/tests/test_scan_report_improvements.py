"""Conservative fixes from the 2026-11-18 report review; no user fixtures."""
from copy import deepcopy
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

from core.student_reconciliation_adapter import StudentReconciliation
from core.student_weapon_recognizer import StudentWeaponRecognizer
from core.recognition_assets import RecognitionAssetCatalog
import test_student_weapon_s2w as weapon_fixture
import test_inventory_quantity_review_qpv1 as quantity_fixture


class LevelLockedTrustTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = StudentReconciliation()

    def candidate(self, level=1, slot=2):
        return dict(payload=dict(student_id='mika', values={
            'level': level, f'equip{slot}': 'level_locked'}, provenance={}), evidence=[
                dict(field='student_id', status='ok', source='primary'),
                dict(field='level', status='ok', source='primary'),
                dict(field=f'equip{slot}', status='inferred', source='student_level_unlock_rule')], approved=False)

    def trusted(self, candidate, slot=2):
        before=deepcopy(candidate)
        row=self.engine.normalize([candidate])[0]
        self.assertEqual(before,candidate)
        return f'equip{slot}' in row['trusted']

    def test_exact_unlock_boundaries_and_invalid_levels(self):
        for slot, limit in ((2,10),(3,20)):
            for level in (-1,0,1,limit-1,limit,90,True,None):
                with self.subTest(slot=slot,level=level):
                    self.assertEqual(self.trusted(self.candidate(level,slot),slot),
                                     type(level) is int and 1<=level<limit)

    def test_uncertain_missing_shadow_and_inferred_level_are_not_trusted(self):
        for status in ('uncertain','missing','shadow','inferred','conflict','invalid'):
            candidate=self.candidate();candidate['evidence'][1]['status']=status
            self.assertFalse(self.trusted(candidate),status)
        candidate=self.candidate();candidate['evidence'].pop(1)
        self.assertFalse(self.trusted(candidate))
        candidate=self.candidate();candidate['evidence'][1]['source']='level_shadow'
        self.assertFalse(self.trusted(candidate))

    def test_conflict_identity_and_reconciliation_provenance_block_promotion(self):
        for field in ('level','equip2'):
            candidate=self.candidate();candidate['payload']['provenance'][field]='inferred_by_reconciliation'
            self.assertFalse(self.trusted(candidate))
        for field in ('student_id','level','equip2'):
            candidate=self.candidate();candidate['evidence'].append(dict(field=field,status='conflict',source='primary'))
            self.assertFalse(self.trusted(candidate),field)

    def test_visual_empty_love_lock_or_wrong_source_do_not_gain_trust(self):
        for value in ('empty','locked','love_locked','unknown'):
            candidate=self.candidate();candidate['payload']['values']['equip2']=value
            self.assertFalse(self.trusted(candidate),value)
        candidate=self.candidate();candidate['evidence'][2]['source']='equipment_empty_template'
        self.assertFalse(self.trusted(candidate))
        self.assertFalse(self.trusted(self.candidate(slot=1),1))


class WeaponBlankCellTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.recognizer=StudentWeaponRecognizer(RecognitionAssetCatalog(weapon_fixture.ASSETS))

    @classmethod
    def tearDownClass(cls):
        cls.recognizer.close()

    def frame(self, level, second=None):
        frame=weapon_fixture.StudentWeaponS2WTests._menu_frame(self,level)
        if second is not None:
            r=self.recognizer.regions['weapon_level_digit2']
            box=tuple(round(frame.size[i%2]*r[k]) for i,k in enumerate(('x1','y1','x2','y2')))
            with second.resize((box[2]-box[0],box[3]-box[1])) as resized:
                frame.paste(resized,box[:2])
        return frame

    def test_one_to_sixty_template_composites(self):
        for level in range(1,61):
            with self.subTest(level=level), self.frame(level,self.recognizer.level_templates['2:null'] if level<10 else None) as frame:
                result=self.recognizer.recognize_menu(frame)['weapon_level']
                self.assertEqual((result.value,result.status),(level,'ok'))

    def test_every_digit_is_rejected_by_blank_guard(self):
        blank=self.recognizer.level_templates['2:null']
        for name,template in self.recognizer.level_templates.items():
            if name.endswith(':null'):continue
            for scale in (1,.5):
                with self.subTest(name=name,scale=scale), template.resize(tuple(max(1,round(x*scale)) for x in template.size)) as crop:
                    self.assertFalse(self.recognizer._blank_level_cell(crop,blank))

    def test_dark_grey_coloured_and_inked_cells_are_not_blank(self):
        blank=self.recognizer.level_templates['2:null']
        for colour in ((0,0,0),(200,200,200),(255,220,220)):
            with Image.new('RGB',blank.size,colour) as crop:
                self.assertFalse(self.recognizer._blank_level_cell(crop,blank))
        with blank.copy() as crop:
            ImageDraw.Draw(crop).line((crop.width//2,0,crop.width//2,crop.height),fill='black',width=1)
            self.assertFalse(self.recognizer._blank_level_cell(crop,blank))
        self.assertFalse(self.recognizer._blank_level_cell(blank,None))

    def test_missing_digit_region_cannot_accept_partial_level(self):
        for missing in ('weapon_level_digit1','weapon_level_digit2'):
            with self.frame(18) as frame, patch.object(self.recognizer,'regions',{
                    k:v for k,v in self.recognizer.regions.items() if k!=missing}):
                self.assertIsNone(self.recognizer.recognize_menu(frame)['weapon_level'].value)

    def test_blank_does_not_rescue_an_uncertain_first_digit(self):
        with self.frame(1,self.recognizer.level_templates['2:null']) as frame:
            r=self.recognizer.regions['weapon_level_digit1']
            box=tuple(round(frame.size[i%2]*r[k]) for i,k in enumerate(('x1','y1','x2','y2')))
            frame.paste('white',box)
            self.assertIsNone(self.recognizer.recognize_menu(frame)['weapon_level'].value)


class InventoryUnusedIconTests(unittest.TestCase):
    def setup_adapter(self, banked=True, text='x27K'):
        helper=quantity_fixture.QuantityReviewTests();self.addCleanup(helper.doCleanups)
        fixture,adapter=helper.adapter(banked=banked,text=text)
        return fixture,adapter

    def test_banked_review_skips_icons_but_keeps_count_diagnostics_and_k_choice(self):
        for text in ('x27K','x1477',''):
            with self.subTest(text=text):
                helper,adapter=self.setup_adapter(text=text)
                count=adapter.count_matcher.match
                adapter.count_matcher.match=Mock(wraps=count)
                result=helper.scan(adapter)
                adapter.matcher.match.assert_not_called()
                adapter.count_matcher.match.assert_called_once()
                adapter.detail_recovery.read.assert_not_called()
                self.assertTrue(result['review_required'])
                entry=result['payload']['entries'][0]
                if text=='x27K':
                    self.assertEqual(entry['thousands_quantity'],'27000')
                    self.assertIsNone(entry['quantity'])

    def test_unknown_identity_still_uses_icons_and_detail(self):
        helper,adapter=self.setup_adapter(banked=False)
        helper.scan(adapter)
        self.assertGreater(adapter.matcher.match.call_count,0)
        adapter.detail_recovery.read.assert_called_once()

    def test_unsupported_quantity_reader_preserves_existing_path(self):
        helper,adapter=self.setup_adapter()
        adapter.quantity_reader=lambda *_:None
        helper.scan(adapter)
        self.assertGreater(adapter.matcher.match.call_count,0)
        adapter.detail_recovery.read.assert_called_once()


if __name__=='__main__':unittest.main()
