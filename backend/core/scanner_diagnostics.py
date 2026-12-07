"""Bounded scanner diagnostics. No paths, free text, capture or repository writes."""
from copy import deepcopy
from pathlib import PurePosixPath
import re

REASONS=frozenset({'single_complete','full_complete','identity_review_limit',
    'navigation_limit','navigation_unconfirmed','cancelled','failed','restored_review','unknown'})
ERRORS=frozenset({'request_timeout','backend_disconnected','invalid_response',
    'asset_manifest_invalid','asset_version_mismatch','asset_catalog_failed',
    'recognition_assets_missing','request_failed','unknown'})
BASENAME=re.compile(r'[A-Za-z0-9_.-]{1,120}\Z')
REF=re.compile(r'[a-z0-9_]+(?:#[1-9][0-9]*)?\Z')


def _invalid():
    from core.scanner_session import ScannerError
    raise ScannerError('invalid_payload','scanner diagnostics fields are invalid')


def student_ref(value):
    if not isinstance(value,str) or REF.fullmatch(value) is None:return None
    from core import student_meta
    base,form=student_meta.split_form_ref(value)
    if base not in student_meta.STUDENTS or form not in student_meta.form_indexes(base):return None
    return student_meta.format_form_ref(base,form)


def measured_dpi(value):
    return value if type(value) is int and 48<=value<=960 else None


def readiness(value, *, allowed_asset_names=None,drop_unverified_names=False):
    keys={'state','ready','missing_count','corrupt_count','missing_names','corrupt_names','error_code'}
    if not isinstance(value,dict) or set(value)!=keys:_invalid()
    state=value['state']
    if not isinstance(state,str) or state not in {'ready','not_ready','request_failed','unknown'}:_invalid()
    expected=True if state=='ready' else False if state=='not_ready' else None
    if value['ready'] is not expected:_invalid()
    if value['error_code'] is not None and (not isinstance(value['error_code'],str) or value['error_code'] not in ERRORS):_invalid()
    for field in ('missing','corrupt'):
        count=value[field+'_count'];names=value[field+'_names']
        if not isinstance(names,list) or len(names)>32:_invalid()
        for name in names:
            if (not isinstance(name,str) or not 1<=len(name)<=120 or name in {'.','..'}
                    or any(ord(c)<32 or ord(c)==127 or c in '/\\:' for c in name)):_invalid()
            if drop_unverified_names:continue
            if allowed_asset_names is not None:
                if name not in allowed_asset_names:_invalid()
            elif not BASENAME.fullmatch(name):_invalid()
        if count is not None and (type(count) is not int or count<0 or count<len(names)):_invalid()
        if state in {'ready','not_ready'} and count is None:_invalid()
        if state in {'request_failed','unknown'} and (count is not None or names):_invalid()
        if state=='ready' and (count!=0 or names):_invalid()
    safe=deepcopy(value)
    if drop_unverified_names:
        safe['missing_names']=[];safe['corrupt_names']=[]
    return safe


def request_diagnostics(value, *, allowed_asset_names=None,drop_unverified_names=False):
    if not isinstance(value,dict) or set(value)!={'readiness'}:_invalid()
    return {'readiness':None if value['readiness'] is None else readiness(value['readiness'],allowed_asset_names=allowed_asset_names,
        drop_unverified_names=drop_unverified_names)}


def catalog_basenames(service):
    from core.recognition_assets import RecognitionAssetCatalog
    catalog=getattr(getattr(service,'_asset_status',None),'__self__',None)
    if not isinstance(catalog,RecognitionAssetCatalog):return None
    try:rows=catalog.load()['assets']
    except Exception:return None
    return {PurePosixPath(row['path'].replace('\\','/')).name for row in rows
            if isinstance(row,dict) and isinstance(row.get('path'),str)}


def termination(value):
    keys={'version','reason','last_student_id','last_student_index','processed_students',
          'collected_candidates','total_students','coverage_complete'}
    if not isinstance(value,dict) or set(value)!=keys or type(value['version']) is not int or value['version']!=1:_invalid()
    reason=value['reason']
    if not isinstance(reason,str) or reason not in REASONS:_invalid()
    sid=value['last_student_id']
    if sid is not None and student_ref(sid)!=sid:_invalid()
    for name in ('processed_students','collected_candidates'):
        if type(value[name]) is not int or value[name]<0:_invalid()
    index=value['last_student_index'];total=value['total_students'];coverage=value['coverage_complete']
    if index is not None and (type(index) is not int or not 1<=index<=value['processed_students']+1):_invalid()
    if total is not None and (type(total) is not int or total<value['processed_students']):_invalid()
    if coverage is not None and type(coverage) is not bool:_invalid()
    if reason=='full_complete' and coverage is not True:_invalid()
    if reason in {'single_complete','restored_review'} and coverage is not None:_invalid()
    if reason in {'identity_review_limit','navigation_limit','navigation_unconfirmed','cancelled','failed'} and coverage is not False:_invalid()
    if reason=='unknown' and coverage is True:_invalid()
    return deepcopy(value)


def summary_termination(candidates, *, mode='single',outcome='completed',coverage=False,
                        error_code=None,restored=False,reported=None):
    """Prefer a matcher visit record; do not infer a roster position from rows."""
    rows=list(candidates)
    if reported is not None:
        result=termination(reported)
    else:
        visits=set()
        for i,row in enumerate(rows):
            raw=row.get('payload',{}).get('student_id');sid=student_ref(raw)
            visits.add(sid.split('#',1)[0] if sid else ('unknown',i))
        result={'version':1,'reason':'unknown','last_student_id':None,'last_student_index':None,
                'processed_students':len(visits),'collected_candidates':len(rows),
                'total_students':None,'coverage_complete':None if mode=='single' else False}
    result['collected_candidates']=len(rows)
    if restored:
        result.update(reason='restored_review',coverage_complete=None,last_student_id=None,last_student_index=None)
    elif outcome=='cancelled':result.update(reason='cancelled',coverage_complete=False)
    elif outcome=='failed':
        result.update(reason=error_code if error_code in {'navigation_limit','navigation_unconfirmed'} else 'failed',coverage_complete=False)
    elif mode=='single':result.update(reason='single_complete',coverage_complete=None)
    elif coverage:result.update(reason='full_complete',coverage_complete=True)
    elif result['reason']=='full_complete':result.update(reason='unknown',coverage_complete=False)
    return termination(result)


def report_diagnostics(session,context=None):
    """No new native reads; only retained context and termination are exported."""
    source=context or {}
    dpi=measured_dpi(source.get('dpi'))
    if dpi is None:dpi=measured_dpi(session.target.get('dpi'))
    end=getattr(session,'termination',None)
    if end is None and session.scan_kind=='student' and session.terminal is not None:
        end=summary_termination([r.to_wire() for r in session.candidates.values()],
            mode=session.student_scan_mode,outcome=session.terminal,restored=session.restored_review)
    result = {'version':1,'readiness':source.get('scanner_diagnostics',{}).get('readiness'),
              'termination':None if end is None else termination(end),'dpi':dpi}
    failure = getattr(session, 'input_failure', None)
    if failure is not None:
        from core.scanner_input_diagnostics import input_failure
        result['input_failure'] = input_failure(failure)
    trace = getattr(session, 'recognition_trace', None)
    if trace is not None and trace.rows:
        observations, failure = trace.snapshot()
        result['recognition_observations'] = observations
        if failure is not None:result['recognition_failure'] = failure
    inventory = getattr(session, 'inventory_preparation', None)
    if inventory is not None and session.scan_kind == 'inventory':
        from core.inventory_preparation_diagnostics import diagnostic_call
        value = diagnostic_call(inventory, 'snapshot', session.generation)
        if value is not None:result['inventory_preparation'] = value
    return result


class StudentVisitProgress:
    """Observe actual matcher visits; retries keep their original visit index."""
    def __init__(self,progress):
        self.progress=progress
        self.supports_feedback=getattr(progress,'supports_feedback',False)
        self.visits={}
        self.last_student_id=None
        self.last_student_index=None
        self.reason='unknown'

    def __call__(self,current,total,message,*feedback):
        if message=='scanner.student.full.identity_review_limit':self.reason='identity_review_limit'
        if feedback and isinstance(feedback[0],dict):
            sid=student_ref(feedback[0].get('student_id'))
            if sid is not None:
                self.last_student_id=sid
                self.last_student_index=self.visits.get(sid.split('#',1)[0],len(self.visits)+1)
        self.progress(current,total,message,*feedback)

    def begin(self):
        self.last_student_id=None
        self.last_student_index=None

    def record(self,key,rows,*,observed_ref=None):
        if key not in self.visits:self.visits[key]=len(self.visits)+1
        self.last_student_index=self.visits[key]
        self.last_student_id=next((sid for row in rows
            if (sid:=student_ref(row.get('payload',{}).get('student_id'))) is not None),
            student_ref(observed_ref))

    def finish(self,batch):
        result={'version':1,'reason':'full_complete' if batch.coverage_complete else self.reason,'last_student_id':self.last_student_id,
                'last_student_index':self.last_student_index,'processed_students':len(self.visits),
                'collected_candidates':len(batch.candidates),'total_students':None,
                'coverage_complete':bool(batch.coverage_complete)}
        batch.termination=summary_termination(batch.candidates,mode='full',outcome=batch.outcome,
            coverage=batch.coverage_complete,error_code=batch.error.code if batch.error else None,reported=result)
        return batch
