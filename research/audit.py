"""Offline metadata audit. No model calls, desktop control or task commands.

Usage: python3 -I -B research/audit.py /path/to/UI-Mate /path/to/macosworld
Optional --probe loads only the reviewed, hash-pinned demo_workflow module.
"""
import argparse
import csv
import hashlib
import importlib.util
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

UPSTREAM_SHA256 = "4939d179bc15035661819efa149c3e1a7a5075a2f2334478e3c53e49991fd0a4"


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def stats(values):
    return dict(min=min(values), median=statistics.median(values), max=max(values), total=sum(values))


def probe(root, demos):
    path = root / "agents/demo_workflow.py"
    if hashlib.sha256(path.read_bytes()).hexdigest() != UPSTREAM_SHA256:
        raise ValueError("Unexpected demo_workflow.py version. Omit --probe for metadata only.")
    spec = importlib.util.spec_from_file_location("upstream_demo_workflow", path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = mod
    spec.loader.exec_module(mod)
    plans = [mod.load_plan(path) for path in demos]
    steps = [len(s.key_steps) for p in plans for s in p.subtasks]
    plan = next(p for path, p in zip(demos, plans) if path.parent.name == "ops_meeting_schedule_004__long")
    cases = [
        ("normal_wait", "", ["WAIT"]),
        ("early_done", "", ["DONE"]),
        ("completion_without_evidence", '<tool_call>{"action":"subtask_complete"}</tool_call>', []),
    ]
    result = {}
    for case, response, actions in cases:
        w = mod.DemoWorkflow(plan)
        before = w.current_index
        returned = w.after_predict(response, actions)
        result[case] = dict(before=before, after=w.current_index, returned=returned)
    return dict(parsed=len(plans), key_steps=sum(steps), meeting_task=result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ui_mate", type=Path)
    parser.add_argument("macosworld", type=Path)
    parser.add_argument("--probe", action="store_true")
    parser.add_argument("--out", type=Path, help="Write summary.json and demos.csv to this directory")
    args = parser.parse_args()
    base = args.ui_mate / "osworker_bench/evaluation_examples"
    tasks = {p.stem: read(p) for p in (base / "OSWorker/examples").glob("*/*.json")}
    demos = sorted((base / "democua/osworker_benchmark_democua/demos").glob("*/trajectory_captioned.json"))
    rows, sizes = [], []
    for demo in demos:
        task = demo.parent.name
        if tasks[task]["id"] != task:
            raise ValueError(f"Task ID mismatch for {task}")
        subtasks = read(demo)["subtasks"]
        counts = [len(s["steps"]) for s in subtasks]
        sizes.extend(counts)
        rows.append(dict(task=task, steps=sum(counts), subtasks=len(counts),
                         max_subtask_steps=max(counts),
                         criteria=sum(bool(s.get("subtask_complete_flag", "").strip()) for s in subtasks)))
    files = sorted((args.macosworld / "tasks").glob("*/*.json"))
    mac = Counter(p.parent.name for p in files)
    if (len(tasks), len(demos), len(files)) != (100, 33, 231):
        raise ValueError("Unexpected data counts. Check revisions and sparse checkout.")
    result = dict(osworker_tasks=len(tasks), demos=len(rows),
                  steps_per_demo=stats([r["steps"] for r in rows]),
                  subtasks_per_demo=stats([r["subtasks"] for r in rows]),
                  steps_per_subtask=stats(sizes), subtasks_over_40=sum(n > 40 for n in sizes),
                  completion_criteria=sum(r["criteria"] for r in rows),
                  macosworld_files=len(files), macosworld_distinct_ids=len({read(p)["id"] for p in files}),
                  macosworld_categories=dict(mac))
    if args.probe:
        result["driver_probe"] = probe(args.ui_mate, demos)
    data = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    print(data, end="")
    if args.out:
        args.out.mkdir(exist_ok=True, parents=True)
        (args.out / "summary.json").write_text(data, encoding="utf-8")
        with (args.out / "demos.csv").open("w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)


if __name__ == "__main__":
    main()
