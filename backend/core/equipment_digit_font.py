"""Render equipment level text from the installed typeface and local layout."""
from io import BytesIO

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from core.native_sampled_digits import _distance_to


def font_fields(font_bytes, face_size, text, separate_counter=False):
    """A glyph counter is the enclosed space inside a character such as zero."""
    font = ImageFont.truetype(BytesIO(font_bytes), face_size)
    left, top, right, bottom = font.getbbox(text)
    with Image.new('L', (right-left, bottom-top)) as canvas:
        ImageDraw.Draw(canvas).text((-left,-top), text, font=font, fill=255)
        with canvas.crop(canvas.getbbox()) as tight:
            mask = np.pad(np.asarray(tight) >= 128, 12)
    def distance(bits):
        return _distance_to(~bits) - _distance_to(bits)
    if not separate_counter:
        return (distance(mask),)
    with Image.fromarray(mask.astype(np.uint8)*255) as enclosed:
        ImageDraw.floodfill(enclosed, (0,0), 127)
        holes = np.asarray(enclosed) == 0
    if not holes.any():
        raise ValueError('missing font counter')
    return distance(mask | holes), distance(holes)


def plane(field, x, y, params):
    a,b,c,d,e,f,offset,slope_x,slope_y,quad_x,quad_y = params[:11]
    cross = x*y
    u = np.clip(a*x+b*y+c+quad_x*cross,0,field.shape[1]-1.001)
    v = np.clip(d*x+e*y+f+quad_y*cross,0,field.shape[0]-1.001)
    i,j = u.astype(int),v.astype(int)
    fx,fy = u-i,v-j
    top = (1-fx)*field[j,i] + fx*field[j,i+1]
    bottom = (1-fx)*field[j+1,i] + fx*field[j+1,i+1]
    return (1-fy)*top + fy*bottom + offset + slope_x*x + slope_y*y


def coverage(signal, width):
    return 1/(1+np.exp(np.clip(-signal/width,-320,320)))


def shade(fields, size, params):
    w,h = size
    y,x = np.indices((h,w))
    x,y = (x+.5)/w-.5, (y+.5)/h-.5
    return shade_at(fields,x,y,params)


def shade_at(fields,x,y,params):
    alpha = coverage(plane(fields[0],x,y,params),params[11])
    if len(fields)==2:
        # Keep the inner and outer outlines of the font, with their own scale and centre.
        sx,sy,dx,dy,inner_weight,inner_width = params[14:20]
        inner = list(params[:11])
        inner[6] = inner_weight
        alpha *= 1-coverage(plane(fields[1],sx*x+dx,sy*y+dy,inner),inner_width)
    return params[12] + (params[13]-params[12])*alpha


def atlas(fields,size,params,sampling):
    w,h=size
    sx,sy,ox,oy=sampling
    y,x=np.indices((h,w))
    ix,iy=np.floor((x-ox)/sx),np.floor((y-oy)/sy)
    x0,y0=ix*sx+ox,iy*sy+oy
    fx,fy=(x-x0)/sx,(y-y0)/sy
    def pixel(dx,dy):
        return shade_at(fields,(x0+dx+.5)/w-.5,(y0+dy+.5)/h-.5,params)
    top=(1-fx)*pixel(0,0)+fx*pixel(sx,0)
    bottom=(1-fx)*pixel(0,sy)+fx*pixel(sx,sy)
    return (1-fy)*top+fy*bottom


def render(fields, size, params):
    gray = np.uint8(np.clip(np.rint(shade(fields,size,params)),0,255))
    with Image.fromarray(gray) as image, BytesIO() as stream:
        image.save(stream,format='PNG')
        return stream.getvalue()


def oval_coverage(x,y,shape):
    cx,cy,width,height,rx,ry,power,slant,softness = shape
    u = np.maximum(0,(np.abs(x-cx-slant*(y-cy))-(width-rx))/rx)
    v = np.maximum(0,(np.abs(y-cy)-(height-ry))/ry)
    return coverage(1-(u**power+v**power)**(1/power), 1/softness)


def oval(size, shape):
    sx,sy,ox,oy = shape[18:22]
    y,x = np.indices(size[::-1])
    x0 = np.floor((x-ox)/sx)*sx+ox
    y0 = np.floor((y-oy)/sy)*sy+oy
    fx,fy = (x-x0)/sx,(y-y0)/sy
    def ink(u,v):
        return oval_coverage(u,v,shape[:9])*(1-oval_coverage(u,v,shape[9:18]))
    top = (1-fx)*ink(x0,y0)+fx*ink(x0+sx,y0)
    bottom = (1-fx)*ink(x0,y0+sy)+fx*ink(x0+sx,y0+sy)
    return shape[22]+(shape[23]-shape[22])*((1-fy)*top+fy*bottom)


def recipe_png(recipe, font):
    size = tuple(recipe['size'])
    if recipe.get('oval'):
        values = oval(size,recipe['oval'])
    else:
        p = recipe['parameters']
        fields = font_fields(font,recipe['em'],recipe['character'],len(p)==20)
        if recipe.get('sampling'):
            values = atlas(fields,size,p,recipe['sampling'])
        else:
            values = shade(fields,size,p)
    with Image.fromarray(np.uint8(values.round().clip(0,255))) as img, BytesIO() as buffer:
        img.save(buffer,format='PNG')
        return buffer.getvalue()
