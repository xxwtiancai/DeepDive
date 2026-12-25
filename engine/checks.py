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


async def long_run(archive_root=None):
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
        count = captures = 0

        async def call(self, kind, **data):
            if kind == "action":
                assert data["view"] == f"v{self.count}", "stale frame"
                self.count += 1
            else:
                self.captures += 1
            return dict(**{**opts, "view": f"v{self.count}"}, ok=True, changed=True)

    bridge = Fixture()

    class Offline(worker.Model):
        reviewed = 0

        async def stream_fast_action(self, messages):
            self.payload(messages)
            n = bridge.count
            if self.calls == 1:
                yield "# state: first observation\n"
                return
            if n == 0:
                assert bridge.captures == 1, "wait reused the old observation"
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
    if archive_root:
        opts["archive"] = {"id": "08556812-b28c-40a6-aee5-808b040bd54e", "apps": ["fixture"]}
    runtime = worker.SkyDiveRuntime(
        cfg,
        llm=Offline(opts),
        history=worker.task_history(cfg, opts, archive_root),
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
    if archive_root:
        resumed = worker.task_history(cfg, opts, archive_root)
        assert resumed.last_frame_seq >= 80 and "Review 80 pages" in resumed.build_startup_digest()
        assert (
            resumed.recall_window(range_kind="seq", range_start=1, range_end=2).total_matched_frames
            == 2
        )


async def upstream():
    import tempfile
    from types import SimpleNamespace
    from unittest.mock import patch
    from uuid import uuid4

    import httpx
    import worker
    from miniskydive.actions.parser import parse_action_line
    from miniskydive.types import ActionResult

    opts = {
        "url": "https://api.deepseek.com/chat/completions",
        "model": "deepseek-flash",
        "archive": {"id": str(uuid4()), "apps": ["browser", "editor"]},
    }
    cfg = worker.AppConfig()
    worker.configure(cfg, opts)
    assert cfg.agent.fast_burst_max_steps == 12 and cfg.agent.coord_space == "pixel"
    assert not cfg.context.prefill_on_rollover
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        await long_run(root)
        store = worker.task_history(cfg, opts, root)
        store.log_user_input("check archive", source="text")
        for seq in [1, 2]:
            store.save_frame(ScreenFrame(bytes([seq]) * 20, 10, 10, seq=seq), label="observe")
        cmd = parse_action_line('type "sensitive draft"')
        store.log_actions(1, cmd.raw, [ActionResult(cmd)])
        assert (
            "sensitive draft" not in store.events_path.read_text() + store.history_path.read_text()
        )
        resumed = worker.task_history(cfg, opts, root)
        assert resumed.last_frame_seq == 2 and "check archive" in resumed.build_startup_digest()
        assert len(resumed.recall_window(last_seconds=60).frames) == 2
        frames = resumed.recall_window(range_kind="seq", range_start=1, range_end=1).frames
        assert [f.seq for f in frames] == [1] and frames[0].jpeg_bytes == bytes([1]) * 20
        assert resumed.recall_window(keyword="archive").total_matched_lines > 0
        for extra in [
            {"url": "https://other.example/v1"},
            {"archive": {**opts["archive"], "apps": ["browser"]}},
            {"archive": {**opts["archive"], "id": str(uuid4())}},
        ]:
            isolated = worker.task_history(cfg, {**opts, **extra}, root)
            assert not isolated.build_startup_digest() and not isolated.recall_window().frames
        assert type(worker.task_history(cfg, {**opts, "metered": True}, root)) is HistoryStore
        resumed.max_image_bytes = 40
        resumed.save_frame(ScreenFrame(b"x" * 20, 10, 10, seq=3), label="observe")
        assert [f.seq for f in resumed.recall_window().frames] == [2, 3]

    model = worker.Model(opts)
    bridge = worker.Bridge()
    bridge.runtime = SimpleNamespace(llm=model, cfg=cfg)
    frame = bridge.frame(
        {
            "jpeg": "eA==",
            "view": "original",
            "width": 1280,
            "height": 800,
            "app": "browser",
            "controls": ["1 AXButton 5,5,10,10"],
        }
    )
    bridge.frame({"jpeg": "eQ==", "view": "later", "width": 640, "height": 480, "app": "editor"})
    with patch.object(worker, "send"):
        bridge.bind(frame, 1)
        assert model.controls == ["1 AXButton 5,5,10,10"] and model.app == "browser"
        assert parse_action_line("click_element 12").args["text"] == "12"

        async def reject(kind, **data):
            assert data["view"] == "original" and data["args"] == {"x": 500, "y": 500}
            return {"ok": True, "replan": True}

        bridge.call = reject
        click = parse_action_line("click 640 400")
        result = await bridge.execute(click, frame)
        assert not result.ok and "No input dispatched" in result.error
        assert not (await bridge.execute(click, frame)).ok
        bridge.bind(frame, 2)
        assert not (await bridge.execute(parse_action_line("click 1280 10"), frame)).ok
    assert worker.to_window({"x1": 640, "y1": 400, "x2": 0, "y2": 0, "dy": 100}, (1280, 800)) == {
        "x1": 500,
        "y1": 500,
        "x2": 0,
        "y2": 0,
        "dy": 100,
    }
    await model.aclose()
    local_opts = {
        "url": "http://127.0.0.1:8000/v1/chat/completions",
        "model": "fast",
        "slow": "slow",
    }
    local = worker.Model(local_opts)
    await local.aclose()
    warmed = []

    def handler(req):
        if req.method == "GET":
            return httpx.Response(
                200,
                json={
                    "data": [
                        {"id": "fast", "max_model_len": 65536},
                        {"id": "slow", "max_model_len": 16384},
                    ]
                },
            )
        data = json.loads(req.content)
        assert data["max_tokens"] == 1 and data["stream"] is False
        warmed.append(data["model"])
        return httpx.Response(200, json={})

    local.client = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    assert await local.detect_max_model_len() == 16384
    await local.prefill_cache([])
    assert warmed == ["fast", "slow"]
    await local.aclose()
    local = worker.Model(local_opts)
    await local.aclose()
    uploaded = []
    deleted = []

    def proxy(req):
        if req.method == "GET":
            assert req.url.path == "/_dedup_health"
            return httpx.Response(200, json={"image_dedup": True})
        if req.method == "DELETE":
            deleted.append(req.url.path)
            return httpx.Response(200)
        assert req.headers["X-SkyDive-Session-Id"] == local.images.session_id
        item = json.loads(req.content)["messages"][0]["content"][0]["image_url"]
        uploaded.append(item)
        if len(uploaded) == 2:
            return httpx.Response(409, json={"missing_keys": [uploaded[0]["cache_key"]]})
        return httpx.Response(200, json={})

    local.client = httpx.AsyncClient(transport=httpx.MockTransport(proxy))
    messages = [
        {
            "role": "user",
            "content": [{"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,eA=="}}],
        }
    ]
    for _ in range(2):
        async with local.request(messages):
            pass
    assert (
        uploaded[0] == uploaded[2] and uploaded[1]["url"] == "cache://" + uploaded[0]["cache_key"]
    )
    await local.aclose()
    assert deleted == ["/_dedup_session/" + local.images.session_id]


async def integration():
    from types import SimpleNamespace as NS
    from unittest.mock import AsyncMock, patch

    from freefall.progress import Progress
    from freefall.provider import BLIP_MAX_WAIT_S, Delta, ProviderError, blip_delay
    from freefall.stream_guard import StreamGuard
    from miniskydive.actions.parser import LineActionParser
    from miniskydive.agent.runtime import _check_effect, _observation_only

    assert _observation_only("# memo: visible result")
    assert not _observation_only("# memo: visible result\nclick 1 2")
    assert not _observation_only("# memo:")
    assert not _observation_only("invalid command")
    from worker import Bridge

    parser = LineActionParser()
    press, click, write = parser.feed('press #3\nclick #3\ntype "hello"\n')
    assert press.verb == click.verb == "click_element" and press.args == click.args == {"text": "3"}
    assert blip_delay(ProviderError(status=401)) is None
    assert blip_delay(ProviderError(status=429, retry_after=300)) == BLIP_MAX_WAIT_S
    guard = StreamGuard()
    assert guard.feed(Delta("press #", 0)) == "press #"
    assert guard.feed(Delta("press #3\n", 0, 1)) == "3\n"
    assert not guard.feed(Delta("press #4\n", 0, 2)) and guard.diverged
    progress = Progress()
    for _ in range(5):
        assert progress.begin(press, "Chrome")
        progress.finish(True)
    assert progress.begin(write, "TextEdit")
    progress.finish(True)
    assert not progress.begin(write, "TextEdit")
    assert "hello" not in repr(progress.confirmed)
    assert progress.begin(write, "Notes")
    bridge = Bridge()
    bridge.app_names = ["Chrome", "TextEdit"]
    bridge.notes = ["correction"]
    bridge.runtime = NS(llm=NS(), cfg=NS(agent=NS(coord_space="pixel")))
    shot = {
        "jpeg": "eA==",
        "width": 100,
        "height": 100,
        "sequence": 1,
        "view": "v1",
        "app": "Chrome",
    }
    first = bridge.frame(
        dict(
            shot,
            elements=[
                {
                    "n": 3,
                    "x": 0,
                    "y": 0,
                    "w": 10,
                    "h": 10,
                    "role": "AXLink",
                    "title": "source.example",
                }
            ],
        )
    )
    with patch("worker.send"):
        bridge.bind(first, 1)
        assert all(
            x in bridge.runtime.llm.turn_context
            for x in ("source.example", "TextEdit", "correction")
        )
        bridge.call = AsyncMock(side_effect=[{}, dict(shot, sequence=2, view="v2", changed=False)])
        assert (await bridge.execute(press, first)).ok
        assert not (await bridge.execute(click, first)).ok
        second = await bridge.fresh(2)
        assert bridge.last_effect and bridge.call.await_count == 2
        decision = NS(task_completed=True)
        assert not _check_effect(decision, bridge.last_effect, []).task_completed
        bridge.bind(second, 2)
        assert "source.example" not in bridge.runtime.llm.turn_context
        assert "No visible" in bridge.runtime.llm.turn_context


async def integration_receipts():
    import tempfile
    from contextlib import asynccontextmanager
    from types import SimpleNamespace as NS
    from unittest.mock import AsyncMock, patch

    import httpx
    from freefall import typed_text
    from freefall.safety.acting import AgentActing, acting
    from miniskydive.actions.parser import parse_action_line as parse
    from worker import Bridge, Model

    with (
        tempfile.TemporaryDirectory() as root,
        patch("freefall.safety.acting.lock_path", return_value=Path(root) / "lock"),
    ):
        with acting():
            try:
                with acting():
                    raise AssertionError("another process could dispatch")
            except AgentActing:
                pass
        with acting():
            pass
    assert parse("drag 2 4 25 33 100 99").args == {"points": [[2, 4], [25, 33], [100, 99]]}
    assert parse("drag 2 4 25 33 100") is None
    assert parse("stroke 2 4 25 33 100") is None
    assert parse('open "python.org"').args == {"text": "https://python.org"}
    assert parse('open "Notes"').verb == "open_app"
    bridge = Bridge()
    bridge.app_names = ["Google Chrome", "TextEdit"]
    bridge.public_search = True
    bridge.runtime = NS(llm=NS(), cfg=NS(agent=NS(coord_space="pixel")))
    shot = {
        "jpeg": "eA==",
        "width": 400,
        "height": 300,
        "app": "Google Chrome",
        "sequence": 1,
        "view": "test",
    }
    with patch("worker.send"):
        frame = bridge.frame(
            dict(
                shot,
                elements=[
                    {
                        "n": 2,
                        "x": 20,
                        "y": 20,
                        "w": 20,
                        "h": 20,
                        "role": "AXButton",
                        "gateLabel": "Delete account",
                    }
                ],
            )
        )
        bridge.bind(frame, 1)
        assert "Delete account" not in bridge.runtime.llm.turn_context
        bridge.first_request = "next tab"
        assert bridge.first_action().args["keys"] == ["control", "tab"]
        bridge.first_request = "scroll down"
        assert bridge.first_action().args["dy"] > 0
        bridge.first_request = "press cmd+q"
        assert bridge.first_action() is None
        bridge.call = AsyncMock(return_value={})
        assert (await bridge.execute(parse("press #2"), frame)).ok
        assert bridge.call.await_args.kwargs["review"]
        bridge.call.return_value = shot
        await bridge.fresh(1)
        assert bridge.last_moved is None and not bridge.progress.confirmed
        bridge.bind(bridge.latest, 2)
        assert not (await bridge.execute(parse("press #2"), bridge.latest)).ok
        assert bridge.call.await_count == 2
        bridge.bind(bridge.latest, 3)
        bridge.call = AsyncMock(side_effect=[{}, dict(shot, changed=True)])
        assert (await bridge.execute(parse('search "local weather"'), bridge.latest)).ok
        assert bridge.call.await_args.kwargs["args"]["text"].endswith("q=local+weather")
        await bridge.fresh(3)
        bridge.bind(bridge.latest, 4)
        bridge.call = AsyncMock(side_effect=[{"app": "TextEdit"}, dict(shot, changed=True)])
        assert (await bridge.execute(parse('open "TextEdit"'), bridge.latest)).ok
        await bridge.fresh(4)
        assert "App switch" in bridge.last_effect and not bridge.last_moved
        bridge.bind(bridge.latest, 5)
        bridge.call = AsyncMock(side_effect=[{"app": "TextEdit"}, dict(shot, app="TextEdit")])
        assert (await bridge.execute(parse('open "TextEdit"'), bridge.latest)).ok
        await bridge.fresh(5)
        assert bridge.last_moved and not bridge.last_effect
        bridge.bind(bridge.latest, 6)
        assert not (await bridge.execute(parse('search "outside browser"'), bridge.latest)).ok
        bridge.call = AsyncMock(return_value={})
        bridge.bind(bridge.latest, 7)
        assert (await bridge.execute(parse("stroke 10 20 110 130 300 230"), bridge.latest)).ok
        assert len(bridge.call.await_args.kwargs["args"]["points"]) > 3
        bridge.bind(bridge.latest, 8)
        assert (await bridge.execute(parse('type "private phrase"'), bridge.latest)).ok
        await bridge.event(NS(type="working.memo", data={"text": "wrote private phrase"}))
        assert "private phrase" not in str(bridge.notes)
        typed_text.forget_all()
        model = Model({"url": "http://localhost:8000/chat", "model": "local"})

        @asynccontextmanager
        async def truncated(_):
            yield httpx.Response(
                200, text='data: {"choices":[{"delta":{"content":"click 1 2"}}]}\n'
            )

        model.request = truncated
        try:
            async for _ in model._stream_once([]):
                pass
            raise AssertionError("truncated final action accepted")
        except httpx.RemoteProtocolError:
            pass
        finally:
            await model.aclose()


if __name__ == "__main__":
    asyncio.run(integration_receipts())
    asyncio.run(integration())
    asyncio.run(upstream())
    asyncio.run(long_run())
    asyncio.run(check())
    print("Engine checks passed")
