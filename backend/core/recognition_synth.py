"""C5e-6a: synthetic recognition templates from the locally extracted assets (D19, D24, D25).

Grid tiles and detail icons are composed once at the 1080p-equivalent UI scale and stored at one
normalized size (tiles 96x96, detail icons 128x128); a real crop is resized to the same size before M4
matching, so no per-resolution set is kept (D25, E8). Count glyphs depend on the window and are rendered
on demand. The generator is a pure function of its inputs: the same asset cache, rarity snapshot, spec
version and parameters give byte-identical images.

Geometry (spec ``ba-ui-template-spec-v1.json``, template-generation-spec section 3):
item tile = Card_Item_Bg_<rarity> 265x217 units + icon 253x200 units x 1.06 at (+3.5, +1.2) units;
the planner slot crop is the card's left+2 / top+2, 98x91 px at 720p.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import hashlib
from pathlib import Path
from typing import Any

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

SPEC_VERSION = "1.0.0"
# D16 gate (C5e-6f): synthetic grid tiles may decide an identity only for a profile/window pair that has
# live evidence.  Unknown sizes remain detail-only until their own gate is measured; detail icons and count
# glyph seeds are still available because they have an independent confirmation boundary.
SYNTH_GRID_ENABLED_WINDOWS: dict[str, frozenset[tuple[int, int]]] = {
    "tech_notes": frozenset({(1280, 720), (1920, 1080), (2560, 1440)}),
    "presents": frozenset({(1280, 720), (1920, 1080), (2560, 1440)}),
    # 1920x1080 is safe but not useful enough: only 8/104 live tiles met the confidence gate.
    "equipment": frozenset({(1280, 720), (2560, 1440)}),
    # R-90 ② (CM 12-03 16:45): the other four item lists, at the window their live first pages were read in
    # (XB 12-03, 1280x720; the cut at the measured columns, R-90 ①). Other sizes wait for their own reads.
    "tactical_bd": frozenset({(1280, 720)}),
    "ooparts": frozenset({(1280, 720)}),
    "activity_reports": frozenset({(1280, 720)}),
    "student_elephs": frozenset({(1280, 720)}),
}
GENERATOR_VERSION = 3  # 3: blueprint card background follows rarity, not pink C.
DESIGN = (2960, 1440)
RARITIES = ("N", "R", "SR", "SSR")
TILE_SIZE = (96, 96)
DETAIL_SIZE = (128, 128)
# Item tile (UINonEquipmentCard), design units.
CARD = (265, 217)
ICON = (253, 200)
ICON_SCALE, ICON_OFFSET = 1.06, (3.5, 1.2)
# Equipment tile (UIEquipmentCard): blueprint background at (0, -2), icon 257x203. Blueprint tiles show the
# *_Piece icon (D18). Fit on 79 live 1280 tiles (C5e-6a): scale 1.06, (+2, 0) units, alpha 1.0 (the prefab's
# .8-.867 alpha fits worse) -> 79/79 top-1, true M4 median .935. Stones and weapon growth use item cards.
EQUIPMENT_ICON = (257, 203)
EQUIPMENT_BG_OFFSET = (0.0, 2.0)  # NGUI y up: -2 units is 2 units lower on screen
EQUIPMENT_FIT = dict(scale=1.06, offset=(2.0, 0.0), alpha=1.0)
ITEM_CARD_EQUIPMENT = ("Exp", "WeaponExpGrowthZ", "WeaponExpGrowthC", "WeaponExpGrowthB", "WeaponExpGrowthA")


def card_background_key(row: dict[str, Any]) -> str:
    """Inventory cards use their catalog rarity, including blueprint cards."""
    return "Card_Item_Bg_" + str(row.get("rarity"))
# Item detail panel: big icon 551x435 units centred at (-717, 261) over the panel; planner ROI (ratios of the
# window). Fit on 101 live detail crops: prefab scale over a flat panel colour -> 101/101, true M4 median .995.
DETAIL_ICON = (551, 435)
DETAIL_CENTRE = (-717.0, 261.0)
# Equipment detail panel: 649x512 units at (-717, 141), same planner ROI (fit on 95 live detail frames: prefab
# scale -> 95/95 top-1, true M4 median .968; the 9 universal blueprints the templates cannot name match .95-.97).
EQUIPMENT_DETAIL_ICON = (649, 512)
EQUIPMENT_DETAIL_CENTRE = (-717.0, 141.0)
DETAIL_ROI = (0.203516, 0.238194, 0.310937, 0.440972)
DETAIL_BG = (181, 227, 244)
GUTTER = (204, 204, 204)
# Planner slot crop at 720p: card left+2 / top+2, 98x91 px (template-generation-spec 3.1).
SLOT_CROP_720 = (2, 2, 98, 91)
S_720 = 720 / 1665
S_NORMAL = 1080 / 1665  # 1080p-equivalent scale for the normalized set (D25)
# Count label (E5): Gyeonggi Bold, shear .10, stroke dilation .5 px at 720p, ink #2D4664.
GLYPHS = "x0123456789K"
GLYPH_INK = (45, 70, 99)
GLYPH_SHEAR = 0.10


class SynthUnavailable(Exception):
    """The synthetic tier cannot be built (missing or inconsistent inputs); callers disable it."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def synth_grid_enabled(profile: str, window: tuple[int, int]) -> bool:
    """Whether D16 live evidence allows synthetic grid identity at this exact client size."""
    return tuple(window) in SYNTH_GRID_ENABLED_WINDOWS.get(profile, ())


def ui_scale(width: int, height: int) -> float:
    """NGUI UIRoot Constrained scale: s = H / active height (16:9 and 4:3 alike)."""
    aspect = width / height
    active = round(DESIGN[0] / aspect) if aspect < DESIGN[0] / DESIGN[1] else DESIGN[1]
    return height / active


@dataclass
class SynthTemplateSet:
    profile: str
    tiles: dict[str, Image.Image] = field(default_factory=dict)
    details: dict[str, Image.Image] = field(default_factory=dict)
    glyphs: dict[int, dict[str, Image.Image]] = field(default_factory=dict)
    fingerprint: str = ""
    # R-90: catalog identities this client does not carry at all (client_absent); a scan needs no card for them.
    absent: frozenset[str] = frozenset()

    def close(self) -> None:
        for image in [*self.tiles.values(), *self.details.values(), *(g for size in self.glyphs.values() for g in size.values())]:
            image.close()


def _scaled(image: Image.Image, size: tuple[float, float]) -> Image.Image:
    return image.resize((max(1, round(size[0])), max(1, round(size[1]))), Image.Resampling.LANCZOS)


def compose_item_tile(icon: Image.Image, card_bg: Image.Image, s: float) -> Image.Image:
    """Card background + icon on the gutter colour, canvas = card box + 1 px margin (E4 synth_tile)."""
    card_w, card_h = CARD[0] * s, CARD[1] * s
    canvas = Image.new("RGBA", (round(card_w) + 2, round(card_h) + 2), GUTTER + (255,))
    with _scaled(card_bg.convert("RGBA"), (card_w, card_h)) as bg:
        canvas.alpha_composite(bg, (1, 1))
    icon_w, icon_h = ICON[0] * s * ICON_SCALE, ICON[1] * s * ICON_SCALE
    with _scaled(icon.convert("RGBA"), (icon_w, icon_h)) as scaled:
        x = round(1 + card_w / 2 - icon_w / 2 + ICON_OFFSET[0] * s)
        y = round(1 + card_h / 2 - icon_h / 2 + ICON_OFFSET[1] * s)
        canvas.alpha_composite(scaled, (x, y))
    return canvas.convert("RGB")


def compose_equipment_tile(icon: Image.Image, blueprint_bg: Image.Image, s: float, *, alpha: float = EQUIPMENT_FIT["alpha"],
                           scale: float = EQUIPMENT_FIT["scale"], offset: tuple[float, float] = EQUIPMENT_FIT["offset"]) -> Image.Image:
    """Blueprint background (2 units low) + equipment icon at partial alpha (spec 3.2)."""
    card_w, card_h = CARD[0] * s, CARD[1] * s
    canvas = Image.new("RGBA", (round(card_w) + 2, round(card_h) + 2), GUTTER + (255,))
    with _scaled(blueprint_bg.convert("RGBA"), (card_w, card_h)) as bg:
        canvas.alpha_composite(bg, (1, 1 + round(EQUIPMENT_BG_OFFSET[1] * s)))
    icon_w, icon_h = EQUIPMENT_ICON[0] * s * scale, EQUIPMENT_ICON[1] * s * scale
    with _scaled(icon.convert("RGBA"), (icon_w, icon_h)) as scaled:
        faded = scaled.copy()
        faded.putalpha(scaled.getchannel("A").point(lambda value: round(value * alpha)))
        x = round(1 + card_w / 2 - icon_w / 2 + offset[0] * s)
        y = round(1 + card_h / 2 - icon_h / 2 + offset[1] * s)
        canvas.alpha_composite(faded, (x, y))
        faded.close()
    return canvas.convert("RGB")


def slot_crop(tile: Image.Image, s: float) -> Image.Image:
    """The planner's slot window on a composed tile (crop_like_dataset), scaled from 720p."""
    k = s / S_720
    x, y, w, h = SLOT_CROP_720
    return tile.crop((1 + round(x * k), 1 + round(y * k), 1 + round((x + w) * k), 1 + round((y + h) * k)))


def compose_detail_icon(icon: Image.Image, window: tuple[int, int], *, equipment: bool = False) -> Image.Image:
    """The planner's detail ROI of the detail panel: the big icon over the panel colour (spec 3.3)."""
    width, height = window
    s = ui_scale(width, height)
    x1, y1 = round(DETAIL_ROI[0] * width), round(DETAIL_ROI[1] * height)
    x2, y2 = round(DETAIL_ROI[2] * width), round(DETAIL_ROI[3] * height)
    canvas = Image.new("RGBA", (x2 - x1, y2 - y1), DETAIL_BG + (255,))
    size, centre = (EQUIPMENT_DETAIL_ICON, EQUIPMENT_DETAIL_CENTRE) if equipment else (DETAIL_ICON, DETAIL_CENTRE)
    icon_w, icon_h = size[0] * s, size[1] * s
    centre_x, centre_y = width / 2 + centre[0] * s, height / 2 - centre[1] * s
    with _scaled(icon.convert("RGBA"), (icon_w, icon_h)) as scaled:
        canvas.alpha_composite(scaled, (round(centre_x - icon_w / 2) - x1, round(centre_y - icon_h / 2) - y1))
    return canvas.convert("RGB")


def normalize_detail(crop: Image.Image) -> Image.Image:
    return crop.convert("RGB").resize(DETAIL_SIZE, Image.Resampling.BILINEAR)


def normalize_tile(crop: Image.Image) -> Image.Image:
    """Real slot crops and synthetic tiles meet at one size (D25)."""
    return crop.convert("RGB").resize(TILE_SIZE, Image.Resampling.BILINEAR)


def eleph_sources(items, catalog, refs):
    """Join each Planner outfit to one SecretStone item by its reviewed character ID and Korean item name."""
    from collections import Counter, defaultdict
    by_id = defaultdict(list)
    for key, row in items.items():
        if row.get("category") == "SecretStone" and type(row.get("id")) is int:
            by_id[row["id"]].append(key)
    found = {}
    prefix = "Item_Icon_SecretStone_"
    for slot in catalog:
        if slot.profile_id != "student_elephs" or not slot.item_id or not slot.item_id.startswith(prefix):
            continue
        numbers = refs.get(slot.item_id[len(prefix):], ())
        possible = {key for number in numbers for key in by_id[number]}
        if len(possible) != 1:
            continue
        key = possible.pop()
        row = items[key]
        name = row.get("name_kr")
        if (isinstance(name, str) and name.replace(" ", "") == slot.display_name.replace(" ", "")
                and str(row.get("icon_path","")).rsplit("/",1)[-1] == key):
            found[slot.item_id] = key
    uses = Counter(found.values())
    return {identity:key for identity,key in found.items() if uses[key] == 1}


def profile_sources(profile, rarity):
    if profile != "student_elephs":
        return rarity.get("equipment" if profile == "equipment" else "items", {}), {}
    from core.client_character_refs import load_refs
    from core.inventory_catalog import CATALOG
    items = rarity.get("items", {})
    bindings = eleph_sources(items, CATALOG, load_refs())
    return {identity:items[key] for identity,key in bindings.items()}, bindings


def profile_universe(profile: str, rarity: dict[str, Any]) -> list[str]:
    """Candidate identities of a scan profile: its filter category in the snapshot (D23 (2)), so items newer
    than the planner catalog are included; blueprint *_Piece rows fold into their equipment identity."""
    from core.inventory_catalog import CATALOG
    catalog = {row.item_id for row in CATALOG if row.profile_id == profile}
    if profile == "student_elephs":
        return sorted(profile_sources(profile, rarity)[0])
    if profile == "equipment":
        table = rarity.get("equipment", {})
        # A tier blueprint folds into its equipment identity; universal blueprints have no other identity.
        universe = {identity for identity in table
                    if not identity.endswith("_Piece") or identity.removesuffix("_Piece") not in table}
    else:
        table = rarity.get("items", {})
        if profile == "presents":
            universe = {identity for identity, row in table.items() if row.get("category") == "Favor"}
        elif profile == "tech_notes":
            universe = {identity for identity in table if identity.startswith("Item_Icon_SkillBook_")}
        elif profile in NARROWED_ITEM_PREFIXES:
            # R-90 ②: the category's own icon names instead of the whole item table (KR 12-03: 1073 cards ->
            # BD 44, reports 4, ooparts 93; ooparts' ten outside the catalog are its random and selection boxes and
            # the used card).
            include, exclude = NARROWED_ITEM_PREFIXES[profile]
            universe = {identity for identity in table if identity.startswith(include) and not identity.startswith(exclude)}
        else:
            universe = set(table)
    # Catalog members outside the category (e.g. present selection boxes) stay candidates too.
    return sorted(universe | {identity for identity in catalog if identity in table})


# R-90 ②: (icon name prefixes kept, prefixes dropped) per item list whose filter shows one family of icons; the
# measured preparation (debug/mmc_r90_20261203/runs/prep90.json, wide_narrow) used exactly these.
NARROWED_ITEM_PREFIXES = {
    "tactical_bd": (("Item_Icon_Material_ExSkill_",), ()),
    "activity_reports": (("Item_Icon_ExpItem_",), ()),
    "ooparts": (("Item_Icon_Material_", "Item_Icon_WorkBook_"), ("Item_Icon_Material_ExSkill_",)),
}
# R-90 ②: at most one catalog identity in this many may be declared absent from a client; more means the item
# table itself is incomplete, and every unmatched identity stays a gap (the synthetic tier stays off).
CLIENT_ABSENT_SHARE = 20


def client_absent(profile: str, rarity: dict[str, Any]) -> frozenset[str]:
    """R-90 ②: catalog identities of an item profile that this client's item table does not carry at all.

    Its list can never show them, so a scan needs no synthetic card for them. An Eleph counts only when none of its
    reviewed character ids has a SecretStone row (a name or icon mismatch is a gap, not an absence); other item
    profiles count an identity with no row. KR 12-03: kisaki / nagusa / shun swimsuit have neither a row nor an icon.
    Equipment is never absent here. Too many absences return none (CLIENT_ABSENT_SHARE).
    """
    from core.inventory_catalog import CATALOG
    if profile == "equipment":
        return frozenset()
    catalog = sorted(row.item_id for row in CATALOG if row.profile_id == profile and row.item_id)
    items = rarity.get("items", {})
    if profile == "student_elephs":
        from core.client_character_refs import load_refs
        refs = load_refs()
        stones = {row.get("id") for row in items.values()
                  if row.get("category") == "SecretStone" and type(row.get("id")) is int}
        prefix = "Item_Icon_SecretStone_"
        absent = set()
        for identity in catalog:
            numbers = refs.get(identity[len(prefix):], ()) if identity.startswith(prefix) else ()
            if numbers and not any(number in stones for number in numbers):
                absent.add(identity)
    else:
        absent = {identity for identity in catalog if identity not in items}
    if len(absent) * CLIENT_ABSENT_SHARE > len(catalog):
        return frozenset()
    return frozenset(absent)


def _input_fingerprint(parts: list[str]) -> str:
    return hashlib.sha256("\n".join(parts).encode()).hexdigest()


def synthesize(cache: Any, rarity: dict[str, Any], *, profile: str, identities=None, window: tuple[int, int] = (1280, 720),
               glyph_sizes: tuple[int, ...] | None = None) -> SynthTemplateSet:
    """Build the synthetic set for identities (default: the profile's filter category, ``profile_universe``).

    ``cache`` is a C5e-6a-0 ``AssetCache``. Items use their snapshot rarity for the card; equipment uses the
    blueprint background. Missing inputs raise ``SynthUnavailable``.
    """
    manifest = getattr(cache, "manifest", None)
    if not manifest:
        raise SynthUnavailable("no extracted asset cache")
    equipment = profile == "equipment"
    table, bindings = profile_sources(profile, rarity)
    wanted = list(identities) if identities is not None else profile_universe(profile, rarity)
    sprite_names = [f"Card_Item_Bg_{name}" for name in RARITIES]
    sprites = {}
    for name in sprite_names:
        path = cache.sprite(name)
        if path is None or not Path(path).is_file():
            raise SynthUnavailable(f"sprite {name} is missing")
        sprites[name] = Image.open(path).convert("RGBA")
    result = SynthTemplateSet(profile)
    parts = [f"generator={GENERATOR_VERSION}", f"spec={SPEC_VERSION}", f"profile={profile}",
             *(f"{name}={manifest['sprites'][name].get('pixel_sha256')}" for name in sprite_names)]
    try:
        for identity in wanted:
            row = table.get(identity)
            blueprint = equipment and row is not None and row.get("category") not in ITEM_CARD_EQUIPMENT
            # A blueprint tile shows the *_Piece icon (D18); the planner identity stays the equipment name.
            icon_name = identity + "_Piece" if blueprint and identity + "_Piece" in manifest["icons"] else bindings.get(identity,identity)
            entry = manifest["icons"].get(icon_name)
            if entry is None or row is None:
                raise SynthUnavailable(f"icon or rarity for {identity} is missing")
            with Image.open(cache.icon(icon_name)) as icon:
                if blueprint:
                    tile = compose_equipment_tile(icon, sprites[card_background_key(row)], S_NORMAL)
                else:
                    tile = compose_item_tile(icon, sprites[card_background_key(row)], S_NORMAL)
                # Newly resolved Elephs supply list cards only. The approved detail scenes use a separate renderer.
                if bindings.get(identity, identity) == identity:
                    with compose_detail_icon(icon, (1920, 1080), equipment=equipment) as detail:
                        result.details[identity] = normalize_detail(detail)
            with tile, slot_crop(tile, S_NORMAL) as crop:
                result.tiles[identity] = normalize_tile(crop)
            parts.append(f"{identity}={icon_name}:{entry.get('pixel_sha256')}:{row.get('rarity')}")
        font = cache.font("GyeonggiTitle-Bold")
        sizes = glyph_sizes if glyph_sizes is not None else glyph_em_candidates(window)
        if sizes:
            if font is None or not Path(font).is_file():
                raise SynthUnavailable("count font is missing")
            for size in sizes:
                result.glyphs[size] = render_glyphs(Path(font), size, ui_scale(*window))
            parts += [f"font={manifest['fonts']['GyeonggiTitle-Bold']['sha256']}", f"glyphs={sizes}"]
    except SynthUnavailable:
        result.close()
        raise
    finally:
        for sprite in sprites.values():
            sprite.close()
    result.fingerprint = _input_fingerprint(parts)
    return result


def glyph_em_candidates(window: tuple[int, int]) -> tuple[int, int, int]:
    """Count label em in px: round(44 s) + 1 with +-1 candidates (E5: 20 px at 720p)."""
    em = round(44 * ui_scale(*window)) + 1
    return (em - 1, em, em + 1)


def render_glyphs(font_path: Path, em: int, s: float, *, supersample: int = 4) -> dict[str, Image.Image]:
    """Count-label glyphs x0-9K as ink masks (L, 255 = ink): Gyeonggi Bold, sheared italic, dilated (E5)."""
    font = ImageFont.truetype(str(font_path), em * supersample)
    dilate = 0.5 * s / S_720 * supersample
    glyphs = {}
    for char in GLYPHS:
        box = font.getbbox(char)
        width, height = box[2] - box[0], box[3] - box[1]
        pad = supersample * 4 + round(height * GLYPH_SHEAR)
        canvas = Image.new("L", (width + 2 * pad, height + 2 * pad), 0)
        ImageDraw.Draw(canvas).text((pad - box[0], pad - box[1]), char, font=font, fill=255)
        # Unity's synthetic italic: shear x by y around the baseline (top leans right).
        sheared = canvas.transform(canvas.size, Image.Transform.AFFINE,
                                   (1, GLYPH_SHEAR, -GLYPH_SHEAR * (pad + height), 0, 1, 0), Image.Resampling.BILINEAR)
        canvas.close()
        radius = round(dilate)
        if radius:
            thick = sheared.filter(ImageFilter.MaxFilter(2 * radius + 1))
            sheared.close()
            sheared = thick
        # Composite the label colour over the light tile background and read it back through the same ink
        # map as a real crop, so edge softness matches (E5: ink map of a rendered string, not the raw mask).
        colour = Image.new("RGB", sheared.size, GLYPH_INK)
        rendered = Image.new("RGB", sheared.size, (232, 232, 232))
        rendered.paste(colour, (0, 0), sheared)
        small = rendered.resize((max(1, sheared.width // supersample), max(1, sheared.height // supersample)), Image.Resampling.BOX)
        for image in (sheared, colour, rendered):
            image.close()
        ink = ink_map(small)
        small.close()
        bbox = ink.point(lambda value: 255 if value > 51 else 0).getbbox()
        glyphs[char] = ink.crop(bbox) if bbox else ink
        if bbox:
            ink.close()
    return glyphs


def ink_map(image: Image.Image) -> Image.Image:
    """Real count-label ink as L (255 = ink colour), for comparing against rendered glyphs."""
    rgb = image.convert("RGB")
    r, g, b = rgb.split()
    distance = ImageChops.add(ImageChops.add(ImageChops.difference(r, Image.new("L", r.size, GLYPH_INK[0])),
                                             ImageChops.difference(g, Image.new("L", g.size, GLYPH_INK[1]))),
                              ImageChops.difference(b, Image.new("L", b.size, GLYPH_INK[2])))
    return distance.point(lambda value: max(0, 255 - value * 255 // 90))
