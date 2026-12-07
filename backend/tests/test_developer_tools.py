from __future__ import annotations

import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from tools import developer_tools


class DeveloperToolsTests(unittest.TestCase):
    def test_replace_assignment_preserves_surrounding_source(self) -> None:
        source = "before = 1\nVALUE: dict[str, int] = {\n    'old': 1,\n}\nafter = 2\n"
        result = developer_tools._replace_assignment(source, "VALUE", "VALUE: dict[str, int] = {'new': 2}")
        self.assertEqual(
            "before = 1\nVALUE: dict[str, int] = {'new': 2}\nafter = 2\n",
            result,
        )

    def test_metadata_list_uses_v7_generated_catalog(self) -> None:
        response = developer_tools.dispatch(
            {"version": 1, "method": "metadata.list", "params": {"query": "hoshino"}}
        )
        ids = {row["student_id"] for row in response["result"]["students"]}
        self.assertIn("hoshino", ids)
        self.assertGreater(response["result"]["total"], 200)

    def test_metadata_forms_get_and_save_normalize_multi_form_overrides(self) -> None:
        module = SimpleNamespace(
            STUDENTS={"hoshino": {"display_name": "호시노"}},
            MULTI_FORM_STUDENTS={
                "existing": ({"label": "1", "template_name": "existing.png"},),
            },
        )
        with patch.object(developer_tools, "_metadata_module", return_value=module):
            empty = developer_tools.metadata_forms_get({"student_id": "hoshino"})
        self.assertEqual({"student_id": "hoshino", "forms": [], "form_count": 0}, empty)

        with (
            patch.object(developer_tools, "_metadata_module", return_value=module),
            patch.object(developer_tools, "_write_multi_forms") as write_forms,
        ):
            result = developer_tools.metadata_forms_save(
                {
                    "student_id": "hoshino",
                    "forms": [
                        {"template_name": "hoshino.png", "role": "tanker"},
                        {"label": "탑승", "template_name": "hoshino_1.png", "role": "dealer"},
                    ],
                }
            )

        written = write_forms.call_args.args[0]
        self.assertIn("existing", written)
        self.assertEqual("1", written["hoshino"][0]["label"])
        self.assertEqual("탑승", written["hoshino"][1]["label"])
        self.assertEqual(2, result["form_count"])

    def test_metadata_forms_reject_unknown_fields(self) -> None:
        module = SimpleNamespace(STUDENTS={"hoshino": {}}, MULTI_FORM_STUDENTS={})
        with patch.object(developer_tools, "_metadata_module", return_value=module):
            with self.assertRaisesRegex(ValueError, "unknown fields"):
                developer_tools.metadata_forms_save(
                    {
                        "student_id": "hoshino",
                        "forms": [{"template_name": "hoshino.png", "not_a_field": True}],
                    }
                )

    def test_metadata_debug_filters_servers_and_reports_assets_and_details(self) -> None:
        module = SimpleNamespace(
            STUDENTS={
                "hoshino": {
                    "display_name": "호시노",
                    "template_name": "hoshino.png",
                    "group": "호시노",
                    "school": "Abydos",
                    "has_favorite_item": "yes",
                },
                "shun": {
                    "display_name": "슌",
                    "template_name": "shun.png",
                    "group": "슌",
                    "school": "Shanhaijing",
                },
            },
            JP_ONLY_STUDENT_IDS=frozenset({"shun"}),
            MULTI_FORM_STUDENTS={
                "hoshino": (
                    {"label": "1", "template_name": "hoshino.png"},
                    {"label": "2", "template_name": "hoshino_1.png"},
                )
            },
        )
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            portrait = root / "frontend" / "assets" / "student_portraits" / "hoshino.png"
            eleph = root / "frontend" / "assets" / "student_elephs" / "Item_Icon_SecretStone_hoshino.png"
            matches = root / "backend" / "assets" / "recognition" / "v1" / "templates" / "students"
            portrait.parent.mkdir(parents=True)
            eleph.parent.mkdir(parents=True)
            matches.mkdir(parents=True)
            portrait.write_bytes(b"portrait")
            eleph.write_bytes(b"eleph")
            (matches / "hoshino.png").write_bytes(b"match")
            (matches / "hoshino_1.png").write_bytes(b"match")
            with (
                patch.object(developer_tools, "_metadata_module", return_value=module),
                patch.object(developer_tools, "V7_DIR", root),
                patch.object(developer_tools, "BACKEND_DIR", root / "backend"),
            ):
                listing = developer_tools.metadata_debug_list({"server": "kr", "query": "Abydos"})
                detail = developer_tools.metadata_debug_get({"student_id": "hoshino"})

        self.assertEqual({"all": 2, "kr": 1, "jp": 1}, listing["counts"])
        self.assertEqual(1, listing["visible_count"])
        row = listing["rows"][0]
        self.assertEqual("KR", row["server"])
        self.assertTrue(row["portrait"])
        self.assertTrue(row["eleph"])
        self.assertEqual((2, 2), (row["match_found"], row["match_total"]))
        self.assertEqual(2, detail["form_count"])
        fields = {field["name"]: field["value"] for field in detail["fields"]}
        self.assertEqual("yes", fields["has_favorite_item_jp"])
        self.assertEqual("yes", fields["has_favorite_item_kr"])

    def test_metadata_server_set_is_blocked_and_reads_or_writes_nothing(self) -> None:
        # CM 2026-11-25 19:25 (R-37 ①): the server switch no longer rewrites the JP-only membership in place; the
        # catalog's server_availability decides it (new students: the approval form; others: catalog edit + regeneration).
        with (
            patch.object(developer_tools, "_metadata_module") as module,
            patch.object(developer_tools, "_write_metadata_assignment") as write_assignment,
            patch.object(developer_tools, "_write_students_and_jp_only") as write_catalog,
        ):
            for params in ({"student_id": "hoshino", "server": "kr"}, {"student_id": "shun", "server": "jp"}, {}):
                with self.assertRaises(PermissionError) as raised:
                    developer_tools.dispatch({"version": 1, "method": "metadata.server.set", "params": params})
                self.assertEqual(str(raised.exception), developer_tools.SERVER_SET_BLOCKED)
        self.assertIn("R-37", developer_tools.SERVER_SET_BLOCKED)
        module.assert_not_called()
        write_assignment.assert_not_called()
        write_catalog.assert_not_called()

    def test_student_addition_methods_go_to_the_additions_module(self) -> None:
        # MMC M3 (R-39): the four update.candidates.student.* methods reach metadata_manager_additions with the
        # repository root, the catalog and the environment; the detect methods keep their own module.
        from tools import metadata_manager_additions, metadata_manager_detect
        answer = {"version": 1, "ok": True, "result": {"routed": "additions"}}
        with (
            patch.object(metadata_manager_additions, "dispatch", return_value=answer) as additions,
            patch.object(metadata_manager_detect, "dispatch", return_value={"routed": "detect"}) as detect,
        ):
            for method in sorted(metadata_manager_additions.METHODS):
                request = {"version": 1, "method": "metadata.manager." + method, "params": {}}
                self.assertIs(developer_tools.dispatch(request), answer, method)
                self.assertEqual(additions.call_args.args, (request,))
                self.assertEqual(additions.call_args.kwargs, {
                    "root": developer_tools.V7_DIR, "catalog_path": developer_tools.CANONICAL_METADATA_PATH,
                    "environ": developer_tools.os.environ})
            self.assertEqual(additions.call_count, 4)
            developer_tools.dispatch({"version": 1, "method": "metadata.manager.update.candidates.get", "params": {}})
            self.assertEqual((additions.call_count, detect.call_count), (4, 1))




    def test_metadata_item_analysis_keeps_unknown_zero_and_shortage_distinct(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            inventory_path = root / "profile.json"
            plan_path = root / "plan-delta.json"
            inventory_path.write_text(
                json.dumps(
                    {
                        "inventory": {
                            "version": 1,
                            "entries": [
                                {
                                    "key": "Equipment_Icon_Badge_Tier1",
                                    "item_id": "Equipment_Icon_Badge_Tier1",
                                    "quantity": "5",
                                },
                                {"key": "Item_Icon_ExpItem_0", "quantity": "0"},
                                {"key": "Item_Icon_ExpItem_1", "quantity": None},
                                {"key": "not-in-catalog", "quantity": "3"},
                            ],
                        }
                    }
                ),
                encoding="utf-8",
            )
            plan_path.write_text(
                json.dumps(
                    {
                        "Equipment_Icon_Badge_Tier1": {"delta": -7},
                        "Item_Icon_ExpItem_0": 0,
                    }
                ),
                encoding="utf-8",
            )
            result = developer_tools.metadata_items_analyze(
                {
                    "inventory_path": str(inventory_path),
                    "plan_path": str(plan_path),
                }
            )

        rows = {row["resource_key"]: row for row in result["rows"]}
        self.assertEqual("negative", rows["Equipment_Icon_Badge_Tier1"]["status"])
        self.assertEqual(-2, rows["Equipment_Icon_Badge_Tier1"]["adjusted_qty"])
        self.assertEqual("zero", rows["Item_Icon_ExpItem_0"]["status"])
        self.assertEqual("unknown", rows["Item_Icon_ExpItem_1"]["status"])
        self.assertEqual("missing_catalog", rows["not-in-catalog"]["category"])
        self.assertEqual(4, result["summary"]["snapshot_count"])
        self.assertEqual(3, result["summary"]["known_count"])
        self.assertEqual(1, result["summary"]["unknown_count"])
        self.assertEqual(1, result["summary"]["negative_count"])
        self.assertNotIn("current_sum", result["summary"])
        self.assertNotIn("adjusted_sum", result["summary"])

    def test_metadata_item_analysis_reads_selected_repository_by_default(self) -> None:
        snapshot = {
            "version": 1,
            "entries": [{"key": "Item_Icon_ExpItem_0", "quantity": "12"}],
        }
        with patch.object(
            developer_tools,
            "_selected_repository_inventory",
            return_value=(snapshot, "v7 선택 계정 · 테스트", "profile.json"),
        ):
            result = developer_tools.metadata_items_analyze({})

        self.assertEqual("v7 선택 계정 · 테스트", result["source_label"])
        self.assertEqual(12, result["rows"][0]["current_qty"])
        self.assertEqual("positive", result["rows"][0]["status"])





    def test_template_preview_uses_ratio_crop(self) -> None:
        from PIL import Image

        with tempfile.TemporaryDirectory() as directory:
            image_path = Path(directory) / "source.png"
            Image.new("RGB", (200, 100), "navy").save(image_path)
            with patch.object(
                developer_tools,
                "_student_region",
                return_value=({"x1": 0.1, "y1": 0.2, "x2": 0.8, "y2": 0.9}, Path(directory)),
            ):
                result = developer_tools.template_preview({"image_path": str(image_path)})
            self.assertEqual([20, 20, 160, 90], result["crop"])
            self.assertTrue(Path(result["preview_path"]).is_file())

    def test_student_manifest_entry_is_replaced_with_current_integrity(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            image_path = root / "templates" / "students" / "sample.png"
            image_path.parent.mkdir(parents=True)
            image_path.write_bytes(b"new-png")
            (root / "manifest.json").write_text(
                json.dumps(
                    {
                        "version": 1,
                        "assets": [
                            {
                                "path": "old.png",
                                "scan_kind": "student",
                                "purpose": "student-template",
                                "student_id": "sample",
                            },
                            {"path": "keep.png", "scan_kind": "inventory", "purpose": "inventory-template"},
                        ],
                    }
                ),
                encoding="utf-8",
            )
            developer_tools._update_student_manifest(root, "sample", image_path)
            manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
            matching = [entry for entry in manifest["assets"] if entry.get("student_id") == "sample"]
            self.assertEqual(1, len(matching))
            self.assertEqual(len(b"new-png"), matching[0]["bytes"])
            self.assertEqual(hashlib.sha256(b"new-png").hexdigest(), matching[0]["sha256"])


if __name__ == "__main__":
    unittest.main()
