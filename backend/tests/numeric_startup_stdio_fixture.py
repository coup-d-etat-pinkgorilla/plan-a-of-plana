"""Synthetic async numeric work while the real JSONL reader waits for input."""
from pathlib import Path
import importlib.util
from threading import Thread

import core.user_state_startup


class NumericProtocol:
    def bind_event_sink(self, sink):
        self.sink = sink

    def handle(self, request):
        def work():
            import numpy as np
            result = int(np.asarray([2, 3], dtype=np.int64).sum())
            self.sink({'protocol': 1, 'type': 'event', 'method': 'scanner.session.event',
                       'payload': {'session_id': 'synthetic', 'generation': 1,
                                   'event_kind': 'state', 'result': result}})
        self.thread = Thread(target=work, daemon=True)
        self.thread.start()
        return {'protocol': 1, 'type': 'response', 'id': request['id'],
                'method': 'scanner.session.start',
                'payload': {'session_id': 'synthetic', 'generation': 1}}

    def close(self):
        self.thread.join(timeout=1)


if __name__ == '__main__':
    # Use the adjacent candidate or product entrypoint, with the real stdio loop.
    path = Path(__file__).resolve().parents[1] / 'core/backend_process.py'
    spec = importlib.util.spec_from_file_location('numeric_startup_entrypoint', path)
    entrypoint = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(entrypoint)
    core.user_state_startup.MigrationStartupProtocol = lambda *_args: NumericProtocol()
    entrypoint.main()
