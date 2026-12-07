import unittest
from threading import Event
from types import SimpleNamespace as NS
from core.inventory_clean_capture import _CleanSelection,capture_clean_page
from core.scanner_session import ScannerError
from test_inventory_clean_capture import Port,SLOTS

class VerifiedPort(Port):
    def __init__(self):
        super().__init__();self.counter=0;self.observations=0;self.legacy=0;self.error=None
        self.capture=NS(selection_input_token=lambda:self.counter)
    def observe_selection(self,*a,**k):
        self.observations+=1;return super().observe_selection(*a,**k)
    def _click_until(self,target,cancel,frame,source,index,previous,slots):
        if self.error:raise ScannerError(self.error,'fake guarded input stopped')
        return super().select(target,cancel,frame,source,index,slots)
    def select(self,*a):
        self.legacy+=1;return super().select(*a)

class Tests(unittest.TestCase):
    def setup_session(self):
        port=VerifiedPort();target={'hwnd':10};event=Event();clock=[1.]
        session=_CleanSelection(port,target,event,'equipment',list(SLOTS.values()),clock=lambda:clock[0])
        with port.frame() as base:frame,_=session.observe(base)
        self.addCleanup(frame.close);self.addCleanup(session.close)
        return port,target,event,clock,session,frame
    def test_fresh_observation_uses_existing_guarded_click(self):
        p,t,e,c,s,f=self.setup_session()
        with s.select(f,4) as after:self.assertEqual(4,after.info['selection'])
        self.assertEqual([4],p.calls);self.assertEqual(0,p.legacy)
    def test_expired_counter_changed_and_unavailable_use_legacy(self):
        for condition in ('expired','input','unavailable','target','slots','copy'):
            with self.subTest(condition=condition):
                p,t,e,c,s,f=self.setup_session()
                if condition=='expired':c[0]+=.051
                elif condition=='input':p.counter+=1
                elif condition=='unavailable':p.counter=None
                elif condition=='target':t['hwnd']=11
                elif condition=='slots':s.slots[0]=dict(s.slots[0],cx=.2)
                elif condition=='copy':f=f.copy();self.addCleanup(f.close)
                with s.select(f,4):pass
                self.assertEqual(1,p.legacy)
    def test_previous_frame_cannot_reuse_consumed_observation(self):
        p,t,e,c,s,f=self.setup_session()
        with s.select(f,4):pass
        with s.select(f,0):pass
        self.assertEqual(1,p.legacy)
    def test_input_during_observation_does_not_mint_fresh_proof(self):
        p,t,e,c,s,f=self.setup_session()
        observe=p.observe_selection
        def interrupted(*a,**k):
            result=observe(*a,**k);p.counter+=1;return result
        p.observe_selection=interrupted
        after,_=s.observe(f)
        self.addCleanup(after.close);self.assertIsNone(s.proof)
        with s.select(after,4):pass
        self.assertEqual(1,p.legacy)
    def test_focus_and_window_errors_propagate_without_cleanup_click(self):
        for code in ('input_focus_changed','window_size_changed','input_busy'):
            p,t,e,c,s,f=self.setup_session();p.error=code
            with self.assertRaises(ScannerError) as raised:s.select(f,4)
            self.assertEqual(code,raised.exception.code);self.assertIsNone(s.proof);self.assertEqual([],p.calls)
    def test_cancel_discards_observation_without_input(self):
        p,t,e,c,s,f=self.setup_session();e.set()
        with self.assertRaises(ScannerError):s.select(f,4)
        self.assertIsNone(s.proof);self.assertEqual([],p.calls)
    def test_same_selection_copies_and_close_invalidates(self):
        p,t,e,c,s,f=self.setup_session()
        with s.select(f,0) as after:self.assertIsNot(after,f)
        self.assertEqual([],p.calls);s.close();self.assertIsNone(s.proof)
    def test_clean_page_preserves_crops_and_restores_with_native_proof(self):
        p=VerifiedPort()
        with p.frame() as f:
            result=capture_clean_page(p,{},Event(),f,'equipment',SLOTS,occupied=lambda _:True)
        self.assertEqual(0,p.current);self.assertEqual(1,p.observations)
        for crop in result.crops.values():self.assertNotIn((255,255,0),set(crop.getdata()))
        result.close()
    def test_windows_token_is_read_only_and_requires_available_guard(self):
        from core.windows_scanner_adapter import WindowsCaptureInputAdapter
        adapter=object.__new__(WindowsCaptureInputAdapter)
        self.assertIsNone(adapter.selection_input_token())
        adapter._guard=NS(observation=lambda:dict(available=False,counter=4))
        self.assertIsNone(adapter.selection_input_token())
        adapter._guard=NS(observation=lambda:dict(available=True,counter=4))
        self.assertEqual(4,adapter.selection_input_token())
