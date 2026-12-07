"""Production protocol composition with synthetic scanner/input only."""
import os
from pathlib import Path
from cooperative_stdio_fixture import match
from core.application_protocol_v1 import ApplicationProtocolV1
from core.scanner_session import ScannerSessionService
from core.tutorial_runtime import TutorialApplicationProtocol
from core.user_state_startup import MigrationStartupProtocol
from core.stdio_server import serve
root=Path(os.environ['BA_PLANNER_USER_DIR'])
def factory():
    scanner=ScannerSessionService(target_provider=lambda:[{'target_id':'synthetic','status':'ready'}],
        student_matcher=match,inventory_matcher=match,repository=None,asset_status=lambda:{'ready':True})
    return TutorialApplicationProtocol(storage_root=root,real_factory=lambda:ApplicationProtocolV1(storage_root=root,scanner_service=scanner))
serve(protocol=MigrationStartupProtocol(factory,lambda **kwargs:None))
