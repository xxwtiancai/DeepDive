"""Run each policy in a fresh private directory, invoking the grader only after host exit."""

import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path


def invoke(*args):
    process = subprocess.run(
        [sys.executable, "-m", "deepdive", *args], capture_output=True, text=True, check=False
    )
    if process.returncode == 2 and process.stderr.strip().endswith("filter not grounded in goal"):
        return {"state": "blocked", "reason": "ungrounded_filter"}
    if process.returncode not in (0, 1) or not process.stdout.strip():
        raise RuntimeError(process.stderr)
    return json.loads(process.stdout)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--rows", type=int, nargs="+", default=[12, 90])
    args = parser.parse_args()
    args.path.mkdir(parents=True, exist_ok=False)
    with args.model.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    for count in args.rows:
        for case in ("todo", "urgent", "done"):
            for policy in ("plan", "step"):
                folder = args.path / f"{case}-{count}-{policy}"
                invoke(
                    "init", folder, "--case", case, "--rows", str(count), "--seed", str(args.seed)
                )
                stats = invoke("run", folder, "--policy", policy, "--model", args.model)
                grade = invoke("grade", folder)
                print(
                    json.dumps(
                        {
                            "case": case,
                            "rows": count,
                            "seed": args.seed,
                            "policy": policy,
                            "model_sha256": digest,
                            "run": stats,
                            "grade": grade,
                        }
                    ),
                    flush=True,
                )


if __name__ == "__main__":
    main()
