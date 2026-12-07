"""Boundary tests for destructive mistakes and isolated interpreter configuration."""
from pathlib import Path
import base64
import hashlib
import tempfile
import unittest

from tools.build_portable_python import PTH, build as _build, excluded, plan as _plan, production_files


def write_opencv_fixture(packages):
    info = 'opencv_python_headless-4.13.0.92.dist-info'
    contents = {
        f'{info}/METADATA': b'Name: opencv-python-headless\nVersion: 4.13.0.92\n',
        'cv2/cv2.pyd': b'synthetic binding',
        'cv2/__init__.py': b'# synthetic loader',
        'cv2/LICENSE.txt': b'test license',
        'cv2/LICENSE-3RD-PARTY.txt': b'test notices',
        'cv2/unrelated.dll': b'out of scope',
    }
    records = []
    for name, data in contents.items():
        path = packages / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_bytes(data)
        digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b'=').decode()
        records.append(f'{name},sha256={digest},{len(data)}\n')
    (packages / info / 'RECORD').write_text(''.join(records), encoding='utf8')

# Synthetic legacy tests deliberately contain no real wheel metadata.
def build(*args):return _build(*args,production_only=False)
def plan(*args):return _plan(*args,production_only=False)


class BuilderTests(unittest.TestCase):
    def test_production_closure_uses_records_and_excludes_dev_test_distributions(self):
        with tempfile.TemporaryDirectory() as temporary:
            packages=Path(temporary)
            def dist(name,requirements=()):
                info=packages/(name+'-1.dist-info');info.mkdir()
                module=name+'.py';(packages/module).write_bytes(name.encode())
                (info/'METADATA').write_text('Name: '+name+'\nVersion: 1\n'+''.join('Requires-Dist: '+r+'\n' for r in requirements))
                (info/'RECORD').write_text(module+',,\n'+info.name+'/METADATA,,\n'+info.name+'/RECORD,,\n')
            dist('pillow',('shared','uninstalled; extra == "tests"'))
            write_opencv_fixture(packages)
            for name in ('unitypy','openpyxl','defusedxml','numpy','shared','ruff','jsonschema'):dist(name)
            # NumPy's numerical DLLs sit beside its package and must follow
            # the wheel RECORD into the isolated runtime.
            dll=packages/'numpy.libs/blas.dll';dll.parent.mkdir();dll.write_bytes(b'synthetic dll')
            with (packages/'numpy-1.dist-info/RECORD').open('a') as f:f.write('numpy.libs/blas.dll,,\n')
            # A production wheel's own tests/fixtures are not runtime payload.
            record=packages/'shared-1.dist-info/RECORD'
            for name in ('shared/tests/unit.py','shared/fixtures/key.json','shared/TEST/case.py'):
                p=packages/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b'not runtime')
                with record.open('a') as f:f.write(name+',,\n')
            for name in ('shared-1.dist-info/direct_url.json', 'shared-1.dist-info/LICENSE',
                         'shared/direct_url.json'):
                p=packages/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b'test data')
                with record.open('a') as f:f.write(name+',,\n')
            selected=production_files(packages)
            self.assertNotIn('shared-1.dist-info/direct_url.json', selected)
            self.assertIn('shared/direct_url.json', selected)
            self.assertIn('shared-1.dist-info/LICENSE', selected)
            self.assertIn('shared-1.dist-info/METADATA', selected)
            self.assertIn('shared.py',selected)
            self.assertIn('numpy.py',selected)
            self.assertIn('numpy.libs/blas.dll',selected)
            self.assertIn('cv2/cv2.pyd',selected)
            self.assertNotIn('cv2/unrelated.dll',selected)
            self.assertNotIn('ruff.py',selected)
            self.assertNotIn('jsonschema.py',selected)
            self.assertFalse(any('/tests/' in n.casefold() or '/fixtures/' in n.casefold() or '/test/' in n.casefold() for n in selected))

    def test_missing_production_dependency_refuses_to_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            with self.assertRaisesRegex(ValueError,'missing installed production'):
                production_files(Path(temporary))

    def inputs(self, root):
        base, packages = root / 'python', root / 'packages'
        for directory in (base / 'Lib', base / 'DLLs', packages):
            directory.mkdir(parents=True)
        for name in ('python.exe', 'python311.dll', 'python3.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'LICENSE.txt'):
            (base / name).write_bytes(name.encode())
        (base / 'Lib/os.py').write_bytes(b'stdlib')
        (packages / 'example.py').write_bytes(b'dependency')
        return base, packages

    def test_refuses_existing_output_without_touching_it(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            base, packages = self.inputs(root)
            output = root / 'runtime'
            output.mkdir()
            marker = output / 'keep'
            marker.write_bytes(b'active')
            with self.assertRaisesRegex(ValueError, 'already exists'):
                build(base, packages, output)
            self.assertEqual(marker.read_bytes(), b'active')

    def test_refuses_destination_inside_or_above_source(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            base, packages = self.inputs(root)
            with self.assertRaisesRegex(ValueError, 'disjoint'):
                build(base, packages, base / 'new-runtime')
            self.assertFalse((base / 'new-runtime').exists())

    def test_copy_keeps_license_and_dependency_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            base, packages = self.inputs(root)
            info = packages / 'example-1.dist-info'
            info.mkdir()
            (info / 'METADATA').write_text('Name: example\nVersion: 1\n')
            (info / 'LICENSE').write_bytes(b'license')
            (packages / 'host.pth').write_bytes(b'C:/private')
            receipt = build(base, packages, root / 'runtime')
            self.assertEqual(receipt['distributions'], [{'name': 'example', 'version': '1'}])
            self.assertTrue((root / 'runtime/LICENSE-Python.txt').exists())
            self.assertTrue((root / 'runtime/Lib/site-packages/example-1.dist-info/LICENSE').exists())
            self.assertFalse((root / 'runtime/Lib/site-packages/host.pth').exists())
            self.assertEqual((root / 'runtime/Scripts/python311._pth').read_bytes(), PTH)
            self.assertNotIn(b'import site', PTH)

    def test_runtime_omits_only_the_cpython_file_association_icons(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            base, packages = self.inputs(root)
            dlls = base / 'DLLs'
            names = ('py.ico', 'pyc.ico', 'pyd.ico', '_ssl.pyd', 'codec.dll', 'unexpected.ico')
            for name in names:
                (dlls / name).write_bytes(name.encode())
            destination = root / 'runtime'
            build(base, packages, destination)
            for name in names[:3]:
                self.assertFalse((destination / 'DLLs' / name).exists())
            for name in names[3:]:
                self.assertEqual((destination / 'DLLs' / name).read_bytes(), name.encode())

    def test_rejects_link_even_if_excluded(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            base, packages = self.inputs(root)
            import subprocess
            result = subprocess.run(['cmd.exe', '/d', '/c', 'mklink', '/J', str(packages / 'PySide6'), str(base / 'Lib')], capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            try:
                with self.assertRaisesRegex(ValueError, 'linked'):
                    plan(base, packages)
            finally:
                # Remove the junction itself, never the referenced tree.
                (packages / 'PySide6').rmdir()

    def test_qt_and_editable_paths_are_excluded(self):
        for name in ('PySide6', 'shiboken6', 'PyQt6-6.dist-info', 'qtpy', 'host.egg-link', '__editable___local.pth', 'ba_planner_v7_backend-0.1.dist-info'):
            self.assertTrue(excluded(name, 'packages'), name)


if __name__ == '__main__':
    unittest.main(verbosity=2)
