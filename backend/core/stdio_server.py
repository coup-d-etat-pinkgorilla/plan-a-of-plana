from __future__ import annotations

import json
import sys
import traceback
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from typing import TextIO

from core.jsonl_multiplexer import JsonlMultiplexer
from core.protocol_envelope_v1 import is_account_read, is_discovery_read, is_static_read, trusted_request


def serve(
    stdin: TextIO = sys.stdin,
    stdout: TextIO = sys.stdout,
    stderr: TextIO = sys.stderr,
    *,
    protocol: object | None = None,
    independent_account_reads: bool = False,
) -> None:
    if protocol is None:
        from core.protocol_v1 import PlanningProtocolV1
        protocol = PlanningProtocolV1(
            diagnostic=lambda message: print(message, file=stderr, end="", flush=True)
        )
    handler = protocol
    output = JsonlMultiplexer(stdout, on_failure=getattr(handler,'transport_failed',None))
    bind_event_sink = getattr(handler, "bind_event_sink", None)
    if callable(bind_event_sink):
        bind_event_sink(output.publish_event)
    def respond(message):
        try:
            response = handler.handle(message)  # type: ignore[attr-defined]
        except Exception:
            traceback.print_exc(file=stderr)
            return
        if response is None:
            print("Ignoring untrusted protocol envelope", file=stderr, flush=True)
            return
        output.publish_response(response)
        notify = getattr(handler, 'response_queued', None)
        if callable(notify):
            notify(message, response)

    pending = {}

    def drain():
        for future in pending.values():
            future.result()
        pending.clear()

    try:
        with ExitStack() as workers:
            worker = (workers.enter_context(ThreadPoolExecutor(max_workers=1, thread_name_prefix='discovery'))
                      if independent_account_reads else None)
            for raw_line in stdin:
                if not raw_line.strip():
                    continue
                try:
                    message = json.loads(raw_line)
                except (json.JSONDecodeError, UnicodeError):
                    print("Ignoring malformed JSON protocol line", file=stderr, flush=True)
                    continue
                request = trusted_request(message) if worker is not None else None
                for key in list(pending):
                    if pending[key].done():
                        pending.pop(key).result()
                discovery = request is not None and is_discovery_read(request)
                if pending and (request is None or request['id'] in pending or
                                not (discovery or is_account_read(request) or is_static_read(request))):
                    # A mutation, control message, unknown request or reused ID is a FIFO barrier. Account reads
                    # and the start-loaded catalog reads (gate 25-d B2) answer beside a slow discovery read.
                    drain()
                if discovery:
                    if len(pending) >= 16:
                        pending.pop(next(iter(pending))).result()
                    pending[request['id']] = worker.submit(respond, request)
                else:
                    respond(message)
            drain()
    finally:
        close_handler = getattr(handler, "close", None)
        try:
            if callable(close_handler):
                close_handler()
        finally:
            output.close()
