"""Swipe maths for the Mouse page's "Straighten my swipe" (no Qt, no system calls)."""

from __future__ import annotations

import math
from dataclasses import dataclass

STILL_MS = 150    # this long without motion ends a swipe
MIN_SWIPES = 8
MIN_WIDTH = 300   # px of sideways travel
MAX_SPREAD = 6.0  # degrees, population standard deviation
RETRY = "Try again, a bit more steadily"


@dataclass
class TiltResult:
    ok: bool
    degrees: float = 0.0  # positive: up-right
    reason: str = ""


def split_swipes(points: list[tuple[float, float, float]]) -> list[tuple[float, float]]:
    """(t_ms, x, y) pointer positions -> (dx, dy) per swipe. A swipe ends when
    dx changes sign or after STILL_MS without motion."""
    out: list[tuple[float, float]] = []
    dx = dy = 0.0
    sign = 0
    last = None  # time of the last motion
    for (_, px, py), (t, x, y) in zip(points, points[1:]):
        sx, sy = x - px, y - py
        if not sx and not sy:
            continue
        turned = sx * sign < 0
        if turned or (last is not None and t - last >= STILL_MS):
            if dx:
                out.append((dx, dy))
            dx = dy = 0.0
            sign = 0
        dx, dy, last = dx + sx, dy + sy, t
        if sx:
            sign = 1 if sx > 0 else -1
    if dx:
        out.append((dx, dy))
    return out


def tilt(swipes: list[tuple[float, float]]) -> TiltResult:
    """The mean angle of the swipes; right-to-left ones are turned round."""
    if len(swipes) < MIN_SWIPES or any(abs(dx) < MIN_WIDTH for dx, _ in swipes):
        return TiltResult(False, reason=RETRY)
    angles = [math.degrees(math.atan2(-dy, dx) if dx > 0 else math.atan2(dy, -dx)) for dx, dy in swipes]
    mean = sum(angles) / len(angles)
    if math.sqrt(sum((a - mean) ** 2 for a in angles) / len(angles)) >= MAX_SPREAD:
        return TiltResult(False, mean, RETRY)
    return TiltResult(True, mean)
