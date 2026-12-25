# Adapted by DeepDive from MiG-NJU/MiniSkydive 5af5911 (Apache-2.0).
from typing import Protocol
from ..types import ActionCommand, ActionResult, ScreenFrame

class ActionExecutor(Protocol):
    async def execute(self, cmd: ActionCommand, frame: ScreenFrame | None) -> ActionResult: ...

def _catmull_rom_smooth(pts: list[tuple[float, float]]) -> list[tuple[float, float]]:
    """Interpolate a polyline with centripetal Catmull-Rom smoothing for natural brush curves."""
    if len(pts) < 3:
        if len(pts) == 2:
            (ax, ay), (bx, by) = pts
            n = max(2, min(24, int(math.hypot(bx - ax, by - ay) / 8.0)))
            return [(ax + (bx - ax) * i / n, ay + (by - ay) * i / n) for i in range(n + 1)]
        return pts
    closed = math.hypot(pts[0][0] - pts[-1][0], pts[0][1] - pts[-1][1]) < 4.0
    out: list[tuple[float, float]] = [pts[0]]
    m = len(pts)
    for i in range(m - 1):
        p0 = pts[(i - 1) % (m - 1)] if closed and i == 0 else pts[max(0, i - 1)]
        p1 = pts[i]
        p2 = pts[i + 1]
        p3 = pts[1] if closed and i == m - 2 else pts[min(m - 1, i + 2)]
        dist = math.hypot(p2[0] - p1[0], p2[1] - p1[1])
        steps = max(3, min(18, int(dist / 8.0)))
        for s in range(1, steps + 1):
            t = s / steps
            t2 = t * t
            t3 = t2 * t
            x = 0.5 * (
                (2.0 * p1[0])
                + (-p0[0] + p2[0]) * t
                + (2.0 * p0[0] - 5.0 * p1[0] + 4.0 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3.0 * p1[0] - 3.0 * p2[0] + p3[0]) * t3
            )
            y = 0.5 * (
                (2.0 * p1[1])
                + (-p0[1] + p2[1]) * t
                + (2.0 * p0[1] - 5.0 * p1[1] + 4.0 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3.0 * p1[1] - 3.0 * p2[1] + p3[1]) * t3
            )
            out.append((x, y))
    return out
