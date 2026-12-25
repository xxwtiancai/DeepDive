# Adapted by DeepDive from MiG-NJU/MiniSkydive 5af5911 (Apache-2.0).
"""In-memory history and sampling for one running task."""

from __future__ import annotations

import json
import re
import shlex
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from ..types import ActionResult, ReflectionDecision, ScreenFrame, format_ts

_LINE_TS_RE = re.compile(r"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d+)?)\]")
_SCREENSHOT_RE = re.compile(
    r"\[SCREENSHOT:([^\]]+)\]\s+seq=(\d+)\s+size=(\d+)x(\d+)\s+file=(\S+)"
)
_FULL_DT_RE = re.compile(r"^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?$")
_DATE_ONLY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_TIME_ONLY_RE = re.compile(r"^\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?$")
_REL_DUR_RE = re.compile(
    r"^(\d+(?:\.\d+)?)\s*(s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days)$",
    re.IGNORECASE,
)
_INT_RANGE_RE = re.compile(r"^(\d+)\s*(?:-|\.\.)\s*(\d+)$")


@dataclass
class HistoryRecallResult:
    start_ts_str: str
    end_ts_str: str
    keyword: str = ""
    lines: list[str] = field(default_factory=list)
    frames: list[ScreenFrame] = field(default_factory=list)
    total_matched_lines: int = 0
    total_matched_frames: int = 0
    range_desc: str = ""

    def format_text(self, max_chars: int = 3800) -> str:
        scope = self.range_desc or f"{self.start_ts_str} .. {self.end_ts_str}"
        header = (
            f"Window: {scope}"
            + (f" | filter={self.keyword!r}" if self.keyword else "")
            + f" | matched_lines={self.total_matched_lines} | attached_screenshots={len(self.frames)}/{self.total_matched_frames}"
        )
        if not self.lines:
            return header + "\n(No archived events found in this range.)"
        body_lines: list[str] = []
        used = len(header) + 1
        for ln in self.lines:
            if used + len(ln) + 1 > max_chars:
                body_lines.append("... (truncated; narrow the time/turn range)")
                break
            body_lines.append(ln)
            used += len(ln) + 1
        if self.frames:
            frame_list = ", ".join(
                f"seq={f.seq}@{f.ts_str}({f.width}x{f.height})" for f in self.frames
            )
            body_lines.append(f"[Attached recalled screenshots in chronological order: {frame_list}]")
        return header + "\n" + "\n".join(body_lines)


def _parse_ts_str(raw: str, *, default_date: datetime | None = None) -> datetime | None:
    s = raw.strip().replace("T", " ")
    if not s:
        return None
    for fmt in ("%Y-%m-%d %H:%M:%S.%f", "%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M", "%Y-%m-%d"):
        try:
            return datetime.strptime(s, fmt)
        except ValueError:
            pass
    base = default_date or datetime.now()
    for fmt in ("%H:%M:%S.%f", "%H:%M:%S", "%H:%M"):
        try:
            t = datetime.strptime(s, fmt)
            return base.replace(hour=t.hour, minute=t.minute, second=t.second, microsecond=t.microsecond)
        except ValueError:
            pass
    return None


def _parse_relative_seconds(tok: str) -> float | None:
    m = _REL_DUR_RE.match(tok.strip())
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2).lower()
    if unit.startswith("d"):
        return val * 86400.0
    if unit.startswith("h"):
        return val * 3600.0
    if unit.startswith("m"):
        return val * 60.0
    return val


def _sample_evenly(items: list[ScreenFrame], max_items: int) -> list[ScreenFrame]:
    if max_items <= 0 or len(items) <= max_items:
        return items[: max(0, max_items)]
    if max_items == 1:
        return [items[-1]]
    n = len(items)
    indices = [round(i * (n - 1) / (max_items - 1)) for i in range(max_items)]
    seen: set[int] = set()
    out: list[ScreenFrame] = []
    for idx in indices:
        if idx not in seen:
            seen.add(idx)
            out.append(items[idx])
    return out


def parse_recall_directive(plan: str) -> dict[str, Any] | None:
    """Parse a slow-model `recall_history` / `search_history` directive from `next_action_plan`.

    Supported forms (keeps the slow model's 3-key JSON schema unchanged):
      - Time window:
          `recall_history 08:25:00 08:26:30`
          `recall_history 08:25:00-08:26:30` / `recall_history 08:25 08:27 "arxiv"`
          `recall_history 2026-12-16 08:25:00 2026-12-16 08:26:30`
          `recall_history last 5m` / `recall_history last 120s "PDF"`
      - Turn / entry / frame-seq range:
          `recall_history turns 1-5` / `recall_history turns 2 6`
          `recall_history entries 1..10`
          `recall_history seq 3-8`
      - Keyword-only fallback:
          `recall_history "arxiv"` / `search_history "arxiv"`
    """
    text = (plan or "").strip()
    if not text:
        return None
    first_line = text.splitlines()[0].strip()
    m = re.match(r"^(?:recall_history|search_history)\b(.*)$", first_line, re.IGNORECASE)
    if not m:
        return None
    rest = m.group(1).strip()
    base_res = {
        "start": None,
        "end": None,
        "last_seconds": None,
        "keyword": "",
        "range_kind": None,
        "range_start": None,
        "range_end": None,
    }
    if not rest:
        return {**base_res, "last_seconds": 300.0}

    try:
        tokens = shlex.split(rest)
    except ValueError:
        tokens = rest.split()
    if not tokens:
        return {**base_res, "last_seconds": 300.0}

    # Form 0: `turns|entries|steps|seq <A>-<B>` or `<A> <B>`
    if tokens[0].lower() in ("turn", "turns", "entry", "entries", "step", "steps", "seq", "frames") and len(tokens) >= 2:
        rk = "seq" if tokens[0].lower() in ("seq", "frames") else "entries"
        m_rng = _INT_RANGE_RE.match(tokens[1])
        if m_rng:
            a, b = int(m_rng.group(1)), int(m_rng.group(2))
            kw = " ".join(tokens[2:]).strip()
            return {**base_res, "range_kind": rk, "range_start": min(a, b), "range_end": max(a, b), "keyword": kw}
        if tokens[1].isdigit():
            a = int(tokens[1])
            idx_next = 2
            if idx_next < len(tokens) and tokens[idx_next].lower() in ("to", "~", "-", ".."):
                idx_next += 1
            if idx_next < len(tokens) and tokens[idx_next].isdigit():
                b = int(tokens[idx_next])
                kw = " ".join(tokens[idx_next + 1 :]).strip()
                return {**base_res, "range_kind": rk, "range_start": min(a, b), "range_end": max(a, b), "keyword": kw}
            kw = " ".join(tokens[2:]).strip()
            return {**base_res, "range_kind": rk, "range_start": a, "range_end": a, "keyword": kw}

    # Expand compact `HH:MM:SS-HH:MM:SS` or `HH:MM..HH:MM`
    expanded: list[str] = []
    for tok in tokens:
        if ".." in tok and not tok.startswith(".."):
            parts = [p for p in tok.split("..", 1) if p]
            if len(parts) == 2 and _TIME_ONLY_RE.match(parts[0]) and _TIME_ONLY_RE.match(parts[1]):
                expanded.extend(parts)
                continue
        if "-" in tok and not re.match(r"^\d{4}-\d{2}-\d{2}", tok):
            parts = [p for p in tok.split("-", 1) if p]
            if len(parts) == 2 and _TIME_ONLY_RE.match(parts[0]) and _TIME_ONLY_RE.match(parts[1]):
                expanded.extend(parts)
                continue
        expanded.append(tok)

    # Filter connector words like "to" / "~" between two timestamps
    cleaned: list[str] = []
    i = 0
    while i < len(expanded):
        tok = expanded[i]
        if (
            re.match(r"^\d{4}-\d{2}-\d{2}$", tok)
            and i + 1 < len(expanded)
            and _TIME_ONLY_RE.match(expanded[i + 1])
        ):
            cleaned.append(f"{tok} {expanded[i + 1]}")
            i += 2
            continue
        if tok.lower() in ("to", "~", "->", "—", "–") and cleaned:
            i += 1
            continue
        cleaned.append(tok)
        i += 1

    # Form 1: `last <duration> [keyword...]`
    if cleaned and cleaned[0].lower() == "last" and len(cleaned) >= 2:
        secs = _parse_relative_seconds(cleaned[1])
        if secs is not None:
            kw = " ".join(cleaned[2:]).strip()
            return {**base_res, "last_seconds": secs, "keyword": kw}
        if len(cleaned) >= 3:
            secs = _parse_relative_seconds(cleaned[1] + cleaned[2])
            if secs is not None:
                kw = " ".join(cleaned[3:]).strip()
                return {**base_res, "last_seconds": secs, "keyword": kw}

    # Expand friendly day shortcuts (`yesterday` / `昨天`, `today` / `今天`) into date strings
    if cleaned and cleaned[0].lower() in ("yesterday", "昨天", "today", "今天"):
        day_dt = datetime.now() - (timedelta(days=1) if cleaned[0].lower() in ("yesterday", "昨天") else timedelta(days=0))
        day_s = day_dt.strftime("%Y-%m-%d")
        kw = " ".join(cleaned[1:]).strip()
        return {**base_res, "start": f"{day_s} 00:00:00", "end": f"{day_s} 23:59:59", "keyword": kw}

    # Form 2: `<start_ts> [<end_ts>] [keyword...]`
    is_ts = lambda s: bool(_FULL_DT_RE.match(s) or _DATE_ONLY_RE.match(s) or _TIME_ONLY_RE.match(s))
    if cleaned and is_ts(cleaned[0]):
        start = cleaned[0]
        if len(cleaned) >= 2 and is_ts(cleaned[1]):
            end = cleaned[1]
            kw = " ".join(cleaned[2:]).strip()
        else:
            end = start if _DATE_ONLY_RE.match(start) else None
            kw = " ".join(cleaned[1:]).strip()
        return {**base_res, "start": start, "end": end, "keyword": kw}

    # Form 3: relative duration without `last` (e.g. `recall_history 5m`)
    if cleaned:
        secs = _parse_relative_seconds(cleaned[0])
        if secs is not None:
            kw = " ".join(cleaned[1:]).strip()
            return {**base_res, "last_seconds": secs, "keyword": kw}

    # Form 4: keyword-only fallback
    return {**base_res, "keyword": " ".join(cleaned).strip()}


class HistoryStore:
    """Bounded replacement for MiniSkydive's filesystem archive."""

    history_path = "current-task"
    session_id = "private"

    def __init__(self):
        from collections import deque
        self.frames = deque(maxlen=40)
        self.events = deque(maxlen=500)

    def save_frame(self, frame, *, label):
        self.frames.append(frame)
        return frame

    def _add(self, line):
        seq = self.frames[-1].seq if self.frames else 0
        self.events.append((time.time(), seq, line[:500]))

    def log_user_input(self, text, **_):
        self._add(text)

    def log_actions(self, step, raw, results, **_):
        self._add(f"{step}: " + " | ".join(
            f"{r.command.verb}: {r.ok}" if r.command.verb == "type" else f"{r.command.raw}: {r.ok}"
            for r in results))

    def log_reflection(self, step, decision, **_):
        self._add(f"review {step}: {decision.next_action_plan}")

    def log_recall(self, result):
        self._add(f"recall {result.range_desc}")

    def log_eviction(self, dropped, kept, tokens):
        self._add(f"evicted {dropped}; retained {kept} turns")

    def time_bounds(self):
        if self.events:
            return (format_ts(self.events[0][0]), format_ts(self.events[-1][0]))

    def session_index(self):
        return f"{len(self.events)} events, {len(self.frames)} recent frames, bounds {self.time_bounds()}"

    def recall_window(self, start=None, end=None, *, last_seconds=None, keyword="",
                      range_kind=None, range_start=None, range_end=None, max_lines=80, max_images=4):
        now = datetime.now()
        lo = (_parse_ts_str(start) if start else None) or datetime.fromtimestamp(0)
        hi = (_parse_ts_str(end) if end else None) or now
        if last_seconds is not None:
            lo = now - timedelta(seconds=last_seconds)
        rows = list(self.events)
        frames = list(self.frames)
        if range_kind:
            if range_kind.startswith("seq"):
                rows = [r for r in rows if range_start <= r[1] <= range_end]
                frames = [f for f in frames if range_start <= f.seq <= range_end]
            else:
                rows = rows[max(0, range_start-1):range_end]
                frames = [f for f in frames if any(f.seq == r[1] for r in rows)]
        rows = [r for r in rows if lo.timestamp() <= r[0] <= hi.timestamp()
                and (keyword or "").casefold() in r[2].casefold()]
        frames = [f for f in frames if lo.timestamp() <= f.ts <= hi.timestamp()
                  and (not keyword or any(r[1] == f.seq for r in rows))]
        return HistoryRecallResult(format_ts(lo.timestamp()), format_ts(hi.timestamp()), keyword or "",
            [f"{format_ts(t)} #{seq} {line}" for t,seq,line in rows[-max_lines:]],
            _sample_evenly(frames,max_images),len(rows),len(frames),range_kind or "current task")
