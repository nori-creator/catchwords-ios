"""The app's tongue estimate (`Articulation.swift`, ported in vowel_check.py) on REAL native voices: AISHELL-3's read
Mandarin (Apache 2.0), cut into syllables by align_aishell.py.

Syllables whose vowel is one plain vowel are kept (a: ba ma da…; o: bo po mo fo; e: de ge he…; i: bi di ji yi…;
u: bu du gu wu zhu…; ü: ju qu xu yu lü nü), the vowel measured on the middle 40 % of the syllable's voiced part (the
app's own pitch track finds the voice). Then the same two questions as on the synthetic voices:
- a native against another native, same vowel: how often is a tongue correction given (app tolerance 0.3)?
- at the tolerance that corrects only 5 % of natives, how many wrong vowels are caught (ü→i, ü→u, u→o, o→u, e→o,
  i→ü, u→ü — a native's syllable of one vowel compared with another native's of the vowel the word wanted)?

    python -I tools/pronunciation-lab/vowel_real.py <aishell3 dir> <alignments.jsonl>
"""
from __future__ import annotations

import json
import random
import re
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import vowel_check as V  # noqa: E402

PLAIN = {"b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "z", "c", "s", "zh", "ch", "sh", "r", "j", "q", "x", "y", "w", ""}
MISTAKES = [("ü", "i"), ("ü", "u"), ("u", "o"), ("o", "u"), ("e", "o"), ("i", "ü"), ("u", "ü")]


def vowel_of(pinyin: str) -> str | None:
    m = re.fullmatch(r"([a-zü]+?)([1-5])", pinyin.replace("v", "ü").replace("u:", "ü"))
    if not m:
        return None
    syl = m.group(1)
    for ini in ("zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "z", "c", "s", "r", "j", "q",
                "x", "y", "w", ""):
        if syl.startswith(ini):
            fin = syl[len(ini):]
            break
    else:
        return None
    if fin == "a" and ini not in ("y", "w"):
        return "a"
    if fin == "o" and ini in ("b", "p", "m", "f"):
        return "o"
    if fin == "e" and ini in ("", "d", "t", "n", "l", "g", "k", "h", "z", "c", "s", "zh", "ch", "sh", "r", "m"):
        return "e"
    if fin == "i" and ini in ("b", "p", "m", "d", "t", "n", "l", "j", "q", "x", "y"):
        return "i"
    if fin == "u" and ini in ("j", "q", "x", "y"):
        return "ü"
    if fin == "ü" and ini in ("n", "l"):
        return "ü"
    if fin == "u" and ini in ("b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "z", "c", "s", "zh", "ch", "sh", "r", "w"):
        return "u"
    return None


def measure(root: Path, aligned: Path, per_speaker_vowel: int = 25, seed: int = 3, variants=None):
    variants = variants or {"app (order 14)": {}, "order 18": {"order": 18}}
    rng = random.Random(seed)
    genders = {}
    for line in (root / "spk-info.txt").read_text(encoding="utf-8").splitlines():
        p = line.split()
        if len(p) >= 3 and not line.startswith("#"):
            genders[p[0]] = p[2]
    utts = [json.loads(l) for l in aligned.read_text(encoding="utf-8").splitlines() if l.strip()]
    rng.shuffle(utts)
    count = defaultdict(int)
    rows = []
    for u in utts:
        wants = [(k, s, vowel_of(s["pinyin"])) for k, s in enumerate(u["syllables"])]
        wants = [(k, s, v) for k, s, v in wants if v and count[(u["spk"], v)] < per_speaker_vowel]
        if not wants:
            continue
        sr, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        x = x.astype(np.float64) / 32768
        frames = V.frames(x)
        pitch = E.track(frames)
        times = [f.time for f in frames]
        for k, s, v in wants:
            idx = [i for i, t in enumerate(times) if s["start"] <= t < s["end"] and pitch[i] is not None]
            if len(idx) < 6:
                continue
            a, b = times[idx[0]], times[idx[-1]]
            d = b - a
            row = dict(spk=u["spk"], female=genders.get(u["spk"]) == "female", vowel=v, tone=int(s["pinyin"][-1]))
            for name, kw in variants.items():
                row[name] = V.formants(x, a + 0.3 * d, b - 0.3 * d, **kw)
            rows.append(row)
            count[(u["spk"], v)] += 1
    return rows


def evaluate(rows, name, pairs_per_take: int = 25, seed: int = 5):
    rng = random.Random(seed)
    takes = [dict(r, p=np.array(V.place(r[name]))) for r in rows if r.get(name)]
    by_vowel = defaultdict(list)
    for t in takes:
        by_vowel[t["vowel"]].append(t)
    natives, nat_by_vowel = [], defaultdict(list)
    mistakes = defaultdict(list)
    for t in takes:
        others = [m for m in by_vowel[t["vowel"]] if m["spk"] != t["spk"]]
        for m in rng.sample(others, min(pairs_per_take, len(others))):
            d = float(np.abs(t["p"] - m["p"]).max())
            natives.append(d)
            nat_by_vowel[t["vowel"]].append(d)
        for target, said in MISTAKES:
            if t["vowel"] != said:
                continue
            refs = [m for m in by_vowel[target] if m["spk"] != t["spk"]]
            for m in rng.sample(refs, min(pairs_per_take, len(refs))):
                mistakes[f"{target}←{said}"].append(float(np.abs(t["p"] - m["p"]).max()))
    nat = np.array(natives)
    tol = float(np.quantile(nat, 0.95))
    out = dict(takes=len(takes), measured_of=len(rows),
               natives_corrected_at_0_3=float(np.mean(nat > 0.3)),
               by_vowel_at_0_3={v: float(np.mean(np.array(d) > 0.3)) for v, d in nat_by_vowel.items()},
               tolerance_5pct=tol,
               caught={k: float(np.mean(np.array(v) > tol)) for k, v in mistakes.items()})
    out["mean_caught"] = float(np.mean(list(out["caught"].values()))) if out["caught"] else None
    return out


def main():
    root, aligned = Path(sys.argv[1]), Path(sys.argv[2])
    rows = measure(root, aligned)
    counts = defaultdict(int)
    for r in rows:
        counts[r["vowel"]] += 1
    print("syllables by vowel:", dict(counts), "speakers:", len({r["spk"] for r in rows}))
    out = {}
    for name in ("app (order 14)", "order 18"):
        e = evaluate(rows, name)
        out[name] = e
        print(f"\n== {name}: measured {e['takes']}/{e['measured_of']}")
        print(f"  natives told to move the tongue (tolerance 0.3): {e['natives_corrected_at_0_3'] * 100:.1f}%  by vowel: "
              + "  ".join(f"{v} {x * 100:.0f}%" for v, x in sorted(e["by_vowel_at_0_3"].items())))
        print(f"  tolerance for 5 % natives: {e['tolerance_5pct']:.2f}  wrong vowels caught there: mean "
              f"{(e['mean_caught'] or 0) * 100:.1f}%  " + "  ".join(f"{k} {v * 100:.0f}%" for k, v in e["caught"].items()))
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "vowel_real.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
