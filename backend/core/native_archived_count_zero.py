"""Restore two historical registration cells from the trailing glyph of a legal count.

These files have no scanner region binding. Installing them must never add a
digit to a live count bank. The public template comparator sees the original
Otsu mask for every possible input crop, including legal zero-ending counts.
"""
from hashlib import sha256
from io import BytesIO
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from core.native_header_font import sample
from core.native_sampled_digits import _distance_to
from core.native_detail_count import encode_cell


def trailing_outline(font):
    left,top,right,bottom=font.getbbox("10")
    with Image.new("L",(right-left,bottom-top)) as run:
        ImageDraw.Draw(run).text((-left,-top),"10",font=font,fill=255)
        with run.crop((round(font.getlength("1"))-left,0,run.width,run.height)) as last:
            with last.crop(last.getbbox()) as ink:
                alpha=np.pad(np.asarray(ink,dtype=float)/255.,12)
    inside=alpha>.5
    distance=_distance_to(~inside)-_distance_to(inside)
    distance-=.5*np.sign(distance)
    edge=(alpha>0)&(alpha<1)
    distance[edge]=alpha[edge]-.5
    return distance


def cell(src,size,placement):
    w,h=size
    y,x=np.indices((h,w))
    u,v=(x+.5)/w-.5,(y+.5)/h-.5
    basis=np.stack((np.ones_like(u),u,v,u*u,u*v,v*v),axis=-1)
    p=np.asarray(placement)
    sx=11.5+(u+.5)*(src.shape[1]-24)+basis@p[:6]
    sx+=p[18]*np.sin(.5*np.pi*y)+p[19]*np.cos(.5*np.pi*y)
    sy=11.5+(v+.5)*(src.shape[0]-24)+basis@p[6:12]
    mask=sample(src,sx,sy)+basis@p[12:18]>0.
    with Image.fromarray(np.where(mask[:,:,None],[86,211,255],[24,38,63]).astype('uint8')) as im:
        return encode_cell(im)


def registered(row):
    from core.native_archived_zero_registration import MEMBERS
    record=MEMBERS.get(row.get('path'))
    return bool(record and row.get('purpose')=='inventory-detail-count' and row.get('scan_kind')=='inventory'
                and (row.get('identity_value'),row.get('bytes'),row.get('sha256'))==record[:3])


def accepts(row,actual):
    from core.native_archived_zero_registration import MEMBERS
    if not registered(row):return False
    record=MEMBERS[row['path']]
    return actual==dict(row,bytes=record[3],sha256=record[4])


def render(rows,read_font):
    from core.native_archived_zero_registration import MEMBERS,PLACEMENT
    from core.native_navigation_headers import BOLD
    wanted=[r for r in rows if registered(r)]
    if not wanted:return {}
    raw=read_font()
    if not raw or sha256(raw).hexdigest()!=BOLD:return {}
    src=trailing_outline(ImageFont.truetype(BytesIO(raw),112))
    result={}
    for row in wanted:
        path=row['path']
        record=MEMBERS[path]
        raw=cell(src,record[5],PLACEMENT[path])
        if (len(raw),sha256(raw).hexdigest())==record[3:5]:
            result[path]=raw
    return result
