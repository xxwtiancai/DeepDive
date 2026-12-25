import json
import tempfile
import unittest
from pathlib import Path

from deepdive import bench
from deepdive.host import Halt
from deepdive.model import validated_rule
from deepdive.runtime import Ledger, run


class Desktop:
    """Test double for view invalidation and lost receipts. No model access to files."""

    def __init__(self, path):
        self.items = path / "items.json"
        self.source = json.loads((path / "source.json").read_text())
        self.page = self.version = 0
        self.entry = ""

    def send(self, op, **message):
        items = json.loads(self.items.read_text())
        if op == "observe":
            i = self.page * 6
            return {
                "rows": self.source[i : i + 6],
                "total": len(self.source),
                "page": self.page,
                "next": i + 6 < len(self.source),
                "items": items,
                "entry": self.entry,
                "view": self.version,
            }
        if message["view"] != self.version:
            raise Halt("stale")
        self.version += 1
        if op == "next":
            self.page += 1
        elif op == "fill":
            self.entry = message["text"]
        elif op == "save":
            items.append(self.entry)
            self.items.write_text(json.dumps(items))
            self.entry = ""
        else:
            raise AssertionError(op)
        return {"ok": True}


class RuntimeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "run"
        bench.create(self.path, "todo", 90, 42)

    def start(self, policy="control", goal=bench.CASES["todo"], host=None, **kwargs):
        ledger = Ledger(self.path / "run.sqlite")
        try:
            return run(host or Desktop(self.path), ledger, goal, policy, **kwargs)
        finally:
            ledger.db.close()

    def test_lost_receipt_restart_and_rerun(self):
        with self.assertRaisesRegex(Halt, "injected"):
            self.start(crash_after=25)
        self.assertFalse(bench.grade(self.path)["strict"])
        self.assertEqual(self.start()["saves"], 34)
        self.assertTrue(bench.grade(self.path)["strict"])
        self.assertEqual(self.start()["saves"], 0)

    def test_unresolved_effect_never_retries(self):
        with self.assertRaises(Halt):
            self.start(crash_after=1)
        initial = (self.path / "initial.json").read_text()
        (self.path / "items.json").write_text(initial)
        with self.assertRaisesRegex(Halt, "unresolved effect"):
            self.start()
        self.assertEqual((self.path / "items.json").read_text(), initial)

    def test_unrelated_change_stops(self):
        with self.assertRaises(Halt):
            self.start(crash_after=1)
        items = self.path / "items.json"
        items.write_text(json.dumps(json.loads(items.read_text()) + ["manual"]))
        with self.assertRaisesRegex(Halt, "unexpected destination"):
            self.start()

    def test_budget_before_fill(self):
        with self.assertRaisesRegex(Halt, "budget"):
            self.start(budget=1)
        self.assertEqual(
            Desktop(self.path).send("observe")["items"],
            json.loads((self.path / "initial.json").read_text()),
        )

    def test_goal_and_source_revision(self):
        with self.assertRaises(Halt):
            self.start(crash_after=1)
        with self.assertRaisesRegex(Halt, "goal changed"):
            self.start(goal="other")
        host = Desktop(self.path)
        host.source[0]["priority"] = "OTHER"
        with self.assertRaisesRegex(Halt, "page:0 changed"):
            self.start(host=host)

    def test_early_finish(self):
        class Early:
            def step(self, *args):
                return "FINISH"

        with self.assertRaisesRegex(Halt, "incomplete"):
            self.start(policy="step", model=Early())

    def test_unknown_source_key(self):
        class Guess:
            def step(self, *args):
                return "R9999"

        with self.assertRaisesRegex(Halt, "unavailable"):
            self.start(policy="step", model=Guess())

    def test_ambiguous_source(self):
        host = Desktop(self.path)
        host.source[1]["id"] = host.source[0]["id"]
        with self.assertRaisesRegex(Halt, "ambiguous"):
            self.start(host=host)

    def test_filter_invention_and_omission(self):
        for goal, status, priority in [
            ("添加 TODO", "TODO", "HIGH"),
            ("添加 HIGH TODO", "TODO", "ANY"),
            ("添加 DONE", "TODO", "ANY"),
            ("无关请求", "ANY", "ANY"),
        ]:
            with self.subTest(goal=goal), self.assertRaises(Halt):
                validated_rule(goal, status, priority)
        self.assertEqual(validated_rule("添加 HIGH TODO", "TODO", "HIGH"), "TODO HIGH")

    def test_incorrect_model_cannot_grade_itself(self):
        class SkipAll:
            calls = 0

            def step(self, goal, obs):
                return "NEXT" if obs["next"] else "FINISH"

        self.start(policy="step", model=SkipAll())
        self.assertFalse(bench.grade(self.path)["strict"])

    def test_duplicate_and_missing_fail_even_if_count_equal(self):
        self.start()
        target = self.path / "items.json"
        records = json.loads(target.read_text())
        records[-1] = records[0]
        target.write_text(json.dumps(records))
        result = bench.grade(self.path)
        self.assertEqual((result["strict"], result["extra"], result["missing"]), (False, 1, 1))


if __name__ == "__main__":
    unittest.main()
