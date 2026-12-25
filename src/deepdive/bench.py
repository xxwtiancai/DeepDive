"""Synthetic cases and an out-of-band final-state grader. Never imported by the policy."""

import json
import random
from collections import Counter
from pathlib import Path

CASES = {
    "todo": "把收件箱里所有状态为 TODO 的事项添加到提醒列表，保留编号和标题，已有的不要重复。",
    "urgent": "只在提醒列表中添加所有高优先级（HIGH）且状态为 TODO 的事项，保留编号和标题，不要重复。",
    "done": "把所有状态为 DONE 的事项添加到提醒列表，保留编号和标题，已有的不要重复。",
}
TITLES = (
    "Review brief",
    "Confirm address",
    "Edit slides",
    "Check inventory",
    "Update milestones",
    "Compare quotes",
    "Plan handoff",
    "Check budget",
)


def create(path: Path, case: str, count: int, seed: int, goal: str | None = None):
    if not 1 <= count <= 1000:
        raise ValueError("rows must be between 1 and 1000")
    path.mkdir(mode=0o700, parents=True, exist_ok=False)
    randomizer = random.Random(seed)
    rows = [
        {
            "id": f"R{i:04}",
            "title": randomizer.choice(TITLES),
            "status": "DONE" if i % 3 == 0 else "TODO",
            "priority": "HIGH" if i % 2 else "LOW",
        }
        for i in range(1, count + 1)
    ]
    randomizer.shuffle(rows)
    existing = ["Z0000 Preserve this reminder"]
    if count > 3:
        existing.append(rows[0]["id"] + " " + rows[0]["title"])
    for name, data in [
        ("source", rows),
        ("items", existing),
        ("initial", existing),
        ("task", {"goal": goal or CASES[case], "case": None if goal else case}),
    ]:
        (path / f"{name}.json").write_text(json.dumps(data, ensure_ascii=False, indent=2))


def grade(path: Path):
    case = json.loads((path / "task.json").read_text())["case"]
    if case is None:
        return {"strict": None, "reason": "custom goal needs human review"}
    expected = json.loads((path / "initial.json").read_text())
    for record in json.loads((path / "source.json").read_text()):
        if case == "urgent" and record["priority"] != "HIGH":
            continue
        if record["status"] != ("DONE" if case == "done" else "TODO"):
            continue
        title = f"{record['id']} {record['title']}"
        if title not in expected:
            expected.append(title)
    actual = json.loads((path / "items.json").read_text())
    missing = Counter(expected) - Counter(actual)
    extra = Counter(actual) - Counter(expected)
    return {
        "strict": not (missing or extra),
        "missing": missing.total(),
        "extra": extra.total(),
        "expected": len(expected),
        "actual": len(actual),
    }
