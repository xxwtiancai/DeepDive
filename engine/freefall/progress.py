# Adapted from Freefall 75d63e7. MIT, see third_party/Freefall/LICENSE.
from __future__ import annotations
from dataclasses import dataclass
from types import SimpleNamespace
from .context import plain_note

REFUSED_TURNS_LIMIT = 3
REFUSED_STUCK = "every line was refused"
RETURN_KEYS = frozenset({"return", "enter"})
LINE_BREAKS = frozenset("\n\r\x03\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029")


def has_line_break(text: str) -> bool:
    return any(ch in LINE_BREAKS for ch in text)


@dataclass
class RunResult:
    status: str = ""
    error: str = ""
    stuck_reason: str = ""


class Progress:
    """Freefall's turn checks with one GUI command per MiniSkydive observation."""

    def __init__(self):
        self._prev_actions = []
        self._prev_done = False
        self._repeat_streak = self._refused_streak = 0
        self.feedback = []
        self.confirmed = []
        self._turn_no = 0
        self._done_summary = None
        self.ring = SimpleNamespace(changes=0)
        self.cfg = SimpleNamespace(guide=False)
        self._reset()

    def _reset(self):
        self._turn_actions = []
        self._turn_typed = self._turn_submits = self._refused_turn = False
        self._repeat_blocked = []

    def begin(self, command, app):
        self._reset()
        self._turn_no += 1
        # Compare exact commands in the same app. Never repeat a text write
        # simply because a field changed. Keep its payload out of feedback.
        import hashlib

        key = command.raw
        if command.verb == "type":
            key = "type " + hashlib.sha256(command.args.get("text", "").encode()).hexdigest()[:12]
        cmd = SimpleNamespace(
            verb=command.verb, args=command.args, as_written=plain_note(app) + " / " + key
        )
        blocked = self._repeats(cmd)
        if blocked or self._repeats_typing():
            self._repeat_blocked.append(cmd.as_written)
            return False
        return True

    def finish(self, moved, refused=False):
        if refused:
            self._turn_actions = []
            self._refused_turn = True
        elif self._turn_actions and moved:
            self.confirmed.extend(self._turn_actions)
            self.confirmed = self.confirmed[-12:]
        changes = self.ring.changes
        self.ring.changes += int(moved)
        result = RunResult()
        stuck = self._after_repeat(changes, result)
        self.feedback = self.feedback[-6:]
        return result.error if stuck else ""

    def _repeats(self, cmd: SimpleNamespace) -> bool:
        """Record an action line; True when it should not run: the last two
        turns ran these same actions and this turn is starting a third copy."""
        i = len(self._turn_actions)
        self._turn_actions.append(cmd.as_written)
        if cmd.verb in ("type", "el_type"):  # parsed: `write` and `type"x"` count too
            self._turn_typed = True
            text = cmd.args.get("text", "")
            self._turn_submits = has_line_break(text) or "\t" in text or "\x19" in text
        elif (
            self._turn_typed
            and cmd.verb == "press"
            and (RETURN_KEYS | {"tab"}) & set(cmd.args.get("keys", ()))
        ):
            self._turn_submits = True
        return self._repeat_streak >= 1 and self._turn_actions == self._prev_actions[: i + 1]

    def _repeats_typing(self) -> bool:
        """This turn types exactly what the last turn that acted typed, with
        the same actions around it. A field that keeps its text holds it once
        more after each copy, so the screen changes: that is no progress, and
        no reason to believe a done (public #1313). Typing that leaves the
        field with Return or Tab (typed or pressed) is not appended to: an
        installer's "y" then Return, or N/A then Tab in field after field of a
        form, is progress when the screen moves."""
        return (
            self._turn_typed and not self._turn_submits and self._turn_actions == self._prev_actions
        )

    def _after_repeat(self, changes0: int | None, result: RunResult) -> bool:
        """After a turn: update the repeat streak, warn on the first repeat.
        True when the turn only tried to repeat itself again (every action
        was skipped): the run is stuck. A repeat counts only when the screen
        did not change during the turn: the same click on a wizard's Next, or
        the same scroll down a page, that keeps changing the screen is making
        progress, not stuck. Typing the same text again is never progress,
        whatever the screen does: a field that appends shows the text once
        more after every copy (public #1313)."""
        acts = self._turn_actions
        self._retyped = False
        if not acts:
            # A refused line is never recorded as an action, so a planner that
            # keeps writing one (`press win+r` in Background mode) used to burn
            # every turn and end as max_turns with nothing sent (public #1226).
            if self._refused_turn and not self.cfg.guide:
                self._refused_streak += 1
                if self._refused_streak >= REFUSED_TURNS_LIMIT:
                    result.status = "stuck"
                    result.error = (
                        f"{REFUSED_STUCK} in {self._refused_streak} turns in a row, so nothing ran"
                    )
                    return True
            return False  # a turn without actions (say, wait) neither repeats nor resets
        self._refused_streak = 0
        # Counted, not timed: a changed frame pushed during the turn can carry
        # the same clock reading as the turn's start where the clock is coarse.
        moved = changes0 is not None and getattr(self.ring, "changes", changes0) > changes0
        # A changed screen does not excuse the same batch when the model said
        # done for it in both turns (a playing video or a sent chat message
        # keeps the screen moving), or when it only draws (a drawing is its
        # own change). One done the verifier refused, then the same click
        # again without done, is a wizard's Next: progress, as on main.
        done = self._done_summary is not None
        drawn_only = False  # overlay-only turns never enter this adapter
        self._retyped = self._repeats_typing()
        if acts == self._prev_actions and (
            not moved or (self._prev_done and done) or drawn_only or self._retyped
        ):
            self._repeat_streak += 1
        else:
            self._repeat_streak = 0
        self._prev_actions = list(acts)
        self._prev_done = done
        if len(self._repeat_blocked) == len(acts):
            result.status = "stuck"
            result.error = (
                "skipped a third attempt at the same actions: " + "; ".join(self._repeat_blocked)
            )[:300]
            if self._turn_typed:
                result.stuck_reason = (
                    "the same text was typed in 2 turns in a row without finishing the task, so it was not "
                    "typed a third time (the field may now hold it twice). Check the field."
                )
            return True
        if self._repeat_streak == 1:
            self.feedback.append(
                "You wrote exactly the same actions as last turn: "
                + "; ".join(acts)
                + ". They did not finish "
                "the task. Do something different, or say what is blocking you. The same actions again will be "
                "skipped."
            )
        return False
