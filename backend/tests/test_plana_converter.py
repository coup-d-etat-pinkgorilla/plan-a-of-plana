"""R-48 converter glue without game files: pin, clip plan, refusal, cancel hook and import boundaries (synthetic only)."""
from importlib import import_module
from pathlib import Path
from types import SimpleNamespace
import ast,re,tempfile,unittest
from core import plana_assets
from core.plana_baked import canonical,source_pin_id
from core.plana_clean import BakeCancelled,FormatError,bake
from core.plana_clean.clips import clip_list

bake_module=import_module('core.plana_clean.bake')  # the package exports the function under the same name

ROOT=Path(__file__).resolve().parents[2]
EXPRESSIONS=tuple('%02d'%i for i in range(21))+('99',)


def skeleton(names):
    track=lambda end:SimpleNamespace(times=[0.0,end])
    return SimpleNamespace(animations={name:[track(6.0 if name=='Idle_01' else 1.0)] for name in names})


class PlanaConverterGlueTests(unittest.TestCase):
    def test_supported_pin_is_the_one_the_converter_checks(self):
        self.assertEqual(1,len(plana_assets.SUPPORTED_SOURCES));self.assertEqual(8,len(plana_assets.SUPPORTED_SOURCES[0]))
        pin=source_pin_id(plana_assets.SUPPORTED_SOURCES[0])
        self.assertEqual('4170f08a30b18a9ebb0a7bf8e6ceecfd70a59ca1fa02a978510035df08e419f2',pin)
        self.assertEqual(bake_module.NP0035_SOURCE_PIN,pin)
        self.assertEqual(2,plana_assets.PRODUCER_VERSION)

    def test_tutorial_plan_is_idle_plus_every_blink_bank_the_flutter_tutorial_reads(self):
        rig=skeleton(['Idle_01','Set_Front','Eye_Close_01',*EXPRESSIONS])
        tutorial=[c.id for c in clip_list(rig,'tutorial')]
        self.assertEqual(['src:Idle_01',*('blink:'+e for e in EXPRESSIONS)],tutorial);self.assertEqual(23,len(tutorial))
        full=[c.id for c in clip_list(rig,'full')]
        self.assertTrue(set(tutorial)<=set(full));self.assertEqual(len(set(full)),len(full))
        source=(ROOT/'frontend/lib/ui/tutorial/plana_expression_clips.dart').read_text(encoding='utf-8')
        self.assertIn("const planaIdleClipId = 'src:Idle_01';",source);self.assertRegex(source,r'blink: true,')
        used={m for m in re.findall(r"'(\d\d)'",source.split('const planaExpressionChoice',1)[1])}
        self.assertEqual(set(EXPRESSIONS),used,'the tutorial uses every expression bank; the tutorial set holds all 22')
        with self.assertRaises(FormatError):clip_list(rig,'all')
        with self.assertRaises(ValueError):plana_assets.PlanaAssetsService(Path('unused'),game_finder=lambda:None,clip_set='all')

    def test_refusals_and_cancel_create_no_destination(self):
        source=canonical(plana_assets.SUPPORTED_SOURCES[0])
        with tempfile.TemporaryDirectory(prefix='synthetic-plana-converter-') as temp:
            out=Path(temp)/'motion'
            with self.assertRaises(FormatError):bake(b'synthetic skeleton',b'synthetic atlas',source,out)
            with self.assertRaises(FormatError):bake(b'x',b'y',b'{"synthetic":true}',out)
            with self.assertRaises(BakeCancelled):bake(b'x',b'y',source,out,should_cancel=lambda:True)
            self.assertEqual([],list(Path(temp).iterdir()))

    def test_converter_is_standard_library_only_and_needs_no_assertions(self):
        allowed={'array','bisect','dataclasses','functools','hashlib','json','math','pathlib','struct','tempfile','time'}
        for path in sorted((ROOT/'backend/core/plana_clean').glob('*.py')):
            tree=ast.parse(path.read_bytes())
            for node in ast.walk(tree):
                self.assertNotIsInstance(node,ast.Assert,'%s checks with assert (stripped by python -O)'%path.name)
                if isinstance(node,ast.Import):names=[a.name.split('.')[0] for a in node.names]
                elif isinstance(node,ast.ImportFrom):names=[] if node.level else [node.module.split('.')[0]]
                else:continue
                for name in names:self.assertIn(name,allowed,'%s imports %s'%(path.name,name))

    def test_product_code_does_not_import_old_converter_or_development_tools(self):
        # R-48: the R-44 reader/pose producer is not landed; tools.plana_bake stays development-only.
        pattern=re.compile(r'^\s*(?:from|import)\s+(?:core\.)?(?:plana_producer|tools\.plana_bake|tools)\b',re.M)
        for path in sorted((ROOT/'backend/core').rglob('*.py')):
            self.assertIsNone(pattern.search(path.read_text(encoding='utf-8')),str(path.relative_to(ROOT)))
        self.assertFalse((ROOT/'backend/core/plana_producer').exists())


if __name__=='__main__':unittest.main()
