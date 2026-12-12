"""Can the tone judge hear whether a learner made the 一 / 不 change? (the spoken step of `ToneRuleDrill`, 2026-12-07)

The 3rd + 3rd spoken step needed the judge retrained (README, 「変調を「したか・しなかったか」」): before, it heard a
3rd kept before a 3rd as a 2nd. 一 and 不 were left out of the lab's voices (`cv_gate_eval.SKIP`): the reading writes the
dictionary tone, natives say the changed one. Here they come back, cut from Common Voice zh-TW speakers born in Taiwan
(CC0; the clips stay in the lab, only totals leave it), with the app's own rule (`ToneSandhi.swift`, ported in
`surface`) applied to the whole sentence:

- 一 before a 4th (or neutral) tone is said 2nd, before a 1st/2nd/3rd it is said 4th; after a number or 第, before
  月/號/日 and at the end it keeps its 1st. 不 before a 4th is said 2nd.

Tokens: the changed 一 / 不 and the syllable after it (一樣, 不要), and the same with the syllable before (我不要),
cut at the aligner's boundaries mid-sentence. For each:
- **native**: the natives' own syllable — the judge should hear the tone natives say (2nd or 4th).
- **word_right**: the word said alone, slower, clearly, with every tone as natives say it (`said_alone`).
- **word_written**: the same with 一 / 不 said as the dictionary writes it (一 level and high, 不 falling) — the learner
  who does not make the change.

The drill's rule (`ToneRuleDrill.spoken`): "made" when the syllable is heard as the tone natives say; "not made" when it
is heard as its own tone and the chance of the natives' tone is under 0.2; otherwise unclear.

    python -I yibu_eval.py extract <cv dir> <aligned.jsonl> <base cache.pkl> <out.pkl> [workers] [per speaker]
    python -I yibu_eval.py judge <out.pkl> <ToneJudge.json> [out.json]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import cv_gate_eval as G  # noqa: E402
import cv_tone_judge as J  # noqa: E402
import engine as E  # noqa: E402
import improvement as I  # noqa: E402

YI, BU = "一", "不"
NUMBER_CHARS = set("零〇二兩两三四五六七八九十百千萬万億亿第")   # the aligner writes simplified characters
DATE_CHARS = set("月號号日")
SPOKEN_LINE = 0.2


def surface(chars: str, tones: list[int]) -> list[int]:
    """`ToneSandhi.surface`: 一 and 不 on the written tones, then 3 + 3 on the tones as said so far."""
    out = list(tones)
    for i, c in enumerate(chars):
        nxt = tones[i + 1] if i + 1 < len(tones) else None
        if c == YI:
            if nxt is None or (i > 0 and chars[i - 1] in NUMBER_CHARS) or chars[i + 1] in DATE_CHARS:
                continue
            out[i] = 2 if nxt in (4, 5) else 4
        elif c == BU and tones[i] == 4 and nxt == 4:
            out[i] = 2
    base = list(out)
    for i in range(len(base) - 1):
        if base[i] == 3 and base[i + 1] == 3:
            out[i] = 2
    return out


def windows(syl, said):
    """(k in the window, window, its said tones): each changed 一 / 不 with the next syllable, and with the one before."""
    out = []
    tones = [G.tone_of(s["pinyin"]) for s in syl]
    for i, s in enumerate(syl):
        if s["char"] not in (YI, BU) or tones[i] == 5 or said[i] == tones[i] or i + 1 >= len(syl):
            continue
        if any(x["char"] in (YI, BU) for x in (syl[i + 1],)):
            continue
        out.append((0, syl[i:i + 2], said[i:i + 2]))
        if i > 0 and syl[i - 1]["char"] not in (YI, BU):
            out.append((1, syl[i - 1:i + 2], said[i - 1:i + 2]))
    return out


def speaker_pass(args):
    spk, utts, cv, rng, seed, cap = args
    r = np.random.default_rng(seed)
    out = []
    seen = Counter()
    for u in utts:
        syl = u["syllables"]
        chars = "".join(s["char"] for s in syl)
        said_all = surface(chars, [G.tone_of(s["pinyin"]) for s in syl])
        ws = windows(syl, said_all)
        if not ws:
            continue
        x = G.load(cv / "test" / "wav" / spk / u["utt"])
        for k, window, said in ws:
            ch = window[k]["char"]
            if seen[ch] >= cap:
                continue
            seen[ch] += 1
            n = len(window)
            tones = [G.tone_of(s["pinyin"]) for s in window]
            a0, b0 = window[0]["start"], window[-1]["end"]
            seg = G.cut(x, a0, b0)
            rec = dict(spk=spk, utt=u["utt"], n=n, k=k, ch=ch, tones=tones, said=said,
                       chars="".join(s["char"] for s in window), take=E.analyze_frames(I.frames(seg), n), variants={})
            bounds = [(G.PAD + s["start"] - a0, G.PAD + s["end"] - a0) for s in window]
            alone, shaped = G.said_alone(said, r)
            stretch = float(r.uniform(1.0, 1.6))
            w = G.World(seg)
            written = list(alone)
            written[k] = shaped(k, G.citation(tones[k]))
            rec["variants"] = {
                "word_right": w.word(n, rng, [(p, q, c) for (p, q), c in zip(bounds, alone)], stretch),
                "word_written": w.word(n, rng, [(p, q, c) for (p, q), c in zip(bounds, written)], stretch),
            }
            rec["stretch"] = stretch
            out.append(rec)
    return out


def extract(cv: Path, aligned: Path, base: Path, cache: Path, workers: int, cap: int):
    ranges = pickle.loads(base.read_bytes())["ranges"]
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["spk"] in ranges and any(s["char"] in (YI, BU) for s in u["syllables"]):
            by[u["spk"]].append(u)
    done = pickle.loads(cache.read_bytes()) if cache.exists() else dict(ranges=ranges, records=[], speakers=[])
    todo = [s for s in sorted(by) if s not in set(done["speakers"])]
    print("speakers to do:", len(todo), "utterances with 一/不:", sum(len(by[s]) for s in todo), flush=True)
    jobs = [(s, by[s], cv, ranges[s], 7000 + i, cap) for i, s in enumerate(todo)]
    with ProcessPoolExecutor(workers) as ex:
        for i, (s, rs) in enumerate(zip(todo, ex.map(speaker_pass, jobs, chunksize=1))):
            done["records"] += rs
            done["speakers"].append(s)
            if i % 20 == 19 or i == len(todo) - 1:
                cache.write_bytes(pickle.dumps(done))
                print(f"  {len(done['speakers'])} speakers, {len(done['records'])} records", flush=True)


# MARK: - judging with the app's weights

class AppJudge:
    """`ToneJudge.chances`: the inputs scaled, each network's softmax (one ReLU layer), averaged."""

    def __init__(self, path: Path):
        w = json.loads(path.read_text())
        self.tones = w["tones"]
        self.mean, self.scale = np.array(w["mean"]), np.array(w["scale"])
        self.scale[self.scale == 0] = 1
        self.nets = [(np.array(m["hidden"]["weights"]), np.array(m["hidden"]["bias"]),
                      np.array(m["output"]["weights"]), np.array(m["output"]["bias"])) for m in w["members"]]

    def chances(self, X: np.ndarray) -> np.ndarray:
        x = (X - self.mean) / self.scale
        total = 0
        for w1, b1, w2, b2 in self.nets:
            z = np.maximum(0, x @ w1.T + b1) @ w2.T + b2
            e = np.exp(z - z.max(axis=1, keepdims=True))
            total = total + e / e.sum(axis=1, keepdims=True)
        return total / len(self.nets)


def judged(judge, records, ranges):
    """Per record and take: (heard, chance of the natives' tone, chance of the written tone) at the 一 / 不."""
    rows = []
    for rec in records:
        rng = ranges[rec["spk"]]
        k = rec["k"]
        for name, take in [("native", rec["take"])] + list(rec["variants"].items()):
            if take is None or len(take.syllables) != rec["n"]:
                rows.append(dict(rec=rec, name=name, heard=None))
                continue
            nz = E.normalize(take, rng)
            # `features` re-applies 3 + 3 to what it is given; the said tones have no 3 + 3 left, so the neighbours'
            # inputs are the tones as natives say them, 一 / 不 included (as `ToneSandhi.surface` gives the phone).
            f = np.array([J.features(nz, rec["said"], k, "alone")], np.float32)
            p = judge.chances(f)[0]
            col = {t: i for i, t in enumerate(judge.tones)}
            rows.append(dict(rec=rec, name=name, heard=judge.tones[int(p.argmax())],
                             p_said=float(p[col[rec["said"][k]]]), p_written=float(p[col[rec["tones"][k]]])))
    return rows


def spoken(row) -> str:
    rec = row["rec"]
    if row["heard"] is None:
        return "unjudged"
    if row["heard"] == rec["said"][rec["k"]]:
        return "made"
    if row["heard"] == rec["tones"][rec["k"]] and row["p_said"] < SPOKEN_LINE:
        return "not made"
    return "unclear"


def report(rows, out: Path | None = None):
    groups = defaultdict(list)
    for row in rows:
        rec = row["rec"]
        rule = f"{rec['ch']} → {rec['said'][rec['k']]}"
        groups[(rule, row["name"])].append(row)
        groups[("all", row["name"])].append(row)
    result = {}
    print(" rule      take          n     made  not made  unclear  unjudged   heard (shares)")
    for (rule, name), rs in sorted(groups.items()):
        c = Counter(spoken(r) for r in rs)
        heard = Counter(r["heard"] for r in rs if r["heard"] is not None)
        judged_n = sum(heard.values()) or 1
        share = {t: round(100 * v / judged_n, 1) for t, v in sorted(heard.items())}
        result[f"{rule} / {name}"] = dict(n=len(rs), **{k: round(100 * c[k] / judged_n, 1)
                                                         for k in ("made", "not made", "unclear")},
                                          unjudged=c["unjudged"], heard=share)
        print(f" {rule:8s}  {name:12s} {len(rs):5d}  {100 * c['made'] / judged_n:6.1f}%  {100 * c['not made'] / judged_n:6.1f}%"
              f"  {100 * c['unclear'] / judged_n:6.1f}%  {c['unjudged']:6d}    {share}")
    if out:
        out.write_text(json.dumps(result, ensure_ascii=False, indent=1))
    return result


def main():
    if sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                int(sys.argv[6]) if len(sys.argv) > 6 else 2, int(sys.argv[7]) if len(sys.argv) > 7 else 6)
    elif sys.argv[1] == "judge":
        data = pickle.loads(Path(sys.argv[2]).read_bytes())
        rows = judged(AppJudge(Path(sys.argv[3])), data["records"], data["ranges"])
        report(rows, Path(sys.argv[4]) if len(sys.argv) > 4 else None)
    elif sys.argv[1] == "recheck":   # recheck <out.pkl> <aligned.jsonl>
        recheck(Path(sys.argv[2]), Path(sys.argv[3]))


def recheck(cache: Path, aligned: Path):
    """Drops the records whose tones as said no longer match `surface` on the whole sentence (the number and date
    characters gained their simplified forms after the first extraction: the aligner writes simplified characters)."""
    data = pickle.loads(cache.read_bytes())
    utts = {r["utt"] for r in data["records"]}
    said = {}
    for line in aligned.open():
        u = json.loads(line)
        if u["utt"] in utts:
            syl = u["syllables"]
            chars = "".join(s["char"] for s in syl)
            said[u["utt"]] = (chars, surface(chars, [G.tone_of(s["pinyin"]) for s in syl]))
    keep = []
    for r in data["records"]:
        chars, s = said[r["utt"]]
        spans = [i for i in range(len(chars) - r["n"] + 1) if chars[i:i + r["n"]] == r["chars"]]
        if any(s[i:i + r["n"]] == r["said"] for i in spans):
            keep.append(r)
    print(f"kept {len(keep)} of {len(data['records'])} records")
    data["records"] = keep
    cache.write_bytes(pickle.dumps(data))


if __name__ == "__main__":
    main()
