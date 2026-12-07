"""Profile-first decoding must preserve every scoring competitor and fallback."""
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import patch
import tempfile, unittest
from PIL import Image
from core.scanner_matching import TemplateMatcher
from core.scanner_session import ScannerError
from core.recognition_synth import SynthTemplateSet, TILE_SIZE, DETAIL_SIZE
from core.recognition_synth_cache import SynthCache
from core.recognition_synth_provider import SynthProvider
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_tile_bank import TileBank


class LazyMatcherTests(unittest.TestCase):
    def setUp(self):
        self.temp=self.enterContext(tempfile.TemporaryDirectory())
        self.assets=[]
        for index, identity in enumerate(('a','b','a','c')):
            path=Path(self.temp)/f'{index}.png'
            im=Image.new('RGB',(13,17),(30+index*40,50,90));im.putpixel((4,5),(255,255,255));im.save(path);im.close()
            self.assets.append(NS(identity=identity,path=path))
        self.catalog=NS(assets=lambda *_:self.assets,resolve=lambda p:p)

    def test_subset_then_global_preserves_scores_duplicates_order_and_decodes_once(self):
        eager=TemplateMatcher(self.catalog,'inventory','inventory-template')
        with patch.object(TemplateMatcher,'_load_template',wraps=TemplateMatcher._load_template) as load:
            lazy=TemplateMatcher(self.catalog,'inventory','inventory-template',lazy=True)
            self.assertEqual(0,load.call_count)
            self.assertEqual({'a','b','c'},lazy.identities);self.assertEqual(0,load.call_count)
            for allowed, expected in (({'a','b'},3),({'a'},3),({'c'},4),(None,4)):
                for trim in (0,.15):
                    actual=lazy.match(eager.templates[0][1],allowed_identities=allowed,center_trim=trim)
                    wanted=eager.match(eager.templates[0][1],allowed_identities=allowed,center_trim=trim)
                    self.assertEqual(repr(wanted),repr(actual))
                self.assertEqual(expected,load.call_count)
            self.assertEqual(eager.rank(eager.templates[0][1]),lazy.rank(eager.templates[0][1]))
            self.assertEqual([x[0] for x in eager.templates],[x[0] for x in lazy.templates])

    def test_preferred_user_keeps_bundled_rivals_and_tie_preference(self):
        eager=TemplateMatcher(self.catalog,'inventory','inventory-template')
        lazy=TemplateMatcher(self.catalog,'inventory','inventory-template',lazy=True)
        for obj in (eager,lazy):obj.add_user_template('answer','a',eager.templates[0][1])
        for allowed in ({'a','b'},None):
            self.assertEqual(repr(eager.match(eager.templates[0][1],prefer_user=True,allowed_identities=allowed)),
                             repr(lazy.match(eager.templates[0][1],prefer_user=True,allowed_identities=allowed)))

    def test_empty_subset_never_becomes_global(self):
        lazy=TemplateMatcher(self.catalog,'inventory','inventory-template',lazy=True)
        with Image.new('RGB',(3,3)) as query, self.assertRaises(ScannerError):lazy.match(query,allowed_identities=set())
        self.assertEqual({},lazy._decoded)

    def test_irrelevant_missing_file_deferred_but_global_check_still_fails(self):
        Path(self.assets[3].path).unlink()
        lazy=TemplateMatcher(self.catalog,'inventory','inventory-template',lazy=True)
        with Image.new('RGB',(3,3)) as query:
            lazy.match(query,allowed_identities={'a','b'})
            with self.assertRaises(FileNotFoundError):lazy.match(query)


class SubsetCacheTests(unittest.TestCase):
    def test_subset_empty_full_and_corruption_keep_same_pixels(self):
        with tempfile.TemporaryDirectory() as root:
            assets=NS(manifest={'version':1},font=lambda _:None)
            def build(*args,identities,**kwargs):
                return SynthTemplateSet('tactical_bd',tiles={k:Image.new('RGB',TILE_SIZE,(ord(k),3,7)) for k in identities},
                                        details={k:Image.new('RGB',DETAIL_SIZE,(ord(k),8,2)) for k in identities})
            with patch('core.recognition_synth_cache.profile_universe',return_value=['a','b','c']), \
                 patch('core.recognition_synth_cache._input_key',side_effect=lambda i,*_:i), \
                 patch('core.recognition_synth_cache.synthesize',side_effect=build) as generated:
                cache=SynthCache(Path(root))
                partial=cache.templates(assets,{},profile='tactical_bd',identities=frozenset({'b','alien'}),glyph_sizes=())
                self.assertEqual(['b'],list(partial.tiles));self.assertEqual(1,cache.stats['built'])
                empty=cache.templates(assets,{},profile='tactical_bd',identities=frozenset(),glyph_sizes=())
                self.assertEqual({},empty.tiles)
                full=cache.templates(assets,{},profile='tactical_bd',glyph_sizes=())
                self.assertEqual({'a','b','c'},set(full.tiles))
                self.assertEqual(full.details['b'].tobytes(),partial.details['b'].tobytes())
                self.assertEqual([['b'],['a','c']],[c.kwargs['identities'] for c in generated.call_args_list])
                (cache.dir/'pack.bin').write_bytes(b'broken')
                repaired=SynthCache(Path(root)).templates(assets,{},profile='tactical_bd',identities=frozenset({'b'}),glyph_sizes=())
                self.assertEqual(full.tiles['b'].tobytes(),repaired.tiles['b'].tobytes())

    def test_provider_subset_cache_cannot_poison_full_or_another_subset(self):
        provider=SynthProvider(Path('unused'),Path('unused'),Path('unused'))
        provider._assets=NS();provider._rarity={}
        def prepare(*args,identities,**kwargs):return SynthTemplateSet('tactical_bd',tiles={k:None for k in ('a','b') if identities is None or k in identities})
        with patch('core.recognition_synth_provider.SynthCache.templates',side_effect=prepare) as call:
            a=provider.for_candidates('tactical_bd',(1280,720),{'a'})
            self.assertIs(a,provider.for_candidates('tactical_bd',(1280,720),{'a'}))
            self.assertEqual({'a','b'},set(provider('tactical_bd',(1280,720)).tiles))
            self.assertEqual({'b'},set(provider.for_candidates('tactical_bd',(1280,720),{'b'}).tiles))
            self.assertEqual(3,call.call_count)


class AdapterRoutingTests(unittest.TestCase):
    def test_disabled_grid_uses_subset_enabled_grid_keeps_all_competitors(self):
        adapter=object.__new__(InventoryMatcherAdapter)
        calls=[]
        class Provider:
            def __call__(self,*args):calls.append(('full',args));return SynthTemplateSet(args[0])
            def for_candidates(self,*args):calls.append(('subset',args));return SynthTemplateSet(args[0])
        adapter.synth_provider=Provider()
        bank=TileBank()
        scan=NS(prepared=NS(profile_id='equipment'),source_size=(1280,720),allowed_ids={'a'},evidence=[],
                bank=bank)
        with patch('core.inventory_matcher_adapter.synth_grid_enabled',return_value=False):adapter._load_synth(scan)
        with patch.object(bank,'set_equipment_colour',wraps=bank.set_equipment_colour) as colour:
            with patch('core.inventory_matcher_adapter.synth_grid_enabled',return_value=True):adapter._load_synth(scan)
        self.assertEqual(['subset','full'],[x[0] for x in calls]);colour.assert_called_once()

if __name__=='__main__':unittest.main()
