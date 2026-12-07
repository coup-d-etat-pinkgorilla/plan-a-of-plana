import unittest
from types import SimpleNamespace

from PIL import Image

from core import native_weapon_state_art as weapon, native_student_labels as labels
from core.native_weapon_state_registration import MEMBERS
from core.scanner_session import ScannerError
from core.student_weapon_recognizer import StudentWeaponRecognizer


class StudentStateSupplyTests(unittest.TestCase):
    def test_independent_flag_enrollment_cannot_replace_a_native_registration(self):
        import json
        from hashlib import sha256
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from core.native_student_label_registration import MEMBERS as registrations

        path, row = next((k, v) for k, v in registrations.items()
                         if v[0] == "student-equipment-menu-flag-template")
        donor = f"../v6/templates/{Path(path).parent.name}/{Path(path).name}"
        raw = b"test enrollment bytes"
        asset = SimpleNamespace(path=path, purpose=row[0], identity=row[1], source_path=donor,
                                sha256=sha256(raw).hexdigest(), bytes=len(raw))
        enrollment = dict(path=path, purpose=row[0], equipment_value=row[1], source_path=donor,
                          sha256=asset.sha256, bytes=len(raw))
        with TemporaryDirectory() as directory:
            auxiliary = Path(directory) / "student_equipment_manifest.json"
            auxiliary.write_text(json.dumps({"version": 1, "assets": [enrollment]}))
            catalog = SimpleNamespace(load=lambda: {}, resolve=lambda name: Path(directory) / name)
            self.assertIsNone(labels.checked(asset, raw, catalog=catalog))
            with self.assertRaises(ScannerError):
                labels.checked(asset, b"changed", catalog=catalog)
            catalog.load = lambda: {"source_version": "user-local-native-v1", "native_generated": [path]}
            with self.assertRaises(ScannerError):
                labels.checked(asset, raw, catalog=catalog)
            catalog.load = lambda: {}
            auxiliary.write_text(json.dumps({"version": 1, "assets": []}))
            with self.assertRaises(ScannerError):
                labels.checked(asset, raw, catalog=catalog)

    def test_archive_rows_are_pinned_to_their_original_identity(self):
        from core import native_archived_count_zero as archive
        from core.native_archived_zero_registration import MEMBERS as rows
        for path, (identity, size, digest, new_size, new_digest, _) in rows.items():
            row=dict(path=path,identity_value=identity,bytes=size,sha256=digest,
                     purpose='inventory-detail-count',scan_kind='inventory')
            self.assertTrue(archive.registered(row))
            self.assertFalse(archive.registered(dict(row,identity_value='different')))
            self.assertTrue(archive.accepts(row,dict(row,bytes=new_size,sha256=new_digest)))
            self.assertFalse(archive.accepts(row,dict(row,bytes=new_size,sha256=new_digest,required=False)))
            self.assertFalse(archive.render([row],lambda: b'unknown font'))

    def test_unknown_sprite_bytes_never_prepare_weapon_states(self):
        rows=[]
        for path,(purpose,value,size,pin,*_) in MEMBERS.items():
            rows.append(dict(path=path,purpose=purpose,weapon_value=value,scan_kind="student",
                             sha256=pin,bytes=size))
        generated=weapon.render(rows,lambda _: b"different atlas",lambda: None)
        self.assertEqual(set(generated),{p for p in MEMBERS if "/lock/" in p})
        for r in rows:
            self.assertFalse(weapon.registered(dict(r,weapon_value="unexpected")))
            self.assertFalse(weapon.accepts(r,dict(r,bytes=1)))

    def test_weapon_state_guards_rendered_files(self):
        path=next(p for p in MEMBERS if "/state/" in p)
        _,identity,_,_,size,pin,_=MEMBERS[path]
        asset=SimpleNamespace(path=path,identity=identity,bytes=size,sha256=pin)
        with self.assertRaises(ScannerError):
            weapon.state_error(asset,b"corrupt")

    def test_close_flag_competitors_and_uncalibrated_sizes_do_not_promote(self):
        with Image.new("L",(8,6),120) as item:
            item.putpixel((1,1),243)
            bank={"empty":[item],"level_locked":[item]}
            record={"cosines":{"8x6":1.},"max_error":255}
            records={f"2:{label}":record for label in bank}
            self.assertTrue(labels.flag_decision(item,2,bank,records,.6)[-1])
            with item.resize((9,7)) as novel:
                self.assertEqual(labels.flag_bounds(novel,item,record),(0.,1.))
            with Image.new("L",item.size,90) as flat:
                self.assertFalse(labels.flag_decision(flat,2,bank,records,.6)[-1])
                self.assertIsNone(labels.flag_decision(flat,2,bank,records,.6)[0])

    def test_five_star_gate_precedes_color_state(self):
        reader=object.__new__(StudentWeaponRecognizer)
        reader.lock_templates={}
        with Image.new("RGB",(8,8),"white") as image:
            self.assertEqual(reader.read_state(image,student_star=4).value,"no_weapon_system")
