from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

from jsonschema import Draft202012Validator

from core import student_meta, student_meta_data
from core.canonical_metadata import (
    CanonicalMetadataCatalog,
    CanonicalMetadataError,
    load_catalog,
    write_catalog,
)
from core.runtime_paths import PACKAGED_METADATA_CATALOG_PATH


class CanonicalMetadataTests(unittest.TestCase):
    def test_packaged_catalog_preserves_legacy_runtime_parity(self) -> None:
        catalog = load_catalog(PACKAGED_METADATA_CATALOG_PATH)
        self.assertEqual(student_meta_data.STUDENTS, catalog.legacy_students())
        self.assertEqual(student_meta_data.MULTI_FORM_STUDENTS, catalog.forms)
        self.assertEqual(student_meta_data.JP_ONLY_STUDENT_IDS, catalog.jp_only_student_ids)
        self.assertEqual(student_meta_data.FAVORITE_ITEM_STUDENT_IDS, catalog.favorite_item_student_ids)
        self.assertEqual(student_meta_data.FAVORITE_ITEM_MAX_TIER, catalog.favorite_item_max_tier)
        self.assertEqual(student_meta_data.STUDENTS, student_meta.STUDENTS)

    def test_provider_fields_are_not_part_of_canonical_student_records(self) -> None:
        catalog = load_catalog(PACKAGED_METADATA_CATALOG_PATH)
        self.assertTrue(catalog.provider_student_ids["schaledb"])
        for record in catalog.students.values():
            self.assertNotIn("schaledb_id", record)
            self.assertNotIn("favor_item_tags", record)
            self.assertNotIn("favor_item_unique_tags", record)

    def test_packaged_catalog_matches_its_json_schema(self) -> None:
        schema_path = PACKAGED_METADATA_CATALOG_PATH.with_name("catalog.schema.json")
        schema = json.loads(schema_path.read_text(encoding="utf-8"))
        payload = json.loads(PACKAGED_METADATA_CATALOG_PATH.read_text(encoding="utf-8"))
        Draft202012Validator(schema).validate(payload)

    def test_catalog_round_trip_keeps_provider_data_separate(self) -> None:
        catalog = CanonicalMetadataCatalog.from_legacy(
            students={
                "sample": {
                    "display_name": "샘플",
                    "template_name": "sample.png",
                    "group": "샘플",
                    "variant": None,
                    "schaledb_id": 100,
                    "favor_item_tags": ["general"],
                    "favor_item_unique_tags": ["unique"],
                }
            },
            forms={},
            jp_only_student_ids=set(),
            favorite_item_student_ids=set(),
            favorite_item_max_tier="T2",
        )
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "catalog.json"
            write_catalog(catalog, path)
            payload = json.loads(path.read_text(encoding="utf-8"))
            restored = load_catalog(path)
        self.assertNotIn("schaledb_id", payload["students"]["sample"])
        self.assertEqual(100, payload["provider_refs"]["schaledb"]["student_ids"]["sample"])
        self.assertEqual(catalog.legacy_students(), restored.legacy_students())

    def test_catalog_rejects_provider_fields_in_student_record(self) -> None:
        with self.assertRaisesRegex(CanonicalMetadataError, "provider-owned"):
            CanonicalMetadataCatalog.from_payload({
                "version": 1,
                "students": {
                    "sample": {
                        "display_name": "Sample",
                        "template_name": "sample.png",
                        "group": "Sample",
                        "schaledb_id": 100,
                    }
                },
                "forms": {},
                "server_availability": {"jp_only_student_ids": []},
                "favorite_items": {"student_ids": [], "max_tier": "T2"},
                "provider_refs": {},
                "gift_affinities": {},
            })

    def test_developer_tool_writer_updates_canonical_catalog(self) -> None:
        from tools import developer_tools

        catalog = CanonicalMetadataCatalog.from_legacy(
            students={
                "sample": {
                    "display_name": "Old",
                    "template_name": "sample.png",
                    "group": "Sample",
                    "schaledb_id": 100,
                }
            },
            forms={"sample": ({"label": "1", "template_name": "sample.png"},)},
            jp_only_student_ids=set(),
            favorite_item_student_ids=set(),
            favorite_item_max_tier="T2",
        )
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "catalog.json"
            write_catalog(catalog, path)
            old_path = developer_tools.CANONICAL_METADATA_PATH
            try:
                developer_tools.CANONICAL_METADATA_PATH = path
                developer_tools._write_students_and_jp_only(
                    {
                        "sample": {
                            "display_name": "New",
                            "template_name": "sample.png",
                            "group": "Sample",
                            "schaledb_id": 101,
                        }
                    },
                    {"sample"},
                )
            finally:
                developer_tools.CANONICAL_METADATA_PATH = old_path
            restored = load_catalog(path)
        self.assertEqual("New", restored.students["sample"]["display_name"])
        self.assertEqual(101, restored.provider_student_ids["schaledb"]["sample"])
        self.assertEqual(frozenset({"sample"}), restored.jp_only_student_ids)
        self.assertEqual(1, len(restored.forms["sample"]))




class KrReleaseTests(unittest.TestCase):
    """R-MMC-JP-ONLY (user decisions 2026-11-24): JP only is derived from each student's kr_release."""

    @staticmethod
    def payload(availability, ids=("a", "b", "c")):
        return {
            "version": 1,
            "students": {sid: {"display_name": sid.upper(), "template_name": f"{sid}.png", "group": sid.upper()}
                         for sid in ids},
            "forms": {},
            "server_availability": availability,
            "favorite_items": {"student_ids": [], "max_tier": "T2"},
            "provider_refs": {},
            "gift_affinities": {},
        }

    def test_jp_only_comes_from_kr_release(self) -> None:
        release = {"a": None, "b": "released", "c": "2026-10-13"}
        catalog = CanonicalMetadataCatalog.from_payload(self.payload({"kr_release": release}))
        self.assertEqual(frozenset({"a"}), catalog.jp_only_student_ids)
        self.assertEqual({"kr_release": release}, catalog.to_payload()["server_availability"])

    def test_kr_release_shape_and_coverage_are_checked(self) -> None:
        for availability, message in (
            ({"kr_release": {"a": None, "b": "released", "c": "2026/10/13"}}, "YYYY-MM-DD"),
            ({"kr_release": {"a": None, "b": "released", "c": "yes"}}, "YYYY-MM-DD"),
            ({"kr_release": {"a": None, "b": "released", "c": "2026-13-01"}}, "YYYY-MM-DD"),
            ({"kr_release": {"a": None, "b": "released"}}, "every student"),
            ({"kr_release": {"a": None, "b": None, "c": None, "d": None}}, "every student"),
            ({"kr_release": {"a": None, "b": None, "c": None}, "jp_only_student_ids": ["a"]}, "both"),
        ):
            with self.subTest(availability=availability), self.assertRaisesRegex(CanonicalMetadataError, message):
                CanonicalMetadataCatalog.from_payload(self.payload(availability))

    def test_older_hand_list_is_read_once_and_written_as_kr_release(self) -> None:
        catalog = CanonicalMetadataCatalog.from_payload(self.payload({"jp_only_student_ids": ["a"]}))
        self.assertEqual({"a": None, "b": "released", "c": "released"}, catalog.kr_release)
        self.assertEqual({"kr_release": {"a": None, "b": "released", "c": "released"}},
                         catalog.to_payload()["server_availability"])
        with self.assertRaisesRegex(CanonicalMetadataError, "unknown students"):
            CanonicalMetadataCatalog.from_payload(self.payload({"jp_only_student_ids": ["zz"]}))

    def test_server_switch_keeps_known_dates(self) -> None:
        catalog = CanonicalMetadataCatalog.from_payload(
            self.payload({"kr_release": {"a": None, "b": "2026-10-13", "c": "released"}}))
        students = catalog.legacy_students()
        self.assertEqual({"a": "released", "b": "2026-10-13", "c": "released"},
                         catalog.with_legacy_students(students, set()).kr_release)
        self.assertEqual({"a": "released", "b": None, "c": "released"},
                         catalog.with_legacy_students(students, {"b"}).kr_release)
        grown = dict(students, d={"display_name": "D", "template_name": "d.png", "group": "D"})
        self.assertEqual({"a": None, "b": "2026-10-13", "c": "released", "d": None},
                         catalog.with_legacy_students(grown, {"a", "d"}).kr_release)
        self.assertEqual(catalog.kr_release, catalog.with_legacy_students(students).kr_release)


if __name__ == "__main__":
    unittest.main()
