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
    from unittest.mock import patch

    import httpx
    from miniskydive.actions.parser import LineActionParser

    parser = LineActionParser()
    assert not parser.feed('type "first line\nclick 1 2\n')
    assert not parser.feed('last line"')
    entries = parser.flush()
    assert len(entries) == 1 and entries[0].args["text"] == "first line\nclick 1 2\nlast line"
    assert not parser.feed('type "partial\n')
    try:
        parser.flush()
    except ValueError:
        pass
    else:
        raise AssertionError("Partial text entry accepted")
    assert not parser.feed("type 'a\n")
    assert parser.feed("b'\n")[0].args["text"] == "a\nb"
    assert parser.feed('type "a\\nb" # note\n')[0].args["text"] == "a\nb"
    calculation = parser.feed('calculate "37*4+15"\n')
    assert len(calculation) == 1 and calculation[0].args == {"text": "37*4+15"}
    assert not parser.feed("# memo A=1\nclick_te")
    commands = parser.feed('xt "Next page"\n')
    assert len(commands) == 1 and commands[0].verb == "click_text"
    assert commands[0].args == {"text": "Next page"}
    assert not parser.feed('# memo A=1\nopen_url "https://en.wikipedia.org/')
    visit = parser.feed('wiki/Example"\n')
    assert len(visit) == 1 and visit[0].verb == "open_url"
    assert visit[0].args == {"text": "https://en.wikipedia.org/wiki/Example"}
    # Construct requests only. Offline checks never send traffic or read credentials.
    official = Model(
        {"url": "https://api.deepseek.com/chat/completions", "model": "deepseek-flash"}
    )
    fast = official.payload([])
    review = official.payload([], slow=True)
    assert fast["stream"] and fast["thinking"] == {"type": "disabled"}
    assert "reasoning_effort" not in fast
    assert not review["stream"] and review["thinking"] == {"type": "enabled"}
    assert review["response_format"] == {"type": "json_object"}
    assert review["reasoning_effort"] == "low" and review["max_tokens"] == 6144

    class Stream(httpx.AsyncByteStream):
        drained = False

        async def __aiter__(self):
            yield b'data: {"choices":[{"delta":{"content":"click 1 2"}}]}\n\n'
            yield b"data: [DONE]\n\n"
            yield b'data: {"choices":[{"delta":{"content":"click 3 4"}}]}\n\n'
            self.drained = True

    stream = Stream()
    response = httpx.Response(200, stream=stream, request=httpx.Request("POST", official.url))
    with patch.object(official.client, "send", return_value=response):
        assert [text async for text in official.stream_fast_action([])] == ["click 1 2"]
    assert stream.drained and response.is_closed
    official.slow = "another-model"
    assert "thinking" not in official.payload([], slow=True)
    metered = Model(
        {
            "url": "https://api.deepseek.com/chat/completions",
            "model": "deepseek-flash",
            "metered": True,
        }
    )
    payload = metered.payload([])
    assert payload["stream_options"]["include_usage"]
    assert payload["max_tokens"] == 240
    with patch("worker.send") as emit:
        metered.account(
            {"prompt_tokens": 200, "completion_tokens": 10, "prompt_cache_hit_tokens": 125}
        )
        assert emit.call_args.kwargs["microCNY"] == 235
    try:
        metered.account({})
    except RuntimeError:
        pass
    else:
        raise AssertionError("Missing usage did not halt")
    for calls, cost in ((36, 0), (1, 254_001)):
        metered.spend, metered.calls = cost, calls
        try:
            metered.payload([])
        except RuntimeError:
            pass
        else:
            raise AssertionError("Exceeded budget")
    await metered.aclose()
    with (
        patch.object(official.client, "send", side_effect=httpx.ConnectError("offline")) as post,
        patch("worker.send"),
        patch("worker.asyncio.sleep"),
    ):
        try:
            async with official.request([]):
                raise AssertionError("offline endpoint")
        except httpx.ConnectError:
            assert post.call_count == 4 and official.connect_failures == 4
        official.calls = 0
        post.reset_mock()
        try:
            async with official.request([]):
                raise AssertionError("offline endpoint")
        except httpx.ConnectError:
            assert post.call_count == 8 and official.calls == 0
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
        reviewed = 0

        async def stream_fast_action(self, messages):
            self.payload(messages)
            n = bridge.count
            if n == 0:
                yield "# memo Reference K73\n"
            else:
                assert "Reference K73" in str(messages[-1])
            yield 'done "checked"\n' if n == 80 else f"click {n + 20} 400\n"

        async def reflect_low_thinking(self, messages):
            self.payload(messages, slow=True)
            self.reviewed += 1
            if self.reviewed == 1:
                self.repair_at = bridge.count
                return LLMCallResult(content="invalid review")
            if self.reviewed == 2:
                assert bridge.count == self.repair_at
                assert "Re-evaluate" in messages[-1]["content"]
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
