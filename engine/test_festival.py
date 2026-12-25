"""Offline tests. No network, real user data or model credentials."""

import asyncio
import io
import unittest

from festival import Festival, Revised, match, pin_constraints
from openpyxl import load_workbook
from programme import schedule, workbook
from webstudy import candidate, same_film, snippets


class Checks(unittest.TestCase):
    def test_no_new_action_on_pause(self):
        async def run():
            job = Festival({"goal": "first"}, None, None)
            job.version = 0
            job.allowed.clear()
            gate = asyncio.create_task(job.gate())
            await asyncio.sleep(0)
            self.assertFalse(gate.done())
            reader = asyncio.StreamReader()
            reader.feed_data(b'{"kind":"continue","change":"new"}\n')
            reader.feed_eof()
            await job.listen(reader)
            with self.assertRaises(Revised):
                await gate
            self.assertIn("new", job.goal)

        asyncio.run(run())

    def test_exact_constraints(self):
        req = "2天，每天3场，14:00–20:00，场间10分钟。\n更新：撤掉《甲》，第2天改为14:30开场，场间改为15分钟。"
        raw = {
            "days": [{"start": "13:00", "end": "16:37", "count": 4}],
            "gap": 60,
            "films": [{"zh": "甲"}, {"zh": "乙"}],
        }
        plan = pin_constraints(req, raw)
        self.assertEqual(plan["gap"], 15)
        self.assertEqual(plan["films"], [{"zh": "乙"}])
        self.assertEqual(
            plan["days"], [{"start": v, "end": "20:00", "count": 3} for v in ("14:00", "14:30")]
        )
        self.assertIsNone(schedule([{"minutes": 110}] * 6, plan))

    def test_revised_identity(self):
        job = Festival({"goal": "撤掉《甲》"}, None, None)
        job.verified[("one", 1995)] = {"zh": "甲", "title": "One"}
        self.assertFalse(
            job.candidates({"films": [{"zh": "另一个译名", "title": "One", "year": 1995}]})
        )
        self.assertFalse(same_film("Up", 2009, "Updates", "in 2009"))
        self.assertTrue(same_film("Up", 2009, "Up (2009)", "in 2009"))

    def test_reuse_evidence_after_interrupted_verdict(self):
        class Judge:
            async def stream_fast_action(self, messages):
                yield '{"pair":[0,1]}'

        job = Festival({"goal": "revised"}, Judge(), lambda *a, **kw: None)
        job.done = 0
        job.need = job.version = job.revision = 1
        film = {"title": "Example", "zh": "示例", "year": 2001}
        key = ("example", 2001)
        job.excerpts[key] = [
            {"site": site, "url": "https://" + site + "/movie", "quote": quote, "minutes": 88}
            for site, quote in (("example.com", "88 min"), ("example.org", "1h 28m"))
        ]
        result = asyncio.run(job.research(None, film, key))
        self.assertEqual(result["minutes"], 88)
        self.assertEqual((job.done, job.queries, job.pages), (1, 0, 0))

    def test_evidence(self):
        for url in (
            "file:///tmp",
            "https://127.0.0.1",
            "http://foo.com/",
            "https://a:b@x.com",
            "https://x.com/download",
        ):
            self.assertFalse(candidate(url))
        self.assertFalse(same_film("A Film", 1998, "A Film", "an unrelated year 1990"))
        self.assertEqual(
            [r["minutes"] for r in snippets("1h 35min / 95 minutes / 1 hr 35 min")], [95] * 3
        )
        a = {
            "quote": "95 minutes",
            "minutes": 95,
            "url": "https://example.org/a",
            "site": "example.org",
        }
        b = {
            "quote": "1h 35 min",
            "minutes": 95,
            "url": "https://example.net/b",
            "site": "example.net",
        }
        for other in (
            a,
            {**a, "url": "https://blog.example.org/a", "quote": "other"},
            {**b, "minutes": 94},
            {**b, "quote": a["quote"]},
        ):
            self.assertFalse(match([a, other], [0, 1]))
        for pair in ([-1, 0], [0, 2], [True, 0], [0, 0], None):
            self.assertFalse(match([a, b], pair))
        self.assertEqual(match([a, b], [0, 1]), [a, b])
        pool = [
            {
                "title": "=1+1",
                "zh": "=bogus",
                "year": 2010,
                "minutes": n,
                "sources": [a, b],
                "id": i,
            }
            for i, n in enumerate([120, 119, 81, 80])
        ]
        plan = {"days": [{"start": "12:00", "end": "15:30", "count": 2}] * 2, "gap": 10}
        groups = schedule(pool, plan)
        self.assertEqual([sum(x["minutes"] for x in g) for g in groups], [200, 200])
        raw = workbook(plan, groups, [], "=formula")
        w = load_workbook(io.BytesIO(raw))
        self.assertEqual(w["排片表"]["B3"].data_type, "s")
        self.assertEqual(w["调研记录"]["C3"].data_type, "s")
        self.assertEqual(w["排片表"]["D5"].value, "=SUM(D3:D4)")
        self.assertEqual(w["片长依据"]["D4"].hyperlink.target, b["url"])


if __name__ == "__main__":
    unittest.main()
