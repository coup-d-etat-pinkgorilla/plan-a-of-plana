"""Produce a Korean grid bank from installed public icons; bind every derived score bound."""
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import numpy as np
from PIL import Image

RECIPE = 'spec/native-kr-grid-branches-v1.json'
PIN = '47d44cd48314b9df851e2f9afce6d9e6f317146cc094f34b9ffa37e62bf03c31'


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified local inventory geometry')
    return json.loads(raw)


@lru_cache(maxsize=1)
def installed_recipe():
    return read_recipe((Path(__file__).resolve().parents[1]/'assets/recognition'/RECIPE).read_bytes())


def allows(original, actual, recipe):
    item = recipe['items'].get(original.get('item_id'))
    return bool(item and item['path']==original['path'] and item['original']==original['sha256']
                and item['local']!=item['original'] and actual==dict(original,sha256=item['local'],bytes=item['length']))


def _outline(parameters):
    cx,cy,w,h,radius,extent,rotation=parameters
    y,x=np.indices((240,304))
    theta=np.deg2rad(rotation)
    distance=np.full(x.shape,-np.inf)
    for degrees in np.r_[np.arange(0,360,10),np.arange(45,360,90),np.arange(4)*90+rotation]:
        phi=np.deg2rad(degrees)
        c,s=np.cos(phi),np.sin(phi)
        edge=(w/2-radius)*abs(np.cos(phi-theta))+(h/2-radius)*abs(np.sin(phi-theta))+radius+extent*max(abs(c),abs(s))
        distance=np.maximum(distance,(x-cx)*c+(y-cy)*s-edge)
    return np.clip(.5-distance,0,1)[:,:,None]


def _pixels(raw):
    with Image.open(BytesIO(raw)) as im:
        if im.format!='PNG' or im.mode!='RGBA' or im.size!=(304,240):
            raise ValueError('unexpected grid icon format')
        return np.array(im)


def render(rows, recipe, read_icon, checkpoint):
    items=recipe['items']
    outline=_outline(recipe['diamond'])
    y,x=np.indices((240,304))
    upright=(x>=59)&(x<=250)&(y>=18)&(y<=228)
    inside=(x>=80)&(x<=230)&(y>=23)&(y<=216)
    def source(key):
        row=items[key]
        raw=read_icon(key,row['input'])
        return raw if raw and sha256(raw).hexdigest()==row['input_sha'] else None
    results={}
    for path,row in rows.items():
        checkpoint()
        key=row['item_id']
        item=items.get(key)
        if not item or item['original']!=row['sha256'] or item['path']!=path:
            return {}
        raw=source(key)
        if raw is None:return {}
        style=item['style']
        if style!='original':
            pix=_pixels(raw)
            empty=pix[:,:,3]==0
            if style.startswith('donor-'):
                donor=source('Item_Icon_SkillBook_'+style.removeprefix('donor-'))
                if donor is None:return {}
                bg=_pixels(donor)[:,:,:3]
            else:
                root=np.full(pix.shape[:2]+(3,),255.,dtype=float)
                if style=='diamond-local':
                    root[upright]=pix[:,:,:3][upright]
                elif style=='diamond-inset':
                    root[upright]=[29,53,81]
                    root[inside&(x<140)&(y<120)]=[254,254,254]
                    root[inside&(y>=120)]=[43,60,71]
                else:
                    raise ValueError('unknown local book geometry')
                bg=np.uint8(np.rint([0,22,51]*outline+root*(1-outline)))
            pix[:,:,:3][empty]=bg[empty]
            with Image.fromarray(pix) as image,BytesIO() as stream:
                image.save(stream,format='PNG')
                raw=stream.getvalue()
        if len(raw)!=item['length'] or sha256(raw).hexdigest()!=item['local']:
            return {}
        results[path]=raw
    return results


def legacy_equipment_available(catalog,family):
    """Whole family required: removing an unverified rival can change a winning tier."""
    if not getattr(catalog,'load',None):return True
    manifest=catalog.load()
    from core.native_equipment_art import BACKGROUND, GRAY_FILES
    if any(row.get('path') == BACKGROUND and row.get('sha256') in GRAY_FILES for row in manifest['assets']):
        # A public background belongs to the hash-verified whole-family composition.
        return False
    relevant={f'Equipment_Icon_{family}_Tier{i}' for i in range(1,11)}
    items=installed_recipe()['items']
    family_rows=[r for r in manifest['assets'] if r.get('purpose')=='inventory-template' and r.get('item_id') in relevant]
    if manifest.get('source_version')!='user-local-native-v1':
        return not any(r['sha256']==items[r['item_id']]['local']!=items[r['item_id']]['original'] for r in family_rows)
    return (len(family_rows)==len(relevant) and {r['item_id'] for r in family_rows}==relevant
            and all(r['sha256']==items[r['item_id']]['original'] and r['path']==items[r['item_id']]['path']
                    for r in family_rows))
