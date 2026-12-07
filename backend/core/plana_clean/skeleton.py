"""Bounded reader for the observed NP0035 4.2.33 export profile."""
from dataclasses import dataclass
from math import isfinite
from struct import unpack


class FormatError(ValueError):
    pass


class Reader:
    def __init__(self, raw):
        if not isinstance(raw, bytes) or not 0 < len(raw) <= 8_000_000:
            raise FormatError("skeleton size or input type")
        self.raw = raw
        self.pos = 0

    def require(self, condition, field):
        if not condition:
            raise FormatError(f"{field} at byte {self.pos}")

    def take(self, size):
        end = self.pos + size
        self.require(size >= 0 and end <= len(self.raw), "truncated field")
        result = self.raw[self.pos:end]
        self.pos = end
        return result

    def byte(self):
        return self.take(1)[0]

    def uint(self, maximum):
        value = 0
        for shift in range(0, 35, 7):
            digit = self.byte()
            value += (digit & 127) << shift
            if digit < 128:
                self.require((not shift or digit) and value <= maximum, "varint or index range")
                return value
        raise FormatError(f"oversize varint at byte {self.pos}")

    def string(self):
        size = self.uint(65536)
        try:
            return self.take(max(0, size - 1)).decode("utf-8")
        except UnicodeError as error:
            raise FormatError(f"invalid UTF-8 at byte {self.pos}") from error

    def floats(self, count):
        values = unpack(f">{count}f", self.take(4 * count))
        self.require(all(map(isfinite, values)), "nonfinite float")
        return values

    def zero(self, field):
        self.require(self.byte() == 0, "unsupported " + field)

    def rgba(self):
        return tuple(x / 255 for x in self.take(4))


@dataclass(frozen=True)
class Bone:
    name: str
    parent: int | None
    setup: tuple
    inherit: int


@dataclass(frozen=True)
class Constraint:
    name: str
    order: int
    bone: int
    target: int
    mask: int
    offsets: tuple
    mixes: tuple


@dataclass(frozen=True)
class Track:
    group: str
    index: int
    kind: int
    times: tuple
    values: tuple
    curves: tuple


@dataclass
class Skeleton:
    bones: list
    slots: list
    constraints: list
    meshes: list
    animations: dict


def read_constraints(r, bone_count):
    result = []
    for kind in ("ik", "transform"):
        for _ in range(r.uint(1024)):
            name = r.string()
            order = r.uint(2047)
            r.require(r.uint(2) == 1, "unsupported multi-bone constraint")
            bone, target = (r.uint(bone_count - 1) for _ in range(2))
            mask = r.byte()
            if kind == "ik":
                r.require(mask == 0x2e, "unsupported IK options")
                offsets, mixes = (), ()
            else:
                r.require(mask & 7 == 0, "unsupported transform options")
                offsets = tuple(r.floats(1)[0] if mask & bit else 0 for bit in (8, 16, 32, 64, 128))
                r.require(r.byte() == 12, "unsupported transform mix mask")
                mixes = r.floats(2)
            result.append(Constraint(name, order, bone, target, mask, offsets, mixes))
    r.require(sorted(x.order for x in result) == list(range(len(result))), "constraint order")
    r.zero("path constraint")
    r.zero("additional constraint family")
    return sorted(result, key=lambda x: x.order)


def read_mesh(r, slot, names, bone_count):
    def name_ref():
        index = r.uint(len(names) - 1)
        r.require(index > 0, "empty mesh name")
        return names[index]

    name = name_ref()
    flags = r.byte()
    r.require((flags & ~(0x80 | 0x20 | 0x10)) == 2, "unsupported attachment flags")
    region = name_ref() if flags & 0x10 else name
    color = r.rgba() if flags & 0x20 else (1., 1., 1., 1.)
    hull, count = r.uint(65535), r.uint(65535)
    r.require(3 <= hull <= count, "mesh hull")
    weighted = bool(flags & 0x80)
    vertices = []
    for _ in range(count):
        if weighted:
            influences = [(r.uint(bone_count - 1), *r.floats(3)) for _ in range(r.uint(bone_count))]
            r.require(influences and all(v[3] >= 0 for v in influences)
                      and abs(sum(v[3] for v in influences) - 1) < .001, "mesh weights")
            vertices.append(influences)
        else:
            vertices.append(r.floats(2))
    uv = r.floats(count * 2)
    triangles = [r.uint(count - 1) for _ in range(3 * (2 * count - hull - 2))]
    for _ in range(r.uint(6 * count)):
        r.uint(2 * count - 1)
    r.floats(2)
    return dict(slot=slot, name=name, attachment=name, atlas_region=region, color=color,
                weighted=weighted, vertices=vertices, uv=uv, triangles=triangles)


def read_track(r, group, index, names):
    kind = r.byte()
    frame_count = r.uint(10000)
    r.require(frame_count > 0, "empty timeline")
    attachment = group == "slot" and kind == 0
    if group == "slot":
        r.require(kind in (0, 1), "unsupported slot timeline")
        channels = 4
    else:
        r.require(kind in (0, 1, 4, 7), "unsupported bone timeline")
        channels = 1 if kind == 0 else 2
    reserved = 0 if attachment else r.uint(frame_count * channels)
    times, values, curves = [], [], []
    used = 0
    for i in range(frame_count):
        time = r.floats(1)[0]
        r.require(time >= 0 and (not times or time >= times[-1]), "unordered keys")
        times.append(time)
        if attachment:
            values.append(names[r.uint(len(names) - 1)])
        elif group == "slot":
            values.append(r.rgba())
        else:
            values.append(r.floats(channels))
        if i and not attachment:
            curve = r.byte()
            r.require(curve <= 2, "unsupported curve")
            if curve == 2:
                curves.append(tuple(r.floats(4) for _ in range(channels)))
                used += channels
            else:
                curves.append(curve)
    r.require(used == reserved, "Bezier channel count")
    return Track(group, index, kind, tuple(times), tuple(values), tuple(curves))


def read_skeleton(raw):
    r = Reader(raw)
    r.take(8)
    r.require(r.string() == "4.2.33", "unsupported Spine version")
    r.floats(5)
    r.require(r.byte() == 1, "unsupported essential-only export")
    r.floats(1)
    r.string()
    r.string()
    names = [None] + [r.string() for _ in range(r.uint(16384))]
    bones = []
    for index in range(r.uint(4096)):
        name = r.string()
        parent = r.uint(index - 1) if index else None
        setup = r.floats(8)
        inherit = r.byte()
        r.require(inherit in (0, 2, 3), "unsupported inheritance")
        r.zero("skin-dependent bone")
        r.take(4)
        r.string()
        r.uint(1)
        bones.append(Bone(name, parent, setup, inherit))
    slots = []
    for i in range(r.uint(4096)):
        name, bone, color = r.string(), r.uint(len(bones) - 1), r.rgba()
        r.require(r.take(4) == bytes([255]) * 4, "unsupported dark tint")
        setup = names[r.uint(len(names) - 1)]
        blend = ("normal", "additive", "multiply", "screen")[r.uint(3)]
        r.uint(1)
        slots.append(dict(name=name, bone=bone, color=color, setup_attachment=setup, blend=blend, setup_order=i))
    constraints = read_constraints(r, len(bones))
    meshes = []
    for _ in range(r.uint(len(slots))):
        slot = r.uint(len(slots) - 1)
        for _ in range(r.uint(len(names))):
            mesh = read_mesh(r, slot, names, len(bones))
            meshes.append(dict(id=len(meshes), **mesh))
    r.zero("additional skins")
    r.zero("event definitions")
    animations = {}
    for _ in range(r.uint(256)):
        name = r.string()
        r.require(name and name not in animations, "duplicate or empty animation")
        total = r.uint(65535)
        tracks = []
        for group, size in (("slot", len(slots)), ("bone", len(bones))):
            for _ in range(r.uint(size)):
                index = r.uint(size - 1)
                for _ in range(r.uint(32)):
                    tracks.append(read_track(r, group, index, names))
        for field in ("IK", "transform", "path", "physics", "attachment/deform", "draw order", "event"):
            r.zero(field + " timelines")
        r.require(total == len(tracks), "timeline count")
        animations[name] = tracks
    r.require(r.pos == len(raw), "trailing skeleton bytes")
    return Skeleton(bones, slots, constraints, meshes, animations)
