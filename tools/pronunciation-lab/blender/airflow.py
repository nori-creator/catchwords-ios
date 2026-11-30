"""The path the breath takes for a pose: from the vocal folds up the throat, through the mouth and out between the lips,
found in the midline air of `zmouth.flesh_and_air` (so it follows the tongue and the lips of each pose).

The path runs down the middle of the air (a shortest path that pays more where the air is thin, on a distance map of
the airway), and its width at each point is the airway's height there: where the tongue narrows the mouth (the
back of the tongue for u, the front for i) the stream gets thin, as the air speeds up through the narrowing.

    python airflow.py <parts dir> <head.obj> <pose>   # prints the path and the narrowest place in the mouth
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass
class Flow:
    points: np.ndarray  # (n, 3) in the Z-Anatomy frame (mm), x = 0, from the vocal folds to outside the lips
    half_width: np.ndarray  # (n,) the airway's half height at each point (mm)
    narrow: int  # index of the narrowest point inside the mouth (the place the sound is made)
    exit: int  # index where the path leaves the lips


def _grid(air, res: float):
    import shapely

    y0, z0, y1, z1 = air.bounds
    ys = np.arange(y0 - 2, y1 + 2, res)
    zs = np.arange(z0 - 2, z1 + 2, res)
    yy, zz = np.meshgrid(ys, zs, indexing="ij")
    inside = shapely.contains_xy(air, yy, zz)
    return ys, zs, inside


def shortest_route(air, start, end, res: float = 0.4):
    """The route down the middle of `air` (a shapely geometry in (y, z)) from `start` to `end`: a shortest path on a
    grid that pays more near the walls (1 / (distance + 0.3)²) and much more through tissue (so a closure is crossed
    at its thinnest, with width 0 there). Returns the points (smoothed, every 1 mm) and the half-width at each."""
    from scipy import ndimage
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import dijkstra

    import shapely

    y0, z0, y1, z1 = air.bounds
    y0, z0 = min(y0, start[0], end[0]) - 3, min(z0, start[1], end[1]) - 3
    y1, z1 = max(y1, start[0], end[0]) + 3, max(z1, start[1], end[1]) + 3
    ys, zs = np.arange(y0, y1, res), np.arange(z0, z1, res)
    yy, zz = np.meshgrid(ys, zs, indexing="ij")
    inside = shapely.contains_xy(air, yy, zz)
    dist = ndimage.distance_transform_edt(inside) * res
    ny, nz = inside.shape
    cost = np.where(inside, 1.0 / (dist + 0.3) ** 2, 60.0)
    idx = np.arange(ny * nz).reshape(ny, nz)
    rows, cols, w = [], [], []
    for dy, dz in ((1, 0), (0, 1), (1, 1), (1, -1)):
        a = idx[max(0, -dy):ny - max(0, dy), max(0, -dz):nz - max(0, dz)]
        b = idx[max(0, dy):ny + min(0, dy), max(0, dz):nz + min(0, dz)]
        c = 0.5 * (cost.ravel()[a.ravel()] + cost.ravel()[b.ravel()]) * res * np.hypot(dy, dz)
        rows += [a.ravel(), b.ravel()]
        cols += [b.ravel(), a.ravel()]
        w += [c, c]
    g = coo_matrix((np.concatenate(w), (np.concatenate(rows), np.concatenate(cols))), shape=(ny * nz, ny * nz)).tocsr()

    def node(q):
        return idx[int(np.clip(round((q[0] - y0) / res), 0, ny - 1)), int(np.clip(round((q[1] - z0) / res), 0, nz - 1))]

    a, b = node(start), node(end)
    _, pred = dijkstra(g, indices=a, return_predecessors=True)
    seq = [b]
    while seq[-1] != a and pred[seq[-1]] >= 0:
        seq.append(pred[seq[-1]])
    seq = np.array(seq[::-1])
    pts = np.c_[ys[seq // nz], zs[seq % nz]]
    hw = dist.ravel()[seq]
    pts = np.c_[ndimage.gaussian_filter1d(pts[:, 0], 3, mode="nearest"),
                ndimage.gaussian_filter1d(pts[:, 1], 3, mode="nearest")]
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    t = np.arange(0, s[-1], 1.0)
    return np.c_[np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])], np.interp(t, s, hw)


def path(posed: dict, res: float = 0.4) -> Flow:
    from scipy import ndimage
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import dijkstra

    import zmouth as Z

    _, air, head = Z.flesh_and_air(posed)
    ys, zs, inside = _grid(air, res)
    dist = ndimage.distance_transform_edt(inside) * res  # mm to the nearest wall
    ny, nz = inside.shape
    # cost: cheap down the middle of the air, dear near the walls, very dear through tissue (a closed gap the breath
    # still gets through at the sides, e.g. between the teeth)
    cost = np.where(inside, 1.0 / (dist + 0.3) ** 2, 60.0)
    idx = np.arange(ny * nz).reshape(ny, nz)
    rows, cols, w = [], [], []
    for dy, dz in ((1, 0), (0, 1), (1, 1), (1, -1)):
        a = idx[max(0, -dy):ny - max(0, dy), max(0, -dz):nz - max(0, dz)]
        b = idx[max(0, dy):ny + min(0, dy), max(0, dz):nz + min(0, dz)]
        step = res * np.hypot(dy, dz)
        c = 0.5 * (cost.ravel()[a.ravel()] + cost.ravel()[b.ravel()]) * step
        rows += [a.ravel(), b.ravel()]
        cols += [b.ravel(), a.ravel()]
        w += [c, c]
    g = coo_matrix((np.concatenate(w), (np.concatenate(rows), np.concatenate(cols))), shape=(ny * nz, ny * nz)).tocsr()
    # start: the lowest air in the throat (the larynx, just above the vocal folds); end: the front-most air (the lips)
    iy, iz = np.nonzero(inside)
    throat = ys[iy] > -40.0
    k = np.argmin(np.where(throat, zs[iz], np.inf))
    start = idx[iy[k], iz[k]]
    k = np.argmin(ys[iy])
    end = idx[iy[k], iz[k]]
    _, pred = dijkstra(g, indices=start, return_predecessors=True)
    seq = [end]
    while seq[-1] != start and pred[seq[-1]] >= 0:
        seq.append(pred[seq[-1]])
    seq = np.array(seq[::-1])
    pts = np.c_[ys[seq // nz], zs[seq % nz]]
    hw = dist.ravel()[seq]
    # smooth and resample every 1 mm
    pts = np.c_[ndimage.gaussian_filter1d(pts[:, 0], 4, mode="nearest"), ndimage.gaussian_filter1d(pts[:, 1], 4,
                                                                                                    mode="nearest")]
    hw = ndimage.gaussian_filter1d(hw, 3, mode="nearest")
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    t = np.arange(0, s[-1], 1.0)
    pts = np.c_[np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])]
    hw = np.interp(t, s, hw)
    # out through the lips: carry on 18 mm in the direction the path leaves, widening as the breath spreads
    d = pts[-1] - pts[-6]
    d /= np.linalg.norm(d)
    exit_i = len(pts) - 1
    out = np.array([pts[-1] + d * (i + 1) for i in range(18)])
    hw = np.r_[hw, hw[-1] + 0.12 * np.arange(1, 19)]
    pts = np.r_[pts, out]
    # the narrowest place inside the mouth: between the back of the soft palate and the teeth, the stream's thinnest
    behind_teeth = posed["Lower medial incisor.r"][0][:, 1].max() - 6.0
    mouth = (pts[:, 0] < -12.0) & (pts[:, 0] > behind_teeth) & (pts[:, 1] > 1515.0)
    mouth[exit_i:] = False
    narrow = int(np.argmin(np.where(mouth, hw, np.inf)))
    return Flow(np.c_[np.zeros(len(pts)), pts], hw, narrow, exit_i)


if __name__ == "__main__":
    import sys

    import vt2d as V
    import zmouth as Z

    scene = Z.Scene(sys.argv[1], sys.argv[2])
    for name in sys.argv[3:]:
        f = path(scene.posed(V.VOWELS[name]))
        p = f.points[f.narrow]
        print(f"{name}: {len(f.points)} mm long, narrowest {2 * f.half_width[f.narrow]:.1f} mm at y {p[1]:.0f} z {p[2]:.0f}"
              f"  (mouth exit at {f.exit})")
