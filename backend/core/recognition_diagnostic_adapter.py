"""Observe the production matcher without changing acceptance, retries or inputs."""
from copy import deepcopy
from core.scan_context import ScanContext
from core.recognition_diagnostics import score,read,STATUSES,SOURCES
from core.scanner_diagnostics import student_ref

class RecognitionDiagnosticsMixin:
    def __call__(self,target,cancel,progress):
        self._recognition_trace=ScanContext.of(target).recognition_trace
        try:
            result=super().__call__(target,cancel,progress)
            trace=self._recognition_trace
            if trace is not None and getattr(result,'error',None) is not None:trace.fail(result.error)
            return result
        except Exception as error:
            if self._recognition_trace is not None:self._recognition_trace.fail(error)
            raise
        finally:self._recognition_trace=None

    def _trace(self):return getattr(self,'_recognition_trace',None)

    def _scan_current(self,target,cancel,progress):
        trace=self._trace()
        if trace is not None:
            trace.begin()
            self.basic_recognizer.last_bond_diagnostic=None
            self.basic_recognizer.last_weapon_slots=[]
        try:
            result=super()._scan_current(target,cancel,progress)
            if trace is not None and result:
                trace.completed+=1
                trace.stage('navigation')
            return result
        except Exception as error:
            if trace is not None:trace.fail(error)
            raise

    def _diagnostic_capture(self,frame):
        trace=self._trace()
        if trace is None:return
        mapping={'identity_illustration':self.texture_region,
            'weapon_state':self.weapon_recognizer.regions.get('basic_weapon_state_region'),
            'weapon_star':self.regions.get('basic_weapon_star_region'),
            'weapon_level':self.regions.get('basic_weapon_level_digits_quad'),
            'bond_heart':self.regions.get('basic_relationship_rank_region')}
        for layout in (1,2,3):
            cells=self.regions.get(f'basic_relationship_rank_studio_{layout}_cells',{}).get('cells',[])
            for i,cell in enumerate(cells[:layout]):mapping[f'bond_{layout}_{i+1}']=cell
        trace.capture(frame,mapping)

    def _diagnostic_identity(self,identity):
        trace=self._trace()
        if trace is None:return
        note=getattr(self.identity_recognizer,'last_filter_evidence',{}) or {}
        global_match=note.get('global_match') or {}
        candidates=[]
        # This records only available authority winners, never calls rank a second time.
        for item in getattr(self.identity_recognizer,'last_diagnostic_ranking',()):
            sid=student_ref(item[0])
            if sid is not None:candidates.append(dict(student_id=sid,score=score(item[1])))
        if not candidates and student_ref(global_match.get('student_ref')):
            candidates=[dict(student_id=student_ref(global_match['student_ref']),score=score(global_match.get('score')))]
        trace.current['student_id']=student_ref(getattr(identity,'student_ref',None))
        trace.current['identity']=dict(candidates=candidates[:2],score=score(getattr(identity,'score',global_match.get('score'))),
            margin=score(getattr(identity,'margin',global_match.get('margin'))),
            source=getattr(identity,'source','unknown') if getattr(identity,'source','unknown') in ('student_texture_template','student_texture_attribute_form') else 'unknown',
            scope='full',basic_verified=True)

    def _read_growth_fields(self,crops,student_ref,target,cancel):
        trace=self._trace()
        if trace is not None:trace.stage('basic')
        try:return super()._read_growth_fields(crops,student_ref,target,cancel)
        finally:
            if trace is not None:
                bond=getattr(self.basic_recognizer,'last_bond_diagnostic',None)
                if bond is not None:
                    trace.current['bond']=deepcopy(bond)
                    trace.current['bond']['result']=read(getattr(self.basic_recognizer,'last_bond_observation',None))

    def _weapon_basic_state(self,crops,observations):
        trace=self._trace()
        if trace is not None:trace.stage('weapon_state')
        try:return super()._weapon_basic_state(crops,observations)
        except Exception as error:
            if trace is not None:trace.fail(error)
            raise
        finally:
            if trace is not None:trace.stage('basic')

    def _resolve_weapon(self,observations,independent_weapon,target,cancel):
        trace=self._trace()
        if trace is not None:
            trace.stage('weapon_state')
            star=observations.get('student_star')
            star_value=star.value if star is not None and star.confirmed and type(star.value) is int else None
            needed=(independent_weapon.confirmed and independent_weapon.value=='weapon_equipped' and
                (star_value is None or star_value>=5) and not all(observations[f].confirmed for f in ('weapon_level','weapon_star')))
            trace.current['weapon']=dict(student_star=star_value,state=None,status='unknown',source='unknown',confidence=None,
                slots=deepcopy(getattr(self.basic_recognizer,'last_weapon_slots',[])),detail_needed=needed,
                detail_opened=False,detail_attempts=0,detail_result='pending' if needed and self.weapon_menu is not None else 'not_supported' if needed else 'not_needed',
                restore='not_attempted',level=None,star=None)
        try:
            result=super()._resolve_weapon(observations,independent_weapon,target,cancel)
            if trace is not None:
                weapon=trace.current['weapon'];state=observations.get('weapon_state',independent_weapon)
                weapon.update(state=state.value if state.value in ('weapon_equipped','weapon_unlocked_not_equipped','no_weapon_system','weapon_locked') else None,
                    status=state.status if state.status in STATUSES else 'unknown',source=state.source if state.source in SOURCES else 'unknown',confidence=score(state.confidence),
                    level=read(observations.get('weapon_level')),star=read(observations.get('weapon_star')))
                if weapon['detail_opened']:weapon['detail_result']='confirmed' if all(observations[f].confirmed for f in ('weapon_level','weapon_star')) else 'unresolved'
                elif weapon['detail_needed'] and self.weapon_menu is not None:weapon['detail_result']='failed'
            return result
        except Exception as error:
            if trace is not None:
                trace.current['weapon']['detail_result']='failed';trace.fail(error)
            raise

    def _resolve_equipment(self,*args,**kwargs):
        trace=self._trace()
        if trace is not None:trace.stage('equipment')
        return super()._resolve_equipment(*args,**kwargs)

    def _assemble_student(self,*args,**kwargs):
        trace=self._trace()
        if trace is not None:trace.stage('assemble')
        return super()._assemble_student(*args,**kwargs)
