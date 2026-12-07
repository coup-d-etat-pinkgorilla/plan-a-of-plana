"""No game, user data or screenshots: fresh-process native import regression."""
import json
import os
from pathlib import Path
from queue import Empty, Queue
import subprocess
import sys
import tempfile
from threading import Thread
import time
import unittest


class NumericStartupTests(unittest.TestCase):
    def test_background_numeric_work_completes_while_stdio_waits_for_next_request(self):
        fixture = Path(__file__).with_name('numeric_startup_stdio_fixture.py')
        with tempfile.TemporaryDirectory(prefix='ba-numeric-start-') as temp:
            root = Path(temp)
            env = dict(os.environ, BA_PLANNER_USER_DIR=str(root/'user'),
                       BA_PLANNER_STORAGE_ROOT=str(root/'repository'),
                       LOCALAPPDATA=str(root/'local'), APPDATA=str(root/'roaming'),
                       PYTHONDONTWRITEBYTECODE='1', PYTHONIOENCODING='utf-8')
            child = subprocess.Popen([sys.executable, '-B', str(fixture)], env=env,
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, encoding='utf-8')
            replies = Queue()
            def read():
                for line in child.stdout:
                    replies.put(json.loads(line))
            reader = Thread(target=read, daemon=True)
            reader.start()
            try:
                child.stdin.write(json.dumps({'protocol':1,'type':'request','id':'start',
                    'method':'scanner.session.start','payload':{}})+'\n')
                child.stdin.flush()
                deadline = time.monotonic()+10
                rows = []
                while len(rows)<2 and time.monotonic()<deadline:
                    try: rows.append(replies.get(timeout=max(.01,deadline-time.monotonic())))
                    except Empty: break
                self.assertEqual(len(rows),2,'numeric worker stalled while stdin remained open')
                self.assertEqual([r['type'] for r in rows],['response','event'])
                self.assertEqual(rows[1]['payload']['result'],5)
                self.assertIsNone(child.poll())
                self.assertFalse((root/'user').exists(),'numeric initialization must not create user data')
            finally:
                child.stdin.close()
                try: child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.terminate();child.wait(timeout=3)
                reader.join(timeout=1)
                child.stdout.close();child.stderr.close()
            self.assertEqual(child.returncode,0)


if __name__ == '__main__':
    unittest.main(verbosity=2)
