"""Read packaged version identifiers for local diagnostic reports only."""
from pathlib import Path
import json
import re

TOKEN = re.compile(r'[A-Za-z0-9_.:\[\]-]{1,128}\Z')

def packaged_context(backend_dir=None):
    if backend_dir is None:
        from core.runtime_paths import BACKEND_DIR
        backend_dir = BACKEND_DIR
    backend = Path(backend_dir)
    result = {}
    # Runtime is <zip>/app/backend; source validation trees may use <root>/backend.
    for parent in (backend.parent, backend.parent.parent):
        path = parent/'release-manifest.json'
        try:
            if path.stat().st_size > 4 * 1024 * 1024:
                continue
            manifest = json.loads(path.read_bytes())
            if manifest.get('releaseType') != 'app' or manifest.get('schemaVersion') != 1:
                continue
            for source, target in [('appVersion','app_version'),('dataVersionId','data_version_id')]:
                value = manifest.get(source)
                if isinstance(value, str) and TOKEN.fullmatch(value):
                    result[target] = value
            break
        except (OSError, ValueError, AttributeError):
            continue
    for parent in (backend.parent, backend.parent.parent):
        try:
            path = parent/'.ba_planner_data_snapshot.json'
            if path.stat().st_size > 65536:
                continue
            value = json.loads(path.read_bytes()).get('dataVersionId')
            if isinstance(value, str) and TOKEN.fullmatch(value):
                result['data_version_id'] = value
                break
        except (OSError, ValueError, AttributeError):
            continue
    return result
