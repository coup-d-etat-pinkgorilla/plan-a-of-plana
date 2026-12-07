"""Closed R3/R4 observations. No free text, paths, native calls or persistence."""
from copy import deepcopy
from hashlib import sha256
from io import BytesIO
from math import isfinite
from threading import RLock
from PIL import Image

STAGES = ('capture','identity','basic','weapon_state','weapon_detail','equipment','forms','navigation','assemble')
CODES = ('matcher_failed','identity_unconfirmed','capture_failed','capture_timeout','input_focus_changed','input_unavailable','user_input_detected','panel_wrong_start','panel_open_failed','panel_unconfirmed','panel_read_failed','navigation_limit','navigation_unconfirmed','cancelled','unknown')
ROI_NAMES = ('identity_illustration','weapon_state','weapon_star','weapon_level','bond_heart',
             'bond_1_1','bond_2_1','bond_2_2','bond_3_1','bond_3_2','bond_3_3')
# Pinned public ROI spec v1, no user-editable coordinates accepted for export.
REGISTERED_REGIONS = {'identity_illustration': {'x1': 0.1593, 'y1': 0.0653, 'x2': 0.412, 'y2': 0.4333}, 'weapon_state': {'x1': 0.6009, 'y1': 0.7, 'x2': 0.6232, 'y2': 0.7381}, 'weapon_star': {'x1': 0.772, 'y1': 0.704, 'x2': 0.852, 'y2': 0.742}, 'weapon_level': {'points_ratio': [{'x': 0.631438, 'y': 0.63607}, {'x': 0.647037, 'y': 0.63607}, {'x': 0.645088, 'y': 0.65553}, {'x': 0.629537, 'y': 0.65553}], 'output_size': [64, 48], 'center_trim_pixels': 1}, 'bond_heart': {'x1': 0.033, 'y1': 0.765, 'x2': 0.056, 'y2': 0.825}, 'bond_1_1': {'roi': 'affectionlevel_1digit_digit1', 'shape': 'rectangle', 'points_ratio': [{'x': 0.040234375, 'y': 0.7868055555555555}, {'x': 0.046875, 'y': 0.7868055555555555}, {'x': 0.046875, 'y': 0.8048611111111111}, {'x': 0.040234375, 'y': 0.8048611111111111}]}, 'bond_2_1': {'roi': 'affectionlevel_digit1', 'shape': 'rectangle', 'points_ratio': [{'x': 0.037109375, 'y': 0.7868055555555555}, {'x': 0.04375, 'y': 0.7868055555555555}, {'x': 0.04375, 'y': 0.8048611111111111}, {'x': 0.037109375, 'y': 0.8048611111111111}]}, 'bond_2_2': {'roi': 'affectionlevel_digit2', 'shape': 'rectangle', 'points_ratio': [{'x': 0.04375, 'y': 0.7868055555555555}, {'x': 0.050390625, 'y': 0.7868055555555555}, {'x': 0.050390625, 'y': 0.8048611111111111}, {'x': 0.04375, 'y': 0.8048611111111111}]}, 'bond_3_1': {'roi': 'affectionlevel_3digit_digit1', 'shape': 'rectangle', 'points_ratio': [{'x': 0.03359375, 'y': 0.7868055555555555}, {'x': 0.040234375, 'y': 0.7868055555555555}, {'x': 0.040234375, 'y': 0.8048611111111111}, {'x': 0.03359375, 'y': 0.8048611111111111}]}, 'bond_3_2': {'roi': 'affectionlevel_3digit_digit2', 'shape': 'rectangle', 'points_ratio': [{'x': 0.040234375, 'y': 0.7868055555555555}, {'x': 0.046875, 'y': 0.7868055555555555}, {'x': 0.046875, 'y': 0.8048611111111111}, {'x': 0.040234375, 'y': 0.8048611111111111}]}, 'bond_3_3': {'roi': 'affectionlevel_3digit_digit3', 'shape': 'rectangle', 'points_ratio': [{'x': 0.046875, 'y': 0.7868055555555555}, {'x': 0.053515625, 'y': 0.7868055555555555}, {'x': 0.053515625, 'y': 0.8048611111111111}, {'x': 0.046875, 'y': 0.8048611111111111}]}}
REASONS = ('not_captured','not_supported','consent_off','limit_exceeded','unsafe_region','expired')
STATUSES = ('ok','inferred','uncertain','region_missing','skipped','partial','unknown')
SOURCES = ('student_star_gate','basic_weapon_state_template','basic_weapon_lock_template','weapon_unlock_pending',
 'basic_weapon_star_slots','weapon_menu_star_template','weapon_menu_level_template','panel_value_conflict',
 'relationship_rank_studio_position_bank','relationship_rank_digit_glyph','relationship_rank_whole_bank',
 'relationship_rank_glyph','numeric_reader_conflict','independent_numeric_conflict','relationship_rank_studio_position_bank_user_confirmed','relationship_rank_studio_position_bank_session_calibrated','unknown')

def obj(**properties):
    return dict(type='object', properties=properties, required=list(properties), additionalProperties=False)
def enum(*values):return {'enum':list(values)}
def integer(low,high):return dict(type='integer',minimum=low,maximum=high)
def array(items,limit):return dict(type='array',items=items,maxItems=limit)
def nullable(schema):return {'anyOf':[{'type':'null'},schema]}
SCORE=dict(type='number',minimum=0,maximum=1)
BOOL={'type':'boolean'}
SID=nullable({'type':'string','maxLength':128,'pattern':'^[a-z0-9_]+(?:#[1-9][0-9]*)?$','format':'student-ref'})
DIGIT=obj(value=nullable(integer(0,9)),score=nullable(SCORE),margin=nullable(SCORE))
READ=obj(value=nullable(integer(0,100)),status=enum(*STATUSES),source=enum(*SOURCES),confidence=nullable(SCORE))
IDENTITY=obj(candidates=array(obj(student_id=SID,score=nullable(SCORE)),2),score=nullable(SCORE),margin=nullable(SCORE),
 source=enum('student_texture_template','student_texture_attribute_form','unknown'),scope=enum('full','conditional'),basic_verified=BOOL)
BOND=obj(layouts=array(obj(layout=integer(1,3),digits=array(DIGIT,3),rank=nullable(integer(1,100)),score=nullable(SCORE),margin=nullable(SCORE),
 sample_kind=enum('bundled','user_confirmed','session_calibrated'),bundled_conflict=BOOL),3),
 heart_ratio=nullable(SCORE),independent_rank=nullable(integer(1,100)),conflict=BOOL,result=READ)
WEAPON=obj(student_star=nullable(integer(1,5)),state=enum(None,'weapon_equipped','weapon_unlocked_not_equipped','no_weapon_system','weapon_locked'),
 status=enum(*STATUSES),source=enum(*SOURCES),confidence=nullable(SCORE),
 slots=array(obj(occupancy=SCORE,similarity=SCORE),4),detail_needed=BOOL,detail_opened=BOOL,detail_attempts=integer(0,3),
 detail_result=enum('not_needed','not_supported','pending','confirmed','unresolved','failed'),restore=enum('not_attempted','basic','failed','unknown'),
 level=nullable(READ),star=nullable(READ))
ROI=obj(name=enum(*ROI_NAMES),spec_version={'const':1,'type':'integer'},crop_available=BOOL,
 unavailable_reason=nullable(enum(*REASONS)),source_size=nullable(array(integer(1,16384),2)),size=nullable(array(integer(1,512),2)),
 bytes=nullable(integer(1,512*1024)),sha256=nullable({'type':'string','pattern':'^[0-9a-f]{64}$'}))
for key in ('source_size','size'):
    ROI['properties'][key]['anyOf'][1]['minItems']=2

COMMON=dict(version={'const':1,'type':'integer'},generation=integer(1,2147483647),visit_index=integer(1,1500),
 completed_visits=integer(0,1500),stage=enum(*STAGES),attempt=integer(1,3),student_id=SID)
PANEL_FAILURES = ('panel_open_failed', 'panel_restore_failed')
CONTROL_CODES = ('section_stopped', 'capture_authority_needed')
SCANNER_CAUSE_CODES = (*CODES, 'panel_restore_failed', 'panel_student_changed',
    'panel_target_changed', 'panel_timeout', 'panel_active', 'panel_not_active',
    'input_geometry_changed', 'input_section_unavailable', 'input_release_failed', 'input_failed')
CAUSE = obj(kind=enum('scanner', 'control', 'io', 'value', 'type', 'key', 'unknown'),
            code=enum(*SCANNER_CAUSE_CODES, *CONTROL_CODES))
RECOVERY = obj(version={'const':1, 'type':'integer'},
               causes={**array(CAUSE, 4), 'minItems':1}, truncated=BOOL)
from core.weapon_panel_diagnostics import schema as weapon_panel_schema
WEAPON['properties']['panel_trace'] = weapon_panel_schema(CAUSE)
FAILURE=obj(**COMMON,error_kind=enum('io','value','type','key','capture','input','unknown'),error_code=enum(*CODES, 'panel_restore_failed'))
FAILURE['properties']['recovery'] = RECOVERY  # Optional for legacy and unrelated failures.
ATTEMPT=obj(**COMMON,identity=nullable(IDENTITY),weapon=nullable(WEAPON),bond=nullable(BOND),rois=array(ROI,len(ROI_NAMES)))
OBSERVATIONS=obj(version={'const':1,'type':'integer'},generation=integer(1,2147483647),discarded_count=integer(0,1500),attempts=array(ATTEMPT,32))

def validate(value,schema):
    """Validate the small closed schema vocabulary; reject bool-as-int and nonfinite scores."""
    import re
    if 'anyOf' in schema:
        for part in schema['anyOf']:
            try:return validate(value,part)
            except ValueError:pass
        raise ValueError('invalid recognition diagnostic')
    kind=schema.get('type')
    ok={'null':lambda:value is None,'boolean':lambda:type(value) is bool,
        'integer':lambda:type(value) is int,'number':lambda:type(value) in (int,float) and isfinite(value),
        'string':lambda:type(value) is str,'array':lambda:type(value) is list,'object':lambda:type(value) is dict}
    if kind and not ok[kind]():raise ValueError('invalid recognition diagnostic')
    if 'const' in schema and value!=schema['const']:raise ValueError('invalid recognition diagnostic')
    if 'enum' in schema and not any(type(value) is type(x) and value==x for x in schema['enum']):raise ValueError('invalid recognition diagnostic')
    if kind in ('integer','number') and not schema.get('minimum',-float('inf'))<=value<=schema.get('maximum',float('inf')):raise ValueError('invalid recognition diagnostic')
    if kind=='string':
        if len(value)>schema.get('maxLength',10000) or ('pattern' in schema and re.fullmatch(schema['pattern'],value) is None):raise ValueError('invalid recognition diagnostic')
        if schema.get('format')=='student-ref':
            from core.scanner_diagnostics import student_ref
            if student_ref(value)!=value:raise ValueError('invalid recognition diagnostic')
    if kind=='array':
        if not schema.get('minItems',0)<=len(value)<=schema['maxItems']:raise ValueError('invalid recognition diagnostic')
        if schema.get('uniqueItems') and any(item in value[:index] for index,item in enumerate(value)):
            raise ValueError('invalid recognition diagnostic')
        for item in value:validate(item,schema['items'])
    if kind=='object':
        if not set(schema['required']) <= set(value) <= set(schema['properties']):
            raise ValueError('invalid recognition diagnostic')
        for key in value:validate(value[key],schema['properties'][key])
    if schema is CAUSE:
        codes = (SCANNER_CAUSE_CODES if value['kind'] == 'scanner' else
                 CONTROL_CODES if value['kind'] == 'control' else ('unknown',))
        if value['code'] not in codes:
            raise ValueError('invalid recovery cause')
    if schema is FAILURE and 'recovery' in value and value['error_code'] not in PANEL_FAILURES:
        raise ValueError('unexpected recovery diagnostic')
    if schema is OBSERVATIONS:
        seen=set()
        for row in value['attempts']:
            if row['generation']!=value['generation'] or row['visit_index'] in seen or row['completed_visits']>=row['visit_index']:raise ValueError('invalid recognition diagnostic')
            seen.add(row['visit_index']);names=set()
            for roi in row['rois']:
                if roi['name'] in names:raise ValueError('invalid recognition diagnostic')
                names.add(roi['name'])
                if any(roi[k] is not None and len(roi[k])!=2 for k in ('size','source_size')):raise ValueError('invalid recognition diagnostic')
                if roi['crop_available']:
                    if roi['unavailable_reason'] is not None or any(roi[k] is None for k in ('source_size','size','bytes','sha256')):raise ValueError('invalid recognition diagnostic')
                elif roi['unavailable_reason'] is None or any(roi[k] is not None for k in ('size','bytes','sha256')):raise ValueError('invalid recognition diagnostic')
    return deepcopy(value)

def score(value):return float(value) if type(value) in (int,float) and isfinite(value) and 0<=value<=1 else None

def read(observation):
    value=getattr(observation,'value',None)
    return dict(value=value if type(value) is int and 0<=value<=100 else None,
        status=getattr(observation,'status','unknown') if getattr(observation,'status',None) in STATUSES else 'unknown',
        source=getattr(observation,'source','unknown') if getattr(observation,'source',None) in SOURCES else 'unknown',
        confidence=score(getattr(observation,'confidence',None)))


def _cause_entry(error):
    from core.cooperative_input import SectionStopped
    from core.cooperative_native import _CaptureAuthorityNeeded
    from core.scanner_session import ScannerError

    if isinstance(error, ScannerError):
        code = error.code if type(error.code) is str and error.code in SCANNER_CAUSE_CODES else 'unknown'
        return dict(kind='scanner', code=code)
    if isinstance(error, SectionStopped):
        return dict(kind='control', code='section_stopped')
    if isinstance(error, _CaptureAuthorityNeeded):
        return dict(kind='control', code='capture_authority_needed')
    for typ, kind in ((OSError, 'io'), (ValueError, 'value'), (TypeError, 'type'), (KeyError, 'key')):
        if isinstance(error, typ):
            return dict(kind=kind, code='unknown')
    return dict(kind='unknown', code='unknown')


def _recovery(error):
    cause = error.__cause__
    if cause is None:
        return None
    seen = {id(error)}
    chain = []
    while cause is not None and id(cause) not in seen and len(chain) < 4:
        seen.add(id(cause))
        chain.append(_cause_entry(cause))
        cause = cause.__cause__
    if not chain:
        return None
    return dict(version=1, causes=chain, truncated=cause is not None)

class RecognitionTrace:
    """Session-owned bounded memory; matcher workers never retain another generation's sink."""
    def __init__(self,generation):
        self.generation=generation;self.rows=[];self.images={};self.failure=None
        self.discarded=0;self.serial=0;self.completed=0;self.lock=RLock();self.expired=False
    @property
    def current(self):return self.rows[-1] if self.rows else None
    def begin(self):
        with self.lock:
            if self.expired:return
            self.serial+=1
            if len(self.rows)==32:
                old=self.rows.pop(0);self.discarded+=1
                for name in ROI_NAMES:self.images.pop((old['visit_index'],name),None)
            self.failure=None
            self.rows.append(dict(version=1,generation=self.generation,visit_index=self.serial,completed_visits=self.completed,
                stage='capture',attempt=1,student_id=None,identity=None,weapon=None,bond=None,
                rois=[dict(name=name,spec_version=1,crop_available=False,unavailable_reason='not_captured',
                    source_size=None,size=None,bytes=None,sha256=None) for name in ROI_NAMES]))
    def stage(self,value):
        with self.lock:
            if self.current and value in STAGES:self.current['stage']=value
    def fail(self,error):
        with self.lock:
            if not self.current:self.begin()
            if self.failure is not None:return
            code=getattr(error,'code','matcher_failed');code=code if code in FAILURE['properties']['error_code']['enum'] else 'unknown'
            kind=('capture' if code.startswith('capture_') else 'input' if code.startswith('input_') or code=='user_input_detected'
                else 'key' if isinstance(error,KeyError) else 'value' if isinstance(error,ValueError)
                else 'type' if isinstance(error,TypeError) else 'io' if isinstance(error,OSError) else 'unknown')
            self.failure={**{k:self.current[k] for k in COMMON},'error_kind':kind,'error_code':code,'completed_visits':self.completed}
            if code in PANEL_FAILURES and (recovery := _recovery(error)) is not None:
                self.failure['recovery'] = recovery
    def capture(self,frame,regions):
        """Only explicit registered ratios/polygons on a verified basic screen. No full frame fallback."""
        from core.student_scan_recognizer import ratio_crop,quad_crop,studio_polygon_crop
        with self.lock:
            if not self.current or self.expired:return
            index=self.current['visit_index'];self.current['rois']=[]
            for name in ROI_NAMES:
                self.images.pop((index,name),None)
                region=regions.get(name);reason='not_supported';raw=None;size=None
                if isinstance(region,dict):
                    try:
                        points=region.get('points_ratio')
                        coords=([(p['x'],p['y']) for p in points] if points else [(region['x1'],region['y1']),(region['x2'],region['y2'])])
                        if not all(type(x) in (int,float) and type(y) in (int,float) and isfinite(x) and isfinite(y) and 0<=x<=1 and 0<=y<=1 for x,y in coords):raise ValueError()
                        left=min(x for x,y in coords);right=max(x for x,y in coords);top=min(y for x,y in coords);bottom=max(y for x,y in coords)
                        if not 0<(right-left)*(bottom-top)<.25:raise ValueError()
                        # Student/account nameplate is outside the registered illustration/number regions.
                        if region != REGISTERED_REGIONS[name]:raise ValueError()
                        if points:
                            crop=quad_crop(frame,region) if 'output_size' in region else studio_polygon_crop(frame,region)
                        else:crop=ratio_crop(frame,region)
                        try:
                            size=list(crop.size)
                            if max(size)>512:reason='limit_exceeded'
                            else:
                                out=BytesIO()
                                with crop.convert('RGB') as rgb:rgb.save(out,format='PNG')
                                raw=out.getvalue();reason=None
                        finally:crop.close()
                    except (KeyError,TypeError,ValueError,OSError):reason='unsafe_region'
                if raw is not None and len(raw)<=512*1024:
                    while len(self.images)>=128 or sum(map(len,self.images.values()))+len(raw)>8*1024*1024:
                        oldest=next((key for key in self.images if key[0]!=index),None)
                        if oldest is None:break
                        self.images.pop(oldest)
                        for old in self.rows:
                            if old['visit_index']==oldest[0]:
                                for roi in old['rois']:
                                    if roi['name']==oldest[1]:roi.update(crop_available=False,unavailable_reason='limit_exceeded',size=None,bytes=None,sha256=None)
                if raw is not None and (len(raw)>512*1024 or len(self.images)>=128 or sum(map(len,self.images.values()))+len(raw)>8*1024*1024):
                    raw=None;reason='limit_exceeded'
                if raw is not None:self.images[index,name]=raw
                self.current['rois'].append(dict(name=name,spec_version=1,crop_available=raw is not None,
                    unavailable_reason=reason,source_size=list(frame.size),size=size if raw is not None else None,
                    bytes=len(raw) if raw is not None else None,sha256=sha256(raw).hexdigest() if raw is not None else None))
    def release(self,student_id=None):
        with self.lock:
            if student_id is None:self.expired=True
            for row in self.rows:
                if student_id is not None and row['student_id']!=student_id:continue
                for roi in row['rois']:
                    self.images.pop((row['visit_index'],roi['name']),None)
                    roi.update(crop_available=False,unavailable_reason='expired',size=None,bytes=None,sha256=None)
    def snapshot(self,include_images=False):
        with self.lock:
            rows=deepcopy(self.rows)
            if not include_images:
                for row in rows:
                    for roi in row['rois']:
                        if roi['crop_available']:roi.update(crop_available=False,unavailable_reason='consent_off',size=None,bytes=None,sha256=None)
            result=validate(dict(version=1,generation=self.generation,discarded_count=self.discarded,attempts=rows),OBSERVATIONS)
            failure=None if self.failure is None else validate(self.failure,FAILURE)
            return result,failure
