import argparse
import fcntl
import json
import os
import sqlite3
import sys
import time
from pathlib import Path

from . import bench
from .host import Halt, Native
from .model import Local
from .runtime import Ledger, run


def parser():
    p = argparse.ArgumentParser(prog="deepdive", description="Local macOS reminder workbench")
    commands = p.add_subparsers(dest="command", required=True)
    init = commands.add_parser("init", help="create a new private, synthetic task directory")
    init.add_argument("path", type=Path)
    kind = init.add_mutually_exclusive_group()
    kind.add_argument("--case", choices=bench.CASES, default="todo")
    kind.add_argument("--goal", help="custom reminder goal (no automatic grader)")
    init.add_argument("--rows", type=int, default=12)
    init.add_argument("--seed", type=int, default=42)
    play = commands.add_parser("run", help="start or resume the specified task")
    play.add_argument("path", type=Path)
    play.add_argument("--host", type=Path, default=Path("native/.build/debug/DeepDiveHost"))
    play.add_argument("--policy", choices=["step", "plan", "control"], default="step")
    play.add_argument("--model", type=Path, help="local llama.cpp-compatible instruct GGUF")
    play.add_argument("--budget", type=int, default=500, help="max native actions per invocation")
    play.add_argument("--interrupt-after", type=int, help="stop after N saves, before readback")
    grade = commands.add_parser("grade", help="independent comparison against task definition")
    grade.add_argument("path", type=Path)
    return p


def execute(args):
    path = args.path
    if args.command == "init":
        if args.goal is not None and not args.goal.strip():
            raise Halt("empty goal")
        bench.create(path, args.case, args.rows, args.seed, args.goal)
        return {
            "directory": str(path),
            "rows": args.rows,
            "goal": args.goal or bench.CASES[args.case],
        }
    with (path / "session.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise Halt("task in use") from exc
        if args.command == "grade":
            return bench.grade(path)
        task = json.loads((path / "task.json").read_text())
        if args.policy == "control" and task["case"] != "todo":
            raise Halt("the deterministic control is limited to the TODO fixture")
        if args.policy != "control" and args.model is None:
            raise Halt(
                "step and plan require --model. For a scripted TODO check use --policy control"
            )
        started = time.monotonic()
        ledger = Ledger(path / "run.sqlite")
        try:
            model = Local(args.model) if args.policy != "control" else None
            with Native(path, args.host) as host:
                report = run(
                    host,
                    ledger,
                    task["goal"],
                    args.policy,
                    model,
                    args.budget,
                    args.interrupt_after,
                )
            report["seconds"] = round(time.monotonic() - started, 2)
            report["state"] = "awaiting_grade"
            return report
        except (Halt, KeyboardInterrupt, OSError) as exc:
            ledger.event("stopped", reason=str(exc) or "interrupted")
            raise
        finally:
            ledger.db.close()


def main(argv=None):
    os.umask(0o077)
    args = parser().parse_args(argv)
    try:
        result = execute(args)
    except KeyboardInterrupt:
        print("Interrupted. Check the task before resuming.", file=sys.stderr)
        return 130
    except (Halt, OSError, ValueError, sqlite3.Error, KeyError, RuntimeError) as exc:
        print(f"Stopped: {exc}", file=sys.stderr)
        return 2
    print(json.dumps(result, ensure_ascii=False))
    return 1 if result.get("strict") is False else 0
