"""Isolated browser execution-layer test. No model or recorded trajectories.
The fixed test driver is not an autonomous planner. Uses a fresh offline context.
"""
import json
import sqlite3
import tempfile
from pathlib import Path
from playwright.sync_api import sync_playwright

FORM = """<!doctype html><meta charset="utf-8">
<h1>Local drafts</h1><label>Key<input id="ref"></label>
<label>Units<input id="units"></label><button>Save draft</button>
<ol></ol>
<script>
document.querySelector('button').onclick=()=>{
 const line=document.createElement('li');
 line.textContent=document.getElementById('ref').value+' '+document.getElementById('units').value;
 document.querySelector('ol').prepend(line);
 document.getElementById('ref').value='';document.getElementById('units').value='';
}
</script>"""


class Hold(Exception):
    pass


def need(condition, message):
    if not condition:
        raise Hold(message)


class Session:
    """Only this object has the live dispatch gate. Model delays are simulated."""
    def __init__(self, path, target):
        self.path = path
        self.target = target
        self.db = sqlite3.connect(path)
        self.db.executescript("""
          PRAGMA journal_mode=WAL;
          CREATE TABLE IF NOT EXISTS effects(id TEXT PRIMARY KEY, units INTEGER, state TEXT);
          CREATE TABLE IF NOT EXISTS run(epoch INTEGER, active INTEGER);
          INSERT INTO run SELECT 1,1 WHERE NOT EXISTS(SELECT * FROM run);
        """)
        self.events = 0

    def token(self):
        return self.db.execute('SELECT epoch FROM run').fetchone()[0]

    def invalidate(self, active):
        with self.db:
            self.db.execute('UPDATE run SET epoch=epoch+1,active=?', (active,))

    def guard(self, epoch):
        now, enabled = self.db.execute('SELECT epoch,active FROM run').fetchone()
        need(epoch == now and enabled, "stale_or_paused")

    def seen(self):
        return self.target.get_by_role("listitem").all_inner_texts()

    def write(self, key, units, epoch, drop=False):
        self.guard(epoch)
        prior = self.db.execute('SELECT units,state FROM effects WHERE id=?', (key,)).fetchone()
        matches = [s for s in self.seen() if s.split()[0] == key]
        if prior:
            need(prior[0] == units, "payload_changed")
        else:
            need(not matches, "ambiguous_preexisting")
            for label, data in [('Key', key), ('Units', str(units))]:
                self.guard(epoch)
                self.target.get_by_label(label, exact=True).fill(data)
                self.events += 1
            with self.db:
                self.db.execute("INSERT INTO effects VALUES(?,?,'dispatching')", (key, units))
            self.guard(epoch)
            self.target.get_by_role("button",name="Save draft").click()
            self.events += 1
            if drop:
                return
            matches = [s for s in self.seen() if s.split()[0] == key]
        need(matches == [f"{key} {units}"], "unknown_or_nonunique")
        with self.db:
            self.db.execute("UPDATE effects SET state='verified' WHERE id=?", (key,))

    def complete(self, expected):
        verified = dict(self.db.execute("SELECT id,units FROM effects WHERE state='verified'"))
        return verified == expected and sorted(self.seen()) == sorted(f"{k} {v}" for k,v in expected.items())


def run(browser, folder):
    ctx = browser.new_context(offline=True)
    source, target = ctx.new_page(), ctx.new_page()
    source.set_content("""<h1>Inventory</h1><button>Reverse list</button><table></table>
      <script>const t=document.querySelector('table'); for(let i=0;i<60;i++){
      const r=t.insertRow();for(const val of ['SKU-'+(100+i),i%6,5,3])r.insertCell().textContent=val;
      } document.querySelector('button').onclick=()=>{const rows=[...t.rows].reverse();rows.forEach(r=>t.tBodies[0].append(r))}</script>""")
    target.set_content(FORM)
    # Independently specified oracle for the chosen stock distribution.
    expected = {f"SKU-{100+i}": (6,6,3,3,3,0)[i%6] for i in range(60) if i%6 != 5}
    path = Path(folder)/'effects.db'
    s = Session(path, target)
    stale_actions = []
    def reject(key, n, token, reason):
        before = s.events, s.seen()
        try:
            s.write(key, n, token)
        except Hold as error:
            need(str(error) == reason and before == (s.events, s.seen()), "unsafe failure")
            stale_actions.append(reason)
            return
        raise RuntimeError(f"expected {reason}")

    keys = [r.split()[0] for r in source.get_by_role("row").all_inner_texts()]
    need(len(set(keys))==len(keys)==60, "bad source fixture")
    total, saved = 0, 0
    for index, key in enumerate(keys):
        if index == 11:
            source.get_by_role("button", name="Reverse list").click()
            total += 1
        row = source.get_by_role("row").filter(has=source.get_by_role("cell",name=key,exact=True))
        cells = row.get_by_role("cell").all_inner_texts()
        need(cells[0] == key, "wrong source")
        stock, threshold, size = map(int,cells[1:])
        if stock >= threshold:
            continue
        qty = ((threshold-stock+size-1)//size)*size
        if saved == 12:
            need(not s.complete(expected), "early completion")
            old = s.token()
            s.invalidate(False)
            reject(key, qty, old, "stale_or_paused")
            reject(key, qty, s.token(), "stale_or_paused")
            s.invalidate(True)
            reject(key, qty, old, "stale_or_paused")
        drop = saved == 24
        s.write(key, qty, s.token(), drop)
        if drop:
            total += s.events
            s.db.close()
            s = Session(path,target)
            s.write(key, qty, s.token())
            need(s.events==0, "duplicate dispatch")
        saved += 1
    need(s.complete(expected), "incorrect batch")
    count = len(s.seen())
    before = s.events
    for k, v in expected.items():
        s.write(k,v,s.token())
    need(before == s.events and s.complete(expected), "repeat mutated target")
    reject(keys[0], 99, s.token(), "payload_changed")
    total += s.events
    # Corrupt only after grading the pristine batch. Simulate a concurrent editor.
    target.evaluate("document.querySelector('ol').prepend(document.querySelector('li').cloneNode(true))")
    reject(list(expected)[-1], list(expected.values())[-1], s.token(), "unknown_or_nonunique")
    need(not s.complete(expected), "duplicate ignored")
    target.evaluate("document.querySelector('li').remove();document.querySelector('li').remove()")
    reject(list(expected)[-1], list(expected.values())[-1], s.token(), "unknown_or_nonunique")
    need(not s.complete(expected), "missing ignored")
    s.db.close()
    ctx.close()
    return {"input_rows":len(keys), "verified_drafts":count, "skips":len(keys)-count,
            "fill_calls":2*count,"save_clicks":count,"reorder_clicks":1,
            "driver_input_calls":total,"lost_receipt_after_save":25,"repeated_batch_inputs":0,
            "blocked_attempts":stale_actions,"early_completion_rejected":True,
            "post_grade_duplicate_and_missing_rejected":True}


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome',headless=True)
        results = []
        for _ in range(3):
            with tempfile.TemporaryDirectory() as folder:
                results.append(run(browser,folder))
        need(all(r==results[0] for r in results), "inconsistent trials")
        print(json.dumps({"environment":"offline Chrome, two page fixtures, scripted driver, no LLM",
                          "identical_runs":len(results), "per_run":results[0]}, indent=2))
        browser.close()
