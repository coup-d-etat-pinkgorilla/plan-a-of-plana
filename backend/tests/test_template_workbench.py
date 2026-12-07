"""Synthetic-only boundary tests for development template generation."""
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

from tools.template_workbench_render import render, png_bytes, mask_from_record, checked_bytes
from tools.template_workbench_catalog import Workbench, TEXT_DOMAINS, GAPS
from tools.template_workbench import build, write_grid

ROOT=Path(__file__).resolve().parents[2]


class RecipeTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        with Image.new('RGBA',(4,4),(255,0,0,255)) as image:
            raw=png_bytes(image)
        (self.root/'sprite.png').write_bytes(raw)
        self.ref=dict(root='test',path='sprite.png',sha256=sha256(raw).hexdigest())
        self.roots=dict(test=self.root)

    def test_composition_pixels_and_order(self):
        recipe=dict(kind='compose',size=[8,8],layers=[dict(at=[2,3],recipe=dict(
            kind='sprite',size=[4,4],source=self.ref))])
        with render(recipe,self.roots) as image:
            self.assertEqual(image.getpixel((2,3)),(255,0,0,255))
            self.assertEqual(image.getpixel((1,3)),(0,0,0,0))
            self.assertEqual(image.getpixel((5,6)),(255,0,0,255))
            self.assertEqual(image.getpixel((6,6)),(0,0,0,0))
        with render(recipe,self.roots) as a,render(recipe,self.roots) as b:
            self.assertEqual(png_bytes(a),png_bytes(b))

    def test_crop_does_not_extend_source(self):
        for crop in ([-1,0,4,4],[0,0,5,4],[1,1,1,2],[0,0,True,4]):
            with self.subTest(crop=crop),self.assertRaises(ValueError):
                render(dict(kind='sprite',size=[4,4],source=self.ref,crop=crop),self.roots)

    def test_changed_input_rejected(self):
        (self.root/'sprite.png').write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError,'SHA-256'):
            render(dict(kind='sprite',size=[4,4],source=self.ref),self.roots)

    def test_paths_cannot_escape(self):
        for path in ('../sprite.png','/sprite.png','C:/private.png','x\\sprite.png'):
            with self.subTest(path=path),self.assertRaises(ValueError):
                checked_bytes(self.root,path,self.ref['sha256'])

    def test_bit_order_and_integrity(self):
        record=dict(bits_hex='81',pixels=8,ink=2)
        with mask_from_record(record,[4,2]) as image:
            self.assertEqual(list(image.getdata()),[255,0,0,0,0,0,0,255])
        for changed in (dict(record,ink=3),dict(record,pixels=7),dict(record,bits_hex='100'),
                        dict(record,bits_hex='gg'),dict(record,bits_hex='-1')):
            with self.subTest(record=changed),self.assertRaises(ValueError):
                mask_from_record(changed,[4,2])

    def test_canvas_layer_and_depth_limits(self):
        sprite=dict(kind='sprite',size=[4,4],source=self.ref)
        invalid=[dict(kind='compose',size=[True,4],layers=[]),
                 dict(kind='compose',size=[2048,2048],layers=[]),
                 dict(kind='compose',size=[8,8],layers=[dict(at=[6,6],recipe=sprite)]),
                 dict(kind='compose',size=[8,8],layers=[dict(at=[0,0],recipe=sprite)]*33)]
        nested=sprite
        for _ in range(6):nested=dict(kind='compose',size=[4,4],layers=[dict(at=[0,0],recipe=nested)])
        invalid.append(nested)
        for recipe in invalid:
            with self.subTest(recipe=recipe['kind']),self.assertRaises(ValueError):
                render(recipe,self.roots)

    def text_recipe(self):
        path=ROOT/'backend/assets/recognition/v1/templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf'
        self.roots['font']=path.parent
        return dict(kind='text',size=[128,64],text='123',font=dict(root='font',path=path.name,
            sha256=sha256(path.read_bytes()).hexdigest()),font_size=28,fill=[255,255,255,255])

    def test_text_determinism_and_invalid_geometry(self):
        recipe=self.text_recipe()
        with render(recipe,self.roots) as a,render(recipe,self.roots) as b:
            self.assertTrue(a.getbbox())
            self.assertEqual(png_bytes(a),png_bytes(b))
        for changed in (dict(recipe,shear=float('nan')),dict(recipe,font_size=True),
                        dict(recipe,size=[1,1]),dict(recipe,text='x\n'),dict(recipe,text='x'*129)):
            with self.subTest(recipe=changed),self.assertRaises(ValueError):render(changed,self.roots)

    def test_output_cannot_overwrite_source_or_existing_packet(self):
        with self.assertRaisesRegex(ValueError,'dedicated'):
            build(None,None,ROOT/'backend')
        packet=self.root/'debug/existing'
        packet.mkdir(parents=True)
        (packet/'keep.txt').write_text('existing')
        with patch('tools.template_workbench.ROOT',self.root),self.assertRaisesRegex(ValueError,'empty'):
            build(None,None,packet)

    def test_html_escapes_custom_recipe_text(self):
        row=dict(target='combat',id='test',state='draft',label='<script>alert(1)</script>',
                 error='<unsafe>',recipe={})
        write_grid(self.root,[row],[])
        text=(self.root/'index.html').read_text(encoding='utf-8')
        self.assertNotIn('<script>alert(1)</script>',text)
        self.assertIn('&lt;script&gt;',text)
        self.assertIn('aria-label="비교 위치"',text)

    def test_no_personalized_tactical_name_seed(self):
        self.assertEqual(TEXT_DOMAINS['tactical_name'],['검수표본'])
        self.assertEqual(set(GAPS),{'student_portrait','tactical_student','attributes'})

    def test_custom_rows_cannot_claim_invalid_target_or_status(self):
        workbench=object.__new__(Workbench);workbench.rows=[]
        with self.assertRaises(ValueError):workbench.add('invented','x','x',{})
        with self.assertRaises(ValueError):workbench.add('combat','x','x',{},state='verified')


if __name__=='__main__':
    unittest.main()
