"""Constrained offline feasibility probe. No model, GUI, network, or user data.
Learn field bindings from UI-Mate's captioned meeting trace, then crash-test
an object ledger against a separate simulated application with no unique keys.
"""
import argparse
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path


class Pause(Exception):
    pass


def require(ok, why):
    if not ok:
        raise Pause(why)


def infer(rows, task):
    # Handwritten adapter for this caption vocabulary. No subtask titles,
    # completion flags, planner thoughts, known guest names, counts or step IDs.
    sources, writes, fields, summary = [], [], [], []
    for obs, kind, action in rows:
        body = re.search(r"body (?:text|reads) '([^']+)'", obs)
        if body and "Gmail" in obs:
            guests = re.search(r"\bwith ([A-Z][a-z]+(?: and [A-Z][a-z]+)*)", body[1])
            require(guests, "cannot parse source")
            sources.append(guests[1].split(" and "))
        if kind == "Type":
            value = re.search(r"\btype '([^']+)'", action)
            require(value, "unrecognized typed field")
            if "Slack" in obs:
                summary.append(value[1])
            else:
                fields.append(value[1])
        if kind == "Click" and "Save button" in action:
            require(len(fields) >= 4 and all(re.fullmatch(r"\d{4}", s) for s in fields[1:3]),
                    "unknown event form")
            writes.append(fields)
            fields = []
    require(not fields and len(summary) == 1, "unexpected or incomplete write")
    require(len(writes) == len(sources) >= 2 and re.search(r"\bevery\b", task),
            "no evidence for iteration")
    order, titles = [], []
    for title, start, end, *guests in writes:
        hits = [i for i, source in enumerate(sources) if source == guests]
        require(len(hits) == 1 and hits[0] not in order, "ambiguous source")
        order.append(hits[0])
        names = " and ".join(guests)
        require(title.count(names) == 1, "unknown title transform")
        titles.append(title.replace(names, "{guests}"))
    require(len(set(titles)) == 1, "inconsistent title")
    send = re.sub(r"\b" + str(len(writes)) + r"\b", "{n}", summary[0])
    require("{n}" in send and send in task, "unconfirmed aggregate")
    return {"source_to_write_order_1based": [i + 1 for i in order],
            "repeat": "for_each_request", "title": titles[0],
            "summary": send, "time_source": "normalized_input_required"}


def render(plan, items):
    require(items and len({i[0] for i in items}) == len(items), "empty batch or duplicate key")
    out = {}
    for key, guests, start, end in items:
        require(guests and start and end and start < end, "invalid input")
        out[key] = dict(title=plan["title"].format(guests=" and ".join(guests)),
                        guests=guests, start=start, end=end)
    return out


def apply(log, app, key, value, crash_after):
    data = json.dumps(value, sort_keys=True)
    state = log.execute("select body, phase from ledger where k=?", (key,)).fetchone()
    # Simulate reading visible calendar/message details, with no client key in app.
    def count():
        return app.execute("select count(*) from remote where body=?", (data,)).fetchone()[0]
    if state:
        require(state[0] == data, "key reused with changed payload")
        require(count() == 1, "unknown effect or conflict")
    else:
        require(count() == 0, "preexisting lookalike")
        with log:
            log.execute("insert into ledger values(?,?,'dispatching')", (key, data))
        with app:
            app.execute("insert into remote values(?)", (data,))
        if key == crash_after:
            os._exit(42)  # isolated child only, after app commit and before local receipt
        require(count() == 1, "readback failed")
    with log:
        log.execute("update ledger set phase='verified' where k=?", (key,))


def execute(base, plan, items, crash_after=None):
    log, app = sqlite3.connect(base / "ledger.db"), sqlite3.connect(base / "app.db")
    try:
        log.execute("create table if not exists ledger(k primary key,body,phase)")
        app.execute("create table if not exists remote(body)")
        events = render(plan, items)
        for k, value in events.items():
            apply(log, app, k, value, crash_after)
        n = log.execute("select count(*) from ledger where phase='verified' and k!='summary'").fetchone()[0]
        require(n == len(events), "batch mismatch")
        apply(log, app, "summary", {"message": plan["summary"].format(n=n)}, crash_after)
        return [json.loads(r[0]) for r in app.execute("select body from remote order by rowid")]
    finally:
        log.close()
        app.close()


def blocked(fn):
    try:
        fn()
    except Pause as e:
        return str(e)
    raise RuntimeError("expected a pause")


def stress(plan):
    # Multiple fresh batches, one app and one ledger per isolated run.
    items = [[f"msg-{i}", [f"Person-{i}"], "10:00", "11:00"] for i in range(200)]
    output = {}
    for key in ["msg-0", "msg-99", "msg-199", "summary"]:
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            proc = subprocess.run([sys.executable, "-I", "-B", __file__, "--child", directory],
                                  input=json.dumps([plan, items, key]), text=True)
            require(proc.returncode == 42, "missing crash")
            with sqlite3.connect(base / "app.db") as app:
                committed = app.execute("select count(*) from remote").fetchone()[0]
            rows = execute(base, plan, items)
            require(len(rows) == 201 and {r["title"] for r in rows[:-1]} ==
                    {f"Meeting with Person-{i}" for i in range(200)}
                    and rows[-1] == {"message": "Scheduled 200 meetings"}, "coverage error")
            require(execute(base, plan, items) == rows, "repeated writes")
            output[key] = {"committed_at_crash": committed, "final_count_including_summary": len(rows),
                           "repeated_run_unchanged": True}
    return output


def main(path):
    trace = json.loads(path.read_text())
    rows = [(x["value"]["observation"], x["value"]["executor_layer"]["action_type"],
             x["value"]["executor_layer"]["action_description"])
            for sub in trace["subtasks"] for x in sub["steps"]]
    task = trace["task_meta"]["instruction"]
    plan = infer(rows, task)
    items = [["m1", ["Lin"], "09:00", "09:30"], ["m2", ["Jo", "Mei"], "11:00", "11:45"],
             ["m3", ["Sam"], "14:00", "15:00"]]
    with tempfile.TemporaryDirectory() as folder:
        base = Path(folder)
        crashed = subprocess.run([sys.executable, "-I", "-B", __file__, "--child", folder],
                                 input=json.dumps([plan, items, "m2"]), text=True)
        require(crashed.returncode == 42, "crash was not injected")
        recovered = execute(base, plan, items)
        require([v.get("title") for v in recovered[:-1]] ==
                ["Meeting with Lin", "Meeting with Jo and Mei", "Meeting with Sam"]
                and recovered[-1] == {"message": "Scheduled 3 meetings"}, "incorrect result")
        require(execute(base, plan, items) == recovered, "duplicate on repeat")
        changed = [*items[:1], ["m2", ["Other"], "11:00", "11:45"], items[2]]
        conflict = blocked(lambda: execute(base, plan, changed))
        with sqlite3.connect(base / "app.db") as app:
            app.execute("insert into remote select body from remote where rowid=2")
        duplicate = blocked(lambda: execute(base, plan, items))
    one = blocked(lambda: infer(rows, task.replace("every", "one")))
    print(json.dumps(dict(captioned_steps=len(rows), inferred=plan, after_restart=recovered,
                          repeated_run_unchanged=True, conflict=conflict, duplicate=duplicate,
                          removed_iteration_rule=one, synthetic_200_items=stress(plan)), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--child", action="store_true")
    args = parser.parse_args()
    if args.child:
        execute(args.path, *json.load(sys.stdin))
    else:
        main(args.path)
