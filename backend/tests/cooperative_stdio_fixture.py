"""Synthetic scanner process: no discovery, native adapter, or user profile."""
import os
from pathlib import Path
from core.application_protocol_v1 import ApplicationProtocolV1
from core.cooperative_input import SectionStopped
from core.scanner_session import ScannerSessionService, ScannerError
from core.stdio_server import serve

def match(target,cancel,progress):
    sections=target.get('_scanner_input_sections')
    if sections is not None:
        sections.request('panel_transaction','detail_required')
        try:
            sections.wait(cancel,lambda:dict(available=True,buttons_clear=True,idle_seconds=1,counter=0))
        except SectionStopped as exc:
            if not cancel.is_set(): target['_scanner_control'].checkpoint()
            raise ScannerError('cancelled','synthetic session stopped') from exc
        sections.complete()
    return []

if __name__=='__main__':
    scanner=ScannerSessionService(target_provider=lambda:[{'target_id':'synthetic','status':'ready'}],
        student_matcher=match,inventory_matcher=match,repository=None,asset_status=lambda:{'ready':True})
    serve(protocol=ApplicationProtocolV1(storage_root=Path(os.environ['BA_PLANNER_USER_DIR']),scanner_service=scanner))
