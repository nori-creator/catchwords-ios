"""The breath's route on `vt2d`'s midline for any pose of `phones` (the same 2D world the tongue shapes are checked in):
the air space is the vocal tract (from the vocal folds up the pharynx, over the tongue, out between the lips; above
the soft palate into the nasopharynx) minus the tongue, the soft palate, the incisors and the lips. The route runs
down the middle of that space; its half-width at each point is the distance to the nearest wall, so the stream thins
where the space narrows, and a closure shows as a point of zero width (the air stops there until the release).

Nasal sounds (soft palate lowered) send the air up behind the soft palate and out through the nose: the nasal cavity
is not in the midline model, so its route is a fixed channel along the floor of the nose (above the hard palate) to
the nostril.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

import vt2d as V

GLOTTIS = np.array([-106.7, 1391.4])  # between the vocal folds (Z-Anatomy larynx, aligned to vt2d's incisors)
CHOANA = np.array([-124.0, 1488.0])  # where the nasopharynx opens into the back of the nose
# The floor of the nose, back → front (about 10 mm above the palate's oral surface), out of the nostril.
NASAL = np.array([[-124.0, 1488.0], [-132.0, 1487.0], [-145.0, 1486.0], [-158.0, 1485.0], [-170.0, 1484.0],
                  [-181.0, 1482.5], [-189.0, 1480.0], [-195.0, 1476.5], [-199.0, 1472.5], [-203.0, 1468.0],
                  [-207.0, 1463.0]])  # out of the nostril, which opens down and forward
NASAL_HALF = 2.2  # a nasal passage is a few mm wide

# The vocal tract's outline (generous; the parts inside are cut out), front-top → around → front-bottom.
ENVELOPE = np.array(
    [[-212.0, 1462.0], [-190.0, 1478.0], [-178.5, 1468.0]] + [list(q) for q in V.PALATE[2:]]
    + [[-128.5, 1477.0], [-128.0, 1486.0], [-124.0, 1493.0]]
    + [list(q) for q in V.PHARYNX_WALL if q[1] >= 1386.0]
    + [[-96.8, 1386.0], [-118.0, 1386.0], [-121.0, 1400.0], [-122.0, 1415.0], [-121.0, 1428.0], [-126.0, 1427.5],
       [-146.0, 1426.0], [-158.0, 1428.0], [-168.0, 1438.0], [-171.6, 1446.2], [-176.0, 1436.0], [-212.0, 1432.0]])


@dataclass
class Route:
    points: np.ndarray  # (n, 2) midline (y, z), glottis → out
    half: np.ndarray  # (n,) half-width of the air space (mm), 0 at a closure
    closure: int  # index of a closure (-1 if open)
    narrow: int  # index of the narrowest open place inside the mouth
    exit: int  # index where the route leaves the lips or the nostril
    nasal: bool


def solids(p: V.Pose, tongue: np.ndarray, lips: str | None):
    from shapely.geometry import Polygon

    up, lo = V.upper_lip(p), V.lower_lip(p)
    if lips == "close":  # the lips pressed together: the lower lip rises to meet the upper
        gap = up[:, 1].min() - lo[:, 1].max()
        lo = lo + [0.0, max(gap, 0.0) + 0.8]
    elif lips == "labiodental":  # the lower lip up and back under the upper incisors' edge, a slit left
        edge = V.upper_incisor(p)[4]
        top = lo[np.argmax(lo[:, 1])]
        lo = lo + (edge + [1.2, -1.8] - top)
    shapes = [tongue, V.velum(p), V.upper_incisor(p), V.lower_incisor(p), up, lo]
    return [Polygon(s).buffer(0) for s in shapes], up, lo


def route(p: V.Pose, tongue: np.ndarray, lips: str | None = None, nasal: bool = False, res: float = 0.4) -> Route:
    from scipy import ndimage
    from shapely.geometry import Polygon
    from shapely.ops import unary_union

    from airflow import shortest_route

    body, up, lo = solids(p, tongue, lips)
    air = Polygon(ENVELOPE).buffer(0).difference(unary_union(body).buffer(0.2))
    mouth_z = 0.5 * (up[:, 1].min() + lo[:, 1].max())
    end = CHOANA if nasal else np.array([-211.0, mouth_z])
    pts, half = shortest_route(air, GLOTTIS, end, res)
    closure = -1
    zero = np.where(half < 0.15)[0]
    zero = zero[(zero > 5) & (zero < len(half) - 5)]
    if len(zero) and not nasal:
        closure = int(zero[len(zero) // 2])
    if nasal:
        nas = V.resample(NASAL, 60)
        pts = np.vstack([pts, nas[1:]])
        half = np.r_[half, np.full(len(nas) - 1, NASAL_HALF)]
        exit_i = len(pts) - 8
    else:
        exit_i = int(np.argmin(np.abs(pts[:, 0] - (lo[:, 0].min() + 2.0)))) if len(pts) else 0
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    t = np.linspace(0, s[-1], 160)
    exit_s = s[exit_i]
    close_s = s[closure] if closure >= 0 else None
    pts = np.c_[np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])]
    half = np.interp(t, s, ndimage.minimum_filter1d(half, 3))
    exit_i = int(np.argmin(np.abs(t - exit_s)))
    closure = int(np.argmin(np.abs(t - close_s))) if close_s is not None else -1
    if closure >= 0:
        half[max(closure - 1, 0):closure + 2] = 0.0
    # the tongue's narrowing: from behind the upper incisors (dental sounds) back to the soft palate's end — not the
    # lips (their opening is shown by the lips themselves)
    mouth = (pts[:, 0] < -112.0) & (pts[:, 0] > -181.0) & (np.arange(len(pts)) < exit_i) & (pts[:, 1] > 1440.0)
    narrow = int(np.argmin(np.where(mouth, half + (half <= 0.0) * 99, np.inf))) if mouth.any() else 0
    return Route(pts, half, closure, narrow, exit_i, nasal)
