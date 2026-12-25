"""Freefall 75d63e7, MIT. Standalone cases from test_stream_repeats.py
and test_elements.py with the original seeded delivery helper from
providers/fake.py. Imports target the components used by DeepDive.
"""
import asyncio
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "engine"))
from freefall.elements import ElementStore, parse_table
from freefall.provider import Delta
from freefall.stream_guard import StreamGuard


def unreliable(text: str, chunk: int, seed: int, restart_after: int | None = None) -> list[Delta]:
    """`text` cut into `Delta` chunks the way a bad transport hands them over:
    about one chunk in four delivered twice, neighbours swapped, a late copy
    of an early chunk, and with `restart_after` the reply started over from
    the top (attempt 1) after that many chunks, like a reconnect or a retried
    turn. Seeded, so a test sees the same order every run."""
    import random

    rng = random.Random(seed)
    parts = [Delta(text[i : i + chunk], i) for i in range(0, len(text), chunk)]
    out: list[Delta] = []
    for p in parts:
        out.append(p)
        if rng.random() < 0.25:
            out.append(Delta(str(p), p.offset, p.attempt))
    for i in range(0, len(out) - 1, 3):
        if rng.random() < 0.5:
            out[i], out[i + 1] = out[i + 1], out[i]
    if len(parts) > 2:
        early = parts[rng.randrange(len(parts) // 2)]
        out.insert(len(out) - 1, Delta(str(early), early.offset, early.attempt))
    if restart_after is not None:
        again = [Delta(str(p), p.offset, 1) for p in parts]
        out = out[:restart_after] + again
    return out


PLAN = 'click 100 200\ntype "cats"\nclick 300 400\npress return\ndone "searched"\n'


def _through(chunks):
    g = StreamGuard()
    return "".join(g.feed(c) for c in chunks), g


@pytest.mark.parametrize("seed", range(40))
def test_unreliable_delivery_comes_out_once_and_in_order(seed):
    chunks = unreliable(PLAN, 4, seed)
    assert "".join(chunks) != PLAN  # the fake really repeats or reorders
    text, g = _through(chunks)
    assert text == PLAN and g.missing == 0 and g.diverged is None
    assert g.repeats + g.reordered > 0


@pytest.mark.parametrize("seed", range(20))
def test_a_reply_started_over_runs_only_what_is_new(seed):
    chunks = unreliable(PLAN, 4, seed, restart_after=6)
    text, g = _through(chunks)
    assert text == PLAN and g.restarts == 1 and g.diverged is None


def test_a_restart_with_other_lines_is_not_trusted():
    first = [Delta("click 100 200\n", 0), Delta("type ", 14)]
    again = [Delta("click 999 999\n", 0, attempt=1)]
    text, g = _through(first + again)
    assert text == "click 100 200\ntype "  # nothing of the second plan
    assert g.diverged and "different lines" in g.diverged


def test_the_same_offset_with_other_text_is_not_trusted():
    text, g = _through([Delta("click 1 1\n", 0), Delta("click 2 2\n", 0)])
    assert text == "click 1 1\n" and g.diverged


def test_a_gap_that_never_fills_holds_back_what_follows():
    text, g = _through([Delta("click 1 1\n", 0), Delta("click 3 3\n", 20)])
    assert text == "click 1 1\n" and g.missing == 1


def test_late_chunks_from_a_replaced_attempt_are_dropped():
    text, g = _through([Delta("click 1 1\n", 0, 1), Delta("click 1 1\n", 0, 0)])
    assert text == "click 1 1\n" and g.repeats == 1


def test_plain_text_passes_through_including_intended_repeats():
    text, _ = _through(["scroll 1 1 0 300\n", "scroll 1 1 0 300\n"])
    assert text == "scroll 1 1 0 300\nscroll 1 1 0 300\n"


def test_pending_chunks_are_bounded():
    g = StreamGuard()
    for i in range(300):
        g.feed(Delta("x", 10 + i))
    assert g.diverged == "too many chunks out of order"


W, H = 128, 96  # test_server.frame() size

FIELD = dict(n=1, role="AXTextField", placeholder="Search", id="search-field", x=4, y=10, w=80, h=16)
SEARCH = dict(n=2, role="AXButton", title="Search", id="search-button", x=90, y=10, w=30, h=16)
SEND = dict(n=3, role="AXButton", title="Send", id="send-button", x=4, y=60, w=30, h=16)
RESULT = dict(n=4, role="AXStaticText", value="No search yet", id="result-label", x=4, y=34, w=80, h=14)


def payload(*els, table="t1", seq=17, size=(W, H)):
    return dict(table=table, frame_seq=seq, frame=list(size), elements=[dict(e) for e in els])


def table(*els, **kw):
    return parse_table(payload(*els, **kw))


def test_table_privacy_and_validation():
    off = dict(n=5, role="AXMenuBarItem", title="File", x=0, y=-30, w=30, h=20)  # outside the frame
    t = table(FIELD, off, RESULT)
    assert sorted(t.elements) == [1, 4]
    assert t.get(1)["placeholder"] == "Search" and "x" in t.get(1)
    noisy = dict(FIELD, title="a\nb\x00c" + "z" * 500)
    assert "\n" not in table(noisy).get(1)["title"] and len(table(noisy).get(1)["title"]) == 200
    for bad in [
        dict(payload(FIELD), table=""),
        dict(payload(FIELD), frame=[0, 10]),
        dict(payload(FIELD), elements=[dict(FIELD, n="1")]),
        dict(payload(FIELD), elements=[FIELD, FIELD]),
        dict(payload(FIELD), elements=[dict(FIELD, n=i) for i in range(1, 400)]),
    ]:
        with pytest.raises(ValueError):
            parse_table(bad)
    many = parse_table(dict(payload(), elements=[dict(FIELD, n=i) for i in range(1, 200)]))
    assert len(many) == 150 and many.truncated


def test_store_waits_for_a_table_of_the_frame():
    async def run():
        s = ElementStore()
        assert await s.wait_for(5, W, H, timeout=0.05) is None  # nothing received: no wait
        s.put(table(FIELD, seq=4))
        late = asyncio.get_running_loop().call_later(0.05, s.put, table(SEARCH, table="t2", seq=5))
        got = await s.wait_for(5, W, H, timeout=1)
        assert got.table == "t2"
        assert await s.wait_for(9, 999, H, timeout=0.01) is None  # another frame size
        late.cancel()
        # `unchanged`: the same table holds for a newer frame, no re-send.
        s.receive(dict(table="t2", frame_seq=8, frame=[W, H], unchanged=True))
        assert s.latest.frame_seq == 8 and s.latest.table == "t2" and 2 in s.latest.elements
        s.receive(dict(table="old", frame_seq=12, frame=[W, H], unchanged=True))  # not the newest table: ignored
        assert s.latest.frame_seq == 8
        assert (await s.wait_for(8, W, H, timeout=1)).table == "t2"

    asyncio.run(run())
