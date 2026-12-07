"""Isolated experiment on the approved numeric glyphs, with a deterministic save failure."""
import importlib.util
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

MODE = os.environ["XB_O1_PROBE"]
if MODE == "candidate":
    import core
    path = Path(__file__).resolve().parents[3] / "xb_clean_release_20261119/o1-candidate/scanner_session.py"
    spec = importlib.util.spec_from_file_location("core.scanner_session", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    core.scanner_session = module
elif MODE != "baseline":
    raise ValueError("Choose a known experiment source")

import test_recognition_sample_safety_o1 as safety


class UnwritableQuarantine(unittest.TestCase):
    def test_failed_save_preserves_review_and_corrected_retry_succeeds(self):
        case = safety.NumericSampleO1Tests("test_collision_keeps_review_red_until_corrected_field_is_confirmed")
        case.setUp()
        self.addCleanup(case.doCleanups)
        write = case.store.write_numeric
        interrupted = []

        def deny_quarantine(*args, **kwargs):
            if kwargs.get("quarantine_reason"):
                interrupted.append(True)
                raise PermissionError("synthetic unavailable storage")
            return write(*args, **kwargs)

        with patch.object(case.store, "write_numeric", side_effect=deny_quarantine):
            case.test_collision_keeps_review_red_until_corrected_field_is_confirmed()
        self.assertEqual(interrupted, [True])
