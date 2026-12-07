"""Locally drawn panel captions and inventory radio buttons with registered score bounds."""
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

import numpy as np
from PIL import Image,ImageFont

from core import native_header_font
from core.native_header_bounds import Matcher
from core.native_header_registry import MEMBERS, SPEC_SHA
from core.scanner_session import ScannerError

FILENAME='native-navigation-captions-v1.json'
BOLD='f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6'


def registered(row):
    record=MEMBERS.get(row.get('path'))
    return bool(record and (row.get('scan_kind'),row.get('purpose'),row.get('panel_state',row.get('identity_value')),
                            row.get('sha256'),row.get('bytes'))==tuple(record[:5]))


def accepts(row,actual):
    record=MEMBERS.get(row.get('path'))
    return registered(row) and actual==dict(row,sha256=record[5],bytes=record[6])


@lru_cache(maxsize=1)
def recipe():
    path=Path(__file__).resolve().parents[1]/'assets/recognition/spec'/FILENAME
    raw=path.read_bytes()
    if sha256(raw).hexdigest()!=SPEC_SHA:
        raise ScannerError('asset_manifest_invalid','navigation font calibration changed')
    return json.loads(raw)


def radio(layout):
    w,h=layout['size']
    cx,cy,aspect,r,width,inner,ring,edge,soft,lx,ly,spread,power=layout['parameters']
    y,x=np.indices((h,w))
    dx,dy=x-cx,y-cy
    distance=np.hypot(dx,dy/aspect)
    canvas=np.full((h,w,3),255.)
    glow=power*np.exp(-((dx-lx)**2+(dy-ly)**2)/spread**2)
    blue=np.minimum(255,np.array([110.,208.,255.])+glow[:,:,None])
    for radius,color,blend in ((r,[185.,190.,194.],edge),(r-width,[255.,255.,255.],edge),
                               (inner,[69.,147.,180.],soft),(inner-ring,blue,soft)):
        weight=1./(1.+np.exp(np.clip((distance-radius)/blend,-80,80)))[:,:,None]
        canvas=canvas*(1-weight)+np.asarray(color)*weight
    return Image.fromarray(np.rint(canvas).astype('uint8'))


def render(rows,get_font,checkpoint):
    requested=[r for r in rows if registered(r)]
    if not requested:return {}
    items=recipe()
    font_bytes=get_font()
    fonts={}
    results={}
    for row in requested:
        checkpoint()
        path=row['path']
        layout=items[path]['layout']
        if 'parameters' in layout:
            image=radio(layout)
        else:
            if not font_bytes or sha256(font_bytes).hexdigest()!=BOLD:continue
            em=layout['em']
            if em not in fonts:fonts[em]=ImageFont.truetype(BytesIO(font_bytes),em)
            image=native_header_font.draw(layout,fonts[em])
        with image,BytesIO() as buf:
            image.save(buf,'PNG')
            raw=buf.getvalue()
        if (sha256(raw).hexdigest(),len(raw))==tuple(MEMBERS[path][5:]):
            results[path]=raw
    return results


def generated_asset(asset):
    record=MEMBERS.get(asset.path)
    if not record or asset.sha256==record[3]:
        return False
    if (asset.identity,asset.sha256,asset.bytes)!=(record[2],record[5],record[6]):
        raise ScannerError('asset_manifest_invalid','navigation template identity changed')
    return True


class Guard:
    def __init__(self,asset,path):
        raw=path.read_bytes()
        if len(raw)!=asset.bytes or sha256(raw).hexdigest()!=asset.sha256:
            raise ScannerError('asset_manifest_invalid','local navigation template changed')
        with Image.open(BytesIO(raw)) as source:
            self.matcher=Matcher(source)
        self.record=recipe()[asset.path]['certificate']

    def score_bounds(self,crop,*,inventory=False,tab=False,correlation_floor=None):
        nl,nh,cl,ch=self.matcher.bounds(crop,self.record)
        if tab:
            return (cl if nl>=correlation_floor else 0., ch if nh>=correlation_floor else 0.)
        if inventory:nl,nh=max(nl,0.),max(nh,0.)
        return .7*nl+.3*cl,.7*nh+.3*ch
