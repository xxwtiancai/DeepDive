"""Run an unmodified Skydive-Arena single round via a screenshot-only runtime port."""

import argparse
import asyncio
import base64
import getpass
import hashlib
import importlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from dataclasses import replace
from pathlib import Path

from playwright.async_api import TimeoutError as BrowserTimeout
from playwright.async_api import async_playwright

ROOT = Path(__file__).resolve().parents[1]
MINI = ROOT.parent / "MiniSkydive"
PIN = "5af59114a045eaf00a5e9eb833d0c68c8e67af04"
sys.path[:0] = [str(ROOT / "engine"), str(MINI / "src")]
import worker

WIDTH, HEIGHT = 1280, 800


def record(*args):
    print(*args, file=sys.stderr, flush=True)


class Screen:
    """Only pixel frames go in, only ordinary mouse and keyboard events go out."""

    def __init__(self, page, types, normalized, out):
        self.page = page
        self.types = types
        self.normalized = normalized
        self.out = out
        self.start = time.monotonic()
        self.actions = []
        self.closed = False

    async def fresh(self, seq):
        raw = await self.page.screenshot(type="jpeg", quality=78)
        self.latest = self.types.ScreenFrame(raw, WIDTH, HEIGHT, seq=seq)
        (self.out / f"{seq:04}.jpg").write_bytes(raw)
        return self.latest

    async def stream(self, agent):
        # Like the desktop clients, keep a fresh local frame during wait and inference.
        from skydive_agent.agent.runtime import SkyDiveRuntime

        prev = self.latest.jpeg_bytes
        while True:
            await asyncio.sleep(0.16)
            raw = await self.page.screenshot(type="jpeg", quality=78)
            self.latest = self.types.ScreenFrame(raw, WIDTH, HEIGHT)
            ratio = SkyDiveRuntime._visual_diff_ratio(prev, raw)
            if ratio >= 0.008:
                if hasattr(self, "adapter"):
                    self.latest = self.adapter.observe(self.latest)
                agent.push_live_stream_update(frame=self.latest, change_ratio=ratio)
                prev = raw

    def current(self, seq):
        return replace(self.latest, seq=seq)

    def bind(self, frame, step):
        self.bound = frame

    def point(self, x, y):
        if self.normalized:
            x, y = x * (WIDTH - 1) / 1000, y * (HEIGHT - 1) / 1000
        if not (0 <= x < WIDTH and 0 <= y < HEIGHT):
            raise ValueError("outside viewport")
        return x, y

    async def execute(self, cmd, frame):
        v, a = cmd.verb, cmd.args
        if self.closed:
            raise asyncio.CancelledError
        rec = {"seconds": round(time.monotonic() - self.start, 2), "verb": v}
        self.actions.append(rec)
        record(rec, v, a if v not in ("say", "done") else "")
        mouse = self.page.mouse
        try:
            if v in ("click", "double_click", "move"):
                xy = self.point(a["x"], a["y"])
                rec["xy"] = xy
                await {"click": mouse.click, "double_click": mouse.dblclick, "move": mouse.move}[v](
                    *xy
                )
            elif v in ("mouse_down", "mouse_up"):
                xy = self.point(a["x"], a["y"])
                rec["xy"] = xy
                await mouse.move(*xy)
                await asyncio.sleep(0.01)
                await (mouse.down() if v == "mouse_down" else mouse.up())
            elif v == "click_text":
                lookup = ROOT / "runs/arena/read-label"
                if not lookup.is_file():
                    raise ValueError("OCR unavailable")
                raw = frame.jpeg_bytes
                p = await asyncio.create_subprocess_exec(
                    str(lookup), a["text"], stdin=-1, stdout=-1
                )
                data, _ = await p.communicate(raw)
                if p.returncode:
                    raise ValueError("no unique match")
                x, y = json.loads(data)
                rec["xy"] = [x, y]
                if not self.closed:
                    await mouse.click(x, y)
            elif v in ("drag", "stroke"):
                pts = a["points"] if "points" in a else [(a["x1"], a["y1"]), (a["x2"], a["y2"])]
                coords = [self.point(x, y) for x, y in pts]
                # Match MiniSkydive's Quartz interpolation. The DeepDive bridge
                # already sends interpolated samples for a physical stroke.
                if v == "stroke":
                    from skydive_agent.actions.executor import _catmull_rom_smooth

                    coords = _catmull_rom_smooth(coords)
                rec["points"] = len(coords)
                await mouse.move(*coords[0])
                await asyncio.sleep(0.015 if "points" in a else 0.02)
                await mouse.down()
                try:
                    if "points" in a:
                        await asyncio.sleep(0.01)
                        for xy in coords[1:]:
                            await mouse.move(*xy)
                            await asyncio.sleep(0.004)
                    else:
                        (x, y), (tx, ty) = coords
                        for i in range(1, 13):
                            await mouse.move(x + (tx - x) * i / 12, y + (ty - y) * i / 12)
                            await asyncio.sleep(0.012)
                finally:
                    await mouse.up()
            elif v == "scroll":
                await mouse.move(*self.point(a["x"], a["y"]))
                await mouse.wheel(a["dx"], a["dy"])
            elif v == "wait":
                await asyncio.sleep(a["ms"] / 1000)
            elif (
                v == "press"
                and len(a["keys"]) == 1
                and re.fullmatch(r"[a-z0-9]|space|enter|return|left|right|down|up", a["keys"][0])
            ):
                k = a["keys"][0]
                await self.page.keyboard.press(
                    {"space": "Space", "return": "Enter", "enter": "Enter"}.get(
                        k, k if len(k) == 1 else "Arrow" + k.title()
                    )
                )
            elif v not in (
                "say",
                "noop",
                "done",
                "escalate",
                "clear",
                "label",
                "marker",
                "caption",
            ):
                raise ValueError("not available on isolated viewport")
        except ValueError as e:
            rec["rejected"] = str(e)
            return self.types.ActionResult(cmd, ok=False, error=str(e))
        return self.types.ActionResult(cmd)


class ArenaBridge(worker.Bridge):
    def __init__(self, port):
        super().__init__()
        self.port = port
        port.adapter = self
        port.normalized = True
        self.serial = 0
        self.app_names = ["Google Chrome"]
        self.budget = 26
        self.observe(port.latest)

    def packet(self, frame):
        self.serial += 1
        return {
            "view": str(self.serial),
            "sequence": self.serial,
            "app": "Google Chrome",
            "jpeg": base64.b64encode(frame.jpeg_bytes).decode(),
            "width": WIDTH,
            "height": HEIGHT,
        }

    def observe(self, frame):
        return self.frame(self.packet(frame))

    def bind(self, frame, step):
        self.source = frame
        super().bind(frame, step)

    async def call(self, kind, **data):
        if kind == "capture":
            frame = await self.port.fresh(self.serial + 1)
            row = self.packet(frame)
            if getattr(self, "effect", False):
                # Match the native 96x64 grayscale post-action observation.
                import io

                from PIL import Image

                def thumb(f):
                    return (
                        Image.open(io.BytesIO(f.jpeg_bytes)).convert("L").resize((96, 64)).tobytes()
                    )

                before = thumb(self.source)
                end = time.monotonic() + 1.5
                while True:
                    moved = sum(abs(a - b) > 12 for a, b in zip(before, thumb(frame))) >= 10
                    if moved or time.monotonic() >= end:
                        break
                    await asyncio.sleep(0.145)
                    frame = await self.port.fresh(self.serial + 1)
                row = self.packet(frame)
                row["changed"] = moved
                self.effect = False
            return row
        cmd = self.port.types.ActionCommand(verb=data["verb"], args=data["args"], raw="")
        result = await self.port.execute(cmd, self.source)
        self.effect = result.ok and cmd.verb in (
            "click",
            "double_click",
            "click_text",
            "scroll",
            "drag",
            "press",
        )
        return {} if result.ok else {"replan": True, "reason": result.error}


async def setup(browser, game, level):
    page = await browser.new_page(viewport={"width": WIDTH, "height": HEIGHT}, locale="zh-CN")
    page.set_default_timeout(5000)
    await page.goto((MINI / "skydive-arena/index.html").as_uri() + "?lang=zh#" + game)
    for css in [
        "#choose",
        "#role [data-value=agent]",
        "#mode [data-value=single]",
        f"#level [data-value='{level}']",
        "#seedMode [data-value=official]",
        "#save",
        "#agentGuide",
    ]:
        await page.locator(css).click()
    goal = await page.locator("#prompt").input_value()
    await page.locator("#close").click()
    await page.locator("#start").wait_for()
    return page, goal


async def run(args, out):
    mini = args.agent == "mini"
    name = "skydive_agent" if mini else "miniskydive"
    rt = importlib.import_module(name + ".agent.runtime")
    types = importlib.import_module(name + ".types")
    cfg = rt.AppConfig()
    cfg.agent.device_target = "macos"
    cfg.agent.max_steps_per_task = 26
    cfg.agent.dry_run = False
    cfg.agent.auto_capture_screen = False
    cfg.context.restore_recent_memory = False
    cfg.context.persistent_desktop_memory = False
    cfg.context.prefill_on_rollover = False
    if mini:
        cfg.vad.backend = "energy"
        cfg.agent.allow_slow_bash = False
    else:
        worker.configure(
            cfg,
            {
                "budget": 26,
                "model": "deepseek-flash",
                "url": "https://api.deepseek.com/chat/completions",
                "metered": True,
            },
        )
    # Match action coordinates, context and stop limits. No task script or DOM hint.
    cfg.agent.coord_space = "pixel"
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(channel="chrome", headless=True, chromium_sandbox=True)
        page, goal = await setup(browser, args.game, args.level)
        record(goal)
        port = Screen(page, types, cfg.agent.coord_space == "normalized", out)
        await port.fresh(0)
        with tempfile.TemporaryDirectory() as td:
            key = (
                ""
                if args.setup_only
                else (
                    sys.stdin.readline().strip()
                    if args.stdin
                    else getpass.getpass("DeepSeek API key: ")
                )
            )
            if not key and not args.setup_only:
                raise ValueError("No credential")
            model = worker.Model(
                {
                    "token": key,
                    "url": "https://api.deepseek.com/chat/completions",
                    "model": "deepseek-flash",
                    "metered": True,
                }
            )
            history = rt.HistoryStore(td) if mini else rt.HistoryStore()
            adapter = port if mini else ArenaBridge(port)
            agent = rt.SkyDiveRuntime(
                cfg,
                llm=model,
                history=history,
                executor=adapter,
                frame_provider=adapter.current,
                fresh_frame_provider=adapter.fresh,
            )
            if not mini:
                adapter.runtime = agent
                agent.on_event(adapter.event)
            record("ready", cfg.agent.coord_space)
            if args.setup_only:
                await agent.aclose()
                await model.aclose()
                return

            async def events(ev):
                if ev.type == "action.emit" and ev.data.get("verb") == "wait":
                    record("waiting", round(time.monotonic() - port.start, 2), ev.data.get("args"))

            agent.on_event(events)
            stream = asyncio.create_task(port.stream(agent))
            job = asyncio.create_task(agent.submit_text(goal))
            # The harness observes only the export button to stop a finished trial.
            end = asyncio.create_task(
                page.locator("#download").wait_for(state="visible", timeout=90000)
            )
            done, _ = await asyncio.wait([end, job], return_when=asyncio.FIRST_COMPLETED)
            status = "arena"
            if job in done:
                result = job.result()
                status = result["status"]
                record("agent ended", status, str(result.get("error", ""))[:150])
            try:
                try:
                    await end
                except BrowserTimeout:
                    status = "no_export"
                    raise
                port.closed = True
                if not job.done():
                    try:
                        await asyncio.wait_for(asyncio.shield(job), 5)
                    except (TimeoutError, asyncio.CancelledError):
                        pass
                async with page.expect_download() as dl:
                    await page.locator("#download").click()
                path = out / "official.json"
                await (await dl.value).save_as(path)
                raw = json.loads(path.read_text())
                assert (
                    raw["level"] == args.level
                    and raw["role"] == "agent"
                    and raw["id"] == args.game
                    and raw["mode"] == "single"
                    and raw["seed"] == "live-01"
                )
                record("official", raw["score"], raw["pass"], raw["voided"], raw["metrics"])
            finally:
                port.closed = True
                stream.cancel()
                await asyncio.gather(stream, return_exceptions=True)
                job.cancel()
                await asyncio.gather(job, return_exceptions=True)
                await agent.aclose()
                await model.aclose()
                info = {
                    "engine": args.agent,
                    "arena": PIN,
                    "game": args.game,
                    "level": args.level,
                    "size": [WIDTH, HEIGHT],
                    "model": model.fast,
                    "goal_sha256": hashlib.sha256(goal.encode()).hexdigest(),
                    "actions": port.actions,
                    "requests": model.calls,
                    "receipts": model.responses,
                    "microCNY": model.spend,
                    "status": status,
                }
                (out / "trace.json").write_text(json.dumps(info, ensure_ascii=False, indent=2))
                record("usage", model.calls, model.responses, model.spend, model.problem)
        await browser.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("agent", choices=["mini", "deep"])
    parser.add_argument("game", choices=["courier", "penguin", "robot"])
    parser.add_argument("--level", type=int, choices=range(1, 6), default=1)
    parser.add_argument("name", type=lambda s: re.fullmatch("[a-z0-9-]+", s)[0])
    parser.add_argument("--setup-only", action="store_true")
    parser.add_argument("--stdin", action="store_true")
    args = parser.parse_args()

    def git(*a):
        return subprocess.check_output(["git", "-C", str(MINI), *a], text=True).strip()

    if git("rev-parse", "HEAD") != PIN or git(
        "status", "--porcelain", "--", "skydive-arena", "src"
    ):
        raise RuntimeError("Use a clean pinned upstream checkout")
    os.umask(0o077)
    if not (ROOT / "runs/arena/read-label").exists():
        raise RuntimeError("Compile research/ReadLabel.swift to runs/arena/read-label first")
    dest = ROOT / "runs/arena" / args.name
    dest.mkdir(parents=True)
    asyncio.run(run(args, dest))
