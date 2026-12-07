"""Render basic-screen favorite tier lettering and bound the original gray NCC decision."""
from hashlib import sha256
from io import BytesIO
from core import favorite_font

import numpy as np
from PIL import Image, ImageFont

from core import native_favorite_data as data
from core import native_favorite_v30 as previous
from core.scanner_session import ScannerError

PURPOSE = 'student-equipment-favorite-template'
FONT = 'GyeonggiTitle-Bold'
BOLD = 'f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6'


def registered(row):
    spec = data.MEMBERS.get(row.get('path'))
    return bool(spec and row.get('purpose') == PURPOSE and row.get('scan_kind') == 'student'
                and (row.get('equipment_value'),row.get('sha256'),row.get('bytes')) == tuple(spec[:3]))


def accepts(row, actual):
    if not registered(row):
        return False
    _,_,_,digest,length = data.MEMBERS[row['path']]
    return actual == dict(row, sha256=digest, bytes=length)


def draw(tier, font):
    return favorite_font.png(tier,font,data.LAYOUTS[tier])


def render(rows, read_font):
    wanted=[r for r in rows if registered(r)]
    if not wanted:
        return {}
    raw=read_font(FONT)
    if raw is None or sha256(raw).hexdigest()!=BOLD:
        return {}
    font=ImageFont.truetype(BytesIO(raw),96)
    result={}
    for row in wanted:
        tier,_,_,pin,length=data.MEMBERS[row['path']]
        png=draw(tier,font)
        if (len(png),sha256(png).hexdigest())==(length,pin):
            result[row['path']]=png
    return result


def checked_templates(assets,loader):
    """Stock-only catalogs use the original reader. New templates require a complete, pinned pair."""
    registered_assets=[a for a in assets if a.path in data.MEMBERS]
    if not any(a.sha256!=data.MEMBERS[a.path][1] for a in registered_assets):
        return None
    if len(assets)!=2 or {a.path for a in assets}!=set(data.MEMBERS):
        raise ScannerError('asset_manifest_invalid','incomplete favorite tier competition')
    generation=previous if all(a.sha256==previous.MEMBERS[a.path][3] for a in assets) else data
    images={}
    try:
        for a in assets:
            label,_,_,digest,length=generation.MEMBERS[a.path]
            raw=loader(a.path).read_bytes()
            if (a.identity,a.sha256,a.bytes,len(raw),sha256(raw).hexdigest())!=(label,digest,length,length,digest):
                raise ScannerError('asset_manifest_invalid','unexpected favorite tier image')
            with Image.open(BytesIO(raw)) as im:
                images[label]=im.convert('RGB')
    except BaseException:
        for im in images.values(): im.close()
        raise
    return images,generation.SIZES


def gray_vector(image):
    a=np.asarray(image,dtype=float).ravel()
    a-=a.mean()
    length=np.linalg.norm(a)
    return a/length if length else a


def signature(gray):
    # Positive affine brightness changes preserve normalized cross-correlation.
    v=np.asarray(gray,dtype=np.int16).ravel()
    v=v-v[0]
    factor=int(np.gcd.reduce(np.abs(v)))
    return sha256((v//max(1,factor)).astype('<i2').tobytes()).hexdigest()


def basis(images,size):
    w,h=size
    y,x=np.indices((h,w))
    drawn=[]
    for tier in ('T1','T2'):
        with images[tier].convert('L') as im, im.resize(size,Image.Resampling.BILINEAR) as scaled:
            drawn.append(np.asarray(scaled,dtype=float))
    region=(y*2//h*2+x*2//w)*2+(np.minimum(*drawn)<202)
    columns=[np.ones((h,w))]
    for image in drawn:
        dy,dx=np.gradient(image)
        columns.extend((image,dx,dy))
    design=np.stack([col.ravel() for col in columns],axis=1)
    parts=[]
    for number in sorted(np.unique(region)):
        indices=np.flatnonzero(region.ravel()==number)
        axes=[]
        for column in design[indices].T:
            residual=column.copy()
            for _ in range(2):
                for axis in axes:
                    residual-=(residual@axis)*axis
            length=np.linalg.norm(residual)
            if length>1.e-8:
                axes.append(residual/length)
        parts.append((indices,np.stack(axes,axis=1)))
    return parts


def project(vector, parts):
    rows=[]
    for indices,axes in parts:
        sub=vector[indices]
        weights=axes.T@sub
        rows.append((weights,np.linalg.norm(sub-axes@weights)))
    return rows


class FavoriteBounds:
    def __init__(self,images,sizes=None):
        self.images=images
        self.sizes=data.SIZES if sizes is None else sizes
        self.bases={}

    def comparison(self,crop):
        record=self.sizes.get(crop.size)
        if record is None:
            return {}, {}
        with crop.convert('L') as gray:
            exact=record['registered'].get(signature(gray))
            if exact is not None:
                return {k:(s,s) for k,s in exact.items()}, {k:s-exact['T1' if k=='T2' else 'T2'] for k,s in exact.items()}
            if crop.size not in self.bases:
                self.bases[crop.size]=basis(self.images,crop.size)
            projected=project(gray_vector(gray),self.bases[crop.size])
        result={}
        def inner_product(certificate):
            center=radius=0.
            for (a,ra),(b,rb) in zip(projected,certificate,strict=True):
                center+=a@b
                radius+=ra*rb
            return center-radius-1.e-8,center+radius+1.e-8
        for tier,certificate in record['bounds'].items():
            low,high=inner_product(certificate)
            result[tier]=tuple(float(x) for x in np.clip((low,high),0.,1.))
        # For a positive winner, subtracting a zero-clamped rival yields either
        # the winner itself or the signed score difference. Both must pass.
        gaps={tier:-1. for tier in result}
        if 'difference' in record:
            dlow,dhigh=inner_product(record['difference'])
            gaps={'T1':min(result['T1'][0],dlow),'T2':min(result['T2'][0],-dhigh)}
        return result,gaps

    def ranges(self,crop):
        return self.comparison(crop)[0]
