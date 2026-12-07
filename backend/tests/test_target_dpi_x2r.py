import unittest
from core.scanner_target_metadata import configure_libraries,target_metadata
from test_scanner_target_metadata_fb4 import FakeWindows,NativeFunction,HWND,IDENTITY,NULL


class TargetDpiX2RTests(unittest.TestCase):
    def test_measured_dpi_is_bracketed_by_the_same_window_identity(self):
        native=FakeWindows(scale=1.5)
        native.user.GetDpiForWindow=NativeFunction(lambda _hwnd:144)
        configure_libraries(native.user,native.kernel)
        row=target_metadata(HWND,expected_identity=IDENTITY,libraries=(native.user,native.kernel))
        self.assertEqual(144,row['dpi']);self.assertEqual((1280,720),(row['client_width'],row['client_height']))
        self.assertEqual(native.original_context,native.context)

    def test_absent_api_preserves_legacy_unknown_shape_and_never_assumes_96(self):
        native=FakeWindows()
        row=target_metadata(HWND,expected_identity=IDENTITY,libraries=(native.user,native.kernel))
        self.assertNotIn('dpi',row)

    def test_invalid_or_failed_measurement_is_null(self):
        for value in (0,47,961,None,True,144.5):
            with self.subTest(value=value):
                native=FakeWindows();native.user.GetDpiForWindow=NativeFunction(lambda _hwnd:value)
                configure_libraries(native.user,native.kernel)
                row=target_metadata(HWND,expected_identity=IDENTITY,libraries=(native.user,native.kernel))
                self.assertIsNone(row['dpi'])
        native=FakeWindows()
        def fail(_hwnd):raise OSError('PRIVATE_PATH')
        native.user.GetDpiForWindow=NativeFunction(fail);configure_libraries(native.user,native.kernel)
        row=target_metadata(HWND,expected_identity=IDENTITY,libraries=(native.user,native.kernel))
        self.assertIsNone(row['dpi']);self.assertNotIn('PRIVATE_PATH',str(row))

    def test_reused_hwnd_does_not_export_the_old_dpi(self):
        native=FakeWindows()
        def reused(_hwnd):native.pid+=1;return 144
        native.user.GetDpiForWindow=NativeFunction(reused);configure_libraries(native.user,native.kernel)
        row=target_metadata(HWND,expected_identity=IDENTITY,libraries=(native.user,native.kernel))
        self.assertEqual(NULL,row)


if __name__=='__main__':unittest.main()
