"""Read multiple native renders of the same registered student attribute."""
from hashlib import sha256
from io import BytesIO

import numpy as np
from PIL import Image
from core.student_attribute_filter import AXES, VALUES
from core import recognition_thresholds as rt

# Absolute change in weighted score for any RGB query. The keys pin the
# decoded local class-label pixels. Other fields use pixel-identical renders.
CLASS_RGB_ERROR = {
    "49817343d7e3213830349f307e9f6944d2ca7f25faaeff8fd8fc22fb4a0462c4": 0.019083218,
    "77bdc38c6b48d22013cda293d7ecba7d8183b488544de1777b84bd0adb481e3d": 0.020750776,
    "a329c62a2fab848145b11e8545e4aa5b67be9cd67b280b4cc4c998750e63d887": 0.018762562,
    "a82b09dce5560220928024948f20aae625dcad84c4bab83051aa03bb22427fd6": 0.018239046,
    "b19d5f1b6af748660070669c05ed89f5e24378f4dbd436b543bfdde6f07d9669": 0.019343932,
    "c469d6c3a5a6886f6eef92fd8c894a635b7cb610af41a465c43dc4a48317d7aa": 0.020288482,
    "d22dd6c54d2fcefb949724882f3072a5908d49b1192bb7babd1bccf5bc1184e2": 0.019848459,
    "f8a1fa1fd4680731c9eae821c75d879abf63d2da9be75db92bfad081a68f48f1": 0.018251258
}

SOURCE = "generated:jp-student-attribute-renders-v1"
SIZES = (1280, 1600, 1920, 2560)
KEYS = sorted(f"{axis}:{value}" for axis in AXES for value in VALUES[axis])

def tile_size(region, width):
    height = width * 9 // 16
    return (round(region["x2"]*width) - round(region["x1"]*width),
            round(region["y2"]*height) - round(region["y1"]*height))

def planes(picture):
    with picture.convert("L") as grey:
        values=np.asarray(grey,dtype=np.float64)
    centered=values-values.mean()
    length=np.sqrt(np.sum(centered*centered))
    return np.asarray(picture,dtype=np.int16),centered,length

class AttributeRenderBank:
    def __init__(self, catalog, regions, primaries):
        self.renders={axis:[] for axis in AXES}
        self.class_errors = {}
        if sorted(primaries)!=KEYS:
            raise ValueError("incomplete student attribute bank")
        assets=catalog.assets("student","student-attribute-render-sheet")
        sheets={a.identity:a for a in assets}
        if len(assets)!=3 or set(sheets)!={str(w) for w in SIZES[:-1]}:
            raise ValueError("incomplete student attribute sheets")
        for width in SIZES:
            shapes={k:tile_size(regions["basic_attribute_"+k.split(":")[0]],width) for k in KEYS}
            sheet=None
            try:
                if width!=SIZES[-1]:
                    asset=sheets[str(width)]
                    raw=catalog.resolve(asset.path).read_bytes()
                    if (asset.source_path!=SOURCE or len(raw)!=asset.bytes or sha256(raw).hexdigest()!=asset.sha256):
                        raise ValueError("invalid student attribute sheet")
                    sheet=Image.open(BytesIO(raw))
                    if sheet.format!="PNG" or sheet.mode!="RGB" or sheet.size!=(max(w for w,h in shapes.values()),sum(h for w,h in shapes.values())):
                        raise ValueError("invalid student attribute sheet dimensions")
                by_axis={axis:{} for axis in AXES}
                y=0
                for key in KEYS:
                    w,h=shapes[key]
                    if sheet is None:
                        image=primaries[key]
                        if image.size!=(w,h):
                            raise ValueError("unexpected native attribute template size")
                        features=planes(image)
                    else:
                        with sheet.crop((0,y,w,y+h)) as tile:
                            features=planes(tile)
                    axis,value=key.split(":")
                    if axis == "combat_class":
                        digest = sha256(features[0].astype(np.uint8).tobytes()).hexdigest()
                        if digest in CLASS_RGB_ERROR:
                            self.class_errors[shapes[key],value] = CLASS_RGB_ERROR[digest]
                    by_axis[axis][value]=features
                    y+=h
                for axis,entries in by_axis.items():
                    self.renders[axis].append((shapes[axis+":"+next(iter(entries))],entries))
            finally:
                if sheet is not None:sheet.close()

    def rank(self, crop, axis):
        maxima={}
        winners=set()
        check_bounds = axis == "combat_class" and bool(self.class_errors)
        low_max, high_max = {}, {}
        proved = True
        with crop.convert("RGB") as color,crop.convert("L") as grey:
            for size,entries in self.renders[axis]:
                with color.resize(size,Image.Resampling.LANCZOS) as rgb,grey.resize(size,Image.Resampling.LANCZOS) as lum:
                    channels=np.asarray(rgb,dtype=np.int16)
                    pixels=np.asarray(lum,dtype=np.float64)
                centered=pixels-pixels.mean()
                length=np.sqrt(np.sum(centered*centered))
                scores={}
                for key,(reference,signal,norm) in entries.items():
                    corr=float(np.sum(centered*signal)/(length*norm)) if length and norm else 0.0
                    similarity=1-float(np.abs(channels-reference).mean())/255
                    scores[key]=.7*min(1,max(-1,corr))+.3*similarity
                    maxima[key]=max(maxima.get(key,-1),scores[key])
                winner = max(scores,key=scores.get)
                winners.add(winner)
                if check_bounds:
                    low, high = {}, {}
                    for value,score in scores.items():
                        error = self.class_errors.get((size,value),0.0)
                        low[value],high[value] = score-error,score+error
                        low_max[value] = max(low_max.get(value,-float("inf")),low[value])
                        high_max[value] = max(high_max.get(value,-float("inf")),high[value])
                    proved = proved and all(low[winner]>v for k,v in high.items() if k!=winner)
        ranked = sorted(maxima.items(),key=lambda t:t[1],reverse=True)
        if check_bounds and proved and len(winners)==1:
            best = ranked[0][0]
            proved = (low_max[best] >= rt.value("student.entry.screen.score")
                      and all(low_max[best]-v >= rt.value("student.entry.screen.margin")
                              for k,v in high_max.items() if k!=best))
        return ranked, len(winners)==1 and proved
