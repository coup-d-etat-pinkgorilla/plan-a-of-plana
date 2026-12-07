import json
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import Mock

from core.tactical_name_field import NameField
from core.tactical_lobby_scanner import TacticalLobbyMatcherAdapter
from tools.package_release import assert_no_tactical_enrollment, assert_release_payload_path, inventory
from tools import audit_release_payload


class UnenrolledNameTests(TestCase):
    def test_empty_bank_does_not_read_font_picture_or_current_name_crop(self):
        catalog = Mock()
        catalog.load.return_value = {"assets":[]}
        field = NameField(catalog)
        for _ in range(3):
            match = field.match(None)
            self.assertEqual(("",0.0,0.0,"unreadable_name"),(match.identity,match.score,match.margin,match.source))
            self.assertFalse(TacticalLobbyMatcherAdapter._accepted(match,(0,0)))
        catalog.load.assert_called_once()
        catalog.assets.assert_not_called()
        catalog.resolve.assert_not_called()

    def test_name_images_fail_listing_without_disclosing_filename(self):
        for suffix in ("names", "names/example.png", "NAME_0.png"):
            with self.subTest(suffix=suffix):
                with self.assertRaisesRegex(ValueError,"must be omitted") as raised:
                    assert_release_payload_path("backend/assets/recognition/v1/templates/tactical_lobby/"+suffix)
                self.assertNotIn(suffix,str(raised.exception))
        for suffix in ("ranks/8.png","rank-glyphs.png","portraits/public.png"):
            assert_release_payload_path("backend/assets/recognition/v1/templates/tactical_lobby/"+suffix)

    def test_catalog_with_only_enrollment_metadata_is_rejected(self):
        with TemporaryDirectory() as base:
            root=Path(base)
            (root/"backend/data").mkdir(parents=True)
            (root/"backend/data/fixture.json").write_bytes(b"{}")
            (root/"ba_planner_v7.exe").write_bytes(b"inert test")
            reg=root/"backend/assets/recognition/v1"
            reg.mkdir(parents=True)
            for name in ("manifest.json","another_manifest.json"):
                manifest=reg/name
                for row in ({"purpose":"tactical-name-template","path":"renamed.png"},
                            {"purpose":"other","opponent_name":"test-only"}):
                    manifest.write_text(json.dumps({"assets":[row]}),encoding="utf8")
                    with self.assertRaisesRegex(ValueError,"registrations must be omitted"):
                        inventory(root,"app",root/"unused",allow_bundled_recognition_assets=True)
                manifest.write_text(json.dumps({"assets":[{"purpose":"tactical-rank-template"}]}),encoding="utf8")
                self.assertIn("backend/assets/recognition/v1/"+name,inventory(root,"app",root/"unused"))

    def test_audit_can_reject_a_pinned_registration_without_a_name_image(self):
        # Exercise the public auditor with an in-memory archive of one fictional manifest.
        from hashlib import sha256
        from tempfile import NamedTemporaryFile
        from zipfile import ZipFile
        which="app/backend/assets/recognition/v1/manifest.json"
        for enrolled in (True,False):
            doc={"assets":[{"purpose":"tactical-name-template"}] if enrolled else []}
            data=json.dumps(doc).encode()
            files=[dict(path=which,bytes=len(data),sha256=sha256(data).hexdigest())]
            with BytesIO() as buffer:
                with ZipFile(buffer,"w") as archive:
                    archive.writestr(which,data)
                    archive.writestr("release-manifest.json",json.dumps(dict(files=files)))
                buffer.seek(0)
                allow=dict(schemaVersion=1,files=files)
                if enrolled:
                    with self.assertRaisesRegex(ValueError,"registrations must be omitted"):
                        audit_release_payload.audit(buffer,allow)
                else:
                    self.assertEqual("PASS",audit_release_payload.audit(buffer,allow)["status"])
