"""Keep report counts without leaking unverified names when catalog loading fails."""
from io import BytesIO
import base64,json,unittest,zipfile
from unittest.mock import patch
from core.scanner_session import ScannerError
from core.scan_report import export_session
from tests import test_scanner_diagnostics_x2r as diagnostics


class UnavailableReportCatalogTests(unittest.TestCase):
    service=diagnostics.WireAndReportDiagnosticsTests.service

    def export(self,names):
        service,start,_=self.service()
        ids=[r['candidate_id'] for r in service.snapshot(start['session_id'],start['generation'])['candidates']]
        readiness={**diagnostics.ready(),'missing_names':names}
        return export_session(service,start['session_id'],start['generation'],ids,False,'',
            {**diagnostics.CONTEXT,'scanner_diagnostics':{'readiness':readiness}})

    def test_unavailable_catalog_keeps_counts_but_discards_names_from_response_and_zip(self):
        result=self.export(['unverified-private-name.png','확인 못한 이름.png'])
        safe=result['summary']['diagnostics']['readiness']
        self.assertEqual((14,0,[],[]),(safe['missing_count'],safe['corrupt_count'],safe['missing_names'],safe['corrupt_names']))
        with zipfile.ZipFile(BytesIO(base64.b64decode(result['zip_base64']))) as archive:
            raw=archive.read('diagnostic.json').decode('utf-8')
        self.assertNotIn('unverified-private-name',raw);self.assertNotIn('확인 못한 이름',raw)
        self.assertEqual(safe,json.loads(raw)['scanner_diagnostics']['readiness'])

    def test_bad_paths_controls_and_names_against_known_catalog_still_reject(self):
        for name in ('../private.png','C:\\private.png','https://x/private.png','bad\n.png'):
            with self.subTest(name=name),self.assertRaises(ScannerError):self.export([name])
        with patch('core.scanner_diagnostics.catalog_basenames',return_value=set()):
            with self.assertRaises(ScannerError):self.export(['unverified.png'])
        with patch('core.scanner_diagnostics.catalog_basenames',return_value={'known.png'}):
            self.assertEqual(['known.png'],self.export(['known.png'])['summary']['diagnostics']['readiness']['missing_names'])

if __name__=='__main__':unittest.main()
