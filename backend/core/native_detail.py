"""Draw inventory detail icons using public textures from a checked local client."""
from core.native_art_identity import matches_png
from hashlib import sha256
from functools import lru_cache
from io import BytesIO
import json
import numpy as np
from PIL import Image


PIN = 'd2f70478f78338762a5718bf1e09936531fe489b634071d83556e67b53ff3e61'
TEXTURES = {'Growth_Bg':'uis/00_images/bg/growth_bg',
            'UITex_BGPoliLight_1':'uis/00_images/formation/uitex_bgpolilight_1',
            'UITex_BGPoliLight_4':'uis/00_images/formation/uitex_bgpolilight_4',
            'Image_Deco_Circle2':'uis/00_images/image_deco_circle2'}


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified inventory detail geometry')
    return json.loads(raw)


def registered(row):
    if row.get('purpose')!='inventory-detail-icon' or row.get('scan_kind')!='inventory':
        return False
    profile,_,key=str(row.get('identity_value','')).partition(':')
    return (key and row.get('source_path')=='generated:inventory-detail/linear-alpha_over-order21'
            and row['path']==f'templates/inventory_f9/inventory_detail/{profile}/{key}.png')


def allows(row,size,digest,recipe):
    pin=recipe['items'].get(row.get('identity_value'))
    return bool(registered(row) and pin and (row['sha256'],size,digest)==(pin['original'],pin['bytes'],pin['sha']))


def linear_rgba(raw):
    with Image.open(BytesIO(raw)) as source:
        if source.format != 'PNG' or max(source.size)>4096:
            raise ValueError('unverified detail source dimensions')
        with source.convert('RGBA') as image:
            rgba=np.asarray(image,dtype=np.float32)/255
    rgb=rgba[...,:3]
    rgba[...,:3]=np.where(rgb<=.04045,rgb/12.92,((rgb+.055)/1.055)**2.4)
    return rgba


def project(source,size,affine):
    planes=[]
    for channel in range(4):
        with Image.fromarray(source[...,channel]) as plane:
            with plane.transform(size,Image.Transform.AFFINE,affine,Image.Resampling.BILINEAR) as tile:
                planes.append(np.array(tile))
    return np.stack(planes,axis=-1)


def over(base,rgba):
    alpha=rgba[...,3:4]
    return rgba[...,:3]*alpha+base*(1-alpha)


def render(recipe,read_texture,read_icon,checkpoint):
    textures={}
    for key,pin in recipe['textures'].items():
        raw=read_texture(key)
        if not matches_png(raw, pin):
            raise ValueError('unverified inventory detail texture')
        textures[key]=linear_rgba(raw)
    for profile,layout in recipe['profiles'].items():
        x,y,right,bottom=layout['box']
        size=(right-x,bottom-y)
        base=np.ones((size[1],size[0],3),dtype=np.float32)
        for layer in layout['layers']:
            rgba=project(textures[layer['source']],size,layer['affine'])
            rgba[...,3]*=layer['alpha']
            base=over(base,rgba)
        width,height,pivot=layout['widget']
        for identity,row in recipe['items'].items():
            if identity.partition(':')[0]!=profile:
                continue
            checkpoint()
            raw=read_icon(row['key'],row['source'])
            if not raw or sha256(raw).hexdigest()!=row['input_sha']:
                raise ValueError('unverified inventory detail item')
            icon=linear_rgba(raw)
            h,w=icon.shape[:2]
            native=[[width/w,0,-(pivot%3)*width/2],[0,-height/h,(pivot//3)*height/2],[0,0,1]]
            inverse=np.linalg.inv(np.array(layout['matrix'])@native)@[[1,0,x],[0,1,y],[0,0,1]]
            rgb=np.clip(over(base,project(icon,size,inverse[:2].ravel())),0,1)
            srgb=np.where(rgb<=.0031308,rgb*12.92,1.055*rgb**(1/2.4)-.055)
            with Image.fromarray(np.uint8(np.rint(np.clip(srgb,0,1)*255))) as image,BytesIO() as buffer:
                image.save(buffer,format='PNG')
                raw=buffer.getvalue()
            if len(raw)!=row['bytes'] or sha256(raw).hexdigest()!=row['sha']:
                raise ValueError('unverified generated detail icon')
            yield identity, raw
