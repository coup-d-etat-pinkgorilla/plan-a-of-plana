"""Approval callbacks must survive the real startup and tutorial wrappers."""
import os
from pathlib import Path
from threading import Event,RLock
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import test_cooperative_stdio as stdio
from core.tutorial_runtime import TutorialApplicationProtocol
from core.user_state_startup import MigrationStartupProtocol

class WrappedStdioTests(stdio.StdioTests):
    def setUp(self):
        original=stdio.subprocess.Popen
        helper=Path(__file__).with_name('cooperative_wrapped_stdio_fixture.py')
        def wrapped(args,**kwargs):
            args=list(args);args[-1]=str(helper)
            env=kwargs['env'].copy()
            env['PYTHONPATH']=os.pathsep.join(filter(None, [
                str(Path(stdio.__file__).parent.parent), str(Path(stdio.__file__).parent),
                env.get('PYTHONPATH', '')]))
            kwargs['env']=env
            return original(args,**kwargs)
        with patch.object(stdio.subprocess,'Popen',side_effect=wrapped):super().setUp()

class CallbackOwnershipTests(unittest.TestCase):
    def app(self):
        app=object.__new__(TutorialApplicationProtocol)
        app._lock=RLock();app._sessions={};app._real_app=None;app._practice_app=None;app._practice_token=None
        return app
    def test_callbacks_do_not_initialize_missing_apps(self):
        app=self.app();app._factory=lambda:self.fail('must not initialize')
        app.response_queued({'payload':{'session_id':'missing'}},{'payload':{'accepted':True}})
        app.transport_failed()
        blocked=Event();calls=[]
        protocol=MigrationStartupProtocol(lambda:calls.append('factory'),lambda **kw:blocked.wait(1))
        try:
            protocol.response_queued({},{});protocol.transport_failed()
            self.assertEqual([],calls);self.assertTrue(protocol._cancel.is_set())
        finally:blocked.set();protocol.close()
    def test_receipt_goes_only_to_current_session_owner(self):
        app=self.app();seen=[]
        app._real_app=SimpleNamespace(response_queued=lambda *a:seen.append('real'))
        app._practice_app=SimpleNamespace(response_queued=lambda *a:seen.append('practice'))
        app._practice_token='new';app._sessions={'real':None,'old':'old','new':'new'}
        for identity in ('real','old','new','missing'):
            app.response_queued({'payload':{'session_id':identity}},{'payload':{'accepted':True}})
        self.assertEqual(['real','practice'],seen)
    def test_transport_failure_reaches_both_existing_owners(self):
        app=self.app();seen=[]
        app._real_app=SimpleNamespace(transport_failed=lambda:seen.append('real'))
        app._practice_app=SimpleNamespace(transport_failed=lambda:seen.append('practice'))
        app.transport_failed();self.assertEqual(['real','practice'],seen)

    def test_broken_writer_revokes_active_authority_through_both_wrappers(self):
        from core.cooperative_input import InputSections, SectionStopped
        from core.jsonl_multiplexer import JsonlMultiplexer
        sections=InputSections(lambda *_:None,lambda _:None)
        lease=sections.request('drag','navigation_required')['lease_id']
        sections.answer(lease,'approve');sections.response_queued(lease)
        sections.observe(available=True,buttons_clear=True,idle_seconds=1,counter=0)
        cancelled=Event()
        def cancel():sections.cancel();cancelled.set()
        app=self.app();app._real_app=SimpleNamespace(transport_failed=cancel)
        outer=MigrationStartupProtocol(lambda:self.fail('must not initialize'),lambda **kw:None)
        outer._protocol=app
        class Broken:
            def write(self,value):raise BrokenPipeError()
        mux=JsonlMultiplexer(Broken(),on_failure=outer.transport_failed)
        try:
            # Failure notification is on a writer thread. A dispatch lock held
            # by the caller must not delay revoking the active scanner grant.
            with outer._lock,app._lock:
                mux.publish_response({'id':'synthetic'})
                self.assertTrue(cancelled.wait(1))
            with self.assertRaises(SectionStopped):sections.authorize()
        finally:
            mux.close();outer._protocol=None;outer.close()

if __name__=='__main__':unittest.main()
