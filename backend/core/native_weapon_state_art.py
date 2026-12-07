"""Draw the weapon status badge from the user's Common atlas and its local card background."""
from io import BytesIO
from core.native_art_identity import matches_png
from hashlib import sha256

import numpy as np
from PIL import Image, ImageDraw


def lock_mask():
    # The original registration used these shapes over a darkened card.
    # Only pixels >=232 are consumed. The card and yellow star fall below 232.
    result = Image.new("L", (70, 59))
    draw = ImageDraw.Draw(result)
    x, y = 36, 23
    draw.arc((x-9,y-17,x+9,y+5),180,360,fill=255,width=4)
    draw.rounded_rectangle((x-12,y-3,x+12,y+20),radius=4,fill=255)
    draw.ellipse((x-2,y+4,x+2,y+8),fill=0)
    draw.line((x,y+7,x,y+13),fill=0,width=2)
    return result


def sample_sprite(sprite, geometry, size):
    """Sample premultiplied RGBA on the card's reference pixel grid."""
    width,height=size
    topx,topy,stepx,stepy=geometry
    y,x=np.indices((height,width),dtype=float)
    u=(x-topx)*stepx+1
    v=(y-topy)*stepy+1
    arr=np.asarray(sprite.convert("RGBA"),dtype=float)/255.
    arr[:,:,:3]*=arr[:,:,3:4]
    arr=np.pad(arr,((1,1),(1,1),(0,0)))
    u=np.clip(u,0.,arr.shape[1]-1.000001)
    v=np.clip(v,0.,arr.shape[0]-1.000001)
    i=u.astype(int)
    j=v.astype(int)
    fx=(u-i)[:,:,None]
    fy=(v-j)[:,:,None]
    top=arr[j,i]*(1.-fx)+arr[j,i+1]*fx
    bottom=arr[j+1,i]*(1.-fx)+arr[j+1,i+1]*fx
    rgb_alpha=top*(1.-fy)+bottom*fy
    return rgb_alpha,x/width,y/height


def layers(sprite,geometry,size):
    rgba,x,y=sample_sprite(sprite,geometry,size)
    alpha=rgba[:,:,3]
    background=1.-alpha
    shared=(background,background*x,background*y,alpha)
    return [np.stack((*shared,rgba[:,:,k]),axis=-1) for k in range(3)]


def badge(sprite,layout):
    components=layers(sprite,layout["geometry"],layout["size"])
    channels=[part@weights for part,weights in zip(components,layout["color"],strict=True)]
    return Image.fromarray(np.rint(np.clip(np.stack(channels,axis=-1),0.,255.)).astype("uint8"))


def sprite_names():
    from core.native_weapon_state_registration import SPRITES
    return tuple(SPRITES)


def registered(row):
    from core.native_weapon_state_registration import MEMBERS
    member=MEMBERS.get(row.get("path"))
    return bool(member and row.get("scan_kind")=="student" and
                (row.get("purpose"),row.get("weapon_value"),row.get("bytes"),row.get("sha256"))==member[:4])


def accepts(row,actual):
    from core.native_weapon_state_registration import MEMBERS
    if not registered(row):
        return False
    member=MEMBERS[row["path"]]
    return actual==dict(row,bytes=member[4],sha256=member[5])


def render(rows,read_sprite,checkpoint):
    from core.native_weapon_state_registration import LAYOUTS, MEMBERS, SPRITES
    rendered={}
    for row in rows:
        if not registered(row):
            continue
        checkpoint()
        name=row["weapon_value"]
        if name=="weapon_locked":
            image=lock_mask()
        else:
            layout=LAYOUTS[name]
            source=layout["source"]
            raw=read_sprite(source)
            if not matches_png(raw, SPRITES[source]):
                continue
            with Image.open(BytesIO(raw)) as sprite:
                image=badge(sprite,layout)
        with image, BytesIO() as buf:
            image.save(buf,"PNG")
            raw=buf.getvalue()
        member=MEMBERS[row["path"]]
        if (len(raw),sha256(raw).hexdigest()) == member[4:6]:
            rendered[row["path"]]=raw
    return rendered


def state_error(asset, raw):
    from core.native_weapon_state_registration import MEMBERS
    from core.scanner_session import ScannerError
    member=MEMBERS.get(asset.path)
    if not member or asset.sha256==member[3]:
        return None
    if ((asset.identity,asset.bytes,asset.sha256)!=(member[1],member[4],member[5]) or
            (len(raw),sha256(raw).hexdigest())!=member[4:6]):
        raise ScannerError("asset_manifest_invalid","weapon state template changed")
    return member[6]
