"""Persistent synthetic JSONL peer: progress is neither success nor a timeout."""
import json
from queue import Queue, Empty
import subprocess
from threading import Thread
import time


class StartupPeer:
    def __init__(self, args, *, cwd, env):
        self.process = subprocess.Popen(args, cwd=cwd, env=env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding='utf-8', bufsize=1)
        self.responses = Queue()
        self.errors = []
        self.trace = []
        def read_stdout():
            for line in self.process.stdout:
                self.responses.put(json.loads(line))
        def read_stderr():
            self.errors.extend(self.process.stderr.readlines())
        self.reader = Thread(target=read_stdout, daemon=True); self.reader.start()
        self.error_reader = Thread(target=read_stderr, daemon=True); self.error_reader.start()

    def send(self, request, *, timeout=5):
        self.process.stdin.write(json.dumps(request) + '\n'); self.process.stdin.flush()
        try:
            response = self.responses.get(timeout=timeout)
        except Empty:
            raise AssertionError('No correlated startup response: ' + ''.join(self.errors)) from None
        assert response['id'] == request['id'] and response['method'] == request['method']
        self.trace.append(response)
        return response

    def until_ready(self, request, *, timeout=10):
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise AssertionError('Startup did not leave migration progress within the original test limit')
            response = self.send(request, timeout=remaining)
            if response['payload'].get('error', {}).get('code') != 'user_data_migrating':
                return response
            time.sleep(0.01)

    def close(self, *, kill=False):
        if self.process.poll() is None:
            if kill:
                self.process.kill()
            else:
                self.process.stdin.close()
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.process.kill(); self.process.wait(timeout=5)
                raise
        self.reader.join(timeout=2); self.error_reader.join(timeout=2)
        for stream in (self.process.stdin, self.process.stdout, self.process.stderr):
            if stream is not None and not stream.closed: stream.close()

    def __enter__(self):return self
    def __exit__(self, *_):self.close()
