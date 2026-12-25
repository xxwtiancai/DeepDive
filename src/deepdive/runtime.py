"""Bounded operator loop. The only UI interface here is send(op, ...)."""

import json
import sqlite3
from collections import Counter
from pathlib import Path

from .host import Halt
from .model import decide, matches, text


class Ledger:
    def __init__(self, path: Path):
        self.db = sqlite3.connect(path)
        self.db.executescript("""
          PRAGMA journal_mode=WAL;
          PRAGMA synchronous=FULL;
          CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS effects (
            ref TEXT PRIMARY KEY, title TEXT UNIQUE NOT NULL, state TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS events (
            seq INTEGER PRIMARY KEY, ts TEXT DEFAULT CURRENT_TIMESTAMP, kind TEXT, data TEXT);
        """)

    def event(self, kind, **fields):
        with self.db:
            self.db.execute("INSERT INTO events(kind,data) VALUES(?,?)", (kind, json.dumps(fields)))

    def pin(self, key, value):
        data = json.dumps(value, sort_keys=True)
        with self.db:
            self.db.execute("INSERT OR IGNORE INTO meta VALUES(?,?)", (key, data))
        if self.get(key) != value:
            raise Halt(f"{key} changed since checkpoint")

    def get(self, key):
        row = self.db.execute("SELECT value FROM meta WHERE key=?", (key,)).fetchone()
        return json.loads(row[0]) if row else None

    def prepare(self, ref, title):
        with self.db:
            self.db.execute("INSERT INTO effects VALUES(?,?,'dispatching')", (ref, title))
            self.event("intent", ref=ref)

    def reconcile(self, items):
        """No redispatch if receipt was lost. Stop if the effect cannot be proven."""
        saved = Counter(items)
        expected = Counter(self.get("original"))
        pending = []
        for ref, title, state in self.db.execute("SELECT * FROM effects"):
            if saved[title] != 1:
                raise Halt(f"unresolved effect {ref}")
            expected[title] += 1
            if state != "verified":
                pending.append(ref)
        if saved != expected:
            raise Halt("unexpected destination change")
        for ref in pending:
            with self.db:
                self.db.execute("UPDATE effects SET state='verified' WHERE ref=?", (ref,))
                self.event("verified", ref=ref)


def run(host, ledger, goal, policy, model=None, budget=500, crash_after=None):
    if policy not in {"plan", "step", "control"}:
        raise Halt("unsupported policy")
    ledger.pin("goal", goal)
    ledger.pin("policy", policy)
    stats = {"observations": 0, "actions": 0, "saves": 0, "decisions": 0}
    ledger.event("start", budget=budget)

    def observe():
        obs = host.send("observe")
        stats["observations"] += 1
        ledger.reconcile(obs["items"])
        return obs

    def act(obs, op, **fields):
        if stats["actions"] >= budget:
            raise Halt("action budget exhausted")
        ledger.event("dispatch", op=op, view=obs["view"])
        host.send(op, view=obs["view"], **fields)
        stats["actions"] += 1

    first = host.send("observe")
    stats["observations"] += 1
    if ledger.get("original") is None:
        ledger.pin("original", first["items"])
    ledger.reconcile(first["items"])
    ledger.pin("count", first["total"])
    if not first["rows"] or first["page"] != 0 or first["entry"]:
        raise Halt("unexpected initial view")
    rule = ledger.get("rule")
    if policy == "control":
        rule = "TODO"
    elif policy == "plan" and rule is None:
        rule = model.plan(goal, first)
        if rule == "UNSUPPORTED":
            raise Halt("model declined goal")
        ledger.pin("rule", rule)
    ledger.event("policy", name=policy, rule=rule)
    seen = {}
    obs = first
    while True:
        page = obs["page"]
        ledger.pin(f"page:{page}", obs["rows"])
        for row in obs["rows"]:
            if row["id"] in seen:
                raise Halt("ambiguous source ID")
            seen[row["id"]] = row
        ledger.event("page", page=page, coverage=len(seen))
        while True:
            stats["decisions"] += 1
            choice = model.step(goal, obs) if policy == "step" else decide(rule, obs)
            ledger.event("decision", choice=choice, page=page)
            if choice in ("NEXT", "FINISH"):
                break
            if choice == "STOP":
                raise Halt("model requested stop")
            targets = [r for r in obs["rows"] if r["id"] == choice]
            if len(targets) != 1 or text(targets[0]) in obs["items"]:
                raise Halt("unavailable or duplicate target")
            title = text(targets[0])
            if stats["actions"] + 2 > budget:
                raise Halt("insufficient budget for fill and save")
            act(obs, "fill", text=title)
            filled = observe()
            if filled["entry"] != title or filled["rows"] != obs["rows"]:
                raise Halt("field verification failed")
            ledger.prepare(choice, title)
            act(filled, "save")
            stats["saves"] += 1
            if crash_after == stats["saves"]:
                raise Halt("injected interruption after save, before readback")
            obs = observe()
            if obs["entry"] or obs["rows"] != filled["rows"]:
                raise Halt("unexpected view after save")
        if choice == "FINISH":
            if obs["next"] or len(seen) != first["total"]:
                raise Halt("incomplete source coverage")
            break
        if not obs["next"]:
            raise Halt("invalid navigation")
        act(obs, "next")
        obs = observe()
        if obs["page"] != page + 1 or not obs["rows"]:
            raise Halt("navigation stalled")
    final = observe()
    if rule and any(matches(r, rule) and final["items"].count(text(r)) != 1 for r in seen.values()):
        raise Halt("plan conditions unsatisfied")
    stats.update(coverage=len(seen), rule=rule, model_calls=model.calls if model else 0)
    ledger.event("finished", **stats)
    return stats
