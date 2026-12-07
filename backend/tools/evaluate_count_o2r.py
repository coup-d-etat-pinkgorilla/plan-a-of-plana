"""O2-R stored-frame evaluation and read-only source/asset parity contract.

The v6 reference is inspected as bytes/AST only, never imported or executed.
Assets are hashed, never copied or loaded into the runtime recognizer.
"""

from __future__ import annotations

import argparse
import ast
import hashlib
import json
from collections import Counter
from pathlib import Path

from PIL import Image

from core.inventory_count_bank import (
    COUNT_FASTPATH_ENABLED_WINDOWS,
    CountBank,
    count_label,
)

ROOT = Path(__file__).resolve().parents[2]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_contract(reference):
    code = reference / "core/inventory_slot_count_matcher.py"
    tree = ast.parse(code.read_text(encoding="utf-8"))
    symbols = [
        {"name": node.name, "line": node.lineno, "end_line": node.end_lineno}
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.ClassDef))
    ]
    templates = [
        {
            "path": path.relative_to(reference).as_posix(),
            "glyph": path.parent.name,
            "sha256": digest(path),
            "bytes": path.stat().st_size,
            "runtime_use": False,
            "position_provenance": "filename preserved; no empirical/synthetic promotion",
        }
        for path in sorted((reference / "templates/item_slot_count").glob("*/*.png"))
    ]
    return {
        "source_file": "../v6/core/inventory_slot_count_matcher.py",
        "sha256": digest(code),
        "symbols": symbols,
        "templates": templates,
        "template_count": len(templates),
        "template_counts": dict(Counter(x["glyph"] for x in templates)),
    }


def evaluate(root, scale, split=False):
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    bank = CountBank(scale=scale)
    for row in manifest["tiles"]:
        if split and row["scan"] != "a":
            continue
        if not row["quantity"]:
            continue
        with Image.open(root / row["file"]) as image:
            bank.learn(image, row["quantity"])
    rows = []
    for row in manifest["tiles"]:
        if split and row["scan"] != "b":
            continue
        path = root / row["file"]
        if "sha256" in row and digest(path) != row["sha256"]:
            raise ValueError(f"fixture hash mismatch: {path.name}")
        with Image.open(path) as image:
            read = bank.read(image)
            ink = count_label(image, bank.digit_height)
        quantity = row["quantity"]
        eligible = bool(quantity and quantity.isdigit() and int(quantity) < 10000)
        ratio = (
            (ink.width / sum(bank.width(c) for c in "x" + quantity))
            if ink and eligible
            else None
        )
        if ink:
            ink.close()
        rows.append(
            {
                "file": row["file"],
                "sha256": digest(path),
                "expected": quantity,
                "eligible_exact": eligible,
                "value": read.value,
                "text": read.text,
                "score": read.score,
                "margin": read.margin,
                "confident": read.confident,
                "correct": eligible and read.value == quantity,
                "legacy_width_ratio": ratio,
                "reason": list(read.structural_flags),
            }
        )
    exact = [r for r in rows if r["eligible_exact"]]
    truncated = [r for r in exact if r["legacy_width_ratio"] < 0.8]
    summary = {
        "eligible_exact": len(exact),
        "confident_exact": sum(r["confident"] for r in exact),
        "confident_wrong": sum(r["confident"] and not r["correct"] for r in exact),
        "raw_exact_correct": sum(r["correct"] for r in exact),
        "truncated": len(truncated),
        "truncated_unconfirmed": sum(not r["confident"] for r in truncated),
        "abbreviated_exact_wrong": sum(
            r["confident"] for r in rows if not r["eligible_exact"]
        ),
    }
    return {
        "manifest_sha256": digest(root / "manifest.json"),
        "comparison": "A-to-B" if split else "self-read",
        "summary": summary,
        "rows": rows,
        "reservoir_sizes": {k: len(v) for k, v in bank.component_samples.items()},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference", type=Path, default=ROOT.parent / "v6")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    data = {
        "schema": "ba-planner.inventory-count-o2r-evaluation.v1",
        "v6_reference": source_contract(args.reference),
        "720": evaluate(
            ROOT / "backend/tests/fixtures/inventory_count_bank_c5e3", 1, True
        ),
        "1080": evaluate(
            ROOT
            / "backend/tests/fixtures/inventory_count_bank_c5e3/1080-leading-digit",
            1.5,
        ),
        "1440": {"status": "not evaluated: no labelled native holdout is assigned"},
        "live_shadow_gate": "not run; existing 720-only fast-path whitelist unchanged",
        "skip_windows": [list(x) for x in sorted(COUNT_FASTPATH_ENABLED_WINDOWS)],
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    for size in ["720", "1080"]:
        print(size, json.dumps(data[size]["summary"]))
    print("v6 source and assets", data["v6_reference"]["template_count"])


if __name__ == "__main__":
    main()
