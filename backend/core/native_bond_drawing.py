"""Draw the navy rank lettering and the two visible edges of the heart."""
from io import BytesIO

from PIL import Image, ImageDraw, ImageFont

from core import native_sampled_digits as sampled
from core.recognition_image_ops import normalize_mask


def font_tile(font, digit, size, threshold):
    box = font.getbbox(digit)
    with Image.new('L',(box[2]-box[0],box[3]-box[1])) as glyph:
        ImageDraw.Draw(glyph).text((-box[0],-box[1]),digit,font=font,fill=255)
        with glyph.crop(glyph.getbbox()) as ink, ink.resize(size,Image.Resampling.LANCZOS) as scaled:
            return scaled.point(lambda p: 255 if p>=threshold else 0)


def whole(spec, fonts):
    size, letters, edges = spec
    with Image.new('L',tuple(size)) as canvas:
        draw = ImageDraw.Draw(canvas)
        for x0,y0,x1,y1 in edges:
            draw.line((x0,y0,x1,y1),fill=255)
        for name, digit, x,y,w,h,threshold in letters:
            font = ImageFont.truetype(BytesIO(fonts[name]),96)
            with font_tile(font,digit,(w,h),threshold) as patch:
                canvas.paste(255,(x,y),patch)
        with BytesIO() as stream:
            canvas.save(stream,format='PNG')
            return stream.getvalue()


def framed_rank(spec, fonts):
    """Draw the registered layout using separate numeral and heart-edge geometry."""
    import numpy as np
    size, bounds, letters, edges = spec
    with Image.new('L', tuple(size)) as canvas:
        for name, char, x, y, w, h, coefficients, *font_size in letters:
            layout = [name, font_size[0] if font_size else 48, char, w, h, (w, h), coefficients]
            with Image.open(BytesIO(single(layout, fonts, positioned=True))) as glyph:
                canvas.paste(255, (x, y), glyph)
        pen = ImageDraw.Draw(canvas)
        for start, end, coefficients, base in edges:
            curve = [(round(float(np.polyval(coefficients, y))), y) for y in range(start, end + 1)]
            pen.line(curve, fill=255, width=1)
            if base is not None:
                pen.ellipse(tuple(base), fill=255)
        with canvas.crop(tuple(bounds)) as cropped, Image.new('L', tuple(size)) as result:
            factor = min((size[0]-4)/cropped.width, (size[1]-4)/cropped.height)
            projected = max(1, round(cropped.width*factor)), max(1, round(cropped.height*factor))
            with cropped.resize(projected, Image.Resampling.NEAREST) as glyph:
                result.paste(glyph, ((size[0]-projected[0])//2, (size[1]-projected[1])//2))
            with BytesIO() as stream:
                result.save(stream, format='PNG')
                return stream.getvalue()


def single(spec, fonts, *, positioned=False):
    import numpy as np
    name,em,digit,width,height,size,p = spec
    font = ImageFont.truetype(BytesIO(fonts[name]),em)
    field = sampled._outline(font,digit)
    y,x = np.indices((height,width))
    x,y = (x+.5)/width-.5,(y+.5)/height-.5
    t = np.column_stack([v.ravel() for v in (x,y,np.ones_like(x),x*y,x*x,y*y,x*x*y,x*y*y)])
    u = np.clip(t@p[:8],0,field.shape[1]-1.001)
    v = np.clip(t@p[8:16],0,field.shape[0]-1.001)
    i,j=u.astype(int),v.astype(int)
    fx,fy=u-i,v-j
    top=(1-fx)*field[j,i]+fx*field[j,i+1]
    bottom=(1-fx)*field[j+1,i]+fx*field[j+1,i+1]
    distance=(1-fy)*top+fy*bottom+t[:,:6]@p[16:22]
    if len(p)>22:
        # Smooth stroke-thickness adjustment over the same source font outline.
        # Linear and quadratic terms are already present in the preceding fit.
        cx=np.polynomial.chebyshev.chebvander(2*x.ravel(),3)
        cy=np.polynomial.chebyshev.chebvander(2*y.ravel(),3)
        higher=np.column_stack([cx[:,i]*cy[:,j] for i in range(4) for j in range(4) if i+j>=3])
        distance+=higher@p[22:]
    ink=distance>=0
    with Image.fromarray(ink.reshape(height,width).astype('uint8')*255) as raw:
        if positioned=='grid':
            factor=min((size[0]-4)/width,(size[1]-4)/height)
            scaled=max(1,round(width*factor)),max(1,round(height*factor))
            with Image.new('L',tuple(size)) as canvas,raw.resize(scaled,Image.Resampling.NEAREST) as glyph,BytesIO() as stream:
                canvas.paste(glyph,((size[0]-scaled[0])//2,(size[1]-scaled[1])//2))
                canvas.save(stream,format='PNG')
                return stream.getvalue()
        if positioned:
            with BytesIO() as stream:
                raw.save(stream,format='PNG')
                return stream.getvalue()
        mask=normalize_mask(raw,size=tuple(size))
        if mask is None:return b''
        with mask,BytesIO() as stream:
            mask.save(stream,format='PNG')
            return stream.getvalue()
