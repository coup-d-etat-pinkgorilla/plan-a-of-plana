"""Read-only E9 replay: original screenshots and explicitly labelled resize probes."""

from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import asdict
from pathlib import Path

from PIL import Image

from core.student_name_matcher import StudentNameMatcher

E9_TRUTH = {
    "120638": "mika",
    "120645": "hina_dress",
    "131203": "kurumi",
    "131240": "saori_swimsuit",
    "131601": "kurumi",
    "230709": "aris_battle",
    "230719": "aris_battle",
    "230728": "aris_battle",
    "230740": "aris_battle",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--screenshots", type=Path, required=True)
    parser.add_argument("--font", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    matcher = StudentNameMatcher(args.font)
    rows = []
    missing = []
    for stamp, expected in E9_TRUTH.items():
        candidates = sorted(args.screenshots.glob(f"* {stamp}.png"))
        if len(candidates) != 1:
            missing.append({"stamp": stamp, "matching_files": len(candidates)})
            continue
        path = candidates[0]
        with Image.open(path) as source:
            for size in ((2560, 1440), (1920, 1080), (1280, 720)):
                if source.size != (2560, 1440):
                    raise ValueError(
                        f"unexpected original size: {path.name} {source.size}"
                    )
                with source.convert("RGB").resize(
                    size, Image.Resampling.BILINEAR
                ) as frame:
                    result = matcher.match(frame)
                rows.append(
                    {
                        "file": path.name,
                        "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                        "expected": expected,
                        "size": list(size),
                        "derived_resize": size != (2560, 1440),
                        "result": asdict(result),
                        "correct": result.student_ref == expected,
                    }
                )
    report = {
        "schema": "ba-planner.student-name-shadow-evaluation.v1",
        "font_sha256": matcher.font_sha,
        "catalog_count": len(matcher.names or {}),
        "rows": rows,
        "missing": missing,
        "real_capture_promotion_gate": "not met: 20 distinct students at each native size required",
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    for size in ((2560, 1440), (1920, 1080), (1280, 720)):
        group = [r for r in rows if r["size"] == list(size)]
        print(
            size,
            "top1",
            sum(r["correct"] for r in group),
            "/",
            len(group),
            "min_margin",
            round(min((r["result"]["margin"] for r in group), default=0), 4),
        )
    if missing or any(not r["correct"] for r in rows):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
