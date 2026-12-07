"""Replay a local X5 ZIP with the existing scanner golden comparison format."""
from pathlib import Path

from core.scan_report import MAX_ZIP_BYTES, replay_zip
from core.scanner_session import ScannerError
from tools.scanner_golden_dump import dump_comparison


def compare_report(path, dump_dir=None):
    from tools.scanner_consolidation_replay import dumps
    path = Path(path)
    if path.stat().st_size > MAX_ZIP_BYTES:
        raise ScannerError('invalid_report','report archive is too large')
    result = replay_zip(path.read_bytes())
    expected, actual = dumps(result['expected']), dumps(result['actual'])
    dump_comparison('x5-report',expected,actual,dump_dir)
    print('x5-report: '+('same' if result['same'] else 'DIFF')+
          (' (ROI recognition)' if result['recognition_replay'] else ' (diagnostic only; no image replay)'))
    if not result['same']:
        raise SystemExit(1)
    return result


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report_zip')
    parser.add_argument('--dump-dir')
    args = parser.parse_args()
    try:
        compare_report(args.report_zip,args.dump_dir)
    except (ScannerError,OSError) as error:
        parser.exit(2,getattr(error,'code','report_read_failed')+'\n')


if __name__=='__main__':
    main()
