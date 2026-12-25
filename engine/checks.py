"""Offline checks for bounded history, rollover, and the completion contract."""

import asyncio
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from miniskydive.agent.reflector import parse_reflection_json
from miniskydive.context.history_store import HistoryStore
from miniskydive.types import ScreenFrame


def decision(items):
    data = {"task_completed": True, "should_continue": False, "milestones": items}
    return parse_reflection_json(json.dumps(data)).task_completed


async def check():
    item = {"title": "Destination", "state": "verified", "evidence": "Row count 14"}
    assert decision([item])
    assert not decision([])
    assert not decision([{**item, "evidence": ""}])
    assert not decision([item, {**item, "state": "blocked"}])
    assert not decision([item, {**item, "state": "pending"}])
    store = HistoryStore()
    for seq in range(1, 601):
        store.save_frame(ScreenFrame(b"mock", 80, 80, seq=seq), label="test")
        store.log_user_input(f"row {seq}")
    assert len(store.frames) == 40 and len(store.events) == 500
    match = store.recall_window(keyword="row 587")
    assert len(match.lines) == 1 and match.frames[0].seq == 587
    from worker import Model

    for uri in (
        "http://example.com/chat",
        "https://test@test.invalid",
        "https://example.com/chat?q=token",
    ):
        try:
            Model({"url": uri, "model": "test"})
        except ValueError:
            pass
        else:
            raise AssertionError("unexpected URL accepted")
    # Construct requests only. Offline checks never send traffic or read credentials.
    official = Model(
        {"url": "https://api.deepseek.com/chat/completions", "model": "deepseek-flash"}
    )
    fast = official.payload([])
    review = official.payload([], slow=True)
    assert fast["stream"] and fast["thinking"] == {"type": "disabled"}
    assert "reasoning_effort" not in fast
    assert not review["stream"] and review["thinking"] == {"type": "enabled"}
    assert review["reasoning_effort"] == "low" and review["max_tokens"] == 6144
    official.slow = "another-model"
    assert "thinking" not in official.payload([], slow=True)
    await official.aclose()
    model = Model({"url": "http://127.0.0.1/chat", "model": "deepseek-flash"})
    assert "thinking" not in model.payload([])
    images = [
        {"role": "user", "content": [{"type": "image_url", "image_url": {"url": str(n)}}]}
        for n in range(80)
    ]
    for slow, limit in ((False, 3), (True, 5)):
        payload = model.payload(images, slow=slow)
        retained = [
            item["image_url"]["url"]
            for msg in payload["messages"]
            if isinstance(msg["content"], list)
            for item in msg["content"]
            if item["type"] == "image_url"
        ]
        assert retained == [str(n) for n in range(80 - limit, 80)]
    await model.aclose()


async def long_run():
    """Exercise the runtime beyond a context rollover, without network or OS input."""
    from base64 import b64encode
    from unittest.mock import patch

    import worker
    from miniskydive.llm.client import LLMCallResult

    im = b64encode(
        (Path(__file__).resolve().parents[1] / "docs/assets/inbox.jpg").read_bytes()
    ).decode()
    opts = {
        "model": "offline",
        "url": "http://127.0.0.1/chat",
        "view": "v0",
        "jpeg": im,
        "width": 462,
        "height": 440,
    }

    class Fixture(worker.Bridge):
        count = 0

        async def call(self, kind, **data):
            if kind == "action":
                assert data["view"] == f"v{self.count}", "stale frame"
                self.count += 1
            return dict(**{**opts, "view": f"v{self.count}"}, ok=True)

    bridge = Fixture()

    class Offline(worker.Model):
        async def stream_fast_action(self, messages):
            self.payload(messages)
            n = bridge.count
            yield 'done "checked"\n' if n == 80 else f"click {n + 20} 400\n"

        async def reflect_low_thinking(self, messages):
            self.payload(messages, slow=True)
            done = bridge.count == 80
            return LLMCallResult(
                content=json.dumps(
                    {
                        "task_completed": done,
                        "should_continue": not done,
                        "next_action_plan": "Continue" if not done else "",
                        "milestones": [
                            {
                                "title": "Review all pages",
                                "state": "verified" if done else "pending",
                                "evidence": str(bridge.count),
                            }
                        ],
                    }
                )
            )

    cfg = worker.AppConfig()
    cfg.agent.max_steps_per_task = 85
    cfg.agent.fast_burst_max_steps = 6
    cfg.agent.coord_space = "normalized"
    cfg.agent.reflect_mode = "always"
    cfg.context.max_tokens = 32768
    cfg.context.prefill_on_rollover = False
    bridge.frame(opts)
    runtime = worker.SkyDiveRuntime(
        cfg,
        llm=Offline(opts),
        history=HistoryStore(),
        executor=bridge,
        frame_provider=bridge.current,
        fresh_frame_provider=bridge.fresh,
    )
    bridge.runtime = runtime
    with patch.object(worker, "send"):
        result = await runtime.submit_text("Review 80 pages")
    stats = runtime.memory.stats()
    print("Offline run:", bridge.count, "actions,", stats["evicted_turns"], "turns compacted")
    assert result["status"] == "completed" and bridge.count == 80 and stats["evicted_turns"] > 0, (
        result.get("error")
    )
    await runtime.aclose()


if __name__ == "__main__":
    asyncio.run(long_run())
    asyncio.run(check())
    print("Engine checks passed")
