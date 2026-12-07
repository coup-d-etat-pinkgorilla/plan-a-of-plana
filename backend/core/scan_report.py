"""X5 local, selected-candidate reports and bounded ROI regression replay.

No native capture, upload, repository mutation or arbitrary output path. Encoded
ZIPs are returned to the caller's save dialog. N/T limits remain uncalibrated.
"""
from __future__ import annotations

import base64
from collections import Counter
from io import BytesIO
import hashlib
import json
import re
import zipfile

from PIL import Image

from core.repository_dto import CONFIRMED_STUDENT_VALUE_FIELDS
from core.scanner_session import NON_REVIEW_EVIDENCE_STATUSES, ScannerError

FORMAT = 'ba_planner_scan_report'
REPLAY_MODE = 'roi-report-v1'
MAX_ZIP_BYTES = 8 * 1024 * 1024
MAX_CROPS = 128
MAX_CROP_BYTES = 512 * 1024
TOKEN = re.compile(r'[A-Za-z0-9_.:\[\]-]{1,128}\Z')
SLOT = re.compile(r'(?:slots|entries)\[(\d+)\](.*)\Z')
STUDENT_CROPS = {'weapon_level_fallback':'weapon_level', 'weapon_star_fallback':'weapon_star'}
FALLBACK_SOURCES = {'weapon_panel_fallback', 'inventory_detail_template',
                    'inventory_detail_panel', 'synth_detail_icon', 'verified_grid_count_fallback'}
REQUIRED_DETAIL_PROFILES = frozenset({
    'equipment', 'activity_reports', 'tech_notes', 'tactical_bd',
    'ooparts', 'presents', 'student_elephs',
})
INVENTORY_QUANTITY_FALLBACK_SOURCES = frozenset({
    'inventory_detail_pitch', 'inventory_detail_item_bank',
})
METRICS = ('fallback_cells', 'unconfirmed_cells', 'failed_slots')


def _json(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, allow_nan=False,
                       separators=(',', ':'))+'\n').encode('utf-8')


def _sha(raw):
    return hashlib.sha256(raw).hexdigest()


def _token(value):
    return value if isinstance(value, str) and TOKEN.fullmatch(value) else None


def _error(code, message):
    raise ScannerError(code, message)


def _terminal(snapshot):
    if snapshot.get('terminal') not in {'completed', 'failed', 'cancelled'}:
        _error('report_not_ready', 'scan report requires a terminal session')
    if snapshot.get('scan_kind') not in {'student', 'inventory'}:
        _error('report_unsupported', 'only student and inventory reports are supported')


def _explicit_fallback(row):
    field, source = row.get('field', ''), row.get('source', '')
    return field.endswith('_fallback') or 'fallback' in source or source in FALLBACK_SOURCES


def _inventory_quantity_fallback(row):
    slot = SLOT.fullmatch(row.get('field', ''))
    return (row.get('source') in INVENTORY_QUANTITY_FALLBACK_SOURCES
            and slot is not None and slot[2] == '.quantity')


def _unique_slot_entries(candidate):
    """Bind by observed slot, never by payload order; ambiguous bindings fail closed."""
    slots = {}
    for entry in candidate.get('payload', {}).get('entries', []):
        index = entry.get('observed_slot')
        if type(index) is int and index >= 0:
            slots[index] = entry if index not in slots else None
    return slots


def _required_detail_identity(row, entries):
    if row.get('source') != 'inventory_detail_template' or row.get('status') != 'ok':
        return False
    slot = SLOT.fullmatch(row.get('field', ''))
    if slot is None or slot[2] != '.item_id':
        return False
    entry = entries.get(int(slot[1]))
    return (entry is not None and _token(entry.get('item_id')) is not None
            and _token(entry.get('inventory_scan_profile')) in REQUIRED_DETAIL_PROFILES)


def summarize(snapshot, limits=None):
    """Count distinct candidate/cells, not repeated events or shadow evidence."""
    _terminal(snapshot)
    groups = {key:set() for key in METRICS}
    statuses = Counter()
    unlock = 0
    inventory = snapshot['scan_kind'] == 'inventory'
    for position, candidate in enumerate(snapshot['candidates']):
        entries = _unique_slot_entries(candidate) if inventory else {}
        for row in candidate.get('evidence', []):
            field, source, status = row.get('field'), row.get('source'), row.get('status')
            if not all(_token(x) for x in (field, source, status)):
                continue
            statuses[status] += 1
            if source == 'bounded_weapon_unlock':
                unlock += 1
                continue
            if status in {'shadow', 'deferred', 'skipped'} or field == 'student_stat_validation':
                continue
            canonical = field.removesuffix('_fallback')
            slot = SLOT.fullmatch(canonical)
            if slot:
                canonical = 'slots['+slot[1]+']'+slot[2]
            key = (position, canonical)
            # Exclude only this successful mandatory-ID observation, not another
            # fallback observation of the same canonical cell.
            fallback = (_explicit_fallback(row)
                        and not (inventory and _required_detail_identity(row, entries)))
            if fallback or (inventory and _inventory_quantity_fallback(row)):
                groups['fallback_cells'].add(key)
            if status not in NON_REVIEW_EVIDENCE_STATUSES:
                groups['unconfirmed_cells'].add(key)
                if slot and slot[2] in {'', '.item_id'}:
                    groups['failed_slots'].add((position, int(slot[1])))
    counts = {key:len(value) for key,value in groups.items()}
    limits = {key:(limits or {}).get(key) for key in METRICS}
    if any(value is not None and (type(value) is not int or value < 0) for value in limits.values()):
        _error('invalid_payload', 'report limits must be nonnegative integers or null')
    exceeded = [counts[key] > value for key,value in limits.items() if value is not None]
    return {**counts, 'candidate_count':len(snapshot['candidates']),
            'review_required_count':sum(bool(c.get('review_required')) for c in snapshot['candidates']),
            'evidence_status_counts':dict(sorted(statuses.items())), 'unlock_recaptures':unlock,
            'limits':limits, 'limit_exceeded':any(exceeded) if exceeded else None,
            'limit_calibration':'pending' if any(v is None for v in limits.values()) else 'configured'}


def _problem(row, kind=None):
    """Retain diagnostic evidence independently of the fallback count exemption."""
    status = row.get('status')
    return (status not in {'shadow','deferred','skipped'} and
            (status not in NON_REVIEW_EVIDENCE_STATUSES or _explicit_fallback(row)
             or (kind == 'inventory' and _inventory_quantity_fallback(row))))


def _payload(raw, kind, evidence):
    """Whitelist protocol values; drop free-form names, notes and provenance."""
    if kind == 'student':
        values = {}
        for key,value in raw.get('values', {}).items():
            if key not in CONFIRMED_STUDENT_VALUE_FIELDS:
                continue
            if type(value) is int or value is None or _token(value):
                values[key] = value
            elif key == 'form_combat_stats' and isinstance(value, dict):
                values[key] = {form:{k:v for k,v in stats.items() if k in {'hp','atk','def','heal'} and type(v) is int}
                               for form,stats in value.items() if _token(form) and isinstance(stats,dict)}
        result = {'version':1, 'student_id':_token(raw.get('student_id')), 'values':values}
        if 'reconciliation' in raw:
            from core.student_reconciliation_review import reconciliation
            try:
                result['reconciliation'] = reconciliation(raw['reconciliation'])
            except (ValueError, TypeError, KeyError):
                pass  # Fail closed: malformed extensions never become arbitrary report text.
        return result
    problem_slots = {int(match[1]) for row in evidence if _problem(row, kind)
                     if (match:=SLOT.fullmatch(row.get('field',''))) is not None}
    entries = []
    for row in raw.get('entries', []):
        if row.get('observed_slot') not in problem_slots and row.get('quantity_kind') != 'unseen_saved':
            continue
        entry = {key:value for key,value in row.items()
                 if key in {'key','item_id','quantity','observed_slot','inventory_scan_profile'}
                 and (type(value) is int or value is None or _token(value))}
        if 'quantity_kind' in row:
            from core.inventory_quantity_review import validate_entry, ENTRY_FIELDS
            try:
                validate_entry(row)
                entry.update({key: row[key] for key in ENTRY_FIELDS if key in row})
            except (ValueError, TypeError):
                if row.get('quantity_kind') == 'unseen_saved':
                    continue
                pass
        entries.append(entry)
    return {'version':1, 'catalog_revision':_token(raw.get('catalog_revision')), 'entries':entries}


def _evidence(raw, kind):
    result = []
    for row in raw:
        if kind=='inventory' and not _problem(row, kind):
            continue
        if not all(_token(row.get(key)) for key in ('field','status','source')):
            continue
        item = {key:row[key] for key in ('field','status','source')}
        confidence = row.get('confidence')
        if type(confidence) in {float,int} and 0 <= confidence <= 1:
            item['confidence'] = confidence
        if row['field']=='student_stat_validation' and isinstance(row.get('details'),dict):
            detail = row['details']
            safe = {key:{name:value for name,value in detail[key].items()
                         if name in {'MaxHP','AttackPower','DefensePower','HealPower'} and type(value) in {int,float}}
                    for key in ('expected','observed','delta') if isinstance(detail.get(key),dict)}
            safe['dependencies'] = [{key:dep[key] for key in ('kind','key')}
                                    for dep in detail.get('dependencies',[])
                                    if isinstance(dep,dict) and all(_token(dep.get(key)) for key in ('kind','key'))]
            item['details'] = safe
        if kind == 'student' and row['source'] == 'student_reconciliation_v1':
            from core.student_reconciliation_review import applied_details
            try:
                item['details'] = applied_details(row.get('details'))
            except (ValueError, TypeError, KeyError):
                pass
        if kind == 'inventory' and row['source'] == 'quantity_review_v1':
            detail = row.get('details', {})
            if (isinstance(detail, dict) and type(detail.get('guard_pass')) is bool
                    and isinstance(detail.get('flags'), list)
                    and len(detail['flags']) <= 32
                    and all(isinstance(flag, str) and re.fullmatch('[a-z_]{1,64}', flag) for flag in detail['flags'])):
                item['details'] = {'guard_pass': detail['guard_pass'], 'flags': list(detail['flags'])}
        # Arbitrary notes/details can contain native window titles or paths.
        result.append(item)
    return result


def _safe_png(raw, size):
    if len(raw) > MAX_CROP_BYTES:
        _error('report_too_large', 'problem-cell image exceeds report limit')
    try:
        source = Image.open(BytesIO(raw))
    except (OSError,ValueError) as error:
        raise ScannerError('invalid_report_image','problem-cell PNG is invalid') from error
    with source:
        if source.format != 'PNG' or not (0 < source.width <= 512 and 0 < source.height <= 512):
            _error('invalid_report_image', 'only bounded PNG problem cells are allowed')
        if size and source.width * source.height >= size[0]*size[1]//4:
            _error('invalid_report_image', 'report image must be a problem cell')
        rgb = source.convert('RGB')
        try:
            out = BytesIO()
            rgb.save(out, format='PNG')  # Removes source text/EXIF metadata.
            return out.getvalue(), list(rgb.size)
        finally:
            rgb.close()


def _image_bytes(image):
    out = BytesIO()
    image.save(out, format='PNG')
    return out.getvalue()


def _close_images(value):
    if isinstance(value,Image.Image):
        value.close()
    elif isinstance(value,dict):
        for child in value.values():
            _close_images(child)
    elif isinstance(value,(tuple,list)):
        for child in value:
            _close_images(child)


def _roi_results(crops, files, size):
    """Fixed reader map; no imported code or input is selected by archive paths."""
    from core.recognition_assets import RecognitionAssetCatalog
    from core.student_scan_recognizer import StudentBasicRecognizer
    from core.scanner_matchers import SlotCountMatcher
    basic = count = None
    results = []
    try:
        for row in crops:
            if row['reader'] == 'recognition_diagnostic':continue
            with Image.open(BytesIO(files[row['path']])) as source:
                image = source.convert('RGB')
            try:
                if row['reader'] in {'weapon_level','weapon_star'}:
                    basic = basic or StudentBasicRecognizer(RecognitionAssetCatalog())
                    value = (basic.read_weapon_level(image, source_size=tuple(size) if size else None)
                             if row['reader']=='weapon_level' else basic.read_weapon_star(image))
                    observation = {'value':value.value, 'status':value.status, 'source':value.source,
                                   'confidence':value.confidence}
                elif row['reader'] == 'inventory_slot_count':
                    count = count or SlotCountMatcher(RecognitionAssetCatalog())
                    value = count.match(image)
                    observation = {'value':value.value, 'status':'ok' if value.value is not None else 'uncertain',
                                   'source':'slot_count_glyph', 'confidence':value.score}
                else:
                    _error('invalid_report', 'unknown report ROI reader')
                results.append({'candidate':row['candidate'], 'field':row['field'], 'observation':observation})
            finally:
                image.close()
        return results
    finally:
        if basic is not None:
            basic.studio_numeric_bank.close()
            _close_images(vars(basic))
        if count is not None:
            _close_images(count.templates)


def _result(diagnostic, crops, files):
    return {'scenario':'x5-report', 'result':{'candidates':diagnostic['candidates'],
            'summary':diagnostic['summary'], 'roi_observations':_roi_results(crops, files, diagnostic['context']['window_size'])},
            'inputs':[], 'screens_captured':[], 'progress':[]}


def session_summary(service, session_id, generation, *, include_diagnostics=False):
    if type(include_diagnostics) is not bool:
        _error('invalid_payload','include_diagnostics must be a boolean')
    result=summarize(service.snapshot(session_id,generation))
    if include_diagnostics:
        from core.scanner_diagnostics import report_diagnostics
        with service._lock:
            session=service._session(session_id,generation)
            try:context=service._report_context(session.target)
            except Exception:context={}
            result['diagnostics']=report_diagnostics(session,context)
    return result


def export_session(service, session_id, generation, candidate_ids, include_images, note, context, *, client_log_dir=None):
    """``client_log_dir`` (R-103): the real engine's ``<user folder>/logs``; None reads no log."""
    if (not isinstance(candidate_ids,list) or len(candidate_ids)>256
            or any(not isinstance(x,str) or not x for x in candidate_ids) or len(set(candidate_ids))!=len(candidate_ids)
            or type(include_images) is not bool or not isinstance(note,str) or len(note)>240
            or '\n' in note or '\r' in note):
        _error('invalid_payload', 'report needs selected candidates, an image choice and a one-line note')
    allowed = {'app_version','data_version_id','asset_version','window_size','dpi','scan_profile'}
    if not isinstance(context,dict) or not allowed.issubset(context) or not set(context).issubset(allowed|{'scanner_diagnostics'}):
        _error('invalid_payload', 'report context fields are invalid')
    safe_context = {}
    if 'scanner_diagnostics' in context:
        from core.scanner_diagnostics import request_diagnostics,catalog_basenames
        names=catalog_basenames(service)
        safe_context['scanner_diagnostics']=request_diagnostics(context['scanner_diagnostics'],allowed_asset_names=names,
            drop_unverified_names=names is None)
    for key in ('app_version','data_version_id','asset_version','scan_profile'):
        if context[key] is not None and not _token(context[key]):
            _error('invalid_payload', 'report context must contain version/profile identifiers')
        safe_context[key] = context[key]
    size = context['window_size']
    if size is not None and (not isinstance(size,list) or len(size)!=2
                            or any(type(n) is not int or not 1<=n<=16384 for n in size)):
        _error('invalid_payload', 'window_size must contain two positive integers or null')
    if context['dpi'] is not None and (type(context['dpi']) is not int or not 48<=context['dpi']<=960):
        _error('invalid_payload', 'dpi must be an integer or null')
    safe_context.update(window_size=size,dpi=context['dpi'])
    files, crops = {}, []
    unavailable = 0
    with service._lock:
        session = service._session(session_id,generation)
        from core.scan_report_context import packaged_context
        local_context = {**packaged_context(), **service._report_context(session.target)}
        for key in ('app_version', 'data_version_id'):
            if _token(local_context.get(key)):
                safe_context[key] = local_context[key]
        measured_dpi = local_context.get('dpi')
        if type(measured_dpi) is int and 48 <= measured_dpi <= 960:
            safe_context['dpi'] = measured_dpi
        snapshot = service.snapshot(session_id,generation)
        selection = session.inventory_selection.snapshot() if session.inventory_selection is not None else None
        diagnostics=None
        if 'scanner_diagnostics' in safe_context:
            from core.scanner_diagnostics import report_diagnostics
            diagnostics=report_diagnostics(session,{**safe_context,'dpi':local_context.get('dpi')})
        _terminal(snapshot)
        if not candidate_ids and snapshot['candidates']:
            _error('invalid_payload','select report candidates explicitly')
        if not set(candidate_ids).issubset(session.candidates):
            _error('candidate_not_found', 'a selected report candidate was not found')
        selected = [session.candidates[key] for key in candidate_ids]
        snapshot['candidates'] = [item.to_wire() for item in selected]
        safe_context['scan_profile'] = session.target.get('inventory_scan_profile') or session.student_scan_mode
        sizes = [item.answer_specimen.get('source_size') for item in selected]
        captured_size = next((value for value in sizes if isinstance(value,(tuple,list)) and len(value)==2
                              and all(type(n) is int and 1<=n<=16384 for n in value)),None)
        if captured_size:
            size = list(captured_size)
            safe_context['window_size'] = size
        recognition_trace = session.recognition_trace if diagnostics is not None else None
        reserved=0
        if recognition_trace is not None and recognition_trace.current and include_images:
            reserved=sum(1 for row in recognition_trace.current['rois'] if row['crop_available'])
        for position,item in enumerate(selected):
            for row in item.evidence:
                field, status = row.get('field'), row.get('status')
                if status in {'shadow','deferred','skipped'}:
                    continue
                raw = reader = None
                if item.scan_kind=='student' and field in STUDENT_CROPS:
                    reader = STUDENT_CROPS[field]
                    encoded = row.get('details',{}).get('crop_png_base64')
                    if include_images and isinstance(encoded,str):
                        try:
                            if len(encoded)>MAX_CROP_BYTES*2:
                                _error('report_too_large','encoded crop exceeds report limit')
                            raw = base64.b64decode(encoded,validate=True)
                        except (ValueError,TypeError):
                            _error('invalid_report_image','problem-cell encoding is invalid')
                elif item.scan_kind=='inventory' and isinstance(field,str) and SLOT.fullmatch(field):
                    if status in NON_REVIEW_EVIDENCE_STATUSES and row.get('source') not in FALLBACK_SOURCES and 'fallback' not in row.get('source',''):
                        continue
                    slot = int(SLOT.fullmatch(field)[1])
                    reader = 'inventory_slot_count'
                    image = item.answer_specimen.get('slot_crops',{}).get(slot)
                    if include_images and isinstance(image,Image.Image):
                        raw = _image_bytes(image)
                if reader is None:
                    if _problem(row, item.scan_kind):
                        unavailable += 1
                    continue
                if raw is None:
                    unavailable += 1
                    continue
                if reserved and len(crops)>=MAX_CROPS-reserved:
                    unavailable+=1
                    continue
                if len(crops)>=MAX_CROPS:
                    _error('report_too_large','too many problem-cell images; select fewer candidates')
                raw, dimensions = _safe_png(raw,size)
                path = f'roi/{len(crops):04}.png'
                files[path] = raw
                crops.append({'path':path,'sha256':_sha(raw),'bytes':len(raw),'size':dimensions,
                              'candidate':position,'field':field,'reader':reader})
        if recognition_trace is not None and recognition_trace.rows:
            from core.recognition_diagnostics import validate,OBSERVATIONS,FAILURE
            observations,failure=recognition_trace.snapshot(include_images)
            # Include selected students and the current attempted screen (even without a candidate).
            selected_refs={item.payload.get('student_id') for item in selected}
            last_index=observations['attempts'][-1]['visit_index']
            observations['attempts']=[row for row in observations['attempts']
                if row['student_id'] in selected_refs or row['visit_index']==last_index]
            with recognition_trace.lock:
                for attempt in reversed(observations['attempts']):
                    for roi in attempt['rois']:
                        raw=recognition_trace.images.get((attempt['visit_index'],roi['name'])) if include_images else None
                        if not roi['crop_available'] or raw is None:
                            unavailable+=1
                            if roi['crop_available']:roi.update(crop_available=False,unavailable_reason='expired',size=None,bytes=None,sha256=None)
                            continue
                        if len(crops)>=MAX_CROPS:
                            unavailable+=1
                            roi.update(crop_available=False,unavailable_reason='limit_exceeded',size=None,bytes=None,sha256=None)
                            continue
                        raw,dimensions=_safe_png(raw,roi['source_size'])
                        path=f'roi/{len(crops):04}.png'
                        files[path]=raw
                        roi.update(size=dimensions,bytes=len(raw),sha256=_sha(raw))
                        crops.append(dict(path=path,sha256=_sha(raw),bytes=len(raw),size=dimensions,
                            candidate=None,field=roi['name'],reader='recognition_diagnostic',
                            visit_index=attempt['visit_index'],source_size=roi['source_size']))
            diagnostics['recognition_observations']=validate(observations,OBSERVATIONS)
            if failure is not None:diagnostics['recognition_failure']=validate(failure,FAILURE)
    terminal = next((event.get('payload',{}) for event in reversed(snapshot['events'])
                     if event.get('payload',{}).get('event_kind')=='terminal'),{})
    diagnostic = {'format':FORMAT,'version':1,
        'privacy':{'account_name_included':False,'window_title_included':False,'full_frames_included':False},
        'session':{'scan_kind':snapshot['scan_kind'],'generation':generation,'terminal':snapshot['terminal'],
                   'error_code':_token(terminal.get('error',{}).get('code'))},
        'summary':summarize(snapshot),'context':safe_context,'note':note,
        'images':{'requested':include_images,'included':len(crops),'unavailable_or_omitted':unavailable},
        'candidates':[{'candidate':i,'revision':item['revision'],'scan_kind':item['scan_kind'],
                       'payload':_payload(item['payload'],item['scan_kind'],item['evidence']),
                       'evidence':_evidence(item['evidence'],item['scan_kind']),
                       'review_required':item['review_required'],'approved':item['approved']}
                      for i,item in enumerate(snapshot['candidates'])]}
    if diagnostics is not None:
        diagnostic['summary']['diagnostics']=diagnostics
        diagnostic['scanner_diagnostics']=diagnostics
    if selection is not None:
        diagnostic['inventory_selection'] = selection
    files['diagnostic.json'] = _json(diagnostic)
    scenario = {'id':'x5-report','scan_kind':snapshot['scan_kind'],'replay':REPLAY_MODE,
                'diagnostic':'diagnostic.json','diagnostic_sha256':_sha(files['diagnostic.json']),
                'recognition_replay':any(row['reader']!='recognition_diagnostic' for row in crops),'crops':crops,'golden':'golden/x5-report.json'}
    files['scenarios.json'] = _json({'version':1,'scenarios':[scenario]})
    files['golden/x5-report.json'] = _json(_result(diagnostic,crops,files))
    if client_log_dir is not None:
        from core.report_client_logs import client_log_files
        files.update(client_log_files(client_log_dir))  # R-103: the app's engine logs, masked again
    if sum(map(len,files.values()))>16*1024*1024-65536:
        _error('report_too_large','report expanded size exceeds replay limit')
    files['manifest.json'] = _json({'format':FORMAT,'version':1,
        'files':{key:{'bytes':len(raw),'sha256':_sha(raw)} for key,raw in sorted(files.items())}})
    out = BytesIO()
    with zipfile.ZipFile(out,'w',compression=zipfile.ZIP_DEFLATED) as archive:
        for key,raw in sorted(files.items()):
            info = zipfile.ZipInfo(key,date_time=(1980,1,1,0,0,0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info,raw)
    raw = out.getvalue()
    if len(raw)>MAX_ZIP_BYTES:
        _error('report_too_large','report ZIP exceeds size limit; select fewer candidates')
    return {'filename':'ba-planner-scan-report.zip','zip_base64':base64.b64encode(raw).decode('ascii'),
            'bytes':len(raw),'sha256':_sha(raw),'summary':diagnostic['summary'],
            'recognition_replay':any(row['reader']!='recognition_diagnostic' for row in crops),'images_included':len(crops)}


def replay_zip(raw):
    """Read without extraction; validate every bounded member before replay."""
    if len(raw)>MAX_ZIP_BYTES:
        _error('invalid_report','report archive is too large')
    try:
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            names = archive.namelist()
            from core.report_client_logs import LOG_NAMES, MAX_LOG_BYTES, MEMBER as CLIENT_LOG
            if len(names)!=len(set(names)) or not 4<=len(names)<=MAX_CROPS+4+len(LOG_NAMES):
                _error('invalid_report','invalid or duplicate report members')
            if any(not re.fullmatch(r'(?:diagnostic|scenarios|manifest)\.json|golden/x5-report\.json|roi/\d{4}\.png',name)
                   and not CLIENT_LOG.fullmatch(name) for name in names):
                _error('invalid_report','unexpected archive member')
            if sum(info.file_size for info in archive.infolist())>16*1024*1024:
                _error('invalid_report','report expanded size exceeds limit')
            files = {name:archive.read(name) for name in names}
        for name in names:
            if CLIENT_LOG.fullmatch(name):
                if len(files[name])>MAX_LOG_BYTES:
                    _error('invalid_report','report client log exceeds limit')
                files[name].decode('utf-8')  # R-103 client logs are UTF-8 text only
        manifest = json.loads(files['manifest.json'])
        if manifest['format']!=FORMAT or manifest['version']!=1 or set(manifest['files'])!=set(files)-{'manifest.json'}:
            _error('invalid_report','report manifest does not bind every member')
        for name,pin in manifest['files'].items():
            if pin!={'bytes':len(files[name]),'sha256':_sha(files[name])}:
                _error('invalid_report','report member identity mismatch')
        scenarios = json.loads(files['scenarios.json'])['scenarios']
        if len(scenarios)!=1:
            _error('invalid_report','report must contain exactly one scenario')
        scenario = scenarios[0]
        diagnostic = json.loads(files['diagnostic.json'])
        if 'inventory_selection' in diagnostic:
            from core.inventory_selection_diagnostics import validate as validate_selection
            validate_selection(diagnostic['inventory_selection'])
            if diagnostic['session']['scan_kind'] != 'inventory':
                _error('invalid_report', 'inventory selection diagnostic on non-inventory report')
        if (scenario['replay']!=REPLAY_MODE or scenario['diagnostic_sha256']!=_sha(files['diagnostic.json'])
                or scenario['diagnostic']!='diagnostic.json' or scenario['golden']!='golden/x5-report.json'
                or diagnostic['format']!=FORMAT or diagnostic['version']!=1):
            _error('invalid_report','report replay identity mismatch')
        if {r['path'] for r in scenario['crops']}!={name for name in names if name.startswith('roi/')}:
            _error('invalid_report','report ROI membership mismatch')
        for row in scenario['crops']:
            image = files[row['path']]
            if row['sha256']!=_sha(image) or row['bytes']!=len(image):
                _error('invalid_report','report ROI identity mismatch')
            _,size = _safe_png(image,row.get('source_size',diagnostic['context']['window_size']))
            if size!=row['size']:
                _error('invalid_report','report ROI dimensions mismatch')
        from core.recognition_diagnostics import validate,OBSERVATIONS,FAILURE,ROI_NAMES
        extra=diagnostic.get('scanner_diagnostics',{})
        if 'recognition_observations' in extra:
            observations=validate(extra['recognition_observations'],OBSERVATIONS)
            if observations['generation']!=diagnostic['session']['generation']:
                _error('invalid_report','recognition generation mismatch')
            if 'recognition_failure' in extra:
                failure=validate(extra['recognition_failure'],FAILURE)
                if failure['generation']!=observations['generation']:_error('invalid_report','recognition failure generation mismatch')
            if diagnostic.get('summary',{}).get('diagnostics')!=extra:_error('invalid_report','recognition diagnostics mismatch')
            expected_rois={(row['visit_index'],roi['name']):roi for row in observations['attempts'] for roi in row['rois'] if roi['crop_available']}
        else:expected_rois={}
        found=set()
        for row in scenario['crops']:
            if row['reader']!='recognition_diagnostic':continue
            key=(row.get('visit_index'),row['field']);roi=expected_rois.get(key)
            if (type(row.get('visit_index')) is not int or roi is None or key in found or row['candidate'] is not None or
                set(row)!={'path','sha256','bytes','size','candidate','field','reader','visit_index','source_size'} or
                any(row[k]!=roi[k] for k in ('sha256','bytes','size','source_size'))):
                _error('invalid_report','recognition ROI binding mismatch')
            found.add(key)
        if found!=set(expected_rois):_error('invalid_report','recognition ROI membership mismatch')
        actual = _result(diagnostic,scenario['crops'],files)
        expected = json.loads(files['golden/x5-report.json'])
        return {'actual':actual,'expected':expected,'same':_json(actual)==_json(expected),
                'recognition_replay':any(row['reader']!='recognition_diagnostic' for row in scenario['crops'])}
    except ScannerError:
        raise
    except (ValueError,KeyError,TypeError,OSError,zipfile.BadZipFile) as error:
        raise ScannerError('invalid_report','invalid scan report archive') from error
