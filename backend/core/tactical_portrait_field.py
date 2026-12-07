"""Recognize a visible tactical card from the registered character portrait artwork."""
from hashlib import sha256
from io import BytesIO
from threading import RLock

import numpy as np
from PIL import Image

from core.scanner_matching import Match, TemplateMatcher
from core.scanner_session import ScannerError
from core.tactical_portrait_alignment import aligned_comparison, half_scores, mean_rgb_error, pairwise_evidence


SOURCE = "public:tactical-character-portrait-v1"
PURPOSE = "tactical-student-template"
HEIGHT = 118
WIDTH = 135
TILE_HEIGHT = 109
BILINEAR = Image.Resampling.BILINEAR
Y, X = np.mgrid[:HEIGHT, :150]
UNKNOWN = Match("", 0.0, 0.0, "unreadable_portrait")


def build_portrait_matcher(catalog, gate=(0.88, 0.08)):
    entries = catalog.assets("tactical_lobby", PURPOSE)
    tagged = [entry for entry in entries if getattr(entry, "source_path", None) == SOURCE]
    if not tagged:
        return TemplateMatcher(catalog, "tactical_lobby", PURPOSE)
    if len(tagged) != len(entries) or any(not entry.identity for entry in tagged):
        raise ScannerError("asset_manifest_invalid", "inconsistent public portrait registration")
    return PublicPortraitField(catalog, tagged, gate)


def load_tile(catalog, entry):
    try:
        data = catalog.resolve(entry.path).read_bytes()
        if sha256(data).hexdigest() != entry.sha256:
            raise ValueError("changed portrait")
        with Image.open(BytesIO(data)) as source:
            if source.format != "PNG" or source.size != (252,204):
                raise ValueError("unexpected public portrait geometry")
            face = source.convert("RGBA").resize((WIDTH,TILE_HEIGHT), BILINEAR)
            base = Image.new("RGB", face.size, (220,230,232))
            base.paste(face, mask=face.getchannel("A"))
            return np.asarray(base)
    except (OSError, ValueError) as exc:
        raise ScannerError("template_missing", "public character portrait failed verification") from exc


def card_positions(work):
    vertical = np.abs(np.diff(work, axis=0))
    bottom = 102 + int(vertical[102:116,35:75].mean(axis=(1,2)).argmax())
    # Both halves must show the same horizontal bottom edge; a covered half cannot vote.
    for left,right in ((31,50),(75,94)):
        if vertical[bottom-1:bottom+2,left:right].mean(axis=(1,2)).max() < 12:
            return None
    y = bottom - 108
    sides = np.abs(np.diff(work,axis=1)).mean(axis=2)
    heights = np.arange(24,77)

    def edge_strength(intercept):
        xx = np.rint(intercept-.1763*(heights-y)).astype(int)
        valid = (xx>=0) & (xx<sides.shape[1])
        if valid.sum() < len(heights)/2:
            return 0.0
        return sides[heights[valid],xx[valid]].mean()

    offsets = np.arange(-20,4)
    strengths = np.array([(edge_strength(x+19),edge_strength(x+134)) for x in offsets])
    evidence = strengths.max(axis=1) + .45*strengths.min(axis=1)
    best = int(evidence.argmax())
    if evidence[best] < 12:
        return None
    # The outer and inner edges of a thick rim may occupy neighbouring pixels.
    # Use only the local peak and its neighbours to estimate the rim centre.
    near = slice(max(0, best-4), best+5)
    weights = np.maximum(0, evidence[near] - .35*evidence[best])
    center = round(float(np.average(offsets[near], weights=weights)))
    return (int(offsets[best]), y), (center, y+1)


def score_regions(tiles, work, origin, radius):
    x,y = origin
    cols,rows = X[:,:work.shape[1]],Y[:,:work.shape[1]]
    u,v = cols-x,rows-y
    center = (cols>=31)&(cols<96)&(rows>=32)&(rows<81)
    interior = ((v>=6)&(v<=94)&(u+.1763*v>=22)&(u+.1763*v<=131)
                &~((v<25)&(u<74))&~((v>76)&((u<34)|(u>83))))
    variation = sum(np.abs(np.roll(work,2,axis=i)-np.roll(work,-2,axis=i)).mean(axis=2) for i in (0,1))
    texture = interior & (variation>=np.median(variation[interior]))
    lattice = (cols%2==0)&(rows%2==0)
    scores = []
    for region in (center,interior,texture):
        cy,cx = np.where(region & lattice)
        target = work[cy,cx]
        best = np.zeros(len(tiles))
        for dx in range(-radius,radius+1):
            for dy in range(-radius,radius+1):
                score = 1-mean_rgb_error(tiles, cy-y-dy, cx-x-dx, target)/255
                best = np.maximum(best,score)
        scores.append(best)
    return scores


def exterior_origin(work, y):
    """Trace the right outer boundary from the exposed background into the card."""
    rows = np.arange(30, 75)
    # A clipped border has no exterior reference at that height.
    band = work[rows, -32:].astype(np.int16)
    background = band[:, -2:].mean(axis=1)
    distance = np.abs(band-background[:,None]).mean(axis=2)
    outside = distance < 10
    inside = distance >= 24
    crossings = inside[:, :-3] & inside[:, 1:-2] & outside[:, 3:]
    seen = crossings.any(axis=1)
    rightmost = crossings.shape[1]-1-np.argmax(crossings[:, ::-1],axis=1)
    # The outer slanted edge passes through (137, 0) in the reference drawing.
    intercepts = work.shape[1]-32+rightmost+2+.1763*(rows-y)-137
    if seen.sum() < 30:
        return None
    x = round(float(np.median(intercepts[seen])))
    coherent = seen & (np.abs(intercepts-x)<=2)
    if not -20<=x<=3 or any(part.sum()<9 for part in np.split(coherent,3)):
        return None
    return x,y


def left_exterior_x(work, top):
    """Trace the left edge from its own clear corner before the card leaves the crop."""
    heights = np.arange(5, 44) + top
    if heights[0] < 0 or heights[-1] >= len(work):
        return None
    corner = max(0, top)
    background = np.median(work[corner:corner+3, :2], axis=(0, 1))
    distance = np.abs(work[heights, :27] - background).mean(axis=2)
    exterior = np.logical_and.accumulate(distance < 10, axis=1)
    interior = distance >= 24
    crossing = exterior[:, :-4] & interior[:, 3:-1] & interior[:, 4:]
    seen = crossing.any(axis=1)
    if seen.sum() < 12:
        return None
    intercepts = crossing.argmax(axis=1) + 2 - 20 + .1763 * (heights-top)
    x = round(float(np.median(intercepts[seen])))
    coherent = seen & (np.abs(intercepts-x) <= 2)
    # In rightmost slots the bottom third of this slanted side can be clipped.
    upper, middle, _ = np.array_split(coherent, 3)
    if not -20 <= x <= 3 or coherent.sum() < 12 or min(upper.sum(), middle.sum()) < 4:
        return None
    return x


class PublicPortraitField:
    def __init__(self, catalog, entries, gate=(0.88, 0.08)):
        self.catalog = catalog
        self.entries = entries
        self.gate = gate
        self.identities, self.group = np.unique([e.identity for e in entries], return_inverse=True)
        if len(self.identities)<2:
            raise ScannerError("asset_manifest_invalid","public portrait bank needs competing identities")
        self.tiles = None
        self.scaled_height = None
        self.scaled_tiles = None
        self.lock = RLock()

    def bank(self, height):
        with self.lock:
            if self.tiles is None:
                # Keep the (portrait, y, x, RGB) interface but place competitors
                # adjacent in memory for repeated comparisons at common pixels.
                self.tiles = np.stack([load_tile(self.catalog,e) for e in self.entries], axis=-1).transpose(3,0,1,2)
            if height>=100:
                return self.tiles
            if self.scaled_height!=height:
                size = (round(WIDTH*height/HEIGHT),round(TILE_HEIGHT*height/HEIGHT))
                def sample(tile):
                    img = Image.fromarray(tile)
                    return np.asarray(img.resize(size,Image.Resampling.LANCZOS).resize(img.size,BILINEAR))
                self.scaled_tiles = np.stack([sample(tile) for tile in self.tiles], axis=-1).transpose(3,0,1,2)
                self.scaled_height = height
            return self.scaled_tiles

    def match(self, crop):
        h = crop.height
        if h not in (58,59,60,88,89,117,118,119):
            return UNKNOWN
        width = round(crop.width*HEIGHT/h)
        if not 121<=width<=133:
            return UNKNOWN
        work = np.asarray(crop.convert("RGB").resize((width,HEIGHT),BILINEAR),dtype=np.int16)
        return self._match(work,h)

    def match_region(self, frame, region):
        # The game scales the entire lobby. Rounding the two edges separately can
        # give a 60-pixel crop for a card whose intended height is 59 pixels.
        # Sample from the original frame at the same phase as the reference card.
        w,h = frame.size
        if (w,h) not in ((1276,718),(1280,720),(1920,1080),(2560,1440)):
            return UNKNOWN
        left,top,right,bottom = (round(region[k]*n) for k,n in (
            ("x1",2560),("y1",1440),("x2",2560),("y2",1440)))
        if bottom-top!=HEIGHT or not 121<=right-left<=133 or min(left,top)<0 or right>2560 or bottom>1440:
            return UNKNOWN
        sx,sy=w/2560,h/1440
        size=(right-left,bottom-top)
        with frame.transform(size,Image.Transform.AFFINE,(sx,0,left*sx,0,sy,top*sy),BILINEAR) as card:
            work=np.asarray(card.convert("RGB"),dtype=np.int16)
        return self._match(work,round(HEIGHT*sy),check_exterior=frame.size == (1280,720))

    def _match(self, work, h, *, check_exterior=False):
        positions = card_positions(work)
        if positions is None:
            return UNKNOWN
        initial = self._match_positions(work,h,positions)
        if not check_exterior or self._confirmed(initial):
            return initial
        edge = exterior_origin(work, positions[0][1])
        if edge is None or abs(edge[0]-positions[1][0])<=3:
            return initial
        retry = self._match_positions(work,h,(edge,(edge[0],edge[1]+1)))
        if not self._confirmed(retry):
            return initial
        if not initial.identity or retry.identity == initial.identity:
            return retry
        # Discard a conflicting location only when both sides of the card exclude it.
        rx, y = edge
        lx = left_exterior_x(work, y)
        if lx is None or abs(lx-rx) > 4:
            return initial
        low, high = sorted((lx, rx))
        prior = [x for x, _ in positions]
        if not (max(prior) < low-2 or min(prior) > high+2):
            return initial
        score, margin = retry.score, retry.margin
        for x in (lx, round((lx+rx)/2)):
            agreed = self._match_positions(work,h,((x,y),(x,y+1)))
            if agreed.identity != retry.identity or not self._confirmed(agreed):
                return initial
            score = min(score, agreed.score)
            margin = min(margin, agreed.margin)
        return Match(retry.identity, score, margin, retry.source)

    def _match_positions(self, work, h, positions):
        # The border localization is accurate to a captured pixel. Resampling a
        # smaller card places that uncertainty across up to two reference pixels.
        radius = 2 if h<100 else 1
        bank = self.bank(h)
        match = self._rank(score_regions(bank, work, positions[0], radius))
        if not match.identity:
            return UNKNOWN
        if not self._confirmed(match):
            secondary = self._rank(score_regions(bank, work, positions[1], radius))
            if secondary.identity == match.identity and self._confirmed(secondary):
                match = secondary
            else:
                aligned = self._aligned_match(bank, work, positions[1], match.identity)
                if aligned.identity != match.identity or not self._confirmed(aligned):
                    return match
                match = aligned
        for scores in half_scores(bank, work, positions[1]):
            winner, _, margin = self._leaders(scores)
            if self.identities[winner] != match.identity or margin <= 0:
                return UNKNOWN
        return match

    def _aligned_match(self, bank, work, origin, identity):
        scores, art, observed = aligned_comparison(bank, work, origin)
        aligned = self._rank(scores)
        if aligned.identity != identity or aligned.score < self.gate[0] or self._confirmed(aligned):
            return aligned
        leader = int(np.argmax(scores[-1]))
        if self.identities[self.group[leader]] != identity:
            return aligned
        score, margin = pairwise_evidence(art, observed, leader, self.group)
        return Match(identity, min(aligned.score, score), margin, "public_portrait")

    def _confirmed(self, match):
        return match.score >= self.gate[0] and match.margin >= self.gate[1]

    def _leaders(self, scores):
        # Two forms of the same student are not competitors in the tactical DTO.
        per_student = np.zeros(len(self.identities))
        np.maximum.at(per_student,self.group,scores)
        first,second = np.argsort(per_student,kind="stable")[-2:][::-1]
        return first,per_student[first],per_student[first]-per_student[second]

    def _rank(self, regions):
        rankings = [self._leaders(scores) for scores in regions]
        if len({r[0] for r in rankings})!=1:
            return UNKNOWN
        return Match(str(self.identities[rankings[0][0]]),float(min(r[1] for r in rankings)),
                     float(rankings[2][2]),"public_portrait")
