"""Run unittest with disposable user roots and a per-test timing receipt.

Usage from backend: py -3.11 tools/run_isolated_tests.py --output-dir ../debug/python-gate
Use repeated --test module.Class.test_name for a focused run. No tests are skipped.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

BACKEND = Path(__file__).resolve().parents[1]


def isolated_environment(root: Path, parent=None) -> dict[str, str]:
    """Drop inherited application overrides, keeping ordinary OS/tool settings."""
    root = root.resolve()
    environment = {key: value for key, value in (os.environ if parent is None else parent).items()
                   if not key.upper().startswith('BA_PLANNER_')}
    environment.update({
        'BA_PLANNER_USER_DIR': str(root/'user'),
        'BA_PLANNER_STORAGE_ROOT': str(root/'user'/'repository'),
        'LOCALAPPDATA': str(root/'local'),
        'APPDATA': str(root/'roaming'),
        # Tests already own unique TemporaryDirectory children. Do not add a
        # nesting level: native fixture cleanup otherwise exceeds Win32 paths.
        'TEMP': str(root.parent), 'TMP': str(root.parent),
        'PYTHONDONTWRITEBYTECODE': '1', 'PYTHONIOENCODING': 'utf-8',
        'PYTHONPATH': str(BACKEND),
    })
    return environment


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


class RecordedResult(unittest.TextTestResult):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.records = []

    def startTest(self, test):
        super().startTest(test)
        self.started = now()
        self.tick = time.perf_counter()
        self.outcome = 'PASS'

    def addFailure(self, test, err):
        self.outcome = 'FAIL'
        super().addFailure(test, err)

    def addError(self, test, err):
        self.outcome = 'ERROR'
        super().addError(test, err)

    def addSubTest(self, test, subtest, err):
        if err is not None:
            self.outcome = 'FAIL' if issubclass(err[0], test.failureException) else 'ERROR'
        super().addSubTest(test, subtest, err)

    def addSkip(self, test, reason):
        self.outcome = 'SKIP'
        super().addSkip(test, reason)

    def addExpectedFailure(self, test, err):
        self.outcome = 'EXPECTED_FAILURE'
        super().addExpectedFailure(test, err)

    def addUnexpectedSuccess(self, test):
        self.outcome = 'UNEXPECTED_SUCCESS'
        super().addUnexpectedSuccess(test)

    def stopTest(self, test):
        self.records.append(dict(test=test.id(), started_utc=self.started, ended_utc=now(),
                                 seconds=round(time.perf_counter()-self.tick, 6), outcome=self.outcome))
        super().stopTest(test)


def worker(args) -> int:
    # Set paths only in the already isolated child, before importing test modules.
    sys.path[:0] = [str(BACKEND/'tests'), str(BACKEND)]
    loader = unittest.TestLoader()
    suite = (loader.loadTestsFromNames(args.test) if args.test else
             loader.discover(str(BACKEND/'tests'), pattern='test*.py'))
    result = unittest.TextTestRunner(verbosity=2, resultclass=RecordedResult).run(suite)
    success = result.wasSuccessful() and result.testsRun > 0
    receipt = dict(started_utc=args.started, ended_utc=now(), tests=result.testsRun,
                   failures=len(result.failures), errors=len(result.errors), skipped=len(result.skipped),
                   expected_failures=len(result.expectedFailures),
                   unexpected_successes=len(result.unexpectedSuccesses), successful=success,
                   records=result.records)
    args.result.write_text(json.dumps(receipt, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    return 0 if success else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path)
    parser.add_argument('--python', type=Path, help='Interpreter override; defaults to backend/.venv when present')
    parser.add_argument('--test', action='append', default=[])
    parser.add_argument('--worker', action='store_true', help=argparse.SUPPRESS)
    parser.add_argument('--result', type=Path, help=argparse.SUPPRESS)
    parser.add_argument('--started', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.worker:
        return worker(args)
    if args.output_dir is None:
        parser.error('--output-dir is required')
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=True)
    run = output/datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S_%f')
    run.mkdir()
    started = now()
    # Keep fixture paths short: tutorial fixtures append owned IDs and atomic
    # journal names, which can exceed Win32 limits below a deep artifact folder.
    with tempfile.TemporaryDirectory(prefix='ba-tsi-', ignore_cleanup_errors=True) as temporary:
        root = Path(temporary)
        env = isolated_environment(root)
        env['BA_PLANNER_DISABLE_GAME_DISCOVERY'] = '1'
        env['USERPROFILE'] = str(root/'user')
        for key in ('BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT', 'LOCALAPPDATA', 'APPDATA', 'TEMP'):
            Path(env[key]).mkdir(parents=True, exist_ok=True)
        keys = ('BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT', 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP',
                'PYTHONDONTWRITEBYTECODE', 'PYTHONIOENCODING', 'PYTHONPATH')
        # Record only explicit safe settings. Never dump inherited environment values.
        (run/'environment.json').write_text(json.dumps({key: env[key] for key in keys}, indent=2)+'\n', encoding='utf-8')
        bundled = BACKEND/'.venv'/('Scripts/python.exe' if os.name == 'nt' else 'bin/python')
        interpreter = args.python.resolve() if args.python else (bundled if bundled.is_file() else Path(sys.executable))
        command = [str(interpreter), '-B', '-X', 'utf8', str(Path(__file__).resolve()),
                   '--worker', '--result', str(run/'result.json'), '--started', started]
        for name in args.test:
            command.extend(['--test', name])
        print(f'ISOLATED_TEST_START {run}', flush=True)
        with (run/'unittest.log').open('w', encoding='utf-8') as log:
            process = subprocess.run(command, cwd=BACKEND, env=env, stdout=log, stderr=subprocess.STDOUT)
        (run/'process.json').write_text(json.dumps(dict(started_utc=started, ended_utc=now(),
            exit_code=process.returncode, interpreter=str(interpreter),
            test_selection=args.test or ['discover tests test*.py']),indent=2)+'\n',encoding='utf-8')
    (run/'cleanup.json').write_text(json.dumps(dict(synthetic_root=str(root),
        removed=not root.exists(), retained_for_diagnosis=root.exists()),indent=2)+'\n',encoding='utf-8')
    print(f'ISOLATED_TEST_END exit={process.returncode} receipt={run}', flush=True)
    return process.returncode


if __name__ == '__main__':
    raise SystemExit(main())
