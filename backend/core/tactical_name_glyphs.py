"""Isolated known-name matcher using synthetic Korean glyphs. No screenshot references."""
from functools import lru_cache
from io import BytesIO
from math import ceil
from string import ascii_letters, digits

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def alternatives(c):
    n = ord(c) - 0xac00
    if 0 <= n < 11172:
        first, rest = divmod(n, 588)
        mid, last = divmod(rest, 28)
        for i in range(19):
            if i != first:
                yield chr(0xac00 + 588*i + 28*mid + last)
        for j in range(21):
            if j != mid:
                yield chr(0xac00 + 588*first + 28*j + last)
        for k in range(28):
            if k != last:
                yield chr(0xac00 + 588*first + 28*mid + k)
    elif c in ascii_letters + digits:
        yield from (n for n in ascii_letters + digits if n != c)


def dice(a, b):
    return float(2 * np.minimum(a,b).sum() / max(1, a.sum()+b.sum()))


class NameReader:
    def __init__(self, font_bytes, words):
        self.data = font_bytes
        self.words = tuple(dict.fromkeys(words))
        self.font = lru_cache(maxsize=8)(self._font)
        self.label = lru_cache(maxsize=128)(self._label)
        # Hangul syllables and decimal digits have explicit rival sets.
        self.allowed = {w for w in self.words if 0<len(w)<=32 and all(0xac00<=ord(c)<0xac00+11172 or c in ascii_letters+digits
                         for c in w)}

    def _font(self, em):
        return ImageFont.truetype(BytesIO(self.data),em)

    def _label(self, word, scale, phase, layout):
        if layout=="source":
            em, project, tracking=96,scale/2,-6
        else:
            # The original independent reference was rasterized on the 2560x1440 design surface.
            reference_scale=2560/2960
            em, project, tracking=round(48*reference_scale),scale/reference_scale,0
        font=self.font(em)
        steps=[font.getlength(c)+tracking for c in word]
        pad=ceil(em*.15)
        start=pad+phase[0]/project
        baseline=ceil(em*1.14)+phase[1]/project
        canvas=Image.new("L",(ceil(sum(steps))+pad*3,ceil(em*1.55)))
        draw=ImageDraw.Draw(canvas)
        if layout=="plain":
            draw.text((start,baseline),word,font=font,anchor="ls",fill=255)
        cuts=[]
        pen=start
        for c,step in zip(word,steps):
            cuts.append(round(pen*project))
            if layout=="source":
                draw.text((pen,baseline),c,font=font,anchor="ls",fill=255)
            pen+=step
        w,h=int(canvas.width*project),int(canvas.height*project)
        resized=canvas.resize((w,h),Image.Resampling.LANCZOS,box=(0,0,w/project,h/project))
        mask=np.asarray(resized,dtype=np.float32)/255
        yy,xx=np.where(mask>.5)
        if not len(xx):
            return None
        return mask,(xx.min(),yy.min(),xx.max()+1,yy.max()+1),[0,*cuts[1:],w]

    def align(self,word,ink,box,scale,layout):
        left,top,right,bottom=box
        height,width=ink.shape
        best=0.
        evidence=None
        for phase in ((0,0),(.5,0),(0,.5),(.5,.5)):
            ref=self.label(word,scale,phase,layout)
            if ref is None:
                continue
            tmpl,(l,t,r,b),cuts=ref
            if abs((r-l)-(right-left))>3 or abs((b-t)-(bottom-top))>3:
                continue
            h,w=tmpl.shape
            for dx in (-1,0,1):
                for dy in (-1,0,1):
                    x,y=left-l+dx,top-t+dy
                    x1,x2=max(0,x),min(width,x+w)
                    y1,y2=max(0,y),min(height,y+h)
                    if x1>=x2 or y1>=y2:
                        continue
                    seen=np.zeros_like(tmpl)
                    seen[y1-y:y2-y,x1-x:x2-x]=ink[y1:y2,x1:x2]
                    score=min(dice(seen[:,a:b],tmpl[:,a:b]) for a,b in zip(cuts,cuts[1:]))
                    if score>best:
                        best=score
                        evidence=phase,seen,cuts,tmpl,layout
        return best,evidence

    def proof(self, word, scale, alignment):
        phase,seen,cuts,ref,layout=alignment
        worst_advantage=1.
        for i,char in enumerate(word):
            col=slice(cuts[i],cuts[i+1])
            a,b=seen[:,col],ref[:,col]
            for other in alternatives(char):
                variant=self.label(word[:i]+other+word[i+1:],scale,phase,layout)
                if variant is None:
                    return 0.
                alt=variant[0][:,col]
                if alt.shape[1]<b.shape[1]:
                    alt=np.pad(alt,((0,0),(0,b.shape[1]-alt.shape[1])))
                delta=abs(b-alt)
                mass=float(delta.sum())
                if mass<.75:
                    return 0.
                edge=float(((abs(a-alt)-abs(a-b))*delta).sum()/mass)
                worst_advantage=min(worst_advantage,edge)
                if worst_advantage<.035:
                    return worst_advantage
        return worst_advantage

    def read(self,image,scale):
        if not self.allowed or not .35 <= scale <= 1.2:
            return None,0,0
        rgb=np.asarray(image.convert("RGB"),dtype=np.float32)
        neutral=np.ptp(rgb,axis=2)<55
        light=rgb.max(axis=2)
        paper=light[neutral & (light>=205)]
        if not paper.size:
            return None,0,0
        background=float(np.median(paper))
        ink=np.where(neutral,np.clip((background-light)/(background-61),0,1),0)
        ink[ink<.035]=0
        expected_pen=(526.7027290963-462)*scale/(1280/2960)
        start=max(0,int(expected_pen-1.5*48*scale))
        if start and np.any(ink[:,start-1:start+1]>.5):
            return None,0,0
        ink[:,:start]=0
        yy,xx=np.where(ink>.5)
        if not len(xx) or xx.min()==0 or xx.max()==image.width-1 or yy.min()==0 or yy.max()==image.height-1:
            return None,0,0
        # Korean lobby rows share a left-aligned pen. Reject a surviving suffix
        # in the wrong column even when its glyphs spell another enrolled name.
        if abs(xx.min()-expected_pen)>1+.30*48*scale:
            return None,0,0
        box=(xx.min(),yy.min(),xx.max()+1,yy.max()+1)
        scored=[]
        for word in self.words:
            if not 1<=len(word)<=32:
                continue
            best=0.
            for layout in ("source","plain"):
                score,alignment=self.align(word,ink,box,scale,layout)
                if score<.88 or word not in self.allowed:
                    best=max(best,score)
                    continue
                edge=self.proof(word,scale,alignment)
                # A contradicted stroke supplies negative evidence even for a very similar word.
                supported=max(0.,score+min(0.,edge))
                best=max(best,supported)
                if edge>=.035:
                    scored.append((word,score,edge,layout))
            scored.append((word,best,None,None))
        winners={w for w,s,e,_ in scored if e is not None}
        if len(winners)!=1:
            return None,0,0
        word=winners.pop()
        score,edge=max((s,e) for w,s,e,_ in scored if w==word and e is not None)
        competitor=max((s for w,s,_,_ in scored if w!=word),default=0.)
        margin=min(edge,score-competitor)
        return (word if margin>=.035 else None),score,max(0.,margin)
