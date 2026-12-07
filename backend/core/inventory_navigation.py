"""F10 verified inventory filter/sort preparation and row-aware scrolling."""
from contextlib import closing
from dataclasses import dataclass
import math
from threading import Event
from PIL import Image, ImageChops, ImageStat
from core.inventory_catalog import CATALOG, ITEM_SCAN_PROFILES
from core import recognition_thresholds as rt
from core.scanner_session import ScannerError
from core.scan_context import ScanContext
from core.inventory_preparation_diagnostics import diagnostic_call
from core.inventory_grid_geometry import (fit_equipment_grid, measure_list_columns, COLUMN_GREY_RATIO,
                                          COLUMNS_FITTED, COLUMNS_LEGACY, COLUMNS_UNMEASURED,
                                          GridGeometryError)
from core.student_scan_recognizer import ratio_crop
from core.recognition_image_ops import ncc_signed_lanczos as correlation, color_similarity
from core import native_navigation_headers as local_headers


# Region assets locate controls, but only these names may be clicked (C2): a new asset
# entry can never make the scanner press an unreviewed button.
# Category checkbox per item scan profile (C5): prepare shows exactly one category.
CATEGORY_FILTERS={'student_elephs':'eleph_filter','tech_notes':'note_filter','tactical_bd':'bd_filter',
                  'ooparts':'ooparts_filter','activity_reports':'reports_filter','presents':'presents_filter'}
CATEGORY_BOXES=(*CATEGORY_FILTERS.values(),'coin_filter','consumable_filter','collectible_filter','crafting_filter','other_filter')
if set(CATEGORY_FILTERS)!=set(ITEM_SCAN_PROFILES):raise RuntimeError('category filters must cover every item scan profile')
ALLOWED_CONTROLS=frozenset({'filtermenu_button','eq_filtermenu_button','filter_tab','sort_tab',
    'sort_rule_check','sort_name_rule_check','eq_sort_rule_check','filter_confirm_button','eq_filter_confirm_button',
    'filter_reset_button','filter_cancel_button',*CATEGORY_FILTERS.values()})


@dataclass(frozen=True)
class PreparedInventory:
    source: str
    profile_id: str
    filter_verified: bool
    sort_verified: bool


@dataclass
class PageMove:
    """One verified scroll: the measured upward content shift as a fraction of frame height (C5)."""
    frame: Image.Image
    shift: float
    terminal: bool=False
    reason: str='verified_pixel_shift'
    requested: float|None=None


# Registry pixel values are client pixels of the native 1280x720 window (C5e-1).
NATIVE_HEIGHT=720


def _center(region):return ((region['x1']+region['x2'])/2,(region['y1']+region['y2'])/2)


def _require_same_client_size(before, after):
    if before.size != after.size:
        raise ScannerError('input_geometry_changed', 'inventory client size changed between captures')


def _signature(image):
    with image.resize((24,24)) as small:
        values=[]
        for channel in small.split():
            histogram=channel.histogram()
            values.extend(sum(histogram[index*32:(index+1)*32]) for index in range(8))
        norm=math.sqrt(sum(value*value for value in values))
        return tuple(value/norm for value in values) if norm else ()


def _similarity(a,b):return sum(x*y for x,y in zip(a,b)) if a and b else 0


class InventoryNavigation:
    def __init__(self,capture,catalog,detail_recognizer):
        self.capture,self.catalog,self.detail_recognizer=capture,catalog,detail_recognizer
        self.regions=catalog.region_for_purpose('inventory','inventory-navigation-regions')
        assets=catalog.assets('inventory','inventory-navigation-template')
        self.templates={a.identity:a.path for a in assets}
        self._local_header_assets={a.identity:a for a in assets if local_headers.generated_asset(a)}
        self._header_guards={}
        self.images={};self.trace=[]
        # R-90: per scan, what calibrate_grid learned of the columns; per session (this object outlives a scan, like
        # the adapter's tile banks), the last columns measured for a source and client size.
        self._column_states={};self._session_columns={}

    def image(self,name):
        if name not in self.images:
            with Image.open(self.catalog.resolve(self.templates[name])) as image:self.images[name]=image.convert('RGB')
        return self.images[name]

    def score(self,frame,name):
        with ratio_crop(frame,self.regions[name]) as crop:
            template=self.image(name)
            return .7*max(0,correlation(crop,template))+.3*color_similarity(crop,template)

    def _decision(self,frame,name,threshold):
        asset=getattr(self,'_local_header_assets',{}).get(name)
        if asset is None:
            score=self.score(frame,name)
            return score, score>=threshold
        if name not in self._header_guards:
            self._header_guards[name]=local_headers.Guard(asset,self.catalog.resolve(asset.path))
        with ratio_crop(frame,self.regions[name]) as crop:
            low,high=self._header_guards[name].score_bounds(crop,inventory=True)
        if low>=threshold:return low,True
        if high<threshold:return high,False
        return low,None

    def menu_ready(self,frame,source,diagnostic=None):
        scores=dict.fromkeys(('filter_title','sort_rule_check','sort_name_rule_check','eq_sort_rule_check'))
        thresholds={'filter_title':None,'sort_check_visible':None}
        undecided=False
        def compare(name,key):
            nonlocal undecided
            thresholds[key]=rt.value('inventory.menu.'+key)
            scores[name],verdict=self._decision(frame,name,thresholds[key])
            undecided |= verdict is None
            return verdict is True
        ready=compare('filter_title','filter_title')
        if not ready:
            names=('eq_sort_rule_check',) if source=='equipment' else ('sort_rule_check','sort_name_rule_check')
            ready=any(compare(name,'sort_check_visible') for name in names)
        diagnostic_call(diagnostic,'observation',scores,thresholds,ready)
        if not ready and undecided:
            raise ScannerError('inventory_prepare_unconfirmed','menu evidence overlaps the observation threshold')
        return ready

    def click(self,target,cancel,name,cleanup=False):
        if cancel.is_set():raise ScannerError('cancelled','inventory preparation cancelled')
        if name not in ALLOWED_CONTROLS:raise ScannerError('control_not_allowed',f'inventory control {name} is not allowlisted')
        region=self.regions['controls'].get(name) or self.regions.get(name)
        if not isinstance(region,dict):raise ScannerError('region_missing',f'inventory control {name} is missing')
        x,y=_center(region)
        self.capture.click(ScanContext.of(target).replace(cancel=cancel,cleanup=cleanup),x,y)
        self.trace.append(dict(input=name,cleanup=cleanup))

    def observe(self,target,cancel,predicate,code,attempts=3):
        for attempt in range(attempts):
            if attempt and cancel.wait(.15):raise ScannerError('cancelled','inventory preparation cancelled')
            with self.capture.wait_stable(target,cancel) as frame:
                if predicate(frame):return frame.copy()
        raise ScannerError(code,f'{code} after {attempts} observations')

    def open_menu(self,target,cancel,source):
        button='eq_filtermenu_button' if source=='equipment' else 'filtermenu_button'
        diagnostic=ScanContext.of(target).inventory_preparation
        for attempt in range(2):
            diagnostic_call(diagnostic,'attempt',button)
            try:
                self.click(target,cancel,button)
            except Exception as exc:
                diagnostic_call(diagnostic,'input_finished',exc)
                raise
            diagnostic_call(diagnostic,'input_finished',None)
            predicate=(lambda f:self.menu_ready(f,source,diagnostic)) if diagnostic is not None else (lambda f:self.menu_ready(f,source))
            try:return self.observe(target,cancel,predicate,'inventory_filter_unconfirmed')
            except ScannerError as exc:
                if exc.code!='inventory_filter_unconfirmed' or attempt==1:raise
        raise ScannerError('inventory_filter_unconfirmed','inventory filter did not open')

    def category_state(self,frame,name):
        """'selected' (cyan check), 'empty', 'all' (grey check after reset) or None when unclear."""
        region=self.regions['controls'][name];w,h=frame.size
        box=(round(region['x1']*w)+4,round(region['y1']*h)+4,round(region['x2']*w)-4,round(region['y2']*h)-4)
        with frame.crop(box) as crop:
            pixels=list(crop.convert('RGB').getdata())
        count=max(1,len(pixels))
        cyan=sum(1 for r,g,b in pixels if b>200 and g>180 and r<150)/count
        grey=sum(1 for r,g,b in pixels if 170<r<225 and abs(r-g)<15 and b-r>8 and b<240)/count
        if cyan>=rt.value('inventory.category.selected_cyan'):return 'selected'
        if cyan<=rt.value('inventory.category.empty_cyan_max') and grey<=rt.value('inventory.category.empty_grey_max'):return 'empty'
        if cyan<=rt.value('inventory.category.empty_cyan_max'):return 'all'
        return None

    def tab_active(self,frame,tab):
        region=self.regions['controls'][tab];w,h=frame.size
        box=(round(region['x1']*w),round(region['y1']*h),round(region['x2']*w),round(region['y2']*h))
        with frame.crop(box) as crop:
            pixels=list(crop.convert('RGB').getdata())
        white=sum(1 for r,g,b in pixels if r>235 and g>235 and b>235)/max(1,len(pixels))
        return white>=rt.value('inventory.menu.tab_active_white')

    def switch_tab(self,target,cancel,tab):
        """The menu reopens on the last-used tab; tab-specific clicks wait until this tab is shown."""
        for click_attempt in range(2):
            self.click(target,cancel,tab)
            for attempt in range(3):
                if attempt and cancel.wait(.15):raise ScannerError('cancelled','inventory preparation cancelled')
                with self.capture.wait_stable(target,cancel) as frame:
                    active=self.tab_active(frame,tab)
                self.trace.append(dict(observe=tab,active=active,attempt=click_attempt*3+attempt+1))
                if active:return True
        raise ScannerError('inventory_tab_unconfirmed',f'{tab} did not become active')

    def observe_categories(self,target,cancel,step,accept):
        for attempt in range(3):
            if attempt and cancel.wait(.15):raise ScannerError('cancelled','inventory preparation cancelled')
            with self.capture.wait_stable(target,cancel) as frame:
                states={name:self.category_state(frame,name) for name in CATEGORY_BOXES}
            self.trace.append(dict(observe='category',step=step,states=states,attempt=attempt+1))
            if accept(states):return True
        return False

    def ensure_category(self,target,cancel,profile):
        """Reset, wait for the reset to show, tick the profile category, and verify it is the only one."""
        wanted=CATEGORY_FILTERS[profile]
        self.click(target,cancel,'filter_reset_button')
        # The reset animates; a category click before it lands is overwritten by the reset.
        if not self.observe_categories(target,cancel,'reset',lambda states:set(states.values())=={'all'}):
            raise ScannerError('inventory_category_unconfirmed','category reset did not show')
        self.click(target,cancel,wanted)
        if not self.observe_categories(target,cancel,wanted,lambda states:states[wanted]=='selected'
                and all(state=='empty' for name,state in states.items() if name!=wanted)):
            raise ScannerError('inventory_category_unconfirmed',f'{wanted} is not the only selected category')
        return True

    def ensure_sort(self,target,cancel,source,profile):
        name='eq_sort_rule_check' if source=='equipment' else ('sort_name_rule_check' if profile=='student_elephs' else 'sort_rule_check')
        threshold=rt.value('inventory.sort_check.equipment' if source=='equipment' else 'inventory.sort_check.item')
        for attempt in range(3):
            with self.capture.wait_stable(target,cancel) as frame:
                score,verdict=self._decision(frame,name,threshold)
            self.trace.append(dict(observe=name,score=score,attempt=attempt+1))
            if verdict is True:return True
            if verdict is False and attempt<2:self.click(target,cancel,name)
        raise ScannerError('inventory_sort_unconfirmed',f'{name} stayed below {threshold:.2f}')

    def prepare(self,target,cancel,baseline):
        self._inset_equipment_top = False
        self.trace=[];self._scan_slots={};self._scan_columns={};self._column_states={};self._grid_heights={};self._wheel_sources=set();source=self.detail_recognizer.classify(baseline)
        if source not in {'item','equipment'}:raise ScannerError('inventory_page_unknown','inventory page is unverified')
        profile=target.get('inventory_scan_profile') or ('equipment' if source=='equipment' else None)
        if source=='item' and profile not in ITEM_SCAN_PROFILES:
            raise ScannerError('inventory_profile_required','item scan requires one explicit inventory scan profile')
        if source=='equipment' and profile!='equipment':
            raise ScannerError('inventory_profile_mismatch','equipment page requires equipment scan profile')
        diagnostic=ScanContext.of(target).inventory_preparation
        started=diagnostic_call(diagnostic,'begin',source,profile)
        try:
            with self.open_menu(target,cancel,source):pass
        except Exception as exc:
            if started:diagnostic_call(diagnostic,'finish',exc)
            raise
        else:
            if started:diagnostic_call(diagnostic,'finish',None)
        if source=='item':
            # The filter tab has one checkbox per category (C2-1 corrected the F12 contract);
            # only the scan profile's category is shown. The sort radio lives on the sort tab
            # and ensure_sort observes it before any click.
            try:
                self.switch_tab(target,cancel,'filter_tab');self.ensure_category(target,cancel,profile)
                self.switch_tab(target,cancel,'sort_tab');self.ensure_sort(target,cancel,source,profile)
            except ScannerError:
                # Leave the display settings unchanged: cancel the menu before reporting.
                self.click(target,Event(),'filter_cancel_button',cleanup=True)
                raise
        else:
            try:
                self.ensure_equipment_sort(target,cancel,profile)
            except ScannerError:
                self.click(target,Event(),'filter_cancel_button',cleanup=True)
                raise
        self.click(target,cancel,'eq_filter_confirm_button' if source=='equipment' else 'filter_confirm_button')
        frame=self.observe(target,cancel,lambda f:self.detail_recognizer.classify(f)==source,'inventory_prepare_unconfirmed')
        try:
            self.calibrate_grid(target,cancel,frame,source)
        finally:
            frame.close()
        return PreparedInventory(source,profile,True,True)

    def ensure_equipment_sort(self,target,cancel,profile):
        # Older equipment menus contain only the first-row sort tab. A verified
        # default radio is sufficient; never click a nonexistent second tab.
        with self.capture.wait_stable(target,cancel) as frame:
            score,verdict=self._decision(frame,'eq_sort_rule_check',rt.value('inventory.sort_check.equipment'))
        if verdict is None:
            raise ScannerError('inventory_sort_unconfirmed','equipment sort evidence overlaps the selection threshold')
        if verdict:
            self.trace.append(dict(observe='eq_sort_rule_check',score=score,attempt=1))
            return True
        self.switch_tab(target,cancel,'sort_tab')
        return self.ensure_sort(target,cancel,'equipment',profile)

    def grid_slots(self,source):
        """Coordinates frozen for this prepare/scan; never mutate region assets."""
        return getattr(self,'_scan_slots',{}).get(source,
            self.detail_recognizer.regions['sources'][source]['grid_slots'])

    def calibrate_grid(self,target,cancel,frame,source):
        if source=='item' and not target.get('inventory_scan_profile'):return
        base=self.detail_recognizer.regions['sources'][source]['grid_slots']
        if len(base)<10:return
        try:
            first=fit_equipment_grid(base,self.gutter_tops(frame,source),frame.height,
                                     pixel_edges=source=='equipment',sparse_item=source=='item')
            if first is None:
                # R-90: the legacy row layout (older clients; the tracked F10 frames) keeps its legacy columns.
                self._column_states={source:COLUMNS_LEGACY}
                return
            if cancel.is_set():raise ScannerError('cancelled','inventory geometry cancelled')
            with self.capture.wait_stable(target,cancel) as second:
                if second.size!=frame.size or self.detail_recognizer.classify(second)!=source:
                    raise GridGeometryError('grid source or size changed')
                repeated=fit_equipment_grid(base,self.gutter_tops(second,source),second.height,
                                            pixel_edges=source=='equipment',sparse_item=source=='item')
                # R-82: the list's columns from its outer grey bands, on both frames like the rows and only with
                # them. They end the quantity strip (quantity_right) and never move a slot region.
                state,columns=self.measure_columns(frame,source)
                again,repeated_columns=self.measure_columns(second,source)
                if columns is not None and not columns.agrees(repeated_columns):
                    columns=None
                # R-90: the legacy cut is known right only when both frames measured the legacy edges.
                if columns is None and not (state==COLUMNS_LEGACY and again==COLUMNS_LEGACY):
                    state=COLUMNS_UNMEASURED
            if repeated is None or any(abs(a[key]-b[key])*frame.height>1 for a,b in
                    zip(first.slots,repeated.slots) for key in ('y1','y2','cy')):
                raise GridGeometryError('grid geometry did not repeat')
        except GridGeometryError as exc:
            raise ScannerError('inventory_prepare_unconfirmed',str(exc)) from exc
        self._scan_slots={source:list(first.slots)}
        self._grid_heights={source:frame.height}
        self._inset_equipment_top = source=='equipment' and first.exact_pixel_fit and repeated.exact_pixel_fit
        self.trace.append(dict(geometry=source+'_gutters',origin=first.origin,pitch=first.pitch))
        self._column_states={source:state}
        if state==COLUMNS_UNMEASURED:
            self.trace.append(dict(geometry=source+'_columns_unmeasured'))
        else:
            # R-90: a later category of this client size whose page cannot be measured takes these columns.
            self.__dict__.setdefault('_session_columns',{})[(source,tuple(frame.size))]=columns
        if columns is not None:
            self._scan_columns={source:columns}
            self.trace.append(dict(geometry=source+'_columns',**columns.describe()))

    def signatures(self,frame,source):
        result=[]
        for slot in self.grid_slots(source):
            with ratio_crop(frame,slot) as crop:
                # inset removes selection border and count baseline motion.
                w,h=crop.size
                with crop.crop((round(w*.16),round(h*.10),round(w*.84),round(h*.72))) as interior:
                    result.append(_signature(interior))
        return result

    @staticmethod
    def page_similarity(left,right):
        return sum(_similarity(a,b) for a,b in zip(left,right))/len(left)

    def settled_after(self,target,cancel,source):
        previous=None;stable=0
        if cancel.wait(.35):raise ScannerError('cancelled','inventory scroll cancelled')
        capture_failures=0
        for _ in range(8):
            try:frame=self.capture.wait_stable(target,cancel,timeout=4)
            except ScannerError as exc:
                if exc.code in {'capture_timeout','capture_failed'} and capture_failures<2:
                    capture_failures+=1;continue
                raise
            signatures=self.signatures(frame,source)
            if previous is not None and self.page_similarity(previous,signatures)>=rt.value('inventory.scroll.settled_same'):stable+=1
            else:stable=0
            if stable>=2:return frame,signatures
            previous=signatures;frame.close()
            if cancel.wait(.08):raise ScannerError('cancelled','inventory scroll cancelled')
        raise ScannerError('inventory_scroll_unsettled','scroll did not stabilize')

    def scroll_once(self,target,cancel,attempt):
        """Drag inside the list's right padding: it scrolls, but a mis-read tap selects nothing."""
        if cancel.is_set():raise ScannerError('cancelled','inventory scroll cancelled')
        track=self.regions['scroll_track'];x,start_y=track['x'],track['start_y'];end_y=track['end_y'][attempt-1]
        drag=getattr(self.capture,'drag_scroll',None)
        if callable(drag):
            drag(ScanContext.of(target).replace(cancel=cancel),(x,start_y),(x,end_y))
            self.trace.append(dict(input='drag_scroll',start=[x,start_y],end=[x,end_y],attempt=attempt))
        else:
            # Two wheel notches keep at least two complete overlap rows in the five-row viewport.
            delta=(-240,-360)[attempt-1]
            self.capture.scroll(ScanContext.of(target).replace(cancel=cancel,scroll_point=(x,start_y)),delta)
            self.trace.append(dict(input='scroll',delta=delta,attempt=attempt,point=[x,start_y]))

    def _menu_shown(self,frame,source):
        """R-95: True (the filter menu is shown), False (the list page without it) or None (unclear)."""
        try:
            if self.menu_ready(frame,source):return True
        except ScannerError as exc:
            if exc.code!='inventory_prepare_unconfirmed':raise
            return None
        return False if self.detail_recognizer.classify(frame)==source else None

    def _observe_menu(self,target,cancel,source,shown,attempts=3):
        """R-95: (state, a copy of the frame) once the menu is seen shown or gone as asked; (last state, None) if not."""
        state=None
        for attempt in range(attempts):
            if attempt and cancel.wait(.15):raise ScannerError('cancelled','inventory restore cancelled')
            with self.capture.wait_stable(target,cancel) as frame:
                state=self._menu_shown(frame,source)
                if state is shown:return state,frame.copy()
        return state,None

    def _press(self,target,cancel,name,cleanup=False):
        """R-95: one press the input guard may refuse (input_busy, as a wheel tick may be); the screen then decides."""
        try:
            self.click(target,cancel,name,cleanup=cleanup)
        except ScannerError as exc:
            if exc.code!='input_busy':raise
            self.trace.append(dict(input_busy=name,performed=exc.details.get('performed')))

    def _cancel_menu(self,target,cancel,source,reason):
        """R-95: close the open menu with nothing changed (its cancel), see it gone, and leave the return to the wheel."""
        self._press(target,Event(),'filter_cancel_button',cleanup=True)
        state,closed=self._observe_menu(target,cancel,source,False)
        if closed is None:
            raise ScannerError('inventory_prepare_unconfirmed','filter menu did not close after cancel')
        closed.close();self.trace.append(dict(restore_filter=reason));return False

    def _menu_as_prepared(self,frame,source,profile):
        """R-95: whether the open menu shows the values prepare() verified: the equipment sort radio; the item sort radio
        on the sort tab (prepare leaves the menu there) or the profile's only category on the filter tab. Read only."""
        if source=='equipment':
            return self._decision(frame,'eq_sort_rule_check',rt.value('inventory.sort_check.equipment'))[1] is True
        if self.tab_active(frame,'sort_tab'):
            name='sort_name_rule_check' if profile=='student_elephs' else 'sort_rule_check'
            return self._decision(frame,name,rt.value('inventory.sort_check.item'))[1] is True
        if self.tab_active(frame,'filter_tab'):
            wanted=CATEGORY_FILTERS[profile];states={name:self.category_state(frame,name) for name in CATEGORY_BOXES}
            return states[wanted]=='selected' and all(state=='empty' for name,state in states.items() if name!=wanted)
        return False

    def restore_by_filter(self,target,cancel,first):
        """R-95 (CM 12-03 23:00): return the list to its first page through the filter menu instead of the wheel.

        Confirming the filter menu puts the list back at its top (user observation; XB checks it live). One press opens
        the menu (prepare retries, but a second press on an open menu could land on a box), the values it shows must be
        the ones prepare() verified, and confirm is pressed with nothing changed. The menu must be seen open and then
        closed, and the list must show the first page again, measured as the wheel return measures it.
        True: the first page is shown. False: the menu is closed again and the wheel may take over. Raises when the
        menu's state cannot be told (no further input is safe), on cancel and on a changed client size.
        """
        source=self.detail_recognizer.classify(first)
        controls=self.regions.get('controls') or {}
        menu_button,confirm=(('eq_filtermenu_button','eq_filter_confirm_button') if source=='equipment'
                             else ('filtermenu_button','filter_confirm_button'))
        profile=target.get('inventory_scan_profile') or ('equipment' if source=='equipment' else None)
        if (source not in ('item','equipment') or (source=='item' and profile not in CATEGORY_FILTERS)
                or any(name not in controls for name in (menu_button,confirm,'filter_cancel_button'))):
            self.trace.append(dict(restore_filter='unavailable'));return False
        # Press only over the list page itself, seen now without the menu (a failed scroll may have left another
        # screen; the wheel's own checks then report it).
        state,before=self._observe_menu(target,cancel,source,False,attempts=1)
        if before is None:
            self.trace.append(dict(restore_filter='list_not_shown'));return False
        with before:
            _require_same_client_size(first,before)
        self._press(target,cancel,menu_button)
        state,menu=self._observe_menu(target,cancel,source,True)
        if menu is None:
            if state is False:
                self.trace.append(dict(restore_filter='menu_not_shown'));return False
            raise ScannerError('inventory_prepare_unconfirmed','filter menu state unclear on the first page return')
        with menu:
            as_prepared=self._menu_as_prepared(menu,source,profile)
        if not as_prepared:
            return self._cancel_menu(target,cancel,source,'menu_not_as_prepared')
        self._press(target,cancel,confirm)
        state,closed=self._observe_menu(target,cancel,source,False)
        if closed is None:
            if state is True:
                # Still open at the last look (the input guard refused the press): close it unchanged.
                return self._cancel_menu(target,cancel,source,'confirm_not_taken')
            raise ScannerError('inventory_prepare_unconfirmed','filter menu did not close after confirm')
        closed.close()
        for poll in range(6):
            if poll and cancel.wait(.3):raise ScannerError('cancelled','inventory restore cancelled')
            shift=residual=None
            with closing(self.capture.wait_stable(target,cancel,timeout=4)) as now:
                _require_same_client_size(first,now)
                if self.detail_recognizer.classify(now)!=source:
                    raise ScannerError('inventory_prepare_unconfirmed','first page restore left the list screen')
                if len(self.gutter_tops(now,source))>=2:
                    shift,residual=self.measure_shift(first,now,source)
            if shift is None:
                self.trace.append(dict(restore_filter='rows_not_settled'));continue
            self.trace.append(dict(restore_filter_shift_px=round(shift*first.height),residual=residual))
            if shift<=rt.value('inventory.shift.no_motion') and residual<=rt.value('inventory.shift.max_residual'):
                return True
        self.trace.append(dict(restore_filter='not_first_page'));return False

    def restore_first_page(self,target,cancel,frame,first=None,rows=None,by_filter=False):
        """Return the list to its first page (X10).

        With the first page's frame, wheel up (E6: a tick moves 500-700px, the top clamps) and verify
        the list shows that page again (C5e-1); otherwise re-apply the verified display settings.
        R-95: by_filter tries the filter menu's confirm first (restore_by_filter); the wheel stays its fallback.
        last_restore says which way returned the list: 'filter', 'wheel' or 'prepare'.
        """
        self.last_restore=None
        if first is not None:
            _require_same_client_size(first, frame)
        if first is None or not callable(getattr(self.capture,'scroll',None)):
            self.last_restore='prepare'
            return self.prepare(target,cancel,frame)
        if by_filter and self.restore_by_filter(target,cancel,first):
            self.last_restore='filter'
            return None
        source=self.detail_recognizer.classify(first)
        # The wheel point is over the grid (middle column, viewport centre); a wheel never selects a tile.
        base=self.grid_slots(source);viewport=self.regions['list_viewport'][source]
        context=ScanContext.of(target).replace(cancel=cancel,scroll_point=(base[2]['cx'],(viewport['y1']+viewport['y2'])/2))
        ticks=min(10,math.ceil(max(1,rows or 1)/5)+1)
        for _round in (1,2):
            for _tick in range(ticks):
                if cancel.is_set():raise ScannerError('cancelled','inventory restore cancelled')
                try:
                    self.capture.scroll(context,120)
                    self.trace.append(dict(input='wheel_up'))
                except ScannerError as exc:
                    # D21: the result is verified against the first page below, so a disturbed tick is only noted.
                    if exc.code!='input_busy':raise
                    self.trace.append(dict(input_busy='wheel_up',performed=exc.details.get('performed')))
                if cancel.wait(.1):raise ScannerError('cancelled','inventory restore cancelled')
            # The wheel overshoots past the top and springs back (live: an empty list for a moment), so
            # poll until the rows are back and either match the first page or have settled elsewhere.
            previous=None
            for _poll in range(10):
                if cancel.wait(.3):raise ScannerError('cancelled','inventory restore cancelled')
                with closing(self.capture.wait_stable(target,cancel,timeout=4)) as now:
                    _require_same_client_size(first, now)
                    if self.detail_recognizer.classify(now)!=source:
                        raise ScannerError('inventory_prepare_unconfirmed','first page restore left the list screen')
                    if len(self.gutter_tops(now,source))<2:
                        self.trace.append(dict(restore='rows_not_settled'));continue
                    shift,residual=self.measure_shift(first,now,source)
                self.trace.append(dict(restore_shift_px=round(shift*first.height),residual=residual))
                if shift<=rt.value('inventory.shift.no_motion') and residual<=rt.value('inventory.shift.max_residual'):
                    self.last_restore='wheel'
                    return None
                if previous is not None and abs(previous-shift)<=rt.value('inventory.shift.no_motion'):break
                previous=shift
            ticks=10
        raise ScannerError('inventory_prepare_unconfirmed','list did not return to its first page')

    def page_slots(self,source,offset,readable=True):
        """{content index: slot region} for tiles fully inside the list viewport at a content offset.

        offset is the total upward scroll (fraction of frame height) since the first page; rows keep
        the first page's column geometry and move by whole content rows plus the measured phase.
        """
        base=self.grid_slots(source);rows=len(base)//5
        pitch=base[5]['cy']-base[0]['cy'];viewport=self.regions['list_viewport'][source]
        # A readable tile keeps its selection border inside the list; the panel edge clips it otherwise.
        margin=self.regions['list_viewport']['edge_margin'] if readable else 0.0
        # Whole rows scrolled plus a small phase; offset 0 reproduces the first-page grid exactly.
        whole=round(offset/pitch);phase=whole*pitch-offset
        result={}
        for row in range(-1,rows+1):
            template=base[min(max(row,0),rows-1)*5:min(max(row,0),rows-1)*5+5]
            dy=phase+(row-min(max(row,0),rows-1))*pitch
            if row+whole<0:continue
            for col,slot in enumerate(template):
                region=dict(x1=slot['x1'],x2=slot['x2'],cx=slot['cx'],y1=slot['y1']+dy,y2=slot['y2']+dy,cy=slot['cy']+dy)
                if (readable and row == 0 and offset == 0 and source == 'equipment'
                        and getattr(self, '_inset_equipment_top', False)):
                    # Both captures established all five row edges. Trim only the
                    # top outline of a fully visible first tile if it crosses the
                    # read margin by at most two pixels. Keep its input centre.
                    height = self._grid_heights[source]
                    visible_top = round(viewport['y1'] * height)
                    safe_top = visible_top + math.ceil(margin * height)
                    tile_top = round(region['y1'] * height)
                    if tile_top >= visible_top and 0 < safe_top - tile_top <= 2:
                        region['y1'] = safe_top / height
                if not readable and source in getattr(self,'_scan_slots',{}):
                    # A visible fragment below the last readable row is not proof of a list end.
                    # These regions are for the read-only tail check, never for input.
                    region['y1']=max(region['y1'],viewport['y1'])
                    region['y2']=min(region['y2'],viewport['y2'])
                    if region['y2']>region['y1']:
                        region['cy']=(region['y1']+region['y2'])/2
                        result[(row+whole)*5+col]=region
                elif self._inside_viewport(region,source,margin):result[(row+whole)*5+col]=region
        return result

    def _inside_viewport(self,region,source,margin):
        viewport=self.regions['list_viewport'][source]
        height=getattr(self,'_grid_heights',{}).get(source)
        if source in getattr(self,'_scan_slots',{}) and height is not None:
            # ratio_crop uses rounded pixel edges. Compare those same edges,
            # retaining at least the configured margin in whole pixels.
            padding=math.ceil(margin*height)
            top=round(viewport['y1']*height)+padding
            bottom=round(viewport['y2']*height)-padding
            return round(region['y1']*height)>=top and round(region['y2']*height)<=bottom
        return region['y1']>=viewport['y1']+margin and region['y2']<=viewport['y2']-margin

    def gutter_tops(self,frame,source):
        """Tile top edges (px) read from the horizontal grey gutters inside the list viewport (C5e-1, E1).

        A gutter row is almost entirely gutter grey across the grid columns; bands touching the viewport
        edge are cut off and one- or two-pixel bands are selection shadows, so both are dropped.
        The projected tile edge (+3) must also remain inside the viewport.
        """
        base=self.grid_slots(source);viewport=self.regions['list_viewport'][source]
        w,h=frame.size;top=round(viewport['y1']*h)
        box=(round(base[0]['x1']*w),top,round(base[4]['x2']*w),round(viewport['y2']*h))
        low,high=rt.value('inventory.gutter.grey_low'),rt.value('inventory.gutter.grey_high')
        with frame.convert('L') as grey,grey.crop(box) as view,view.point(lambda v:1 if low<=v<=high else 0) as mask:
            data,width=mask.tobytes(),mask.width
            rows=[data[y*width:(y+1)*width].count(1)>=rt.value('inventory.gutter.row_ratio')*width for y in range(mask.height)]
        bands=[];start=None
        for y,gutter in enumerate([*rows,False]):
            if gutter and start is None:start=y
            elif not gutter and start is not None:bands.append((start,y-1));start=None
        return [top+end+3 for start,end in bands if start>0 and end+3<len(rows) and end-start+1>=3]

    def column_bands(self,frame,source):
        """Pixel-column bands of gutter grey around the grid over the list viewport (R-82: the list's outer gutters).

        Gutter grey; a pixel column counts when at least COLUMN_GREY_RATIO of the viewport rows are grey, the rule
        that measured LEGACY_LIST_EDGES and the gate-16 live bands. From 24 px (at 1280) left of the first slot to
        24 px right of the last; fit_list_columns judges them.
        """
        base=self.detail_recognizer.regions['sources'][source]['grid_slots'];viewport=self.regions['list_viewport'][source]
        w,h=frame.size;reach=round(24*w/1280)
        box=(max(0,round(base[0]['x1']*w)-reach),round(viewport['y1']*h),
             min(w,round(base[4]['x2']*w)+reach),round(viewport['y2']*h))
        low,high=rt.value('inventory.gutter.grey_low'),rt.value('inventory.gutter.grey_high')
        with frame.convert('L') as grey,grey.crop(box) as view,view.point(lambda v:1 if low<=v<=high else 0) as mask:
            data,width,height=mask.tobytes(),mask.width,mask.height
        need=COLUMN_GREY_RATIO*height
        columns=[data[x::width].count(1)>=need for x in range(width)]
        bands=[];start=None
        for x,gutter in enumerate([*columns,False]):
            if gutter and start is None:start=x
            elif not gutter and start is not None:bands.append((box[0]+start,box[0]+x-1));start=None
        return bands

    def measure_columns(self,frame,source):
        """R-90: (state, ColumnFit or None) of the list's columns on one frame (measure_list_columns)."""
        base=self.detail_recognizer.regions['sources'][source]['grid_slots']
        w=frame.width
        return measure_list_columns(source,self.column_bands(frame,source),w,
                                    [(slot['x1']*w,slot['x2']*w) for slot in base[:5]])

    def fit_columns(self,frame,source):
        """R-82: the list's ColumnFit from its two outer grey bands, or None (legacy columns)."""
        return self.measure_columns(frame,source)[1]

    def quantity_right(self,source,index,crop_width):
        """R-82: where a slot's quantity strip ends (crop px) under this scan's column fit, or None (crop edge)."""
        columns=getattr(self,'_scan_columns',{}).get(source)
        return None if columns is None else columns.strip_right(index%5,crop_width)

    def identity_columns(self,source,size):
        """R-90 (CM 12-03 16:45 ①): (state, ColumnFit or None) for cutting this scan's identity crops.

        'fitted': this scan measured the columns on both frames (the R-82 fit that also ends the quantity strip).
        'session': this scan could not, but an earlier category of the same client size did in this session (its
        fit, or None when it measured the legacy edges). 'legacy': the legacy edges were measured (or the legacy
        row layout). 'unmeasured': neither; the caller cuts at the legacy place and confirms nothing from it. The
        installed client's own layout values are not among the prepared assets, so they are no source yet. A scan
        that recorded no state (test doubles without calibration) is 'legacy'.
        """
        state=getattr(self,'_column_states',{}).get(source)
        if state==COLUMNS_FITTED:
            return 'fitted',self._scan_columns[source]
        if state==COLUMNS_UNMEASURED:
            remembered=getattr(self,'_session_columns',{})
            key=(source,tuple(size))
            return ('session',remembered[key]) if key in remembered else ('unmeasured',None)
        return 'legacy',None

    def phase_residuals(self,frame,source,offset,calibration=0.0):
        """Observed minus predicted tile-row phase (px, within half a row) for every detected gutter.

        calibration is the first page's residual (offset 0 is exact there): the fixed distance between
        a gutter's end and the slot region's top edge, removed before wrapping.
        """
        base=self.grid_slots(source);h=frame.height
        pitch=(base[5]['cy']-base[0]['cy'])*h;origin=(base[0]['y1']-offset)*h+calibration
        return [(top-origin+pitch/2)%pitch-pitch/2 for top in self.gutter_tops(frame,source)]

    def measure_shift(self,before,after,source,expected=None):
        """(upward shift as a fraction of height, mean grey residual) of the list between two frames."""
        _require_same_client_size(before, after)
        base=self.grid_slots(source);viewport=self.regions['list_viewport'][source]
        w,h=before.size
        box=(round(base[0]['x1']*w),round(viewport['y1']*h),round(base[4]['x2']*w),round(viewport['y2']*h))
        with before.convert('L') as a_full,after.convert('L') as b_full:
            a=a_full.crop(box);b=b_full.crop(box)
        try:
            height=a.height;limit=height-80
            def cost(x,y,shift,span):
                with x.crop((0,shift,x.width,span)) as top,y.crop((0,0,y.width,span-shift)) as bottom:
                    with ImageChops.difference(top,bottom) as diff:return ImageStat.Stat(diff).mean[0]
            with a.resize((a.width//2,height//2)) as a2,b.resize((b.width//2,height//2)) as b2:
                coarse=[cost(a2,b2,shift,a2.height) for shift in range(0,limit//2)]
            # The grid repeats every row, so the half-size search can prefer a basin one pitch away
            # (C5e-1 live: 10px chosen for a 111px move); refine the three best coarse minima at full size.
            minima=[shift for shift in range(len(coarse)) if (shift==0 or coarse[shift]<=coarse[shift-1])
                    and (shift==len(coarse)-1 or coarse[shift]<=coarse[shift+1])]
            candidates={fine for shift in sorted(minima,key=coarse.__getitem__)[:3]
                        for fine in range(max(0,shift*2-4),min(limit,shift*2+4)+1)}
            if expected is not None:
                # A deterministic drag names its distance; its neighbourhood always competes (C5e-1).
                centre=round(expected*h);candidates.update(range(max(0,centre-4),min(limit,centre+4)+1))
            best=min(sorted(candidates),key=lambda shift:cost(a,b,shift,height))
            return best/h,cost(a,b,best,height)
        finally:
            a.close();b.close()

    def drag_distance(self,target,cancel,distance):
        """Deterministic drag (C5e-1, E6): press, prime past the drag threshold, move the distance (a
        fraction of the frame height) in three steps, hold still so no momentum remains, release."""
        if cancel.is_set():raise ScannerError('cancelled','inventory scroll cancelled')
        track=self.regions['scroll_track'];x,start=track['x'],track['start_y']
        priming=rt.value('inventory.scroll.priming_px')/NATIVE_HEIGHT
        path=[(x,start),(x,start-priming)]+[(x,max(0.0,start-priming-distance*step/3)) for step in (1,2,3)]
        hold=rt.value('inventory.scroll.hold_s')
        self.capture.drag_path(ScanContext.of(target).replace(cancel=cancel),[(round(a,6),round(b,6)) for a,b in path],hold)
        self.trace.append(dict(input='drag_path',distance=round(distance,6),hold=hold))
        return distance

    def row_centering(self,source):
        """Downward row displacement (fraction of height) that centres the readable rows (C5e-1).

        The first page sits with its top row about a pixel from the readable top edge; page moves land
        rows lower by this much so the overlap row and the kept selection are never at the edge.
        """
        rows=self.page_slots(source,0.0);viewport=self.regions['list_viewport'][source]
        margin=self.regions['list_viewport']['edge_margin']
        top=min(slot['y1'] for slot in rows.values())-(viewport['y1']+margin)
        bottom=(viewport['y2']-margin)-max(slot['y2'] for slot in rows.values())
        return max(0.0,(bottom-top)/2)

    def page_distance(self,source,offset,rows,centering):
        """Drag distance that lands rows further at the centred phase, from the current offset (C5e-1)."""
        base=self.grid_slots(source);pitch=base[5]['cy']-base[0]['cy']
        return (round((offset+centering)/pitch)+rows)*pitch-centering-offset

    def _wheel_after_unmoving_drag(self,target,cancel,before,source):
        """Verify motion/end with small wheel input on the corrected equipment grid.

        The current client can ignore drag input while still accepting the wheel.
        Two ignored drags alone must not terminate this scan. Keep overlap by using
        a small wheel delta and verify pixels/phase/identities through the normal path.
        """
        if not callable(getattr(self.capture,'scroll',None)):
            raise ScannerError('inventory_scroll_unverified','no independent wheel end check')
        viewport=self.regions['list_viewport'][source]
        point=(self.grid_slots(source)[2]['cx'],(viewport['y1']+viewport['y2'])/2)
        for attempt in (1,2):
            if cancel.is_set():raise ScannerError('cancelled','inventory scroll cancelled')
            self.capture.scroll(ScanContext.of(target).replace(cancel=cancel,scroll_point=point),-30)
            self.trace.append(dict(input='wheel_after_unmoving_drag',delta=-30,attempt=attempt,point=list(point)))
            after,_=self.settled_after(target,cancel,source)
            try:
                if self.detail_recognizer.classify(after)!=source:
                    raise ScannerError('inventory_scroll_unverified','wheel left the verified list')
                shift,residual=self.measure_shift(before,after,source)
                self.trace.append(dict(wheel_shift_px=round(shift*after.height),residual=residual,attempt=attempt))
                if residual>rt.value('inventory.shift.max_residual'):
                    raise ScannerError('inventory_scroll_unverified',f'wheel shift unmatched residual={residual:.2f}')
                if shift>rt.value('inventory.shift.no_motion'):
                    self._wheel_sources=getattr(self,'_wheel_sources',set())|{source}
                    return PageMove(after,shift)
                if attempt==2:return PageMove(after,0.0,True,'verified_no_motion')
            except Exception:
                after.close();raise
            after.close()
        raise ScannerError('inventory_scroll_unverified','wheel end check exhausted')

    def advance(self,target,cancel,before,source,distance=None):
        """Scroll once and measure the real shift; two no-motion drags verify the end of the list.

        With a distance and a capture that can hold a drag, the move is deterministic (C5e-1): the list
        moves by the requested distance and is read right after the release; a shorter move is the end.
        """
        # Corrected item grids have a scrollbar on the legacy drag track.
        # Use the bounded wheel input and verify its actual movement instead.
        if (source in getattr(self,'_wheel_sources',set()) or
                source=='item' and (target.get('inventory_scan_profile') or source in getattr(self,'_scan_slots',{}))):
            return self._wheel_after_unmoving_drag(target,cancel,before,source)
        if distance and callable(getattr(self.capture,'drag_path',None)):
            busy=0;attempt=0
            while attempt<2:
                attempt+=1
                try:requested=self.drag_distance(target,cancel,distance)
                except ScannerError as exc:
                    # D21: a drag the user's input overlapped is measured like any other move (the overlap
                    # check verifies it); one that did not move is retried, at most twice.
                    if exc.code!='input_busy' or busy>=2:raise
                    busy+=1;attempt-=1;requested=distance
                    self.trace.append(dict(input_busy='drag',performed=exc.details.get('performed')))
                    if not exc.details.get('performed'):continue
                after=self.capture.wait_stable(target,cancel,timeout=4)
                try:
                    shift,residual=self.measure_shift(before,after,source,expected=requested)
                except Exception:
                    after.close()
                    raise
                self.trace.append(dict(shift_px=round(shift*after.height),requested_px=round(requested*after.height,1),residual=residual,attempt=attempt))
                if residual>rt.value('inventory.shift.max_residual'):
                    after.close();raise ScannerError('inventory_scroll_unverified',f'list shift unmatched residual={residual:.2f}')
                if shift<=rt.value('inventory.shift.no_motion'):
                    if attempt==2:
                        if source in getattr(self,'_scan_slots',{}):
                            after.close()
                            return self._wheel_after_unmoving_drag(target,cancel,before,source)
                        return PageMove(after,0.0,True,'verified_no_motion',requested)
                    after.close();continue
                return PageMove(after,shift,requested=requested)
            raise ScannerError('inventory_scroll_unverified','scroll recovery exhausted')
        for attempt in (1,2):
            self.scroll_once(target,cancel,attempt)
            after,_signatures=self.settled_after(target,cancel,source)
            try:
                shift,residual=self.measure_shift(before,after,source)
            except Exception:
                after.close()
                raise
            self.trace.append(dict(shift_px=round(shift*after.height),residual=residual,attempt=attempt))
            if residual>rt.value('inventory.shift.max_residual'):
                after.close();raise ScannerError('inventory_scroll_unverified',f'list shift unmatched residual={residual:.2f}')
            if shift<=rt.value('inventory.shift.no_motion'):
                if attempt==2:
                    if source in getattr(self,'_scan_slots',{}):
                        after.close()
                        return self._wheel_after_unmoving_drag(target,cancel,before,source)
                    return PageMove(after,0.0,True,'verified_no_motion')
                after.close();continue
            return PageMove(after,shift)
        raise ScannerError('inventory_scroll_unverified','scroll recovery exhausted')

    def verify_profile_order(self,profile,item_ids):
        order={row.item_id:row.order_index for row in CATALOG if row.profile_id==profile}
        if not item_ids or any(item not in order for item in item_ids):return False
        indices=[order[item] for item in item_ids]
        return indices==sorted(indices) and len(indices)==len(set(indices))

    def close(self):
        for image in self.images.values():image.close()
        self.images.clear()
        getattr(self,'_header_guards',{}).clear()
