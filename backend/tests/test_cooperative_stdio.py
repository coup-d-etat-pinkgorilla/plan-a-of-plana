import json
import os
from pathlib import Path
from queue import Queue, Empty
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Event, Thread
from time import monotonic
import unittest
from core.jsonl_multiplexer import JsonlMultiplexer
from core.cooperative_input import InputSections, SectionStopped

class OutputFailureTests(unittest.TestCase):
    def test_unused_lazy_scanner_is_not_initialized_on_output_failure(self):
        from core.backend_process import _LazyScannerService
        calls=[]
        scanner=_LazyScannerService(lambda:calls.append(True))
        scanner.transport_failed();self.assertEqual([],calls);scanner.close()

    def test_broken_output_revokes_authority_and_unblocks_full_queue(self):
        entered=Event();release=Event();cancel=Event()
        class Broken:
            def write(self,value):entered.set();release.wait(1);raise BrokenPipeError()
        sections=InputSections(lambda *_:None,lambda _:None,cancel=cancel)
        lease=sections.request('drag','navigation_required')['lease_id']
        sections.answer(lease,'approve');sections.response_queued(lease)
        sections.observe(available=True,buttons_clear=True,idle_seconds=1,counter=0)
        mux=JsonlMultiplexer(Broken(),capacity=2,on_failure=cancel.set)
        try:
            mux.publish_response({'id':'first'});self.assertTrue(entered.wait(1))
            mux.publish_response({'id':'second'});mux.publish_response({'id':'third'})
            ended=Event();errors=[]
            def publish():
                try:mux.publish_response({'id':'blocked'})
                except BrokenPipeError:errors.append(True)
                finally:ended.set()
            thread=Thread(target=publish);thread.start();release.set()
            self.assertTrue(cancel.wait(1));self.assertTrue(ended.wait(1));thread.join(1)
            self.assertEqual([True],errors)
            with self.assertRaises(SectionStopped):sections.authorize()
            self.assertEqual('cancelled',sections.snapshot()['outcome'])
        finally:release.set();mux.close()

class StdioTests(unittest.TestCase):
    def setUp(self):
        self.temp=TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        helper=Path(__file__).with_name('cooperative_stdio_fixture.py')
        self.process=subprocess.Popen([sys.executable,'-X','utf8',str(helper)],cwd=helper.parent.parent,
            env={**os.environ,'BA_PLANNER_USER_DIR':self.temp.name},stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,encoding='utf-8')
        self.addCleanup(self.close)
        self.lines=Queue();self.seen=[]
        self.reader=Thread(target=lambda:[self.lines.put(json.loads(line)) for line in self.process.stdout],daemon=True)
        self.reader.start()
    def close(self):
        if self.process.stdin and not self.process.stdin.closed:self.process.stdin.close()
        try:self.process.wait(3)
        except subprocess.TimeoutExpired:self.process.kill();self.process.wait(3)
        self.reader.join(1)
        self.process.stdout.close();self.process.stderr.close()
    def send(self,identity,method,payload):
        self.process.stdin.write(json.dumps(dict(protocol=1,type='request',id=identity,method=method,payload=payload))+'\n');self.process.stdin.flush()
    def until(self,predicate):
        deadline=monotonic()+5
        while monotonic()<deadline:
            try:line=self.lines.get(timeout=max(.001,deadline-monotonic()))
            except Empty:break
            self.seen.append(line)
            if predicate(line):return line
        self.fail('synthetic JSONL response timeout')
    def start(self):
        self.send('start','scanner.session.start',dict(scan_kind='student',target_id='synthetic',input_policy='cooperative_sections_v1'))
        response=self.until(lambda m:m.get('id')=='start')
        self.assertEqual('cooperative_sections_v1',response['payload']['input_policy'])
        required=self.until(lambda m:m['payload'].get('event_kind')=='input_section_required')['payload']
        return dict(session_id=required['session_id'],generation=required['generation'],lease_id=required['input_section']['lease_id'],decision='approve')
    def test_answer_receipt_is_before_active_and_duplicate_cannot_reactivate(self):
        args=self.start();self.send('answer','scanner.session.input.answer',args)
        self.until(lambda m:m['payload'].get('event_kind')=='terminal')
        receipt=next(i for i,m in enumerate(self.seen) if m.get('id')=='answer')
        active=next(i for i,m in enumerate(self.seen) if m['payload'].get('event_kind')=='input_section_active')
        self.assertLess(receipt,active)
        self.send('repeat','scanner.session.input.answer',args)
        repeated=self.until(lambda m:m.get('id')=='repeat')
        self.assertTrue(repeated['payload']['accepted'])
        self.send('snapshot','scanner.session.snapshot',{k:args[k] for k in ('session_id','generation')})
        snapshot=self.until(lambda m:m.get('id')=='snapshot')
        self.assertEqual('ended',snapshot['payload']['input_section']['state'])
        self.assertEqual(1,sum(m['payload'].get('event_kind')=='input_section_active' for m in self.seen))
    def test_decline_then_cancel_has_no_active(self):
        args=self.start();self.send('decline','scanner.session.input.answer',{**args,'decision':'decline'})
        self.until(lambda m:m.get('id')=='decline')
        self.send('cancel','scanner.session.cancel',{k:args[k] for k in ('session_id','generation')})
        self.until(lambda m:m['payload'].get('event_kind')=='terminal')
        self.assertFalse(any(m['payload'].get('event_kind')=='input_section_active' for m in self.seen))
    def test_eof_while_approval_pending_closes_without_deadlock(self):
        self.start();self.process.stdin.close();self.assertEqual(0,self.process.wait(5))
        self.reader.join(1);self.assertFalse(self.reader.is_alive())
        self.assertEqual('',self.process.stderr.read())

if __name__=='__main__':unittest.main()
