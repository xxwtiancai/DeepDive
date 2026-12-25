"""Re-grade Courier receipts from JSONL or a live-courier terminal log, offline."""

import json
import re
import sys
from pathlib import Path


def grade(data, case):
    initial = case["original"]
    orders = initial.copy()
    recipients = case["recipients"]
    bins = case["destinations"]
    assert len(bins) == 18 and len(initial) == 6
    assert sorted(recipients) == sorted(initial)
    assert len(case["changes"]) == 6
    previous = 0
    for event in case["changes"]:
        index, text = event.split(": ", 1)
        assert previous < int(index) <= len(bins)
        previous = int(index)
        if change := re.fullmatch(r"Update: (\w+) now wants (\w+)", text):
            name, item = change.groups()
            assert name in orders
            orders[name] = item
        elif swap := re.fullmatch(r"Swap current orders: (\w+) and (\w+)", text):
            left, right = swap.groups()
            orders[left], orders[right] = orders[right], orders[left]
        elif reset := re.fullmatch(r"Restore (\w+)'s ORIGINAL order", text):
            name = reset.group(1)
            orders[name] = initial[name]
        else:
            raise ValueError(event)
    assert orders == data["expected"]
    clicks = data["clicks"]
    goods = [orders[name] for name in recipients]
    routed = sum(a == b for a, b in zip(bins, clicks[1:19]))
    served = sum(a == b for a, b in zip(goods, clicks[19:]))
    assert (routed, served) == (data["sorted"], data["delivered"])
    assert data["score"] == round(200 * routed / 18 + 800 * served / 6)
    strict = clicks == ["Start", *bins, *goods]
    assert data["strict"] == strict
    verified = data["phase"] == "verify" and data["reviews"] > 0 and data["actions"] == 25
    assert data["passed"] == (strict and verified)
    meter = data["meter"]
    if not meter:
        assert not clicks and not data["passed"]
        return 0
    hit = meter["cached"]
    assert 0 <= hit <= meter["input"]
    cost = (meter["input"] - hit) * 2 + (hit + 24) // 25 + meter["output"] * 8
    assert cost == meter["microCNY"]
    return cost


def main(path):
    if not __debug__:
        raise RuntimeError("Enable Python assertions for this audit")
    lines = path.read_text(encoding="utf-8").splitlines()
    reports = [json.loads(s[7:]) for s in lines if s.startswith("REPORT ")]
    if reports:
        events = [s for s in lines if s.startswith("receipt ")]
        assert len(reports) == 1
        assert events == [f"receipt {i} {s}" for i, s in enumerate(reports[0]["clicks"], 1)]
    else:
        reports = [json.loads(s) for s in lines if s.strip()]
    assert reports
    # Early failures logged the seed but omitted the original register.
    cases = {r["seed"]: r for r in reports if "changes" in r}
    total = 0
    for data in reports:
        case = data if "changes" in data else cases[data["seed"]]
        total += grade(data, case)
        print(data.get("run", "local"), data["seed"], data["score"], data["passed"])
    print(f"{len(reports)} reports checked, estimated CNY {total / 1e6:.6f}")


if __name__ == "__main__":
    main(Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name("courier.jsonl"))
