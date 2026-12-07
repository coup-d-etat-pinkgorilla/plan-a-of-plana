"""Authorized read-only A/B scan through real protocol; never reviews or commits candidates."""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from collections import deque
from pathlib import Path
from queue import Empty, Queue
from threading import Thread

BACKEND = Path(__file__).resolve().parents[1]
AUDITED_ENTRY = '''
import hashlib, json, os
from pathlib import Path
import core.backend_process as backend
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_detail_recovery import InventoryDetailRecovery, ratio_crop, color_similarity
from core import recognition_thresholds as rt
original = InventoryMatcherAdapter.__call__
original_same_grid = InventoryDetailRecovery.same_grid
failure_count = 0
def same_grid_evidence(self, baseline, current, source, slots=None, ignore=()):
    global failure_count
    result = original_same_grid(self, baseline, current, source, slots, ignore)
    if not result and failure_count < 2:
        folder = Path(os.environ["BA_PLANNER_INVENTORY_COUNT_SHADOW_DIR"])
        number = failure_count
        failure_count += 1
        baseline.save(folder/f"same-grid-{number}-baseline.png")
        current.save(folder/f"same-grid-{number}-current.png")
        rows = []
        for index, slot in enumerate(slots or self.recognizer.regions["sources"][source]["grid_slots"]):
            if index in ignore: continue
            dx=(slot["x2"]-slot["x1"])*.18
            dy=(slot["y2"]-slot["y1"])*.18
            roi=dict(x1=slot["x1"]+dx,x2=slot["x2"]-dx,y1=slot["y1"]+dy,y2=slot["y2"]-dy)
            with ratio_crop(baseline,roi) as a, ratio_crop(current,roi) as b:
                score=color_similarity(a,b)
            rows.append({"slot":index,"color_score":score,"region":slot})
        detail={"source":source,"sizes":[list(baseline.size),list(current.size)],
                "current_source":self.recognizer.classify(current),"ignored_slots":list(ignore),
                "baseline_selected":self.recognizer.selected(baseline,source,slots),
                "current_selected":self.recognizer.selected(current,source,slots),
                "threshold":rt.value("inventory.detail.same_grid.color"),"slots":rows}
        (folder/f"same-grid-{number}.json").write_text(json.dumps(detail,indent=2)+"\\n",encoding="utf-8")
    return result
InventoryDetailRecovery.same_grid = same_grid_evidence
def samples(adapter):
    result = {}
    for size, bank in getattr(adapter, "count_banks", {}).items():
        digest = hashlib.sha256()
        counts = {}
        for bucket in ("samples", "component_samples"):
            data = getattr(bank, bucket, {})
            counts[bucket] = {char:len(items) for char,items in sorted(data.items())}
            for char, items in sorted(data.items()):
                for tier, image in items:
                    digest.update(str((bucket,char,tier,image.mode,image.size)).encode())
                    digest.update(image.tobytes())
        result[f"{size[0]}x{size[1]}"] = {"sha256":digest.hexdigest(), "counts":counts, "ready":bank.ready()}
    return result
def observed(self, *args, **kwargs):
    before = samples(self)
    result = None
    try:
        result = original(self, *args, **kwargs)
        return result
    finally:
        after = samples(self)
        path = Path(os.environ["BA_PLANNER_INVENTORY_COUNT_SHADOW_DIR"]) / (self._count_shadow_run+"-learning-audit.json")
        rows = json.loads(path.read_text(encoding="utf-8")) if path.exists() else []
        rows.append({"ordinal":len(rows)+1,"before":before,"after":after,
                     "shadow_enabled":self.count_detail_shadow})
        path.write_text(json.dumps(rows,indent=2)+"\\n",encoding="utf-8")
        candidates = getattr(result,"candidates",[])
        for candidate in candidates:
            comparisons = [json.loads(e["note"]) for e in candidate.get("evidence",[])
                           if e.get("source")=="inventory_count_detail_shadow"]
            if comparisons:
                phase=comparisons[0]["phase"]
                width,height=comparisons[0]["window"]
                profile=args[0].get("inventory_scan_profile","equipment")
                report_path=path.parent/f"{self._count_shadow_run}-{width}x{height}-{profile}-{phase}.json"
                if not report_path.exists():
                    report={"schema":"ba-planner.inventory-count-detail-shadow.v1","phase":phase,
                            "window":[width,height],"profile":profile,"coverage_complete":False,
                            "bank_ready":after[f"{width}x{height}"]["ready"],"rows":comparisons,
                            "diagnostic_partial_export":True}
                    report_path.write_text(json.dumps(report,indent=2)+"\\n",encoding="utf-8")
InventoryMatcherAdapter.__call__ = observed
backend.main()
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True)
    parser.add_argument("--profile", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--run", action="store_true", required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    environment = dict(os.environ, BA_PLANNER_INVENTORY_COUNT_SHADOW="1",
                       BA_PLANNER_INVENTORY_COUNT_SHADOW_DIR=str(output),
                       PYTHONIOENCODING="utf-8", PYTHONDONTWRITEBYTECODE="1")
    process = subprocess.Popen([sys.executable, "-B", "-c", AUDITED_ENTRY], cwd=BACKEND,
                               env=environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, text=True, encoding="utf-8")
    messages = Queue()
    errors = deque(maxlen=150)
    def read_messages():
        for line in process.stdout:
            if line.strip():
                messages.put(json.loads(line))
    def read_errors():
        for line in process.stderr:
            errors.append(line.rstrip())
    Thread(target=read_messages, daemon=True).start()
    Thread(target=read_errors, daemon=True).start()
    serial = 0
    counts = {}
    report = {"schema":"ba-planner.o2r-live-ab-driver.v1", "backend_pid":process.pid,
              "target_id":args.target, "inventory_profile":args.profile, "scans":[],
              "repository_mutation_requested":False, "settings":{"count_detail_shadow":True}}
    allowed = {"scanner.target.list", "repository.profile.current", "scanner.session.start", "scanner.session.cancel"}
    def request(method, payload):
        nonlocal serial
        assert method in allowed
        serial += 1
        request_id = str(serial)
        process.stdin.write(json.dumps({"protocol":1,"id":request_id,"type":"request","method":method,"payload":payload})+"\n")
        process.stdin.flush()
        deadline = time.monotonic()+45
        while time.monotonic()<deadline:
            try:
                message = messages.get(timeout=1)
            except Empty:
                if process.poll() is not None:
                    raise RuntimeError("backend exited: "+"\n".join(errors))
                continue
            if message.get("id") == request_id:
                if "error" in message["payload"]:
                    raise RuntimeError(str(message["payload"]["error"]))
                return message["payload"]
            raise RuntimeError("unexpected message before requested response")
        raise TimeoutError("bounded protocol request did not return")
    try:
        targets = request("scanner.target.list", {})["targets"]
        assert len([t for t in targets if t["target_id"]==args.target and t["status"]=="ready"])==1
        profile = request("repository.profile.current", {}).get("profile")
        profile_id = profile.get("profile_id") if isinstance(profile,dict) else None
        report["repository_profile_id"] = profile_id
        for phase in ("A", "B"):
            started = request("scanner.session.start", {"scan_kind":"inventory","target_id":args.target,
                              "profile_id":profile_id,"inventory_scan_profile":args.profile})
            print(json.dumps({"phase":phase,"started":started}),flush=True)
            deadline = time.monotonic()+1200
            last_print = 0.0
            while time.monotonic()<deadline:
                try:
                    message = messages.get(timeout=1)
                except Empty:
                    if process.poll() is not None:
                        raise RuntimeError("backend stopped during scan")
                    continue
                payload = message.get("payload",{})
                assert payload.get("session_id")==started["session_id"]
                kind = payload.get("event_kind")
                counts[kind] = counts.get(kind,0)+1
                data = payload.get("data",payload)
                if kind=="progress" and time.monotonic()-last_print>=10:
                    progress = {key:data[key] for key in ("current","total","message_key") if key in data}
                    print(json.dumps({"phase":phase,"progress":progress}),flush=True)
                    last_print=time.monotonic()
                if kind=="terminal":
                    report["scans"].append({"phase":phase,"session":started,"terminal":payload})
                    print(json.dumps({"phase":phase,"terminal":payload}),flush=True)
                    break
                if kind=="candidate":
                    (output/f"candidate-{phase}.json").write_text(json.dumps(payload,indent=2)+"\n",encoding="utf-8")
            else:
                request("scanner.session.cancel", {"session_id":started["session_id"],"generation":started["generation"]})
                raise TimeoutError("scan budget exhausted; cancel requested")
            paths = list(output.glob(f"*-{args.profile}-{phase}.json"))
            assert len(paths)==1, "one fresh shadow report required"
            shadow = json.loads(paths[0].read_text(encoding="utf-8"))
            report[phase+"_file"] = str(paths[0])
            if payload.get("outcome")!="completed":
                raise RuntimeError(f"phase {phase} stopped: {payload.get('error')}")
            assert shadow["coverage_complete"] and shadow["bank_ready"], "coverage or count bank incomplete"
        a = json.loads(Path(report["A_file"]).read_text(encoding="utf-8"))
        b = json.loads(Path(report["B_file"]).read_text(encoding="utf-8"))
        assert a["window"]==b["window"] and a["profile"]==b["profile"]
        rows = b["rows"]
        bank = [row for row in rows if row["bank_candidate"]]
        skips = [row for row in rows if row["would_skip_detail"]]
        report["comparison"] = {"rows":len(rows),"bank_candidates":len(bank),"would_skip":len(skips),
                                 "bank_disagreements":[r for r in bank if r["comparison"]!="agree"],
                                 "grid_disagreements":[r for r in skips if r["grid_comparison"]!="agree"],
                                 "unavailable_details":[r for r in rows if r["detail_value"] is None]}
        audit_path = next(output.glob("*-learning-audit.json"))
        audit = json.loads(audit_path.read_text(encoding="utf-8"))
        report["learning_frozen"] = (len(audit)==2 and audit[1]["before"]==audit[1]["after"]
                                      and audit[0]["after"]==audit[1]["before"])
        report["gate_pass"] = bool(bank and report["learning_frozen"] and
                                    not report["comparison"]["bank_disagreements"] and
                                    not report["comparison"]["grid_disagreements"] and
                                    not report["comparison"]["unavailable_details"])
        print(json.dumps({"gate_pass":report["gate_pass"],"learning_frozen":report["learning_frozen"],
                          "comparison":report["comparison"]}),flush=True)
    except (AssertionError, KeyError, OSError, RuntimeError, StopIteration, TypeError, ValueError) as exc:
        report.update(gate_pass=False,error={"type":type(exc).__name__,"message":str(exc)})
        print(json.dumps(report["error"]),flush=True)
    finally:
        if process.stdin and not process.stdin.closed:
            process.stdin.close()
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill.exe","/PID",str(process.pid),"/T","/F"],capture_output=True,timeout=5,check=False)
        report["backend_exit_code"] = process.poll()
        report["event_counts"] = counts
        report["stderr_tail"] = list(errors)
        (output/"validation.json").write_text(json.dumps(report,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    return 0 if report.get("gate_pass") else 1


if __name__ == "__main__":
    raise SystemExit(main())
