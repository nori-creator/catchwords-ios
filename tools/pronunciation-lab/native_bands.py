"""Bands from real Taiwanese voices instead of one AI-voice take (`NativeReference.swift`; 2026-12-09)

The detailed result (score, hexagon, chart band, fixes) compares the learner with a band. Until natives record a word,
that band is one take of the app's AI voice. `cv_gate_eval.py` found that a one-take band passes only 77 % of right
words said alone, a 24-speaker band 94 %. Here: which band to bundle so every word gets natives' range without anyone
recording it.

Data: `cv_gate_eval.py extract`'s cache — Common Voice zh-TW speakers born in Taiwan (325, CC0; clips stay in the lab,
only these totals and the bundled aggregate leave it). Tokens are the first / last 1–3 syllables of a sentence and short
sentences whole; the variants are the token re-said (WORLD) as a word alone: right, one tone wrong, one tone a near miss.

Bands, always without the judged speaker (5 speaker folds):
- **single**: one other speaker's take of the same tones, same length, at a sentence's end (the AI voice's situation:
  one person, one take).
- **pattern-end**: every other speaker's takes of the same tones as said (3 + 3 → 2 + 3), same length, at a sentence's
  end or a short sentence whole — the closest to a word said alone.
- **pattern-all**: also the sentence starts.
- **hybrid**: pattern-end's pitch (levels, their spread, slope) with the single take's timing and loudness — what the
  app can do (pitch from the bundle, timing from the AI voice's take of this very word: its own sounds set its length).

Read on the judged speaker's tokens: right (their own take; the word said alone), near, wrong. A pitch fix is what
`SpeakDiagnosis` shows: a syllable (not neutral) whose pitch part (height and movement) is under 0.80.

Outcome (2026-12-09): no band of natives fits a word said alone well enough to bundle — their takes at a sentence's
end are lowered by the end (a 1st tone at 2.5 of 5, a 2nd that falls), the re-said-alone takes carry the lab's own
textbook shapes, not the natives'. What decides a fix is whether a Taiwanese ear hears the tone (`ToneJudge`, learned
from these speakers): `ProsodyScore.heard` (`judged`, `cns-judged`, `totals`).

    python -I native_bands.py report <cache.pkl>
    python -I native_bands.py cns <cache.pkl> <cns.pkl>              # 全字庫 syllables said alone
    python -I native_bands.py judged <cache.pkl> <judge rows.pkl>    # fixes from the judge (out-of-fold chances)
    python -I native_bands.py cns-judged <cns.pkl>                   # the same with the app's judge on 全字庫
    python -I native_bands.py totals <cache.pkl> <judge rows.pkl>    # the word's score after `heard`
    python -I native_bands.py export <cache.pkl> <out.json>          # the band per tone pattern (not bundled)
    python -I native_bands.py ompal <edge_tokens.pkl> <labels.json>  # real learners, teachers' marks (OMPAL)
    python -I native_bands.py progress                               # does the score show a learner getting better
"""
from __future__ import annotations

import json
import math
import pickle
import sys
from collections import defaultdict
from dataclasses import replace
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402

FOLDS = 5
PITCH_OK = 0.80
W_H, W_M = E.WEIGHTS[0], E.WEIGHTS[1]
END = ("last", "alone")
RESULTS = HERE / "results" / "native_bands.json"


def key(tones) -> str:
    return "-".join(str(t) for t in E.surface(tones))


def fold_of(spk: str, speakers: list[str]) -> int:
    return speakers.index(spk) % FOLDS


def norm(rec, ranges, take=None):
    t = take if take is not None else rec["take"]
    if t is None or not t.syllables or len(t.syllables) != rec["n"]:
        return None
    return E.normalize(t, ranges[rec["spk"]])


def pitch_parts(sc: E.Score):
    return [(W_H * s.height + W_M * s.movement) / (W_H + W_M) for s in sc.syllables]


def hybrid(pitch: E.Band, timing: E.Band) -> E.Band:
    syl = [replace(t, levels=p.levels, level_sd=p.level_sd, slope=p.slope, slope_sd=p.slope_sd)
           for p, t in zip(pitch.syllables, timing.syllables)]
    return E.Band(syl, timing.takes, timing.word_duration, timing.word_duration_log2_sd)


def report(cache: Path):
    data = pickle.loads(cache.read_bytes())
    ranges, recs = data["ranges"], data["records"]
    speakers = sorted(ranges)
    r = np.random.default_rng(11)
    # the normalized native takes by (fold, tone pattern, place)
    pool = defaultdict(list)
    alone = defaultdict(list)      # the careful said-alone re-saying of each token (word_right)
    for rec in recs:
        f, k = fold_of(rec["spk"], speakers), key(rec["tones"])
        nt = norm(rec, ranges)
        if nt is not None:
            pool[(f, k, rec["pos"] in END)].append((rec["spk"], nt))
        wr = (rec.get("variants") or {}).get("word_right")
        if wr is not None and rec["pos"] in END:
            na = norm(rec, ranges, wr)
            if na is not None:
                alone[(f, k)].append((rec["spk"], na))

    def others_alone(f, k):
        return [x for g in range(FOLDS) if g != f for x in alone.get((g, k), [])]

    def others(f, k, end_only):
        out = []
        for g in range(FOLDS):
            if g == f:
                continue
            out += pool.get((g, k, True), [])
            if not end_only:
                out += pool.get((g, k, False), [])
        return out

    band_cache = {}

    def bands(f, k):
        if (f, k) in band_cache:
            return band_cache[(f, k)]
        end = others(f, k, True)
        allp = others(f, k, False)
        out = {}
        if len(end) >= 2:
            out["pattern-end"] = E.make_band([t for _, t in end])
        if len(allp) >= 2:
            out["pattern-all"] = E.make_band([t for _, t in allp])
        al = others_alone(f, k)
        if len(al) >= 2:
            out["pattern-alone"] = E.make_band([t for _, t in al])
            out["pattern-mix"] = E.make_band([t for _, t in end + al])
        band_cache[(f, k)] = out
        return out

    stats = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    for rec in recs:
        if rec["pos"] not in END:
            continue
        f = fold_of(rec["spk"], speakers)
        k = key(rec["tones"])
        pb = bands(f, k)
        end = others(f, k, True)
        if "pattern-end" not in pb or not end:
            continue
        single_take = end[int(r.integers(len(end)))][1]
        single = E.make_band([single_take])
        al = others_alone(f, k)
        single_alone = E.make_band([al[int(r.integers(len(al)))][1]]) if al else None
        cands = {"single": single, "single-alone": single_alone, "pattern-end": pb["pattern-end"],
                 "pattern-all": pb.get("pattern-all"), "pattern-alone": pb.get("pattern-alone"),
                 "pattern-mix": pb.get("pattern-mix"),
                 "hybrid-mix": hybrid(pb["pattern-mix"], single_alone) if single_alone and pb.get("pattern-mix") else None}
        said = E.surface(rec["tones"])
        items = [("native", norm(rec, ranges), None)]
        v = rec.get("variants") or {}
        for name in ("word_right", "word_near", "word_wrong"):
            if v.get(name) is not None:
                items.append((name, norm(rec, ranges, v[name]), rec.get("at")))
        for item, nt, at in items:
            if nt is None:
                continue
            pair = (cands.get("pattern-alone"), cands.get("pattern-end"))
            for bname, band in list(cands.items()) + [("either", pair)]:
                if band is None or (bname == "either" and None in pair):
                    continue
                if bname == "either":
                    sa, se = E.score(nt, pair[0]), E.score(nt, pair[1])
                    if sa is None or se is None:
                        continue
                    pa, pe = pitch_parts(sa), pitch_parts(se)
                    parts = [max(a, b) for a, b in zip(pa, pe)]
                    sc = sa if sa.total >= se.total else se
                else:
                    sc = E.score(nt, band)
                    if sc is None:
                        continue
                    parts = pitch_parts(sc)
                fixable = [i for i in range(len(parts)) if said[i] != 5]
                any_fix = any(parts[i] < PITCH_OK for i in fixable)
                s = stats[bname][item]
                s["total"].append(sc.total)
                s["any_fix"].append(any_fix)
                s["n"].append(rec["n"])
                s["pos"].append(rec["pos"])
                if at is not None and said[at] != 5:
                    s["at_fix"].append(parts[at] < PITCH_OK)
                    others_ok = [parts[i] < PITCH_OK for i in fixable if i != at]
                    s["elsewhere_fix"].append(any(others_ok))
    out = {}
    order = ["single", "single-alone", "pattern-end", "pattern-all", "pattern-alone", "pattern-mix", "hybrid-mix", "either"]
    print("band          item         n     total≥85  any pitch fix  fix at the changed syllable  fix elsewhere")
    for bname in order:
        out[bname] = {}
        for item in ("native", "word_right", "word_near", "word_wrong"):
            s = stats[bname][item]
            if not s["total"]:
                continue
            row = dict(n=len(s["total"]), good=float(np.mean(np.array(s["total"]) >= 85)),
                       any_fix=float(np.mean(s["any_fix"])),
                       at_fix=float(np.mean(s["at_fix"])) if s["at_fix"] else None,
                       elsewhere_fix=float(np.mean(s["elsewhere_fix"])) if s["elsewhere_fix"] else None,
                       by_length={str(n): float(np.mean([a for a, m in zip(s["any_fix"], s["n"]) if m == n]))
                                  for n in sorted(set(s["n"]))},
                       by_place={p: float(np.mean([a for a, q in zip(s["any_fix"], s["pos"]) if q == p]))
                                 for p in sorted(set(s["pos"]))})
            out[bname][item] = row
            at = f"{row['at_fix']:.1%}" if row["at_fix"] is not None else "-"
            el = f"{row['elsewhere_fix']:.1%}" if row["elsewhere_fix"] is not None else "-"
            print(f"{bname:13s} {item:11s} {row['n']:6d}  {row['good']:7.1%}  {row['any_fix']:12.1%}  {at:>26s}  {el:>12s}")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "report":
        report(Path(sys.argv[2]))


def cns(cache: Path, cns_cache: Path):
    """Real Taiwanese syllables said alone (全字庫, a woman and a man; not in Common Voice, so every CV speaker can make
    the band): how often a right one gets a pitch fix, and how often one re-said as another tone (WORLD) gets one."""
    data = pickle.loads(cache.read_bytes())
    ranges, recs = data["ranges"], data["records"]
    c = pickle.loads(cns_cache.read_bytes())
    r = np.random.default_rng(5)
    end, alone = defaultdict(list), defaultdict(list)
    for rec in recs:
        if rec["n"] != 1 or rec["pos"] not in END:
            continue
        k = key(rec["tones"])
        nt = norm(rec, ranges)
        if nt is not None:
            end[k].append(nt)
        wr = (rec.get("variants") or {}).get("word_right")
        if wr is not None:
            na = norm(rec, ranges, wr)
            if na is not None:
                alone[k].append(na)
    bands = {}
    for k in end:
        bands[k] = {"pattern-end": E.make_band(end[k]), "pattern-alone": E.make_band(alone[k]),
                    "pattern-mix": E.make_band(end[k] + alone[k])}
    out = defaultdict(lambda: defaultdict(list))
    for rec in c["records"]:
        k = key(rec["tones"])
        if k not in bands:
            continue
        right = norm(rec, c["ranges"])
        wrong = norm(rec, c["ranges"], rec["variants"].get("word_wrong"))
        cand = dict(bands[k])
        cand["single-alone"] = E.make_band([alone[k][int(r.integers(len(alone[k])))]])
        for item, nt in (("right", right), ("wrong", wrong)):
            if nt is None:
                continue
            for b, band in cand.items():
                sc = E.score(nt, band)
                if sc is not None:
                    out[b][item].append(pitch_parts(sc)[0] < PITCH_OK)
                    out[b][item + "_t" + k].append(pitch_parts(sc)[0] < PITCH_OK)
    print("全字庫 (2 real speakers, syllables said alone): pitch fix on right / on another tone")
    res = {}
    for b in ("single-alone", "pattern-end", "pattern-alone", "pattern-mix"):
        res[b] = {i: float(np.mean(v)) for i, v in out[b].items()}
        tones = " ".join(f"T{t} {np.mean(out[b]['right_t' + str(t)]):.0%}/{np.mean(out[b]['wrong_t' + str(t)]):.0%}"
                         for t in range(1, 5))
        print(f"{b:14s} right {res[b]['right']:.1%}  wrong {res[b]['wrong']:.1%}   {tones}")
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["cns"] = res
    RESULTS.write_text(json.dumps(saved, indent=1))


if __name__ == "__main__" and sys.argv[1] == "cns":
    cns(Path(sys.argv[2]), Path(sys.argv[3]))


def judged(cache: Path, rows_pkl: Path):
    """Fixes from the tone judge (`ToneJudge`, learned from the natives) instead of, or with, the band. `rows_pkl`:
    `cv_tone_judge.py`'s out-of-fold chances (each syllable's chance of the tone natives say there, from a judge that
    never heard the speaker), joined to the cache's tokens in order."""
    data = pickle.loads(cache.read_bytes())
    ranges, recs = data["ranges"], data["records"]
    speakers = sorted(ranges)
    rows = pickle.loads(rows_pkl.read_bytes())
    queue = defaultdict(list)
    for row in rows:
        queue[(row["spk"], row["n"], row["pos"], tuple(row["tones"]), row["at"], row["said"])].append(row)
    for q in queue.values():
        q.reverse()
    # the pattern-mix bands, without the judged speaker's fold
    pool, alone = defaultdict(list), defaultdict(list)
    for rec in recs:
        if rec["pos"] not in END:
            continue
        f, k = fold_of(rec["spk"], speakers), key(rec["tones"])
        nt = norm(rec, ranges)
        if nt is not None:
            pool[(f, k)].append(nt)
        wr = (rec.get("variants") or {}).get("word_right")
        if wr is not None:
            na = norm(rec, ranges, wr)
            if na is not None:
                alone[(f, k)].append(na)
    mix = {}
    r = np.random.default_rng(3)
    taus = (0.05, 0.1, 0.2, 0.3, 0.5)
    stats = defaultdict(lambda: defaultdict(list))
    joined = 0
    for rec in recs:
        q = queue.get((rec["spk"], rec["n"], rec["pos"], tuple(rec["tones"]), rec.get("at"), rec.get("said")))
        if not q:
            continue
        row = q.pop()
        joined += 1
        if rec["pos"] not in END:
            continue
        f, k = fold_of(rec["spk"], speakers), key(rec["tones"])
        if (f, k) not in mix:
            takes = [t for g in range(FOLDS) if g != f for t in pool.get((g, k), []) + alone.get((g, k), [])]
            mix[(f, k)] = E.make_band(takes) if len(takes) >= 2 else None
        band = mix[(f, k)]
        al = [t for g in range(FOLDS) if g != f for t in alone.get((g, k), [])]
        single = E.make_band([al[int(r.integers(len(al)))]]) if al else None
        said = E.surface(rec["tones"])
        fixable = [i for i in range(rec["n"]) if said[i] != 5]
        changed = [said[i] != rec["tones"][i] for i in range(rec["n"])]
        v = rec.get("variants") or {}
        for item in ("native", "word_right", "word_near", "word_wrong"):
            p = row["p"].get(item)
            take = rec["take"] if item == "native" else v.get(item)
            if p is None or take is None:
                continue
            nt = norm(rec, ranges, take)
            parts = pitch_parts(E.score(nt, band)) if (band is not None and nt is not None) else None
            one = pitch_parts(E.score(nt, single)) if (single is not None and nt is not None) else None
            at = rec.get("at") if item != "native" else None
            if one is not None:   # before: the one-take band for every syllable
                s = stats[("one take (before)", 0)]
                flag = [x < PITCH_OK for x in one]
                s[item].append(any(flag[i] for i in fixable))
                if at is not None and said[at] != 5:
                    s[item + "@"].append(flag[at])
            for tau in taus:
                for rule in ("judge", "band&judge", "app"):
                    if rule == "band&judge" and parts is None or rule == "app" and one is None:
                        continue
                    if rule == "app":   # ProsodyScore.heard: the judge, but the one-take band where natives change
                        flag = [(one[i] < PITCH_OK) if changed[i] else (p[i] < tau) for i in range(rec["n"])]
                    else:
                        flag = [p[i] < tau and (rule == "judge" or parts[i] < PITCH_OK) for i in range(rec["n"])]
                    s = stats[(rule, tau)]
                    s[item].append(any(flag[i] for i in fixable))
                    if at is not None and said[at] != 5:
                        s[item + "@"].append(flag[at])
    print(f"joined {joined} of {len(rows)} judge rows")
    print("rule          line   native  right(any) near@  wrong@   (any = a fix anywhere; @ = at the changed syllable)")
    out = {}
    for (rule, tau), s in sorted(stats.items()):
        r = {i: float(np.mean(v)) for i, v in s.items()}
        out[f"{rule} {tau}"] = r
        print(f"{rule:12s} {tau:5.2f}  {r['native']:6.1%}  {r['word_right']:8.1%}  {r['word_near@']:5.1%}  {r['word_wrong@']:5.1%}"
              f"   near(any) {r['word_near']:.1%}  wrong(any) {r['word_wrong']:.1%}")
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["judged"] = out
    RESULTS.write_text(json.dumps(saved, indent=1))


if __name__ == "__main__" and sys.argv[1] == "judged":
    judged(Path(sys.argv[2]), Path(sys.argv[3]))


def cns_judged(cns_cache: Path):
    """The app's judge (`ToneJudge.json` and the dip rule, as the phone runs them) on the 全字庫 syllables: how often a
    right one, and one re-said as another tone, comes under each line (a fix)."""
    from careful_third import with_dip
    from citation_eval import APP_JUDGE, AppJudge
    from cv_tone_judge import features
    judge = AppJudge(APP_JUDGE)
    c = pickle.loads(cns_cache.read_bytes())
    taus = (0.05, 0.1, 0.2, 0.3, 0.5)
    out = defaultdict(list)
    for rec in c["records"]:
        tone = rec["tones"][0]
        for item, take in (("right", rec["take"]), ("wrong", rec["variants"].get("word_wrong"))):
            nt = norm(rec, c["ranges"], take)
            if nt is None:
                continue
            p = with_dip(judge.chances(features(nt, rec["tones"], 0)).get(tone, 0.0), nt[0].levels, tone)
            for tau in taus:
                out[(item, tau)].append(p < tau)
                out[(item, tau, tone)].append(p < tau)
    res = {}
    print("全字庫 with the app's judge: fixes on right / on another tone")
    for tau in taus:
        res[str(tau)] = dict(right=float(np.mean(out[("right", tau)])), wrong=float(np.mean(out[("wrong", tau)])))
        tones = " ".join(f"T{t} {np.mean(out[('right', tau, t)]):.0%}/{np.mean(out[('wrong', tau, t)]):.0%}" for t in range(1, 5))
        print(f"line {tau:4.2f}  right {res[str(tau)]['right']:.1%}  wrong {res[str(tau)]['wrong']:.1%}   {tones}")
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["cns_judged"] = res
    RESULTS.write_text(json.dumps(saved, indent=1))


if __name__ == "__main__" and sys.argv[1] == "cns-judged":
    cns_judged(Path(sys.argv[2]))


MIN_TAKES = 12
MIN_SPEAKERS = 8


def export(cache: Path, out: Path):
    """`NativePatternBands.json`: for each tone pattern as said (1–3 syllables), the band of every speaker's takes at
    a sentence's end and the same takes re-said as a word alone (`pattern-mix`) — aggregates only, no take, clip or
    speaker. Patterns with fewer than `MIN_TAKES` takes or `MIN_SPEAKERS` speakers are left out (the AI voice's band)."""
    data = pickle.loads(cache.read_bytes())
    ranges, recs = data["ranges"], data["records"]
    takes, spk = defaultdict(list), defaultdict(set)
    for rec in recs:
        if rec["pos"] not in END:
            continue
        k = key(rec["tones"])
        for t in (rec["take"], (rec.get("variants") or {}).get("word_right")):
            nt = norm(rec, ranges, t) if t is not None else None
            if nt is not None:
                takes[k].append(nt)
                spk[k].add(rec["spk"])
    r3 = lambda v: round(float(v), 3)  # noqa: E731
    patterns = {}
    for k in sorted(takes, key=lambda s: (s.count("-"), s)):
        if len(takes[k]) < MIN_TAKES or len(spk[k]) < MIN_SPEAKERS:
            continue
        b = E.make_band(takes[k])
        patterns[k] = dict(
            takes=b.takes, speakers=len(spk[k]), wordDuration=r3(b.word_duration),
            wordDurationLog2SD=r3(b.word_duration_log2_sd),
            syllables=[dict(levels=[r3(x) for x in s.levels], levelSD=[r3(x) for x in s.level_sd],
                            loudness=[r3(x) for x in s.loudness], loudnessSD=[r3(x) for x in s.loudness_sd],
                            share=r3(s.share), shareSD=r3(s.share_sd), duration=r3(s.duration),
                            meanLoudness=r3(s.mean_loudness), meanLoudnessSD=r3(s.mean_loudness_sd),
                            slope=r3(s.slope), slopeSD=r3(s.slope_sd), start=r3(s.start), end=r3(s.end))
                       for s in b.syllables])
    doc = dict(
        about="Common Voice zh-TW speakers born in Taiwan (CC0): each tone pattern as said, at a sentence's end and "
              "re-said as a word alone. tools/pronunciation-lab/native_bands.py",
        speakers=len({x for v in spk.values() for x in v}), patterns=patterns)
    out.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")))
    lengths = defaultdict(int)
    for k in patterns:
        lengths[k.count("-") + 1] += 1
    print(f"{len(patterns)} patterns ({dict(lengths)}), {out.stat().st_size // 1024} KB; "
          f"left out: {sorted(k for k in takes if k not in patterns)}")


if __name__ == "__main__" and sys.argv[1] == "export":
    export(Path(sys.argv[2]), Path(sys.argv[3]))


HEARD_LINE, HEARD_FLOOR = 0.2, 0.85


def lift(x: float) -> float:
    """A heard-right syllable's height or movement: the whole 0–1 onto PITCH_OK–1, in order (`ProsodyScore.lift`).
    Under the fix line it climbs slowly to HEARD_FLOOR, over it it keeps most of its steps — a learner who gets closer
    to the natives always sees the number go up, and a tone heard right is never a fix."""
    if x < PITCH_OK:
        return PITCH_OK + (HEARD_FLOOR - PITCH_OK) * max(0.0, x) / PITCH_OK
    return HEARD_FLOOR + (1 - HEARD_FLOOR) * (min(1.0, x) - PITCH_OK) / (1 - PITCH_OK)


def heard(sc: E.Score, p: list[float], tones: list[int], even: bool = True) -> E.Score:
    """`ProsodyScore.heard`: a syllable heard as the tone wanted is lifted over the fix line, one that is not is held
    under it; light syllables and those natives change (3 + 3) keep the band's word. `even=False`: the first version
    (2026-12-09 morning), which put every heard-right syllable under the line at 0.82 — flat, and a drop at 0.80."""
    import copy
    said = E.surface(tones)
    rows = copy.deepcopy(sc.syllables)
    for k, s in enumerate(rows):
        if said[k] == 5 or tones[k] == 5 or said[k] != tones[k]:
            continue
        part = (W_H * s.height + W_M * s.movement) / (W_H + W_M)
        if p[k] >= HEARD_LINE and even:
            s.height, s.movement = lift(s.height), lift(s.movement)
        elif p[k] >= HEARD_LINE:
            if part >= PITCH_OK:
                continue
            g = (1 - 0.82) / max(1 - part, 1e-6)
            s.height, s.movement = 1 - (1 - s.height) * g, 1 - (1 - s.movement) * g
        else:
            cap = 0.5 + 0.28 * max(0.0, p[k]) / HEARD_LINE
            if part <= cap:
                continue
            s.height, s.movement = s.height * cap / part, s.movement * cap / part
        w = E.WEIGHTS
        total = 100 * (w[0] * s.height + w[1] * s.movement + w[2] * s.length + w[3] * s.loudness)
        pf = min(s.height, s.movement)
        if pf < 0.5:
            total = min(total, 60 + 50 * pf)
        s.total = E.rnd(total)
    return E.Score(rows, E.rnd(sum(r.total for r in rows) / len(rows)), sc.pitch, sc.length, sc.loudness)


def widen(single: E.Band, natives: E.Band) -> E.Band:
    """One take's centre with the natives' spread for the pattern (each point's SD and the slope's, never narrower
    than the one take's floor)."""
    syl = [replace(s, level_sd=[max(a, b) for a, b in zip(s.level_sd, n.level_sd)], slope_sd=max(s.slope_sd, n.slope_sd))
           for s, n in zip(single.syllables, natives.syllables)]
    return E.Band(syl, single.takes, single.word_duration, single.word_duration_log2_sd)


def totals(cache: Path, rows_pkl: Path):
    """The word's score (the big number) after `heard`, with the AI voice's situation (one careful take) as the band,
    alone or widened by the natives' spread at sentence ends — on words said alone (right / near / wrong)."""
    data = pickle.loads(cache.read_bytes())
    ranges, recs = data["ranges"], data["records"]
    speakers = sorted(ranges)
    rows = pickle.loads(rows_pkl.read_bytes())
    queue = defaultdict(list)
    for row in rows:
        queue[(row["spk"], row["n"], row["pos"], tuple(row["tones"]), row["at"], row["said"])].append(row)
    for q in queue.values():
        q.reverse()
    end, alone = defaultdict(list), defaultdict(list)
    for rec in recs:
        if rec["pos"] not in END:
            continue
        f, k = fold_of(rec["spk"], speakers), key(rec["tones"])
        nt = norm(rec, ranges)
        if nt is not None:
            end[(f, k)].append(nt)
        wr = (rec.get("variants") or {}).get("word_right")
        na = norm(rec, ranges, wr) if wr is not None else None
        if na is not None:
            alone[(f, k)].append(na)
    r = np.random.default_rng(3)
    stats = defaultdict(lambda: defaultdict(list))
    for rec in recs:
        q = queue.get((rec["spk"], rec["n"], rec["pos"], tuple(rec["tones"]), rec.get("at"), rec.get("said")))
        if not q:
            continue
        row = q.pop()
        if rec["pos"] not in END:
            continue
        f, k = fold_of(rec["spk"], speakers), key(rec["tones"])
        al = [t for g in range(FOLDS) if g != f for t in alone.get((g, k), [])]
        en = [t for g in range(FOLDS) if g != f for t in end.get((g, k), [])]
        if not al or len(en) < 2:
            continue
        single = E.make_band([al[int(r.integers(len(al)))]])
        bands = {"one take": single, "one take, natives' spread": widen(single, E.make_band(en))}
        said = E.surface(rec["tones"])
        v = rec.get("variants") or {}
        for item in ("word_right", "word_near", "word_wrong"):
            p, take = row["p"].get(item), v.get(item)
            nt = norm(rec, ranges, take) if take is not None else None
            if p is None or nt is None:
                continue
            for b, band in bands.items():
                sc = E.score(nt, band)
                if sc is None:
                    continue
                for adj, s2 in (("band", sc), ("heard", heard(sc, p, rec["tones"]))):
                    st = stats[(b, adj)]
                    st[item].append(s2.total)
    print("word said alone — mean score [share ≥ 85]   right / near / wrong")
    out = {}
    for (b, adj), st in stats.items():
        cells = {i: (float(np.mean(v)), float(np.mean(np.array(v) >= 85))) for i, v in st.items()}
        out[f"{b} / {adj}"] = cells
        print(f"{b:28s} {adj:6s} " + "  ".join(f"{cells[i][0]:5.1f} [{cells[i][1]:5.1%}]"
                                                for i in ("word_right", "word_near", "word_wrong")))
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["totals"] = out
    RESULTS.write_text(json.dumps(saved, indent=1))


if __name__ == "__main__" and sys.argv[1] == "totals":
    totals(Path(sys.argv[2]), Path(sys.argv[3]))


def ompal(edge_tokens: Path, labels_path: Path):
    """The fix rule on real learners: OMPAL (46 French-speaking learners, every syllable marked by three teachers;
    CC BY 4.0 — the clips stay in the lab), each sentence's first and last 1–3 syllables (`ompal_eval.py`'s cut). The
    band before: one native's take of the same syllables (the natives read the same sentences — one careful take, as
    the AI voice's). After: `ProsodyScore.heard`'s rule (the judge, line 0.2; the band where natives change a tone).
    Groups as `ompal_eval.groups`: teachers right (all three), teachers wrong (two or three), natives."""
    from careful_third import with_dip
    from citation_eval import APP_JUDGE, AppJudge
    from cv_tone_judge import features
    ranges, tokens = pickle.loads(edge_tokens.read_bytes())
    labels = json.loads(labels_path.read_text())
    judge = AppJudge(APP_JUDGE)
    natives = defaultdict(list)
    text = lambda t: labels.get(t["utt"], {}).get("text")  # noqa: E731 — the sentence read (natives read the same ones)
    for t in tokens:
        if labels.get(t["utt"], {}).get("native"):
            natives[(text(t), t["first"], len(t["tones"]))].append(t)
    r = np.random.default_rng(9)
    out = defaultdict(list)
    for t in tokens:
        lab = labels.get(t["utt"])
        if lab is None:
            continue
        n = len(t["tones"])
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        if lab["native"]:
            # one native read each sentence, so there is no second native's band: natives get the judge alone, on the
            # syllables said with their own tone (the ones the rule hands to the judge)
            for k in range(n):
                if said[k] == 5 or t["tones"][k] == 5 or said[k] != t["tones"][k]:
                    continue
                p = with_dip(judge.chances(features(nz, t["tones"], k, t["pos"])).get(said[k], 0.0), nz[k].levels, said[k])
                for line in (0.05, 0.1, 0.2, 0.3):
                    out[(f"heard {line}", "native")].append(p < line)
            continue
        others = natives.get((text(t), t["first"], n), [])
        if not others:
            continue
        ref = others[int(r.integers(len(others)))]
        band = E.make_band([E.normalize(ref["take"], ranges[ref["spk"]])])
        sc = E.score(nz, band)
        if sc is None:
            continue
        parts = pitch_parts(sc)
        for k in range(n):
            if said[k] == 5 or t["tones"][k] == 5:
                continue
            share = lab["syllables"][t["first"] + k]["tone"]
            group = "right" if share == 0 else "wrong" if share >= 2 / 3 else None
            if group is None:
                continue
            p = with_dip(judge.chances(features(nz, t["tones"], k, t["pos"])).get(said[k], 0.0), nz[k].levels, said[k])
            changed = said[k] != t["tones"][k]
            out[("band (before)", group)].append(parts[k] < PITCH_OK)
            for line in (0.05, 0.1, 0.2, 0.3):
                out[(f"heard {line}", group)].append(parts[k] < PITCH_OK if changed else p < line)
    res = {}
    print("OMPAL, a pitch fix on …            teachers right   teachers wrong   natives")
    for rule in ("band (before)", "heard 0.05", "heard 0.1", "heard 0.2", "heard 0.3"):
        row = {g: (float(np.mean(out[(rule, g)])) if out[(rule, g)] else float("nan"), len(out[(rule, g)]))
               for g in ("right", "wrong", "native")}
        res[rule] = row
        print(f"{rule:30s} " + "   ".join(f"{row[g][0]:6.1%} ({row[g][1]})" for g in ("right", "wrong", "native")))
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["ompal"] = res
    RESULTS.write_text(json.dumps(saved, indent=1))


def progress(learners: int = 24):
    """Visible progress (`improvement.py`'s cases: a Japanese speaker's typical mistake moved in six even steps to the
    native shape, 24 learners who each keep their voice and only the tone moves — `improvement.py` draws new learners
    at each step — a band from 3 natives): the moving syllable's score with the band alone, the first
    `heard` (flat at 0.82) and the even lift. Counted: the mean at each step and how often one learner's score falls
    from one step to the next."""
    import improvement as IM
    import synth as S
    from careful_third import with_dip
    from citation_eval import APP_JUDGE, AppJudge
    from cv_tone_judge import features
    judge = AppJudge(APP_JUDGE)
    rng = np.random.default_rng(7)
    words = dict(S.WORDS)
    natives_ = [S.random_speaker(rng, f"N{i}", i % 2 == 0) for i in range(3)]
    ranges_ = [E.SpeakerRange.from_glide([q for q in E.track(IM.frames(S.glide(n, rng))) if q is not None]) for n in natives_]
    rules = ("band", "flat", "even")
    res = {}
    for label, word, idx, mistake in IM.CASES:
        syls = words[word]
        tones = [t for _, _, t in syls]
        takes = []
        for spk, rr in zip(natives_, ranges_):
            for _ in range(2):
                x, _ = S.synthesize(spk, syls, tones, rng)
                t = E.analyze_frames(IM.frames(x), len(syls))
                if t:
                    takes.append(E.normalize(t, rr))
        band = E.make_band(takes)
        native = S.TONE_SHAPES[tones[idx]]
        per = {r: [[None] * IM.STEPS for _ in range(learners)] for r in rules}
        for step in range(IM.STEPS):
            w = step / (IM.STEPS - 1)
            for li in range(learners):
                rng_l = np.random.default_rng(1000 + li)     # each learner keeps their voice; only the tone moves
                spk = S.random_speaker(rng_l, f"L{li}", li % 2 == 0)
                spk.tone_bias = {t: [0.0] * len(v) for t, v in S.TONE_SHAPES.items()}
                g = S.glide(spk, rng_l)
                rr = E.SpeakerRange.from_glide([q for q in E.track(IM.frames(g)) if q is not None])
                x, _ = S.synthesize(spk, syls, tones, rng_l, shapes={idx: IM.blend(mistake, native, w)})
                t = E.analyze_frames(IM.frames(x), len(syls))
                if t is None or rr is None:
                    continue
                nz = E.normalize(t, rr)
                sc = E.score(nz, band)
                if sc is None:
                    continue
                said = E.surface(tones)
                p = [with_dip(judge.chances(features(nz, tones, k, "alone")).get(said[k], 0.0), nz[k].levels, said[k])
                     for k in range(len(tones))]
                per["band"][li][step] = sc.syllables[idx].total
                per["flat"][li][step] = heard(sc, p, tones, even=False).syllables[idx].total
                per["even"][li][step] = heard(sc, p, tones).syllables[idx].total
        print(label)
        row = {}
        for r in rules:
            means = [float(np.mean([v[s] for v in per[r] if v[s] is not None])) for s in range(IM.STEPS)]
            pairs = [(v[s], v[s + 1]) for v in per[r] for s in range(IM.STEPS - 1) if v[s] is not None and v[s + 1] is not None]
            falls = sum(b < a for a, b in pairs) / max(1, len(pairs))
            flat = sum(b == a for a, b in pairs) / max(1, len(pairs))
            row[r] = {"means": means, "falls": falls, "same": flat}
            print(f"  {r:5s} " + " ".join(f"{m:5.1f}" for m in means) + f"   下がる {falls:5.1%}  同じ {flat:5.1%}")
        res[label] = row
    saved = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    saved["progress"] = res
    RESULTS.write_text(json.dumps(saved, indent=1))


if __name__ == "__main__" and sys.argv[1] == "progress":
    progress()

if __name__ == "__main__" and sys.argv[1] == "ompal":
    ompal(Path(sys.argv[2]), Path(sys.argv[3]))
