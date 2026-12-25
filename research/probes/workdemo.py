"""Audit WorkDemo-350 MyPCBench f→j pairs. Does not execute or export recordings.
Use --fetch only to acquire published source tasks and action JSON from Hugging Face.
"""
import argparse
import collections
import csv
from difflib import SequenceMatcher
import json
from pathlib import Path
import statistics
import urllib.request

REV = "6dcd4eba41b0f135208d374accad8524d19d8bbe"
BASE = f"https://huggingface.co/datasets/yuqi777/WorkDemo-350/resolve/{REV}/MyPCBench_final_video_64/"


def field(action, k):
    return ((action.get("dom_hit") or {}).get(k) or "").strip()


def loops(actions):
    """Find pairs of named controls with repeated, similarly shaped intervals.
    Ignore text values and instructions. Intervals end at the last occurrence
    of an anchor before the next start. Do not assert business equivalence.
    """
    anchors = collections.defaultdict(list)
    sig = []
    for i, a in enumerate(actions):
        role, name = field(a, "role"), field(a, "name")
        if a["kind"] == "click" and role and name:
            anchors[role, name].append(i)
        sig.append((a["kind"], role))
    out = []
    for start, starts in anchors.items():
        n = len(starts)
        if n < 3:
            continue
        for end, ends in anchors.items():
            if start == end or len(ends) != n:
                continue
            spans = list(zip(starts, ends))
            if any(b - a < 2 or b >= nxt for (a,b), nxt in zip(spans, starts[1:]+[len(sig)])):
                continue
            shape = [sig[a:b+1] for a,b in spans]
            ratios = [SequenceMatcher(None, s, t, autojunk=False).ratio()
                      for s,t in zip(shape,shape[1:])]
            if min(ratios) < .5 or statistics.mean(ratios) < .65:
                continue
            coverage = sum(map(len, shape))
            out.append((coverage, n, round(statistics.mean(ratios),3), spans))
    return max(out, default=(0,0,0,[]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("corpus", type=Path, help="path to MyPCBench_final_video_64")
    ap.add_argument("variants", type=Path, help="Work2Skill/DownstreamTasks/tasks-jitter.json")
    ap.add_argument("--out", type=Path, default=Path("."))
    ap.add_argument("--fetch", action="store_true")
    opt = ap.parse_args()
    pairs = json.loads(opt.variants.read_text())
    assert len(pairs) == len({x['id'] for x in pairs}) == 64
    data = []
    for v in sorted(pairs, key=lambda x:x["id"]):
        key = v["id"].replace("-j","-f")
        for rel in ("task.json","trace/actions.jsonl"):
            p = opt.corpus/key/rel
            if opt.fetch and not p.is_file():
                p.parent.mkdir(parents=True,exist_ok=True)
                with urllib.request.urlopen(BASE+key+'/'+rel,timeout=45) as response:
                    p.write_bytes(response.read())
        task = json.loads((opt.corpus/key/"task.json").read_text())
        assert task["id"] == key and task["instruction"] != v["instruction"]
        acts = [json.loads(s) for s in (opt.corpus/key/"trace/actions.jsonl").read_text().splitlines() if s.strip()]
        clicks = [a for a in acts if a["kind"]=="click"]
        drags = [a for a in acts if a["kind"]=="drag"]
        inputs = [a for a in acts if a["kind"]=="typing"]
        coverage, n, similarity, spans = loops(acts)
        data.append(dict(source=key,target=v['id'],app=v['app'],rubrics=len(v["grading"]["rubrics"]),
                         actions=len(acts),clicks=len(clicks),named_clicks=sum(bool(field(a,"name")) for a in clicks),
                         drags=len(drags),named_drags=sum(bool(field(a,"name")) for a in drags),
                         typing=len(inputs),typing_with_value=sum(bool(a.get("typed_text")) for a in inputs),
                         repeats=n,shape_similarity=similarity,span_actions=coverage,
                         spans=" ".join(f"{a}-{b}" for a,b in spans)))
    total = {k:sum(x[k] for x in data) for k in ("rubrics","actions","clicks","named_clicks","drags","named_drags","typing","typing_with_value")}
    total.update(pairs=len(data),multi_app=sum(x["app"]=="multi_app" for x in data),
                 median_actions=statistics.median(x["actions"] for x in data),
                 with_unnamed_click=sum(x["clicks"]>x["named_clicks"] for x in data),
                 with_repeat_candidate=sum(x["repeats"]>0 for x in data))
    opt.out.mkdir(exist_ok=True,parents=True)
    with (opt.out/'workdemo.csv').open('w', newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(data[0]),lineterminator="\n")
        w.writeheader()
        w.writerows(data)
    print(json.dumps(total,indent=2))


if __name__ == "__main__":
    main()
