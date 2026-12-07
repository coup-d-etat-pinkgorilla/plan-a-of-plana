"""Pair a private copy of the bundled recognition assets with a synthetic client."""
from hashlib import sha256
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from core.recognition_asset_extract import resource_dir
from core.runtime_paths import PACKAGED_RECOGNITION_ASSET_DIR
from core.student_portrait_pack import CATALOG_DIRECTORY, CLIENT_CATALOG_MEMBER


class VersionedCatalogCase:
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        temporary = TemporaryDirectory(prefix="ba-catalog-")
        cls.addClassCleanup(temporary.cleanup)
        work = Path(temporary.name)
        cls.game_dir = work / "game"
        cls.asset_dir = work / "recognition"
        resources = resource_dir(cls.game_dir)
        catalog_file = resources / CLIENT_CATALOG_MEMBER
        catalog_file.parent.mkdir(parents=True)
        token = b"CCDB\x01private test catalog"
        catalog_file.write_bytes(token)
        for section in ("Preload", "Catalog", "GameData"):
            (resources / section).mkdir(exist_ok=True)
            (resources / section / "BundleRevision").write_text("1", encoding="ascii")
        shutil.copytree(PACKAGED_RECOGNITION_ASSET_DIR, cls.asset_dir)

        manifest = cls.asset_dir / CATALOG_DIRECTORY / "manifest.json"
        pack = json.loads(manifest.read_bytes())
        pack["catalog_sha256"] = sha256(token).hexdigest()
        manifest.write_text(json.dumps(pack, separators=(",", ":")), encoding="utf8")
        manifest.with_suffix(".sha256").write_bytes(sha256(manifest.read_bytes()).hexdigest().encode()+b"\n")
        index = cls.asset_dir / "manifest.json"
        metadata = json.loads(index.read_bytes())
        members = [r for r in metadata["assets"] if r["purpose"] == "student-static-pack-index"]
        assert {m["path"] for m in members} == {f"{CATALOG_DIRECTORY}/manifest.{ext}" for ext in ("json","sha256")}
        for member in members:
            data = (cls.asset_dir / member["path"]).read_bytes()
            member.update(bytes=len(data), sha256=sha256(data).hexdigest())
        index.write_text(json.dumps(metadata, ensure_ascii=False), encoding="utf8")
