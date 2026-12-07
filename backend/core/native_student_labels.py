"""Draw localized student equipment text and screen markers on their native card."""
from PIL import Image, ImageDraw, ImageFilter
from io import BytesIO
from hashlib import sha256
from functools import lru_cache
from pathlib import Path
import json
import math
import numpy as np
from core.native_header_font import ink
from core.native_art_identity import matches_png


def background(layout):
    width,height=layout['size']
    style=layout['style']
    if style=='equipment':
        return Image.new('RGB',(width,height),(247,247,246))
    if style=='lobby':
        canvas=Image.new('RGB',(width,height),(16,84,152))
        pen=ImageDraw.Draw(canvas)
        pen.polygon([(0,0),(58,0),(15,height),(0,height)],fill=(10,64,119))
        pen.polygon([(106,0),(width,0),(width,50)],fill=(17,75,134))
        return canvas
    canvas=Image.new('RGB',(width,height),(247,250,252))
    pen=ImageDraw.Draw(canvas)
    pen.polygon([(0,0),(40,0),(0,78)],fill=(229,241,247))
    pen.rectangle((0,83,125,height-1),fill=(253,240,102))
    with Image.new('L',canvas.size) as mask:
        ImageDraw.Draw(mask).rounded_rectangle((150,28,199,76),radius=8,fill=55)
        with mask.filter(ImageFilter.GaussianBlur(3)) as blurred:
            canvas.paste((60,65,70),(0,0),blurred)
    pen.rounded_rectangle((148,23,197,72),radius=8,fill=(44,69,99))
    return canvas


@lru_cache(maxsize=1)
def records():
    from core.native_student_label_registration import SPEC_SHA
    path=Path(__file__).resolve().parents[1]/'assets/recognition/spec/native-student-state-labels-v1.json'
    raw=path.read_bytes()
    if sha256(raw).hexdigest()!=SPEC_SHA:
        raise ValueError("unexpected student status label geometry")
    return json.loads(raw)


def registered(row):
    from core.native_student_label_registration import MEMBERS
    spec=MEMBERS.get(row.get('path'))
    return bool(spec and row.get('scan_kind')=='student' and
                (row.get('purpose'),row.get('equipment_value',row.get('identity_value')),
                 row.get('sha256'),row.get('bytes'))==spec[:4])


def accepts(row,actual):
    from core.native_student_label_registration import MEMBERS
    if not registered(row):return False
    pin=MEMBERS[row['path']]
    return actual==dict(row,sha256=pin[4],bytes=pin[5])


def render(rows,read_font,read_sprite,checkpoint):
    from PIL import ImageFont
    from core.native_navigation_headers import BOLD
    from core.native_student_label_registration import MEMBERS,SPRITES
    wanted=[r for r in rows if registered(r)]
    if not wanted:return {}
    raw=read_font()
    if not raw or sha256(raw).hexdigest()!=BOLD:return {}
    font=ImageFont.truetype(BytesIO(raw),160)
    sprites={name:read_sprite(name) for name in SPRITES}
    valid={k:v for k,v in sprites.items() if matches_png(v, SPRITES[k])}
    result={}
    for row in wanted:
        checkpoint()
        path=row['path']
        layout=records()[path]['layout']
        if any('sprite' in layer and layer['sprite'] not in valid for layer in layout['layers']):continue
        with draw(layout,font,lambda name:Image.open(BytesIO(valid[name]))) as im, BytesIO() as buf:
            im.save(buf,'PNG')
            raw=buf.getvalue()
        if (sha256(raw).hexdigest(),len(raw))==MEMBERS[path][4:6]:
            result[path]=raw
    return result


def _distributor_flag(asset, catalog):
    """A distributor can republish its own original S3 flag bank."""
    if catalog is None or asset.purpose != 'student-equipment-menu-flag-template':
        return False
    manifest = catalog.load()
    if 'native_generated' in manifest or manifest.get('source_version') == 'user-local-native-v1':
        return False
    path = Path(asset.path)
    donor = f'../v6/templates/{path.parent.name}/{path.name}'
    if asset.source_path != donor:
        return False
    auxiliary = catalog.resolve('student_equipment_manifest.json')
    if not auxiliary.is_file():
        return False
    enrollment = json.loads(auxiliary.read_bytes())
    return any(row.get('path') == asset.path and row.get('source_path') == donor
               and row.get('purpose') == asset.purpose and row.get('equipment_value') == asset.identity
               and (row.get('sha256'), row.get('bytes')) == (asset.sha256, asset.bytes)
               for row in enrollment['assets'])


def checked(asset,raw,*,catalog=None):
    from core.native_student_label_registration import MEMBERS
    from core.scanner_session import ScannerError
    spec=MEMBERS.get(asset.path)
    if not spec:
        return None
    if (asset.identity != spec[1] or
            (sha256(raw).hexdigest(), len(raw)) != (asset.sha256, asset.bytes)):
        raise ScannerError('asset_manifest_invalid','student status label changed')
    if (asset.sha256, asset.bytes) == spec[2:4]:
        return None
    if (asset.sha256, asset.bytes) != spec[4:6]:
        if _distributor_flag(asset, catalog):
            return None
        raise ScannerError('asset_manifest_invalid','student status label changed')
    return records()[asset.path]


def unit(values):
    v=np.asarray(values,dtype=float).ravel()
    v=v-v.mean()
    norm=float(np.linalg.norm(v))
    return v/norm if norm else v


def flag_bounds(crop,image,calibration):
    with crop.convert('L') as gray, image.convert('L') as glyph,glyph.resize(gray.size,Image.Resampling.BILINEAR) as local:
        q=unit(gray)
        if not q.any():return 0.,0.
        v=unit(local)
        observed=float(np.clip(q@v,-1.,1.))
        agreement=calibration['cosines'].get(f'{gray.width}x{gray.height}')
        if agreement is None:
            # Bilinear weights are nonnegative. Resizing cannot increase the
            # registered maximum pixel error beyond rounding. Centering is a
            # contraction, so a ball of this radius bounds the unknown vector.
            rms=float(np.asarray(local,dtype=float).std())
            ratio=calibration['max_error']/rms if rms else 1.
            if ratio>=1.:return 0.,1.
            agreement=math.sqrt(1.-ratio*ratio)
        angle=math.acos(float(np.clip(agreement,-1,1)))
        theta=math.acos(observed)
        return (max(0.,math.cos(min(math.pi,theta+angle))-1.e-8),
                min(1.,max(0.,math.cos(max(0.,theta-angle)))+1.e-8))


def flag_decision(crop,slot,templates,records_by_label,threshold):
    intervals={}
    for label,images in templates.items():
        record=records_by_label[f'{slot}:{label}']
        intervals[label]=flag_bounds(crop,images[0],record)
    if all(hi<threshold for _,hi in intervals.values()):return None,0.,0.,False
    for label,(lo,_) in intervals.items():
        rival=max((hi for key,(_,hi) in intervals.items() if key!=label),default=0.)
        if lo>=threshold and lo>rival:return label,lo,lo-rival,False
    return None,0.,0.,True


def draw(layout,font,read_sprite):
    canvas=background(layout)
    for layer in layout['layers']:
        box=layer['box']
        x,y,r,b=box
        if 'char' in layer:
            with ink(font,layer['char']) as source:
                w,h=source.size
                sx,sy=w/(r-x),h/(b-y)
                shear=layer.get('shear',0.)
                affine=(sx,shear*sx,(-x-shear*(y+b)*.5)*sx,0,sy,-y*sy)
                with source.transform(canvas.size,Image.Transform.AFFINE,affine,Image.Resampling.BICUBIC) as mask:
                    canvas.paste(tuple(layer['color']),(0,0),mask)
        else:
            with read_sprite(layer['sprite']) as source:
                if 'geometry' in layer:
                    from core.native_weapon_state_art import sample_sprite
                    rgba,_,_=sample_sprite(source,layer['geometry'],canvas.size)
                    alpha=rgba[:,:,3]
                    rgb=np.asarray(canvas,dtype=float)*(1.-alpha[:,:,None])
                    for k,(bias,gain) in enumerate(layer['tint']):
                        rgb[:,:,k]+=bias*alpha+gain*rgba[:,:,k]
                    with Image.fromarray(np.rint(np.clip(rgb,0,255)).astype('uint8')) as part:
                        canvas.paste(part,(0,0))
                    continue
                with source.convert('RGBA') as argb,argb.resize((r-x,b-y),Image.Resampling.LANCZOS) as scaled:
                    array=np.asarray(scaled,dtype=float).copy()
                for k in range(3):
                    bias,gain=layer['tint'][k]
                    array[:,:,k]=np.clip(bias+gain*array[:,:,k],0,255)
                with Image.fromarray(np.rint(array).astype('uint8')) as image:
                    canvas.paste(image,(x,y),image)
    return canvas
