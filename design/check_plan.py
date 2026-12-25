"""Offline structural checks for the narrow calendar design contract. No app control."""
from copy import deepcopy
import json
from pathlib import Path

# A closed signature table for the worked example. These operations have no implementations here.
OPS = {
    "validate_batch": ([], {"events": "$events", "target": "$target", "zone": "$timezone"},
                       "complete_unique_items"),
    "create_event": (["prepare"], {"target":"$target", **{k: "item."+k for k in
                        ("title","start","end","guests","color","reminders")}}, "read_back_exact_event"),
    "compare_sets": (["write"], {"expected":"prepare.items","observed":"write.receipts"},
                     "exact_coverage_no_extras"),
}
BASE = {"id","op","after","bind","verify"}
WRITE = {"for_each":"prepare.items","key":["batch","target","item.id"],
         "approval":"exact_batch","unknown":"reconcile_or_pause"}


def need(test, reason):
    if not test:
        raise ValueError(reason)


def validate(plan):
    need(set(plan)=={"format","id","version","source","scope","inputs","nodes"}, "root fields")
    need(plan["format"]=="deepdive.workflow/0.1" and plan["scope"]=="fixture_only"
         and plan["source"]=="reviewed_example" and plan["id"]=="schedule_batch"
         and type(plan["version"]) is int and plan["version"]==1, "scope or version")
    need(plan["inputs"]=={"events":"list<event>","target":"calendar_ref","timezone":"iana_zone"},"inputs")
    need([n["id"] for n in plan["nodes"]]==["prepare","write","audit"],"node ordering")
    for n, op in zip(plan["nodes"], OPS):
        deps, fields, predicate = OPS[op]
        need(n["op"]==op, "unknown operation or invalid order")
        extra = WRITE if op=="create_event" else {}
        need(set(n)==BASE|set(extra), "missing or additional field")
        need(n["after"]==deps, "dependency")
        need(n["bind"]==fields, "field provenance")
        need(n["verify"]==predicate, "verification")
        need(all(n[k]==v for k,v in extra.items()),"write policy")


if __name__=="__main__":
    plan=json.loads(Path(__file__).with_name("calendar.plan.json").read_text())
    validate(plan)
    cases = {
        "old recipient": lambda w:w["bind"].update(guests=["demo"]),
        "missing idempotency key": lambda w:w.pop("key"),
        "approval bypass": lambda w:w.update(approval="always"),
        "retry on unknown": lambda w:w.update(unknown="repeat"),
        "model self-verification": lambda w:w.update(verify="done"),
        "foreign operation": lambda w:w.update(op="send_mail"),
        "forward dependency": lambda w:w.update(after=["audit"]),
        "unbound loop": lambda w:w.update(for_each="demo.items")
    }
    for case, mutate in cases.items():
        trial=deepcopy(plan)
        mutate(trial["nodes"][1])
        try:
            validate(trial)
        except ValueError:
            continue
        raise RuntimeError("expected rejection: "+case)
    print("Accepted the reference plan. Rejected all",len(cases),"invalid variants.")
