#!/usr/bin/env python3
"""Builds the writing questions' stroke data (④, owner 2026-11-29): Taiwan's standard stroke order.

The owner's decision: the strokes' shapes come from the open data (Make Me a Hanzi, as packaged by
`hanzi-writer-data`, Arphic Public License — ARPHICPL.TXT), their **order** from 全字庫 (CNS11643, 數位發展部,
政府資料開放授權條款 第1版: https://www.cns11643.gov.tw), and the characters are the Ministry of Education's 4,808
常用字 (教育部 4808 個常用字, the list only). The MOE's own stroke-order pictures and animations are not used.

Make Me a Hanzi follows the mainland's order. 全字庫 gives each character's order as stroke kinds (1 橫 2 豎 3 撇
4 點 5 折). Each open-data stroke's kind is scored from its path (direction and turns), and the strokes are matched
to 全字庫's sequence with the fewest moves (an assignment that costs moving a stroke away from its place). A
character is kept when
  - its strokes already follow 全字庫 (no better order exists), or
  - a different order is clearly better (margin >= MARGIN, or >= SWAP_MARGIN when it only swaps neighbours —
    母 每 海, 舟 船 般 — the best-known differences): the strokes are put in that order;
and left out (no stroke-order guidance in the app) when
  - the stroke counts differ (the shapes differ between the two standards: 及, 建, 延, 印 …),
  - a different order is only slightly better (unsure), or
  - the open data has no such character.

Usage (the sources are not in the repository):
  python3 scripts/strokes/build.py --mmah <hanzi-writer-data dir> --cns-seq <CNS_strokes_sequence.txt> \
      --cns-map <dir with "CNS2UNICODE_Unicode BMP.txt" and "CNS2UNICODE_Unicode 2.txt"> --chars <4808 list .txt> \
      --out ios/CatchWords/Resources/Strokes/strokes.deflate [--report report.json]

The 4808 list is the MOE PDF (stroke-order.learningweb.moe.edu.tw/download/4808.pdf) as `pdftotext -layout`.

Checking against the MOE (`--check-strips DIR`): stroke kinds alone cannot tell two strokes of the same kind apart
(出 has three 豎: the centre one comes first in Taiwan), and they misjudge some (忄's dots, 馬's strokes). Given a folder
of the MOE site's step-by-step pictures (`<HEX>.png`: a 50 px column with a tile every 45 px, each adding one stroke; a
character of 17 strokes or more has the whole character on the left and its first 16 steps on the right), each step's
new ink is matched to the open-data stroke it covers. The pictures are small and the MOE's 楷書 differs from the open
data's glyphs in the parts' sizes, so a step that adds little ink is often read as its neighbour (噯's 口, 酬's 酉):
the pictures are trusted stroke by stroke (`moe_decision`). An order that already fits 全字庫's kinds changes only
when a big stroke (DECISIVE_INK) clearly goes elsewhere and no step speaks against it; a reorder only the kinds suggest
is replaced by the pictures' order when every disputed step reads clearly for it; a character whose pictures and order
disagree unclearly is left out. The pictures are only read here to check the order: they are not kept in the
repository and never shipped (owner 2026-11-29: no application to the MOE, so their pictures are not used in
the app). Needs numpy and Pillow.
"""
import argparse
import json
import math
import os
import re
import zlib

MARGIN = 3.0
SWAP_MARGIN = 2.0
SHIFT_COST = 0.35


def wrap(a):
    return (a + math.pi) % (2 * math.pi) - math.pi


def features(median):
    pts = [tuple(map(float, p)) for p in median]
    segs = [(pts[i], pts[i + 1]) for i in range(len(pts) - 1) if math.dist(pts[i], pts[i + 1]) > 0.5]
    if not segs:
        segs = [(pts[0], pts[-1])]
    total = sum(math.dist(a, b) for a, b in segs) or 1
    angs = [(math.atan2(b[1] - a[1], b[0] - a[0]), math.dist(a, b)) for a, b in segs]

    def weighted(seq, share):
        acc = 0.0
        x = y = 0.0
        for a, length in seq:
            take = min(length, max(0.0, share * total - acc))
            if take <= 0:
                break
            x += math.cos(a) * take
            y += math.sin(a) * take
            acc += take
        return math.atan2(y, x)

    start = weighted(angs, 0.5)
    end = weighted(list(reversed(angs)), 0.35)
    corner = 0.0
    cum = 0.0
    for i in range(len(angs) - 1):
        cum += angs[i][1]
        if cum > 0.08 * total and total - cum > 0.06 * total:
            corner = max(corner, abs(wrap(angs[i + 1][0] - angs[i][0])))
    return {"start": start, "end": end, "bend": max(abs(wrap(end - start)), corner)}


def kind_cost(f, kind):
    """How unlike 全字庫's stroke kind this stroke is (0 = alike). Make Me a Hanzi's y grows upward."""
    s = math.degrees(f["start"])
    e = math.degrees(f["end"])
    turned = f["bend"] > math.radians(60)
    if kind == 5:
        return 0.0 if turned else 2.0 + (math.radians(60) - f["bend"]) * 2
    pen = 1.5 if turned else 0.0
    if kind == 1:
        # Across, or a shallow 提 (扌, 土旁: 全字庫 counts these as 橫).
        return pen + (0.0 if -25 < s < 50 else min(abs(s + 25), abs(s - 50)) / 30)
    if kind == 2:
        return pen + abs(s + 90) / 25 + (0.6 if e < -120 or e > 150 else 0.0)
    if kind == 3:
        if s < -100 or s > 150:
            return pen
        if -100 <= s <= -80 and (e < -115 or e > 150):
            return pen + 0.2
        return pen + min(abs(s + 135), 60) / 25
    if kind == 4:
        # A dot or 捺 going down to the right, or a steep 提 (冫, 氵: 全字庫 counts these as 點).
        if -85 < s < -5 or 50 <= s < 100:
            return pen
        return pen + min(abs(s + 45), abs(s - 75), 90) / 25
    return 5.0


def hungarian(cost):
    """Minimum-cost assignment of rows to columns (square matrix): returns col_of_row."""
    n = len(cost)
    INF = float("inf")
    u = [0.0] * (n + 1)
    v = [0.0] * (n + 1)
    p = [0] * (n + 1)
    way = [0] * (n + 1)
    for i in range(1, n + 1):
        p[0] = i
        j0 = 0
        minv = [INF] * (n + 1)
        used = [False] * (n + 1)
        while True:
            used[j0] = True
            i0 = p[j0]
            delta = INF
            j1 = 0
            for j in range(1, n + 1):
                if not used[j]:
                    cur = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j]:
                        minv[j] = cur
                        way[j] = j0
                    if minv[j] < delta:
                        delta = minv[j]
                        j1 = j
            for j in range(n + 1):
                if used[j]:
                    u[p[j]] += delta
                    v[j] -= delta
                else:
                    minv[j] -= delta
            j0 = j1
            if p[j0] == 0:
                break
        while True:
            j1 = way[j0]
            p[j0] = p[j1]
            j0 = j1
            if j0 == 0:
                break
    col_of_row = [0] * n
    for j in range(1, n + 1):
        if p[j]:
            col_of_row[p[j] - 1] = j - 1
    return col_of_row


def kinds_cost(medians, sequence, order):
    """How badly `order` (open-data stroke written k-th) fits 全字庫's sequence of stroke kinds."""
    want = [int(c) for c in sequence]
    feats = [features(m) for m in medians]
    return sum(kind_cost(feats[order[k]], want[k]) for k in range(len(want)))


def taiwan_order(medians, sequence):
    """('same', None) | ('moved', order) | ('unsure', None). `order[k]` is the open-data stroke written k-th."""
    n = len(medians)
    want = [int(c) for c in sequence]
    feats = [features(m) for m in medians]
    cost = [[kind_cost(feats[i], want[k]) for k in range(n)] for i in range(n)]
    same = sum(cost[i][i] for i in range(n))
    shifted = [[cost[i][k] + abs(i - k) * SHIFT_COST for k in range(n)] for i in range(n)]
    col = hungarian(shifted)
    best = sum(cost[i][col[i]] for i in range(n))
    if same <= best + 0.8:
        return "same", None
    # A swap of neighbours only (the 母 family's dot and bar, 舟 and the boats') is taken at a smaller margin.
    neighbours = max(abs(i - k) for i, k in enumerate(col)) == 1
    if same - best >= MARGIN or (neighbours and same - best >= SWAP_MARGIN):
        order = [0] * n
        for i, k in enumerate(col):
            order[k] = i
        return "moved", order
    return "unsure", None


CHECK_CONFIDENCE = 0.8
# A step of the MOE's pictures tells which stroke it adds only when it adds enough ink: the pictures are 50 px, and
# the MOE's 楷書 and the open data's glyphs differ in their parts' sizes, so a small stroke's new ink often lands on a
# neighbour (噯's 口, 碑's 石, 酬's 酉 and 奩's 區 were all misread this way).
INFORMATIVE_INK = 6
DECISIVE_INK = 15
TILE_PITCH = 45


def _svg_polys(d):
    toks = re.findall(r"[MLQCZ]|-?\d+(?:\.\d+)?", d)
    polys, pts, cur, i = [], [], None, 0
    while i < len(toks):
        t = toks[i]
        if t == "M":
            if pts:
                polys.append(pts)
            cur = (float(toks[i + 1]), float(toks[i + 2]))
            pts = [cur]
            i += 3
        elif t == "L":
            cur = (float(toks[i + 1]), float(toks[i + 2]))
            pts.append(cur)
            i += 3
        elif t == "Q":
            c = (float(toks[i + 1]), float(toks[i + 2]))
            e = (float(toks[i + 3]), float(toks[i + 4]))
            for k in range(1, 9):
                u = k / 8
                pts.append(((1 - u) ** 2 * cur[0] + 2 * (1 - u) * u * c[0] + u * u * e[0],
                            (1 - u) ** 2 * cur[1] + 2 * (1 - u) * u * c[1] + u * u * e[1]))
            cur = e
            i += 5
        elif t == "C":
            c1 = (float(toks[i + 1]), float(toks[i + 2]))
            c2 = (float(toks[i + 3]), float(toks[i + 4]))
            e = (float(toks[i + 5]), float(toks[i + 6]))
            for k in range(1, 11):
                u = k / 10
                pts.append(((1 - u) ** 3 * cur[0] + 3 * (1 - u) ** 2 * u * c1[0] + 3 * (1 - u) * u * u * c2[0] + u ** 3 * e[0],
                            (1 - u) ** 3 * cur[1] + 3 * (1 - u) ** 2 * u * c1[1] + 3 * (1 - u) * u * u * c2[1] + u ** 3 * e[1]))
            cur = e
            i += 7
        else:
            i += 1
    if pts:
        polys.append(pts)
    return polys


def _strip_ink(strip_path):
    """The picture's ink and its tile pitch. Most pictures are black on white, 50 px wide with a tile every 45 px; a
    few (賭 豬 諸 赭) are black on a transparent ground in square 80 px tiles."""
    import numpy as np
    from PIL import Image

    im = Image.open(strip_path)
    if im.mode in ("RGBA", "LA"):
        rgba = np.array(im.convert("RGBA"))
        if rgba[:, :, :3].max() < 40:
            return rgba[:, :, 3] > 100, im.width
        white = Image.new("RGBA", im.size, (255, 255, 255, 255))
        im = Image.alpha_composite(white, im.convert("RGBA"))
    return np.array(im.convert("L")) < 140, TILE_PITCH


def _strip_tiles(strip_path, n):
    """The pictures' steps (each tile the character so far) and the whole character, in one frame — or None.

    A character of up to 16 strokes is one column of steps. A longer one has two: the whole character at the top of the
    left column and the first 16 steps on the right; the whole character, moved onto the steps, is the 17th step of a
    17-stroke character (later steps of longer ones are not shown)."""
    import numpy as np

    ink, pitch = _strip_ink(strip_path)
    if ink.shape[1] < 90:
        if ink.shape[0] < n * pitch:
            return None
        tiles = [ink[k * pitch:(k + 1) * pitch, :] for k in range(n)]
        return tiles, tiles[-1]
    split = 45
    right = ink[:, split:]
    shown = min(n, ink.shape[0] // pitch, 16)
    tiles = [right[k * pitch:(k + 1) * pitch, :] for k in range(shown)]
    whole = ink[0:pitch, 0:split]
    last = tiles[-1]
    best, best_score = None, -1.0
    for dx in range(-6, right.shape[1] - split + 7):
        for dy in range(-4, 5):
            moved = np.zeros_like(last)
            ys, xs = np.nonzero(whole)
            ty, tx = ys + dy, xs + dx
            keep = (ty >= 0) & (ty < last.shape[0]) & (tx >= 0) & (tx < last.shape[1])
            moved[ty[keep], tx[keep]] = True
            score = float((moved & last).sum()) / max(1, last.sum())
            if score > best_score:
                best, best_score = moved, score
    if best_score < 0.85:
        return None
    if n == shown + 1:
        tiles.append(best | last)
    return tiles, best | last


def moe_order(strip_path, strokes):
    """The MOE's order read from its step pictures: (order, confidence, shares, counts), or (None, 0, None, None).
    `shares[k][i]` is how much of step k's new ink lies on stroke i, `counts[k]` how many pixels that new ink has."""
    import numpy as np
    from PIL import Image, ImageDraw

    n = len(strokes)
    try:
        read = _strip_tiles(strip_path, n)
    except OSError:
        return None, 0.0, None, None
    if read is None:
        return None, 0.0, None, None
    tiles, final = read
    ys, xs = np.nonzero(final)
    if len(xs) == 0:
        return None, 0.0, None, None
    bx0, by0, bx1, by1 = xs.min(), ys.min(), xs.max() + 1, ys.max() + 1

    def grow(m):
        out = m.copy()
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                out |= np.roll(np.roll(m, dy, 0), dx, 1)
        return out

    every = [p for s in strokes for poly in _svg_polys(s) for p in poly]
    x0, x1 = min(p[0] for p in every), max(p[0] for p in every)
    y0, y1 = min(900 - p[1] for p in every), max(900 - p[1] for p in every)
    h, w = final.shape
    scale = 4
    masks = []
    for s in strokes:
        img = Image.new("L", (w * scale, h * scale), 0)
        dr = ImageDraw.Draw(img)
        for poly in _svg_polys(s):
            q = [((bx0 + (x - x0) / (x1 - x0 + 1e-6) * (bx1 - bx0)) * scale,
                  (by0 + ((900 - y) - y0) / (y1 - y0 + 1e-6) * (by1 - by0)) * scale) for x, y in poly]
            if len(q) > 2:
                dr.polygon(q, fill=255)
        masks.append(grow(np.array(img.resize((w, h), Image.BILINEAR)) > 60))
    prev = np.zeros_like(final)
    cost, counts = [], []
    for k in range(n):
        if k >= len(tiles):
            # Past the pictures' last step (characters of 18 strokes and more): nothing to read.
            cost.append([0.0] * n)
            counts.append(0)
            continue
        new = tiles[k] & ~grow(prev)
        counts.append(int(new.sum()))
        total = new.sum() or 1
        cost.append([-float((new & masks[i]).sum()) / total for i in range(n)])
        prev = tiles[k]
    pick = hungarian(cost)
    confidence = sum(-cost[k][pick[k]] for k in range(n)) / n
    return pick, confidence, [[-c for c in row] for row in cost], counts


def judge_steps(base, pick, shares, counts):
    """Each step where `pick` differs from `base`: which of the two its new ink is on — "pick", "base", "neutral" (no
    clear answer) or "tiny" (too little ink to tell) — with the step."""
    out = []
    for k in range(len(base)):
        if pick[k] == base[k]:
            continue
        if counts[k] < INFORMATIVE_INK:
            out.append(("tiny", k))
            continue
        on_pick, on_base = shares[k][pick[k]], shares[k][base[k]]
        if on_pick >= 0.85 and on_pick - on_base >= 0.6:
            out.append(("pick", k))
        elif on_base >= 0.6 and on_base - on_pick >= 0.4:
            out.append(("base", k))
        else:
            out.append(("neutral", k))
    return out


def moe_decision(verdict, idx, moe, confidence, shares, counts):
    """What the MOE's pictures say about `idx` (the open data's order, or the order 全字庫's kinds suggest):
    ("agrees" | "corrected" | "kept", order to use) or ("conflict" | "unconfirmed" | "missing", None).

    The pictures' order replaces `idx` only when a big stroke clearly says so and no step speaks against it (性's 忄,
    出's three 豎, 必, 每). The open data's own order, which already fits 全字庫's kinds, stays unless the pictures clearly
    contradict it. A reorder that only the kinds suggest needs the pictures' support."""
    if moe is None:
        return "missing", (idx if verdict == "same" else None)
    steps = judge_steps(idx, moe, shares, counts)
    if not steps:
        if verdict == "same" or confidence >= CHECK_CONFIDENCE:
            return "agrees", idx
        return "unconfirmed", None
    # Against the pictures' order: a step that reads as `idx`'s, a big one that reads as neither, or one with too little
    # ink to tell (the pictures' order is then a guess there — and past the 16th step of a long character, nothing).
    blocked = any(kind in ("base", "tiny") or (kind == "neutral" and counts[k] >= DECISIVE_INK) for kind, k in steps)
    if verdict == "same":
        # The open data's order already fits 全字庫's kinds: only a big stroke the pictures clearly put elsewhere
        # changes it (a small one is often misread: 酬's 酉, 噯's 口).
        decisive = any(kind == "pick" and counts[k] >= DECISIVE_INK for kind, k in steps)
        if not decisive:
            return "kept", idx
        return ("conflict", None) if blocked else ("corrected", moe)
    # A reorder that only the kinds suggest (they misjudge 忄's dots and 馬's strokes): the pictures decide.
    if any(kind == "pick" for kind, _ in steps):
        return ("conflict", None) if blocked else ("corrected", moe)
    return "unconfirmed", None


def load_map(folder):
    u2c = {}
    for name in ("CNS2UNICODE_Unicode BMP.txt", "CNS2UNICODE_Unicode 2.txt"):
        with open(os.path.join(folder, name), encoding="utf-8", errors="ignore") as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 2:
                    try:
                        u2c.setdefault(chr(int(parts[1], 16)), parts[0])
                    except ValueError:
                        pass
    return u2c


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mmah", required=True)
    ap.add_argument("--cns-seq", required=True)
    ap.add_argument("--cns-map", required=True)
    ap.add_argument("--chars", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--report")
    ap.add_argument("--check-strips")
    a = ap.parse_args()

    u2c = load_map(a.cns_map)
    seq = {}
    with open(a.cns_seq, encoding="utf-8", errors="ignore") as f:
        for line in f:
            parts = line.split()
            if len(parts) == 2:
                seq[parts[0]] = parts[1]
    chars = []
    with open(a.chars, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"\s*\d{5}\s+A\d{5}\s+([0-9a-f]{4,5})\s+(\S)", line)
            if m:
                chars.append(m.group(2))

    out = {}
    report = {"same": [], "moved": [], "unsure": [], "counts_differ": [], "no_data": [],
              "moe_missing": [], "moe_agrees": [], "moe_corrected": [], "moe_kept": [], "moe_conflict": [],
              "moe_unconfirmed": []}
    for ch in chars:
        path = os.path.join(a.mmah, f"{ch}.json")
        sequence = seq.get(u2c.get(ch, ""))
        if not os.path.exists(path) or not sequence:
            report["no_data"].append(ch)
            continue
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        if len(d["medians"]) != len(sequence):
            report["counts_differ"].append(ch)
            continue
        verdict, order = taiwan_order(d["medians"], sequence)
        report[verdict].append(ch)
        idx = order or list(range(len(sequence)))
        if a.check_strips:
            strip = os.path.join(a.check_strips, "%X.png" % ord(ch))
            moe, confidence, shares, counts = (None, 0.0, None, None)
            if os.path.exists(strip) and os.path.getsize(strip) > 0:
                moe, confidence, shares, counts = moe_order(strip, d["strokes"])
            decision, order = moe_decision(verdict, idx, moe, confidence, shares, counts)
            report["moe_" + decision].append(ch)
            if order is None:
                continue
            idx = order
        elif verdict == "unsure":
            continue
        out[ch] = {"s": [d["strokes"][i] for i in idx], "m": [d["medians"][i] for i in idx]}

    blob = json.dumps({"v": 1, "chars": out}, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    # Raw DEFLATE (no zlib header): what Apple's Compression framework reads (`NSData.decompressed(using: .zlib)`).
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    with open(a.out, "wb") as f:
        f.write(packer.compress(blob) + packer.flush())
    counts = {k: len(v) for k, v in report.items()}
    print(f"{len(chars)} characters: {counts}; kept {len(out)} ({len(out) * 100 // max(1, len(chars))}%),"
          f" {os.path.getsize(a.out) // 1024} KB")
    if a.report:
        with open(a.report, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=0)


if __name__ == "__main__":
    main()
