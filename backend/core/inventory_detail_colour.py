"""Verify a held detail icon using both interior colours and the parts that distinguish its nearest rivals."""
from collections import defaultdict
import numpy as np
from PIL import Image

from core.inventory_detail_roster import BASE, reviewed_icons
from core.student_scan_recognizer import ratio_crop

MODEL = "linear-alpha_over-order21"
VIEWS = ((.12,.14,.88,.86), (.24,.22,.76,.78))


def colour_only_family(identity):
    # Tier variants in these two families encode their rarity in the object colour.
    return identity.startswith(("Item_Icon_Material_ExSkill_", "Equipment_Icon_WeaponExpGrowth"))


def _vector(image, view):
    rect=tuple(round(v*extent) for v,extent in zip(view,image.size*2))
    with image.crop(rect) as crop, crop.resize((32,32),Image.Resampling.LANCZOS) as small:
        pixels=np.asarray(small,dtype=np.float64)
        if not np.any(np.ptp(pixels,axis=(0,1))):
            return np.zeros(pixels.size)
        centered=pixels.reshape(-1).copy()
    centered-=centered.mean()
    return centered/np.linalg.norm(centered)


def _pixels(image):
    with image.resize((32,32),Image.Resampling.BILINEAR) as small:
        return np.asarray(small,dtype=np.float32).copy()


def _view_scores(rgb, matrix):
    query = np.stack([_vector(rgb, view) for view in VIEWS])
    return np.einsum("ivp,vp->vi", matrix, query, optimize=False)


def _local_agreement(query, reference, alternative):
    """At least half a 4x4 block must separate the items; every such block must favour the winner."""
    difference=alternative-reference
    distinct=np.max(np.abs(difference),axis=2)>=16
    projection=np.sum((query-reference)*difference,axis=2)
    energy=np.sum(difference*difference,axis=2)
    favours=(2*projection < energy) & distinct
    count=distinct.reshape(8,4,8,4).sum(axis=(1,3))
    votes=favours.reshape(8,4,8,4).sum(axis=(1,3))
    informative=count>=8
    return (bool(informative.any()),bool(np.all(2*votes[informative]>count[informative])),
            bool(np.any(votes[informative]==0)))


class DetailColourBank:
    def __init__(self, catalog, profiles, image_for, source):
        self.regions={}
        self.entries={}
        groups=defaultdict(list)
        self.groups={}
        assets=catalog.assets("inventory","inventory-detail-icon")
        expected = catalog.region_for_purpose("inventory", "inventory-detail-regions").get("detail_icon_roster", BASE)
        if not reviewed_icons(assets, expected):
            return
        for asset in assets:
            profile,identity=asset.identity.split(":",1)
            spec=profiles[profile]
            if spec["source"]!=source:
                continue
            image=image_for(asset.path)
            if image is None or identity in self.entries:
                return
            region=tuple(spec["icon"][k] for k in ("x1","y1","x2","y2"))
            self.regions[region]=spec["icon"]
            self.entries[identity]=(region,_pixels(image))
            groups[region].append((identity,[_vector(image,view) for view in VIEWS]))
        self.groups={region:([r[0] for r in rows],np.stack([r[1] for r in rows])) for region,rows in groups.items()}

    def contradicts(self, frame, first, second):
        if not self.groups or first not in self.entries or second not in self.entries:
            return False
        region,reference=self.entries[first]
        other_region,alternative=self.entries[second]
        if other_region!=region:
            return False
        with ratio_crop(frame,self.regions[region]) as crop, crop.convert("RGB") as rgb:
            return _local_agreement(_pixels(rgb),reference,alternative)[2]

    def supports_bd_title(self, frame, winner, names):
        """Veto an already qualified BD if its title and either colour view disagree."""
        if not self.groups or winner not in self.entries:
            return False
        if any(score >= names[winner] for item, score in names.items() if item != winner):
            return False
        region, _ = self.entries[winner]
        ids, matrix = self.groups[region]
        index = ids.index(winner)
        with ratio_crop(frame, self.regions[region]) as crop, crop.convert("RGB") as rgb:
            scores = _view_scores(rgb, matrix)
        # Both the wider icon and its centre must uniquely prefer the same disc.
        return len(ids) > 1 and bool(np.all(np.sum(scores >= scores[:, index, None], axis=1) == 1))

    def confirm(self, frame, winner, visual, names, threshold, margin):
        if not self.groups or winner not in self.entries or visual.get(winner,0)<threshold:
            return None
        if any(names.values()):
            ranked=sorted(names,key=names.get,reverse=True)
            if (len(ranked)<2 or ranked[0]!=winner or names[winner]<.88
                    or names[winner]-names[ranked[1]]<.015):
                return None
        elif not colour_only_family(winner):
            return None
        scores=[{} for _ in VIEWS]
        wanted_region,reference=self.entries[winner]
        for region,(ids,matrix) in self.groups.items():
            with ratio_crop(frame,self.regions[region]) as crop, crop.convert("RGB") as rgb:
                values=_view_scores(rgb,matrix)
                if region==wanted_region:
                    pixels=_pixels(rgb)
                for bank,row in zip(scores,values):
                    bank.update(zip(ids,row.tolist()))
        rivals=set(sorted(visual,key=visual.get,reverse=True)[:8])
        scores_seen=[visual[winner]]
        margins_seen=[]
        for bank in scores:
            order=sorted(bank,key=bank.get,reverse=True)
            if len(order)<2 or order[0]!=winner:
                return None
            best=bank[winner]
            gap=best-bank[order[1]]
            if best<threshold or gap<margin:
                return None
            scores_seen.append(best)
            margins_seen.append(gap)
            rivals.update(order[:8])
        checked=False
        for rival in rivals-{winner}:
            region,alternative=self.entries[rival]
            if region!=wanted_region:
                continue
            informative,agree,_=_local_agreement(pixels,reference,alternative)
            if not agree:
                return None
            checked|=informative
        return (min(scores_seen),min(margins_seen)) if checked else None
