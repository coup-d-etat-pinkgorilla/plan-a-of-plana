"""Read basic-screen skill levels from the reviewed static render at native ROI sizes."""
from hashlib import sha256
from io import BytesIO

import numpy as np
from PIL import Image, ImageFilter

from core import recognition_thresholds as rt
from core.skill_menu_numbers import _FeatureBank, _normalized
from core.student_scan_recognizer import Observation, skill_text_feature, skill_ui_feature


ASSET = "templates/generated/student_basic_skills/levels.png"
FILE_HASH = "d156ce88978ee314853f3375566463165ba4d02a1b6c9f86d1c90fa78e4b865f"
BYTE_COUNT = 88369
WINDOWS = ((1280, 720), (1920, 1080), (2560, 1440))
SLOTS = ("basic_Skill_1", "basic_Skill_2", "basic_Skill_3", "basic_EX_skill")
REGIONS = ((.6344,.5556,.6688,.5903), (.7164,.5556,.7508,.5903),
           (.7984,.5556,.8328,.5903), (.5500,.5556,.5844,.5903))


def _feature(crop, size, transform):
    with transform(crop, size) as image:
        return np.array(image, dtype=np.float64).ravel()


def _crop_size(roi, window):
    x, y, r, b = (round(v * n) for v, n in zip(roi, window * 2))
    return r - x, b - y


def _trim_ex(image):
    inset = max(1, round(image.height * 2 / 50))
    return image.crop((0, inset, image.width, image.height - inset))


class _Numerals:
    def __init__(self, tiles):
        pixel_rows = []
        for tile in tiles:
            with tile.convert("L") as gray:
                pixel_rows.append(np.array(gray))
        pixels = np.stack(pixel_rows)
        # Exclude MAX when locating the last numeral. Its sprite occupies a different area.
        changes = np.uint8(np.ptp(pixels[:-1], axis=0) > 0) * 255
        with Image.fromarray(changes) as mask, mask.filter(ImageFilter.MaxFilter(3)) as expanded:
            y, x = np.nonzero(np.asarray(expanded))
        self.x, self.y = x, y
        assert x.min() >= 2 and x.max()+2 < tiles[0].width and y.min() >= 2 and y.max()+2 < tiles[0].height
        mid_x, mid_y = (x.min()+x.max()+1)/2, (y.min()+y.max()+1)/2
        rows = pixels[:,y,x]
        self.rows = _normalized(rows)
        self.halves = [(part,_normalized(rows[:,part]),np.ptp(rows[:,part],axis=1)>0)
                       for part in (x<mid_x,x>=mid_x,y<mid_y,y>=mid_y)]

    def compare(self, gray):
        # All four sides have a verified 2px margin. Translate only the sampled positions.
        queries = np.stack([gray[self.y-dy,self.x-dx] for dy in range(-2,3) for dx in range(-2,3)])
        scores = np.einsum("ij,kj->ik",_normalized(queries),self.rows,optimize=False)
        pos = scores.argmax(axis=0)
        best = scores[pos,np.arange(len(pos))]
        return best, queries[pos]

    def half_support(self, query, digit):
        return min((float(np.dot(_normalized(query[part]),refs[digit]))
                    for part,refs,usable in self.halves if usable[digit]), default=0.)


class _SlotGroup:
    def __init__(self, sources, is_ex):
        by_size = {}
        self.numerals = {}
        for tiles in sources:
            self.numerals.setdefault(tiles[0].size, []).append(_Numerals(tiles))
            for index, tile in enumerate(tiles):
                crop = _trim_ex(tile) if is_ex else tile.copy()
                with crop:
                    by_size.setdefault(crop.size, []).append((index,_feature(crop,crop.size,skill_ui_feature),
                                                               _feature(crop,crop.size,skill_text_feature)))
        self.features = {size:(np.array([r[0] for r in rows]),_FeatureBank([r[1] for r in rows]),
                               _FeatureBank([r[2] for r in rows])) for size,rows in by_size.items()}
        self.limit = 5 if is_ex else 10
        self.is_ex = is_ex

    def read(self, image):
        whole = np.full(self.limit,-1.)
        with (_trim_ex(image) if self.is_ex else image.copy()) as crop:
            for size,(indices,ui,text) in self.features.items():
                scores = .15*ui.compare(_feature(crop,size,skill_ui_feature)) + .85*text.compare(_feature(crop,size,skill_text_feature))
                np.maximum.at(whole,indices,scores)
        runner, first = np.argsort(whole,kind="stable")[-2:]
        score = float(whole[first])
        gap = float(score-whole[runner])
        required = rt.value("student.skill.basic.score")
        margin = rt.value("student.skill.basic.margin")
        value = int(first)+1
        label = "max" if value==self.limit else str(value)
        accepted = score>=required and gap>=margin
        note = f"group={'ex' if self.is_ex else 'normal'};label={label};margin={gap:.6f}"
        if label!="max" and score>=required:
            best = np.full(self.limit,-np.inf)
            support = 0.
            with image.convert("L") as gray:
                pixels = np.asarray(gray)
                for numerals in self.numerals[image.size]:
                    ranks, queries = numerals.compare(pixels)
                    if ranks[first] > best[first]:
                        support = numerals.half_support(queries[first],first)
                    np.maximum(best,ranks,out=best)
            second, top = np.argsort(best,kind="stable")[-2:]
            accepted = top==first and best[top]>=required and best[top]-best[second]>=margin and support>=required
            if accepted: score = min(score,float(best[top]))
            note += ";number=confirmed" if accepted else ";number=uncertain"
        return Observation(value if accepted else None,min(1.,max(0.,score)),"ok" if accepted else "uncertain",
                           "basic_skill_combined",note)


class BasicSkillSheet:
    def __init__(self, sheet):
        self.groups = {}
        left = 0
        sources = {False:[],True:[]}
        try:
            for name,roi in zip(SLOTS,REGIONS):
                is_ex = name=="basic_EX_skill"
                for window in WINDOWS:
                    width,height = _crop_size(roi,window)
                    tiles = [sheet.crop((left,i*height,left+width,(i+1)*height)) for i in range(5 if is_ex else 10)]
                    sources[is_ex].append(tiles)
                    left += width
            for is_ex, slots in sources.items():
                self.groups[is_ex] = _SlotGroup(slots,is_ex)
        finally:
            for slots in sources.values():
                for tiles in slots:
                    for tile in tiles: tile.close()

    @classmethod
    def load(cls, catalog):
        try:
            with catalog.resolve(ASSET).open("rb") as stream:
                data = stream.read(BYTE_COUNT+1)
        except OSError:
            return None
        if len(data)!=BYTE_COUNT or sha256(data).hexdigest()!=FILE_HASH:
            return None
        regions = catalog.region("student")
        if any(tuple(regions.get(name,{}).get(k) for k in ("x1","y1","x2","y2")) != expected
               for name,expected in zip(SLOTS,REGIONS)):
            return None
        with Image.open(BytesIO(data)) as sheet:
            return cls(sheet)

    def supports(self, size, is_ex):
        return size in self.groups[is_ex].numerals

    def read(self, image, is_ex):
        return self.groups[is_ex].read(image)
