"""Compare basic potential badges against a shared, rendered set of 25 labels."""
from collections import OrderedDict
from core import recognition_thresholds as rt
import numpy as np
from PIL import Image


GENERATED_SOURCE = "generated:jp-potential-basic-v2/"


def projection(image):
    with image.convert("RGB") as rgb:
        pixels = np.asarray(rgb, dtype=np.int16)
    red, green, blue = pixels.transpose(2, 0, 1)
    body_color = (blue - red > 25) & (blue - green > 5) & (blue >= 70) & (blue <= 190) & (red < 150)
    if not body_color.any():
        return None
    colors, counts = np.unique(pixels[body_color], axis=0, return_counts=True)
    fill = colors[counts.argmax()]
    ys, xs = np.where(np.max(np.abs(pixels - fill), axis=2) <= 8)
    if not len(xs) or np.ptp(ys) < 7:
        return None
    region = np.s_[ys.min():ys.max()+1, xs.min():xs.max()+1]
    body = body_color[region]
    inside = np.logical_or.accumulate(body, 1) & np.logical_or.accumulate(body[:, ::-1], 1)[:, ::-1]
    inside &= np.logical_or.accumulate(body, 0) & np.logical_or.accumulate(body[::-1], 0)[::-1]
    red, green, blue = pixels[region].transpose(2, 0, 1)
    yellow = (red - blue > 70) & (green - blue > 60)
    maximum = np.count_nonzero(inside & yellow & (red > 180)) > 4
    if maximum:
        # Measure the mix along the actual blue-to-yellow segment. Blended
        # edge pixels belonging to a stroke often fail a hard yellow test.
        target = np.array([255, 252, 0]) - fill
        delta = pixels[region] - fill
        alpha = np.clip((delta.astype(np.float32) @ target) / float(target.astype(float) @ target), 0, 1)
        # Orthogonal color differences do not add to stroke coverage.
        ink = alpha * inside
    else:
        ink = np.clip((red-fill[0]) / (255.-fill[0]), 0, 1) * inside * ~yellow
    height, width = ink.shape
    nearest = min((22,33,44), key=lambda h: abs(h-height))
    pitch = nearest if abs(nearest-height) <= 1 else height
    measured_width = round(44 * width / pitch)
    if not 5 <= measured_width <= 140:
        return None
    board = min((68,84), key=lambda expected: abs(expected-measured_width))
    pitch = 44 * width / board
    scaled_width = round(44 * width / pitch)
    scaled_height = round(44 * height / pitch)
    if not 5 <= scaled_width <= 140:
        return None
    offset = (44-scaled_height)//2
    top = max(0, offset)
    bottom = min(44, offset+scaled_height)
    canvas = np.zeros((44,146), dtype=np.float32)
    with Image.fromarray(np.uint8(ink*255)) as mask, mask.resize((scaled_width,scaled_height),Image.Resampling.BILINEAR) as scaled:
        canvas[top:bottom,3:3+scaled_width] = np.asarray(scaled)[top-offset:bottom-offset]/255.
    return canvas, bool(maximum), measured_width, height

def smooth(mask):
    for _ in range(2):
        for axis in (0,1):
            mask = (np.roll(mask,1,axis) + 2*mask + np.roll(mask,-1,axis)) * .25
    return mask


def similarity(left, right):
    axes = (-2,-1)
    dot = (left * right).sum(axis=axes)
    norms = np.sqrt((left*left).sum(axis=axes) * (right*right).sum(axis=axes))
    cosine = np.divide(dot,norms,out=np.zeros_like(dot),where=norms>0)
    overlap = np.minimum(left,right).sum(axis=axes)
    union = np.maximum(left,right).sum(axis=axes)
    iou = np.divide(overlap,union,out=np.zeros_like(dot),where=union>0)
    return .55*iou + .45*cosine


class PotentialBasicBadges:
    def __init__(self, templates):
        self.templates = templates
        self.banks = OrderedDict()

    def read(self, crop):
        query = projection(crop) if crop is not None else None
        if query is None:
            return None,0.,0.
        # Sample the font at the height actually available in the screenshot.
        # Keep two recent heights for adjacent rows with different pixel phase.
        height = min(44,max(12,query[3]))
        if height not in self.banks:
            patterns = {}
            for number, row in self.templates.items():
                if row is None:
                    raise ValueError("Missing generated basic badge features")
                mask, maximum, width, _ = row
                if height < 44:
                    with Image.fromarray(mask) as source, source.resize(
                        (round(source.width*height/44),height),Image.Resampling.LANCZOS
                    ) as small, small.resize(source.size,Image.Resampling.BILINEAR) as sampled:
                        mask = np.asarray(sampled).copy()
                patterns[number] = (mask,maximum,width)
            self.banks[height] = _BadgePatterns(patterns)
            if len(self.banks)>2:
                self.banks.popitem(last=False)
        self.banks.move_to_end(height)
        return self.banks[height].read(query[:3])


class _BadgePatterns:
    def __init__(self, templates):
        if set(templates) != set(range(1,26)):
            raise ValueError("Incomplete generated basic potential badge set")
        rows = [templates[i] for i in range(1,26)]
        if any(row is None or row[1] != (i == 25) for i,row in enumerate(rows,1)):
            raise ValueError("Invalid rendered potential badge")
        self.widths = np.array([row[2] for row in rows])
        self.masks = np.stack([smooth(row[0]) for row in rows])
        changes = np.ptp(self.masks[:9],axis=0)
        columns = np.flatnonzero((changes>.5).sum(axis=0)>2)
        if not len(columns) or not 25 < columns[0] < 62:
            raise ValueError("Generated level prefix could not be located")
        self.split = int(columns[0])
        moments = np.array([self.prefix_moments(mask) for mask in self.masks])
        self.anchors = (np.median(moments[:24],axis=0), moments[24])
        changes = np.ptp(self.masks[9:19],axis=0)
        unit_columns = np.flatnonzero((changes>.5).sum(axis=0)>2)
        if not len(unit_columns) or not self.split+8 < unit_columns[0] < 90:
            raise ValueError("Generated units position could not be located")
        self.units = int(unit_columns[0])
        first_templates = self.masks[:9,:,self.split:self.units]
        length = self.units-self.split
        # No level starts with a zero. Its shape is still available in Lv.10.
        zero = self.masks[9,:,self.units:self.units+length]
        self.first_digits = np.concatenate((zero[None],first_templates))

    def prefix_moments(self, mask):
        prefix = mask[:,:self.split]
        coords = np.indices(prefix.shape)
        mass = max(1.,prefix.sum())
        center = np.array([(prefix*v).sum()/mass for v in coords])
        spread = np.sqrt([(prefix*(v-c)**2).sum()/mass for v,c in zip(coords,center)])
        return center,spread

    def register(self, mask, maximum):
        reference, spread = self.anchors[int(maximum)]
        center, measured = self.prefix_moments(mask)
        sy,sx = np.clip(measured/spread,.91,1.09)
        delta = np.clip(center-reference,-3,3)
        cy,cx = reference + delta - reference*[sy,sx]
        with Image.fromarray(mask) as source, source.transform(
            source.size, Image.Transform.AFFINE, (sx,0,cx,0,sy,cy), resample=Image.Resampling.BILINEAR
        ) as aligned:
            return np.asarray(aligned).copy()

    def read(self, query):
        mask,maximum,width = query
        sample = self.register(smooth(mask),maximum)
        views = [np.roll(sample,(dy,dx),(0,1)) for dy in (-1,0,1) for dx in (-1,0,1)]
        scores = np.array([(
            similarity(view[:,:self.split],self.masks[:,:,:self.split]),
            similarity(view[:,self.split:],self.masks[:,:,self.split:]),
            similarity(view,self.masks)
        ) for view in views])
        _,digits,whole = scores.max(axis=0)
        top = int(np.argmax(digits))
        margin = float(digits[top] - np.partition(digits,-2)[-2])
        joint = scores[:,:,top].min(axis=1)
        best = int(np.argmax(joint))
        confidence = float(joint[best])
        min_gap = rt.value("student.potential.basic.margin")
        if (confidence < rt.value("student.potential.basic.score") or margin < min_gap
                or maximum != (top == 24) or np.argmax(whole) != top):
            return None,confidence,margin
        # A missing second digit must not become a confident one-digit read.
        widths = (self.widths[:9],self.widths[9:24])
        group = int(top >= 9)
        if top != 24 and min(abs(widths[group]-width)) >= min(abs(widths[1-group]-width)):
            return None,confidence,margin
        rivals = np.delete(self.masks,top,axis=0)
        differences = np.abs(rivals-self.masks[top])
        measured = views[best] * differences
        wins = similarity(measured,self.masks[top]*differences)
        alternatives = similarity(measured,rivals*differences)
        margin = min(margin,float((wins-alternatives).min()))
        if top >= 9:
            # Whole labels stop at 25. An out-of-range 26 must still compete
            # with the glyph 6 at the units position before accepting 20.
            units = np.s_[:,self.units:]
            unit_fit = similarity(views[best][units], self.masks[9:,:,self.units:])
            by_digit = np.array([max(unit_fit[i::10]) for i in range(10)])
            expected = (top+1)%10
            margin = min(margin,float(by_digit[expected]-np.delete(by_digit,expected).max()))
            leading = (top+1)//10
            first = views[best][:,self.split:self.units]
            leading_scores = similarity(first,self.first_digits)
            # The regular and MAX banks may sample the same digit at a
            # slightly different phase. Include the actual double-digit forms.
            for digit,bank in ((1,self.masks[9:19]),(2,self.masks[19:])):
                leading_scores[digit] = max(leading_scores[digit],
                    similarity(first,bank[:,:,self.split:self.units]).max())
            margin = min(margin,float(leading_scores[leading]-np.delete(leading_scores,leading).max()))
        return (top+1 if margin >= min_gap else None),confidence,margin

