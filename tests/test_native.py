import base64
import os
import tempfile
import unittest
from pathlib import Path

from deepdive import bench
from deepdive.host import Halt, Native
from deepdive.runtime import Ledger, run


@unittest.skipUnless(os.environ.get("DEEPDIVE_NATIVE") == "1", "requires a logged-in Mac desktop")
class NativeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "run"
        bench.create(self.path, "todo", 12, 42)
        self.binary = Path("native/.build/debug/DeepDiveHost")

    def test_capture_epoch_and_stop(self):
        with Native(self.path, self.binary) as host:
            first = host.send("observe", images=True)
            self.assertEqual(len(first["images"]), 2)
            for data in first["images"]:
                self.assertTrue(base64.b64decode(data, validate=True).startswith(b"\xff\xd8"))
            host.send("next", view=first["view"])
            with self.assertRaisesRegex(Halt, "stale"):
                host.send("save", view=first["view"])
            new = host.send("observe")
            with self.assertRaisesRegex(Halt, "unbound"):
                host.send("fill", view=new["view"], text="forged")
            host.send("stop")
            with self.assertRaisesRegex(Halt, "paused"):
                host.send("observe")

    def test_restart_with_new_process(self):
        for interrupt in [3, None]:
            ledger = Ledger(self.path / "run.sqlite")
            try:
                with Native(self.path, self.binary) as host:
                    if interrupt:
                        with self.assertRaisesRegex(Halt, "injected"):
                            run(host, ledger, bench.CASES["todo"], "control", crash_after=interrupt)
                    else:
                        run(host, ledger, bench.CASES["todo"], "control")
            finally:
                ledger.db.close()
        self.assertTrue(bench.grade(self.path)["strict"])
