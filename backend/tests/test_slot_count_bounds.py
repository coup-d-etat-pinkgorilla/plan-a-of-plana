import unittest
from hashlib import sha256
import numpy as np
from PIL import Image

from core.slot_count_bounds import SlotBounds
from core.slot_font_geometry import CELL, regions


class SlotCountBoundsTests(unittest.TestCase):
    def test_single_pixel_proof_requires_the_full_registered_hash(self):
        with Image.new('L', CELL) as a, Image.new('L', CELL) as b:
            a.paste(255,(3,4,9,12))
            b.paste(255,(12,5,19,13))
            table={}
            samples=[]
            for label,mask in (('4',a),('9',b)):
                pixels=np.asarray(mask).ravel()>0
                locations=np.flatnonzero(pixels)
                table[sha256(mask.tobytes()).hexdigest()]=(label,1.,1.,len(locations),
                                              int(np.bitwise_xor.reduce(locations)))
                samples.append((label,mask,np.bincount(regions(mask).ravel()[pixels],minlength=48)))
            bank=SlotBounds(samples,{CELL:table})
            for x,y in ((0,0),(4,6),(12,11),(5,5)):
                with a.copy() as q:
                    q.putpixel((x,y),255-q.getpixel((x,y)))
                    label,score,separation=bank.rank(q,.7,.04)
                    qa,aa,bb=[np.asarray(im)>0 for im in (q,a,b)]
                    correct=np.sum(qa&aa)/np.sum(qa|aa)
                    runner=np.sum(qa&bb)/np.sum(qa|bb)
                    self.assertEqual(label,'4')
                    self.assertAlmostEqual(score,correct)
                    self.assertLessEqual(separation,correct-runner)
            # Three flips keep the foreground count within one. A fabricated
            # checksum entry alone cannot claim an exact or one-bit match.
            bogus={(0,0):{}}
            bogus[CELL]={'bad-hash':('invented',1.,1.,48,0)}
            wrong=SlotBounds(samples,bogus)
            with a.copy() as q:
                for xy in ((3,4),(12,0),(13,0)):
                    q.putpixel(xy,255-q.getpixel(xy))
                self.assertNotEqual('invented',wrong.rank(q,.7,.04)[0])

    def test_acceptance_implies_original_winner_at_each_scale(self):
        rng = np.random.default_rng(307)
        drawings, originals = [], {}
        try:
            for label in '025':
                ink = rng.random(CELL[::-1]) < .14
                altered = ink ^ (rng.random(ink.shape) < .012)
                picture = Image.fromarray(ink.astype('uint8') * 255)
                counts = np.bincount(regions(picture)[altered], minlength=48)
                drawings.append((label, picture, counts))
                originals[label] = Image.fromarray(altered.astype('uint8') * 255)
            reader = SlotBounds(drawings, {})
            successful = 0
            for size in (CELL, (9, 18), (13, 21), (27, 39), (38, 60)):
                refs = {}
                for label, original in originals.items():
                    with original.resize(size, Image.Resampling.NEAREST) as resized:
                        refs[label] = np.asarray(resized) >= 127
                for base in refs.values():
                    for noise in (0, .01, .04, .1, .3):
                        query = base ^ (rng.random(base.shape) < noise)
                        scores = {n: np.sum(query & r) / max(1, np.sum(query | r)) for n,r in refs.items()}
                        with Image.fromarray(query.astype('uint8') * 255) as glyph:
                            chosen, score, margin = reader.rank(glyph,.70,.04)
                        if chosen is not None:
                            successful += 1
                            self.assertEqual(max(scores, key=scores.get), chosen)
                            self.assertLessEqual(score, scores[chosen])
                            self.assertLessEqual(margin, scores[chosen]-max(s for n,s in scores.items() if n!=chosen))
            self.assertGreater(successful, 0)
        finally:
            for _, im, _ in drawings: im.close()
            for im in originals.values(): im.close()
