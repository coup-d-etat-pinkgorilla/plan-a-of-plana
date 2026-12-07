"""Read one NP0035 atlas page and map original-image UVs to page UVs."""
from .skeleton import FormatError


def read_atlas(raw):
    if not isinstance(raw, bytes) or len(raw) > 1_000_000:
        raise FormatError("atlas size or input type")
    try:
        lines = raw.decode("utf-8").strip().splitlines()
    except UnicodeError as exc:
        raise FormatError("invalid atlas UTF-8") from exc
    if not lines or not lines[0].endswith(".png"):
        raise FormatError("atlas page name")
    page = {}
    regions = {}
    fields = page
    for line in lines[1:]:
        line = line.strip()
        if not line:
            raise FormatError("unsupported additional atlas page")
        if ":" not in line:
            if line in regions:
                raise FormatError("duplicate atlas region")
            regions[line] = fields = {}
            continue
        key, value = (part.strip() for part in line.split(":", 1))
        allowed = ("size", "filter") if fields is page else ("bounds", "rotate", "offsets")
        if key not in allowed or key in fields:
            raise FormatError("unsupported or duplicate atlas field: " + key)
        if key == "filter":
            if value.replace(" ", "") != "Linear,Linear":
                raise FormatError("unsupported atlas filter")
            fields[key] = value
        else:
            try:
                fields[key] = tuple(int(v) for v in value.split(","))
            except ValueError as exc:
                raise FormatError("invalid atlas integer: " + key) from exc
    size = page.get("size", ())
    if len(size) != 2 or min(size) <= 0 or max(size) > 16384 or not regions:
        raise FormatError("invalid atlas page dimensions or empty regions")
    for data in regions.values():
        bounds = data.get("bounds", ())
        angle = data.get("rotate", (0,))
        if len(bounds) != 4 or angle not in ((0,), (90,), (180,), (270,)):
            raise FormatError("unsupported atlas bounds or rotation")
        x, y, w, h = bounds
        dw, dh = (h, w) if angle[0] % 180 else (w, h)
        offsets = data.get("offsets", (0, 0, w, h))
        if (len(offsets) != 4 or min(x,y) < 0 or min(w,h) <= 0
                or x + dw > size[0] or y + dh > size[1]):
            raise FormatError("atlas region outside page")
        left, bottom, ow, oh = offsets
        if min(left, bottom) < 0 or left + w > ow or bottom + h > oh:
            raise FormatError("invalid atlas trim")
    return {"file": lines[0], "size": size}, regions


def geometry(skeleton, atlas):
    page, regions = read_atlas(atlas)
    pw, ph = page["size"]
    meshes = []
    for mesh in skeleton.meshes:
        region = regions.get(mesh["atlas_region"])
        if region is None:
            raise FormatError("atlas region missing for mesh")
        x, y, w, h = region["bounds"]
        left, bottom, ow, oh = region.get("offsets", (0,0,w,h))
        angle, = region.get("rotate", (0,))
        uv = []
        coordinates = iter(mesh["uv"])
        for u, v in zip(coordinates, coordinates):
            u, v = u*ow-left, v*oh-(oh-h-bottom)
            if angle == 90:
                u,v = v,w-u
            elif angle == 180:
                u,v = w-u,h-v
            elif angle == 270:
                u,v = h-v,u
            uv.extend(((x+u)/pw, (y+v)/ph))
        meshes.append(dict(mesh, uv=uv))
    return dict(atlas={"page": dict(page, file="texture.png")}, bones=[dict(name=b.name, parent=b.parent) for b in skeleton.bones],
                slots=skeleton.slots, meshes=meshes)
