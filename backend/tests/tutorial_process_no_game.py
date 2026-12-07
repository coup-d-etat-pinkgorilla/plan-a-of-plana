"""Start the real stdio backend for tutorial E2E with no physical game target."""
from pathlib import Path
import sys
from unittest.mock import patch


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from core import backend_process

    with (
        patch.object(backend_process, "_has_windows_targets", return_value=False),
        patch.object(backend_process, "build_scanner_service",
                     side_effect=AssertionError("Tutorial E2E requested a physical scanner")),
    ):
        backend_process.main()
