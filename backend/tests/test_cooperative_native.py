import unittest
from ctypes import sizeof
from types import SimpleNamespace
from threading import Event
from uuid import UUID
from core.cooperative_input import InputSections, SectionStopped
from core.cooperative_native import _Call, _NativeProxy
from core.windows_scanner_adapter import _INPUT, _MOUSEINPUT, _KEYBDINPUT
from core.scanner_input_diagnostics import input_failure

class Raw:
    def __init__(self):self.calls=[];self.foreground=1;self.hit=1;self.results=[];self.origin=(0,0)
    def GetForegroundWindow(self):return self.foreground
    def GetAncestor(self,window,kind):return window
    def GetCursorPos(self,point):point._obj.x=10;point._obj.y=10;return True
    def WindowFromPoint(self,point):return self.hit
    def ScreenToClient(self,window,point):return True
    def ClientToScreen(self,window,point):point._obj.x+=self.origin[0];point._obj.y+=self.origin[1];return True
    def SendInput(self,count,events,size):
        self.calls.append(('send',[int(events[i].mi.dwFlags) if events[i].type==0 else int(events[i].ki.dwFlags) for i in range(count)]))
        return self.results.pop(0) if self.results else count
    def PostMessageW(self,*args):self.calls.append(('post',args[1]));return True
    def SetCursorPos(self,*args):self.calls.append(('cursor',args));return True
    def SetForegroundWindow(self,*args):self.calls.append(('foreground',args));return True
    def BringWindowToTop(self,*args):self.calls.append(('top',args));return True
    def AttachThreadInput(self,*args):self.calls.append(('attach',args));return True

class Guard:
    available=True;counter=0
    def configure_scope(self,*args):pass
    def observation(self):return dict(available=self.available,counter=self.counter,idle_seconds=1)

class NativeTests(unittest.TestCase):
    def setUp(self):
        self.raw=Raw();self.guard=Guard();self.cancel=Event();self.clock=0;self.events=[]
        self.sections=InputSections(lambda k,p:self.events.append(k),lambda _:None,clock=lambda:self.clock,ids=lambda:str(UUID(int=1,version=4)))
        adapter=SimpleNamespace(_libraries=lambda:(self.raw,None),_checked_hwnd=lambda _:1,_client=lambda *_:(100,100),_guard=self.guard,_modifiers_clear=lambda _:True)
        self.call=_Call(adapter,{},self.sections,self.cancel,None);self.proxy=_NativeProxy(self.call,self.raw)
    def active(self):
        lease=self.sections.request('drag','navigation_required')['lease_id'];self.sections.answer(lease,'approve');self.sections.response_queued(lease);self.sections.observe(**self.call.sample())
    def send(self,flags):
        events=(_INPUT*1)(_INPUT(type=0,mi=_MOUSEINPUT(dwFlags=flags)))
        return self.proxy.SendInput(1,events,sizeof(_INPUT))
    def test_unapproved_foreground_cursor_and_input_are_blocked(self):
        for call in (lambda:self.proxy.SetCursorPos(10,10),lambda:self.proxy.SetForegroundWindow(1),lambda:self.send(2)):
            with self.assertRaises(SectionStopped):call()
        self.assertEqual([],self.raw.calls)
    def test_cancel_after_down_allows_only_owned_release(self):
        self.active();self.send(2);self.cancel.set()
        for call in (lambda:self.send(1),lambda:self.proxy.SetCursorPos(20,20),lambda:self.proxy.SetForegroundWindow(2)):
            with self.assertRaises(SectionStopped):call()
        self.assertEqual(1,self.send(4));self.assertTrue(self.call.release_owned())
        self.assertEqual([('send',[2]),('send',[4])],self.raw.calls)
    def test_counter_change_expiry_focus_and_occlusion_block_next_move(self):
        for failure in ('counter','expiry','focus','hit','unavailable'):
            with self.subTest(failure=failure):
                self.setUp();self.active();self.send(2)
                if failure=='counter':self.guard.counter+=1
                if failure=='expiry':self.clock=30
                if failure=='focus':self.raw.foreground=2
                if failure=='hit':self.raw.hit=2
                if failure=='unavailable':self.guard.available=False
                with self.assertRaises(SectionStopped):self.send(1)
                self.assertTrue(self.call.release_owned())
                self.assertEqual([('send',[2]),('send',[4])],self.raw.calls)
    def test_partial_insertion_tracks_only_actual_down(self):
        self.active();self.raw.results=[1]
        values=(_INPUT*2)(_INPUT(type=0,mi=_MOUSEINPUT(dwFlags=2)),_INPUT(type=0,mi=_MOUSEINPUT(dwFlags=4)))
        self.assertEqual(1,self.proxy.SendInput(2,values,sizeof(_INPUT)))
        self.sections.cancel();self.assertTrue(self.call.release_owned());self.assertEqual(('send',[4]),self.raw.calls[-1])
    def test_zero_insertion_does_not_release_user_input(self):
        self.active();self.raw.results=[0];self.send(2);self.sections.cancel();self.assertTrue(self.call.release_owned())
        self.assertEqual([('send',[2])],self.raw.calls)
        with self.assertRaises(SectionStopped):self.send(4)
    def test_failed_release_is_reported_without_new_down(self):
        self.active();self.send(2);self.cancel.set();self.raw.results=[0]
        self.assertFalse(self.call.release_owned());self.assertEqual([('send',[2]),('send',[4])],self.raw.calls)
    def test_background_posted_key_needs_no_foreground_and_cannot_run_after_cancel(self):
        self.raw.foreground=2
        self.proxy.PostMessageW(1,0x100,39,1)
        self.cancel.set()
        self.proxy.PostMessageW(1,0x101,39,0)
        with self.assertRaises(SectionStopped):self.proxy.PostMessageW(1,0x100,39,1)
        self.assertEqual([('post',0x100),('post',0x101)],self.raw.calls)
    def test_active_post_cannot_bypass_expired_lease(self):
        self.active();self.clock=30
        with self.assertRaises(SectionStopped):self.proxy.PostMessageW(1,0x100,39,1)
        self.assertEqual([],self.raw.calls)
    def test_window_move_or_covered_destination_blocks_cursor_before_movement(self):
        self.active();self.raw.origin=(50,50)
        with self.assertRaises(SectionStopped):self.proxy.SetCursorPos(20,20)
        self.assertEqual([],self.raw.calls)
        self.raw.origin=(0,0);self.raw.hit=2
        with self.assertRaises(SectionStopped):self.proxy.SetCursorPos(20,20)
        self.assertEqual([],self.raw.calls)
    def test_input_scope_mouse_hit_and_keyboard_foreground(self):
        point=SimpleNamespace(x=10,y=10)
        self.raw.hit=2;self.assertFalse(self.call.inside('mouse',point))
        self.raw.hit=1;self.assertTrue(self.call.inside('mouse',point))
        point.x=200;self.assertFalse(self.call.inside('mouse',point))
        self.raw.foreground=2;self.assertFalse(self.call.inside('keyboard'))
        self.raw.foreground=1;self.assertTrue(self.call.inside('keyboard'))
    def test_v1_rejects_planner_and_v2_has_closed_shape(self):
        value=dict(version=2,action='key',stage='focus',target_class='unity',foreground=dict(same_process=False,same_root=False,window_class='planner'),hit=None)
        self.assertEqual(value,input_failure(value))
        value['version']=1
        with self.assertRaises(ValueError):input_failure(value)
        value['version']=2;value['raw_pid']=123
        with self.assertRaises(ValueError):input_failure(value)

if __name__=='__main__':unittest.main()
