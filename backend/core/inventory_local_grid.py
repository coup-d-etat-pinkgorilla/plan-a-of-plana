"""Certify slot-level control flow for locally regenerated Korean icon variants."""
from hashlib import sha256
from io import BytesIO
import numpy as np
from PIL import Image

from core import inventory_grid_proof as proof
from core.native_kr_grid import installed_recipe
from core.scanner_matching import Match, TemplateMatcher
from core.scanner_session import ScannerError
from core.recognition_image_ops import image_similarity

SCALE = 96*96*3*255


def _vector(image,trim):
    with image.convert('RGB') as rgb:
        region=TemplateMatcher._center(rgb,trim)
        try:
            with region.resize((96,96),Image.Resampling.BILINEAR) as small:
                return np.asarray(small,dtype=np.int16).reshape(-1)
        finally:
            if region is not rgb:region.close()


class LocalGrid:
    @classmethod
    def from_catalog(cls,catalog,matcher):
        if not hasattr(catalog,'load'):
            return None
        native=catalog.load().get('source_version')=='user-local-native-v1'
        sources=installed_recipe()['items']
        rows=catalog.assets('inventory','inventory-template')
        changed=False
        for row in rows:
            spec=sources.get(row.identity)
            if spec is None or row.path!=spec['path']:continue
            if row.sha256!=spec['original']:
                if (row.sha256,row.bytes)==(spec['local'],spec['length']):
                    changed=True
                elif native or getattr(row,'source_path',None)=='generated/public-inventory-art-v1/jp/'+row.identity:
                    raise ScannerError('asset_manifest_invalid','unregistered Korean grid variant')
        return cls(catalog,matcher,sources,rows) if changed else None

    def __init__(self,catalog,matcher,sources,rows):
        self.catalog,self.matcher,self.sources,self.rows=catalog,matcher,sources,rows
        self.decoded={}

    def _decode(self,row):
        key=(row.path,row.sha256)
        if key not in self.decoded:
            with self.catalog.resolve(row.path).open('rb') as f:
                raw=f.read(row.bytes+1)
            if len(raw)!=row.bytes or sha256(raw).hexdigest()!=row.sha256:
                raise ScannerError('asset_manifest_invalid','Korean grid comparator source changed')
            spec=self.sources.get(row.identity)
            error=(spec['error'] if spec and row.path==spec['path'] and row.sha256!=spec['original']
                   else (0,0))
            with Image.open(BytesIO(raw)) as im, im.convert('RGB') as rgb, rgb.resize((96,96),Image.Resampling.BILINEAR) as prepared:
                self.decoded[key]=(_vector(prepared,0.),_vector(prepared,.15),error)
        return self.decoded[key]

    def _scores(self,crop,allowed):
        # Max across observations of the same catalog identity, as in TemplateMatcher.
        rows=[row for row in self.rows if allowed is None or row.identity in allowed]
        ids=list(dict.fromkeys(row.identity for row in rows))
        indices={key:i for i,key in enumerate(ids)}
        ids=np.asarray(ids,dtype=object)
        take=np.asarray([indices[row.identity] for row in rows],dtype=int)
        values=[self._decode(row) for row in rows]
        stages=[]
        for t,trim in ((0,0.),(1,.15)):
            q=_vector(crop,trim)
            dist=np.asarray([np.abs(v[t]-q).sum(dtype=np.int32) for v in values],dtype=np.int32)
            delta=np.asarray([v[2][t] for v in values],dtype=np.int32)
            ranges=proof.intervals(ids,dist,delta)
            def maximum(data):
                result=np.zeros(len(ids))
                np.maximum.at(result,take,data)
                return result
            stages.append((proof.Scores(ids,maximum(ranges.low),maximum(ranges.high)), maximum(1-dist/SCALE)))
        user={}
        if self.matcher.user_templates:
            center=TemplateMatcher._center(crop,.15)
            try:
                for key,im in self.matcher.user_templates.values():
                    if allowed is not None and key not in allowed:continue
                    with TemplateMatcher._center(im,.15) as sample:
                        user[key]=max(user.get(key,0.),image_similarity(center,sample))
            finally:
                center.close()
        return stages,user

    def membership(self,crop,allowed,threshold,margin,outside):
        with self.matcher._lock:
            stages,user=self._scores(crop,None)
        states=proof.global_gate(stages[1][0],user,allowed,threshold,margin,outside)
        return next(iter(states)) if len(states)==1 else 'undetermined'

    def read(self,crop,allowed,threshold,margin,detail_required,no_detail_port,floor):
        with self.matcher._lock:
            (full,center),user=self._scores(crop,allowed)
        states=proof.slot(center[0],full[0],user,threshold,margin,detail_required=detail_required,
                          no_detail_port=no_detail_port,floor=floor)
        if len(states)!=1:return 'undetermined',None
        kind,key=states.pop()
        if key is None:return kind,None
        scores,nominal=center if kind in ('grid_icon_template','user_confirmed_grid_sample') else full
        ranked=dict(zip(scores.ids,nominal))
        if kind=='user_confirmed_grid_sample':
            for k,v in user.items():ranked[k]=max(ranked.get(k,0.),v)
            score=user[key]
            if ranked[key]>score:return 'undetermined',None
        else:
            score=ranked[key]
        difference=score-max((v for k,v in ranked.items() if k!=key),default=0.)
        positive=score>=threshold and difference>=margin
        if difference<0 or positive!=(kind!='review') or (no_detail_port and score<floor):
            return 'undetermined',None
        return kind,Match(key,score,difference,'user_confirmed' if kind=='user_confirmed_grid_sample' else 'bundled')
