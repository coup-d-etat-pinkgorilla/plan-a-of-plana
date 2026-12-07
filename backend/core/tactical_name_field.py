"""Read a locally enrolled name from synthetic glyphs, with compatibility for older catalogs."""
from hashlib import sha256
from io import BytesIO
from math import ceil
import unicodedata

from PIL import Image, ImageDraw, ImageFont
from core.scanner_matching import Match, TemplateMatcher
from core.scanner_session import ScannerError
from core.tactical_name_glyphs import NameReader


SOURCE = "generated:tactical-name-layout-v1"
FONT = "templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf"
PURPOSE = "tactical-name-template"


def checked_font(catalog):
    rows = [r for r in catalog.load()["assets"] if r["path"] == FONT]
    if len(rows) != 1:
        raise ScannerError("template_missing", "tactical name font is missing")
    try:
        data = catalog.resolve(FONT).read_bytes()
    except OSError as error:
        raise ScannerError("template_missing", "tactical name font is unavailable") from error
    if sha256(data).hexdigest() != rows[0]["sha256"]:
        raise ScannerError("template_missing", "tactical name font failed verification")
    return data


def valid_text(text):
    return isinstance(text,str) and 0<len(text)<=32 and all(not unicodedata.category(c).startswith("C") for c in text)


def render_example(text, font_data):
    """A native-size inspection image. Matching uses glyphs derived from the same registered font."""
    if not valid_text(text):
        raise ValueError("invalid name example")
    font = ImageFont.truetype(BytesIO(font_data), 96)
    steps = [font.getlength(c) - 6 for c in text]
    image = Image.new("RGB",(ceil(sum(steps))+44,140),(234,235,232))
    draw = ImageDraw.Draw(image)
    x = 14
    for c, advance in zip(text,steps):
        draw.text((x,107),c,font=font,fill=(61,61,61),anchor="ls")
        x += advance
    return image


class NameField:
    def __init__(self, catalog):
        self.catalog = catalog
        self.legacy = None
        self.reader = None
        self.no_registered_names = False
        self.region_width = None
        self.region_height = None

    def load(self):
        entries=[r for r in self.catalog.load()["assets"] if r["scan_kind"]=="tactical_lobby" and r["purpose"]==PURPOSE]
        self.no_registered_names = not entries
        if self.no_registered_names:
            return
        tagged=[r for r in entries if r.get("source_path")==SOURCE]
        if not tagged:
            self.legacy=TemplateMatcher(self.catalog,"tactical_lobby",PURPOSE)
            return
        names=[r.get("opponent_name") for r in tagged]
        if len(entries)!=len(tagged) or not all(map(valid_text,names)):
            raise ScannerError("asset_manifest_invalid","inconsistent synthetic name bank")
        region=self.catalog.region("tactical_lobby")["rows"][0]["name"]
        self.region_width=region["x2"]-region["x1"]
        self.region_height=region["y2"]-region["y1"]
        if not (0<self.region_width<=1 and 0<self.region_height<=1):
            raise ScannerError("region_missing","empty name region")
        self.reader=NameReader(checked_font(self.catalog),names)

    def match(self, crop):
        if self.reader is None and self.legacy is None and not self.no_registered_names:
            self.load()
        if self.no_registered_names:
            return Match("", 0.0, 0.0, "unreadable_name")
        if self.legacy is not None:
            return self.legacy.match(crop)
        width=crop.width/self.region_width
        for native in (1280,1920,2560):
            if abs(crop.width-native*self.region_width)<=1:
                width=native
                break
        identity,score,margin=self.reader.read(crop,width/2960)
        if identity is None:
            # Test the first row's registered dimensions when another row has
            # stretched the label. The dimensions are independent of its text.
            reference=(round(self.region_width*width),round(self.region_height*width*9/16))
            if crop.size!=reference and all(abs(a-b)<=max(1,.065*b) for a,b in zip(crop.size,reference)):
                with crop.resize(reference,Image.Resampling.LANCZOS) as canonical:
                    identity,score,margin=self.reader.read(canonical,width/2960)
        if identity is None:
            return Match("",score,margin,"unreadable_name")
        return Match(identity,score,margin,"synthesized_name")
