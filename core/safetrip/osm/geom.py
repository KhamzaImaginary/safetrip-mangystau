"""Small planar geometry helpers (degrees; fine for drawing and simplification)."""
from __future__ import annotations

import math


def simplify(pts: list[tuple[float, float]], tol_deg: float) -> list[tuple[float, float]]:
    """Douglas-Peucker (iterative), in degrees; good enough for drawing."""
    if len(pts) < 3:
        return pts
    keep = [False] * len(pts)
    keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        i, j = stack.pop()
        (x1, y1), (x2, y2) = pts[i], pts[j]
        dx, dy = x2 - x1, y2 - y1
        L = math.hypot(dx, dy) or 1e-12
        best, idx = -1.0, -1
        for k in range(i + 1, j):
            x, y = pts[k]
            d = abs(dy * (x - x1) - dx * (y - y1)) / L
            if d > best:
                best, idx = d, k
        if best > tol_deg and idx > 0:
            keep[idx] = True
            stack += [(i, idx), (idx, j)]
    return [p for p, k in zip(pts, keep) if k]


def ring_area(pts) -> float:
    """Signed shoelace area in deg^2: > 0 counter-clockwise, < 0 clockwise (north up)."""
    a = 0.0
    for (x1, y1), (x2, y2) in zip(pts, pts[1:] + pts[:1]):
        a += x1 * y2 - x2 * y1
    return a / 2


def simplify_ring(ring, tol_deg: float):
    """Douglas-Peucker for a closed ring (first point == last point, or treated as closed):
    split at the point farthest from the start so neither half is degenerate."""
    pts = list(ring[:-1]) if len(ring) > 1 and tuple(ring[0]) == tuple(ring[-1]) else list(ring)
    if len(pts) < 4:
        return pts + pts[:1]
    x0, y0 = pts[0]
    far = max(range(len(pts)), key=lambda i: (pts[i][0] - x0) ** 2 + (pts[i][1] - y0) ** 2)
    a = simplify(pts[:far + 1], tol_deg)
    b = simplify(pts[far:] + pts[:1], tol_deg)
    return a + b[1:]
