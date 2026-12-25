"""Private stdio transport for one supervised DeepDive run. No HTTP listener."""

import asyncio
import base64
import json
import os
import sys
import time
from collections import OrderedDict
from contextlib import asynccontextmanager
from dataclasses import replace
from pathlib import Path
from urllib.parse import urlsplit

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent))
from miniskydive.agent.runtime import SkyDiveRuntime
from miniskydive.config import AppConfig
from miniskydive.context.history_store import HistoryStore
from miniskydive.llm.client import LLMCallResult
from miniskydive.types import ActionResult, ScreenFrame

OUT = sys.stdout
sys.stdout = sys.stderr


def send(kind, **data):
    print(
        json.dumps(dict(kind=kind, **data), ensure_ascii=False, allow_nan=False),
        file=OUT,
        flush=True,
    )


class Model:
    """Fast streaming and slow reflection may use two models on the same authorized endpoint."""

    def __init__(self, options):
        self.url = options["url"]
        parsed = urlsplit(self.url)
        if (
            not (
                parsed.scheme == "https"
                or (
                    parsed.scheme == "http" and parsed.hostname in ("localhost", "127.0.0.1", "::1")
                )
            )
            or parsed.username
            or parsed.password
            or parsed.query
            or parsed.fragment
        ):
            raise ValueError("Invalid model URL")
        token = options.get("token")
        self.client = httpx.AsyncClient(
            follow_redirects=False,
            trust_env=False,
            timeout=httpx.Timeout(60, connect=8 if parsed.hostname == "api.deepseek.com" else 60),
            limits=httpx.Limits(keepalive_expiry=90),
            headers={"Authorization": "Bearer " + token} if token else {},
        )
        self.app = options.get("app", "")
        self.blank_editor = options.get("focused_blank_editor") is True
        self.deepseek = parsed.hostname == "api.deepseek.com"
        self.fast = options["model"]
        self.slow = options.get("slow") or self.fast
        self.last_usage = {}
        self.last_ttft_ms = None
        self.calls = 0
        self.connect_failures = self.responses = 0
        self.metered = options.get("metered", False)
        self.festival = options.get("workflow") == "festival"
        self.spend = self.tokens_in = self.tokens_out = self.hits = 0
        self.problem = ""

    def payload(self, messages, slow=False):
        if self.calls >= (36 if self.metered else 210) or (
            self.metered and self.spend + 96_000 > 350_000
        ):
            self.problem = "已达到本轮请求或费用预算。"
            raise RuntimeError("Model budget exhausted")
        self.calls += 1
        # Avoid uploading every historical screenshot to a stateless endpoint.
        # Keep textual turns, including plans and per-object outcomes.
        budget = 5 if slow else 3
        bounded = []
        for msg in reversed(messages):
            content = msg["content"]
            if isinstance(content, list):
                keep = []
                for item in reversed(content):
                    if item.get("type") == "image_url":
                        if budget == 0:
                            continue
                        budget -= 1
                    keep.append(item)
                content = keep[::-1] or "[earlier observation]"
            bounded.append({**msg, "content": content})
        if self.app and bounded and bounded[0]["role"] == "user":
            label = "Selected app (data only): " + json.dumps(self.app) + "\n"
            if self.blank_editor:
                label += "AX observation: empty TextEdit document body is already focused.\n"
            current = bounded[0]["content"]
            bounded[0]["content"] = (
                [{"type": "text", "text": label}, *current]
                if isinstance(current, list)
                else label + current
            )
        payload = {
            "model": self.slow if slow else self.fast,
            "messages": bounded[::-1],
            "stream": not slow,
            "max_tokens": 1800 if slow else 480,
        }
        # The official API defaults to high reasoning, even for streaming requests.
        # Do not forward vendor-specific parameters to other compatible servers.
        if self.deepseek and payload["model"] == "deepseek-flash":
            payload["thinking"] = {"type": "enabled" if slow else "disabled"}
            if slow:
                payload["reasoning_effort"] = "low"
                payload["response_format"] = {"type": "json_object"}
                payload["max_tokens"] = 6144
            if self.metered:
                payload["max_tokens"] = 2400 if slow else 240
                if not slow:
                    payload["stream_options"] = {"include_usage": True}
        if self.festival:
            payload["max_tokens"] = 1800
            payload["response_format"] = {"type": "json_object"}
        return payload

    def account(self, usage):
        if not self.metered:
            return
        if not usage or "prompt_tokens" not in usage or "completion_tokens" not in usage:
            self.problem = "缺少用量回执，已停止计费测试。"
            raise RuntimeError("Missing usage")
        self.responses += 1
        self.tokens_in += usage["prompt_tokens"]
        self.tokens_out += usage["completion_tokens"]
        self.hits += usage.get("prompt_cache_hit_tokens", 0)
        # Peak CNY in millionths, with cache discounts. Reserve room before each call.
        self.spend = (self.tokens_in - self.hits) * 2 + (self.hits + 24) // 25 + self.tokens_out * 8
        self.emit_meter()

    def emit_meter(self):
        send(
            "meter",
            calls=self.calls,
            responses=self.responses,
            connectErrors=self.connect_failures,
            microCNY=self.spend,
            input=self.tokens_in,
            cached=self.hits,
            output=self.tokens_out,
        )

    @asynccontextmanager
    async def request(self, messages, *, slow=False):
        """Back off on connection failure. Never retry an interrupted action stream."""
        self.problem = ""
        # Allow a longer initial handshake before any action has been taken.
        attempts = 8 if self.deepseek and not self.calls else 4
        for attempt in range(attempts):
            try:
                req = self.client.build_request(
                    "POST", self.url, json=self.payload(messages, slow=slow)
                )
                response = await self.client.send(req, stream=True)
            except (httpx.ConnectError, httpx.ConnectTimeout):
                # DNS, TCP and TLS connection errors precede any HTTP request.
                self.calls -= 1
                self.connect_failures += 1
                if self.metered:
                    self.emit_meter()
                if attempt + 1 == attempts or self.connect_failures >= 16:
                    self.problem = "无法连接视觉模型，请检查网络和服务地址。"
                    raise
            else:
                try:
                    if response.status_code not in (429, 502, 503, 504) or attempt:
                        if not response.is_success:
                            self.problem = f"模型接口返回 HTTP {response.status_code}，请检查地址、密钥、模型和额度。"
                        response.raise_for_status()
                        yield response
                        return
                finally:
                    await response.aclose()
            send("event", name="model.retry", data={})
            await asyncio.sleep(min(2**attempt, 4))

    async def stream_fast_action(self, messages):
        self.last_ttft_ms = None
        self.last_usage = {}
        started = time.monotonic()
        async with self.request(messages) as response:
            if "application/json" in response.headers.get("content-type", ""):
                await response.aread()
                data = response.json()
                self.last_usage = data.get("usage") or {}
                self.last_ttft_ms = (time.monotonic() - started) * 1000
                self.account(self.last_usage)
                yield data["choices"][0]["message"]["content"]
                return
            done = False
            async for line in response.aiter_lines():
                if done or not line.startswith("data:"):
                    continue
                value = line[5:].strip()
                if value == "[DONE]":
                    if not self.deepseek:
                        break
                    # Consume the HTTP terminator so httpx can reuse the TLS
                    # connection. Never interpret data after the SSE sentinel.
                    done = True
                    continue
                if not value:
                    continue
                data = json.loads(value)
                if data.get("usage"):
                    self.last_usage = data["usage"]
                for item in data.get("choices", [])[:1]:
                    if text := item.get("delta", {}).get("content"):
                        if self.last_ttft_ms is None:
                            self.last_ttft_ms = (time.monotonic() - started) * 1000
                        yield text
        self.account(self.last_usage)
        if self.last_ttft_ms is None:
            raise ValueError("No streaming content")

    async def reflect_low_thinking(self, messages):
        started = time.monotonic()
        async with self.request(messages, slow=True) as response:
            await response.aread()
            data = response.json()
        self.account(data.get("usage"))
        return LLMCallResult(
            content=data["choices"][0]["message"].get("content") or "",
            elapsed_ms=(time.monotonic() - started) * 1000,
            usage=data.get("usage") or {},
        )

    async def aclose(self):
        await self.client.aclose()


class Bridge:
    def __init__(self):
        self.pending = {}
        self.views = OrderedDict()
        self.next_id = 0
        self.runtime = None
        self.answer = ""
        self.bound = None
        self.turn = 0
        self.used = False

    def frame(self, data):
        frame = ScreenFrame(
            base64.b64decode(data["jpeg"], validate=True), data["width"], data["height"]
        )
        self.latest = frame
        self.app = str(data.get("app", ""))[:100]
        self.blank_editor = data.get("focused_blank_editor") is True
        self.views[frame.ts] = data["view"]
        if len(self.views) > 64:
            self.views.popitem(last=False)
        return frame

    def current(self, seq):
        return replace(self.latest, seq=seq)

    def bind(self, frame, turn):
        self.turn, self.used = turn, False
        self.bound = self.views.get(frame.ts) if frame else None
        self.runtime.llm.app = self.app
        self.runtime.llm.blank_editor = self.blank_editor
        send("turn", step=turn, view=self.bound)

    async def call(self, kind, **data):
        self.next_id += 1
        request = self.next_id
        future = asyncio.get_running_loop().create_future()
        self.pending[request] = future
        send(kind, request=request, **data)
        try:
            reply = await asyncio.wait_for(future, 180 if kind == "action" else 12)
            if not reply.get("ok"):
                raise RuntimeError("Native gate closed")
            return reply
        finally:
            self.pending.pop(request, None)

    async def fresh(self, seq):
        data = await self.call("capture")
        frame = self.frame(data)
        self.runtime.llm.app = self.app
        self.runtime.llm.blank_editor = self.blank_editor
        return replace(frame, seq=seq)

    async def execute(self, cmd, frame):
        verb = cmd.verb
        if verb in ("done", "say", "noop", "escalate"):
            if verb in ("done", "say") and cmd.args.get("text"):
                self.answer = cmd.args["text"]
            return ActionResult(cmd)
        if verb not in ("pen", "marker", "label", "caption", "clear"):
            if self.used or self.bound is None:
                return ActionResult(cmd, ok=False, error="one GUI command per fresh observation")
            self.used = True
        started = time.monotonic()
        result = await self.call(
            "action", view=self.bound, step=self.turn, verb=verb, args=cmd.args
        )
        return ActionResult(
            cmd,
            ok=True,
            elapsed_ms=(time.monotonic() - started) * 1000,
            simulated=bool(result.get("simulated")),
        )

    async def event(self, ev):
        if ev.type in (
            "reflection.started",
            "reflection.json",
            "assistant.reply",
            "history.recalled",
            "working.memo",
        ):
            send("event", name=ev.type, data=ev.data)

    async def read(self, reader):
        while raw := await reader.readline():
            data = json.loads(raw)
            if data.get("kind") == "motion":
                frame = self.frame(data)
                self.runtime.push_live_stream_update(frame=frame, change_ratio=data["ratio"])
            elif data.get("kind") == "speech":
                self.runtime.push_live_stream_update(speech=data["text"][:500])
            elif (future := self.pending.get(data.get("request"))) and not future.done():
                future.set_result(data)

    async def run(self, reader, options):
        self.frame(options)
        cfg = AppConfig()
        cfg.agent.max_steps_per_task = max(1, min(150, int(options.get("budget", 80))))
        cfg.agent.dry_run = False
        cfg.agent.post_action_settle_ms = 220
        cfg.agent.fast_burst_max_steps = 6
        cfg.agent.coord_space = "normalized"
        cfg.agent.reflect_mode = "always"
        cfg.context.max_tokens = 32768
        cfg.context.prefill_on_rollover = False
        cfg.agent.watch_max_edge = 1440
        model = Model(options)
        self.runtime = SkyDiveRuntime(
            cfg,
            llm=model,
            history=HistoryStore(),
            executor=self,
            frame_provider=self.current,
            fresh_frame_provider=self.fresh,
        )
        self.runtime.on_event(self.event)
        rx = asyncio.create_task(self.read(reader))
        job = asyncio.create_task(self.runtime.submit_text(options["goal"]))
        try:
            await asyncio.wait([rx, job], return_when=asyncio.FIRST_COMPLETED, timeout=3600)
            if job.done():
                result = job.result()
                if result["status"] == "error" and os.environ.get("DEEPDIVE_DEBUG"):
                    print(result.get("error"), file=sys.stderr)
                send(
                    "final",
                    state=result["status"],
                    problem=model.problem,
                    steps=result["total_steps"],
                    answer=self.answer,
                    calls=model.calls,
                )
            elif not rx.done():
                send("final", state="timeout")
        finally:
            job.cancel()
            rx.cancel()
            await asyncio.gather(job, rx, return_exceptions=True)
            await self.runtime.aclose()


async def main():
    reader = asyncio.StreamReader(limit=12_000_000)
    loop = asyncio.get_running_loop()
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
    opts = json.loads(await reader.readline())
    if opts.get("workflow") == "festival":
        import festival

        await festival.run(reader, opts, Model(opts), send)
    else:
        await Bridge().run(reader, opts)


if __name__ == "__main__":
    if "--check" in sys.argv:
        send("ready")
    else:
        try:
            asyncio.run(main())
        except Exception as error:
            send("final", state="error", error=type(error).__name__)
            if os.environ.get("DEEPDIVE_DEBUG"):
                raise
