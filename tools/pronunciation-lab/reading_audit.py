"""Which readings make the gate stop Taiwanese natives? (2026-12-08)

The gate checks each syllable against the tone in its reading (the server's `sentence-readings.server.ts` /
`tw-reading.server.ts`: pinyin-pro, then the Taiwan tables). Where the reading is the mainland one, a native saying
the Taiwan tone is stopped. This runs the app's tone judge (`ToneJudge.json` with the dip rule, line 0.05) over every
judged syllable of the Common Voice zh-TW gate tokens (speakers born in Taiwan; CC0; the clips stay in the lab, only
totals leave it) and lists the character + written tone pairs the natives are stopped on most — candidates to check in
the MOE dictionary, never changed on this list alone. Then it measures the readings changed after checking them
(`FIXES`, the same as `TaiwanReading.swift` and the server's tables): the share stopped before and after.

    python -I reading_audit.py <content.txt> <cv gate cache.pkl> [more caches...]     # results/reading_audit.json

The corpus's content.txt (each clip's simplified characters and pinyin) gives the whole sentence around a token: the
simplified 只 is both 只 (only, zhǐ) and the measure word 隻 (zhī), told apart by the character before it.
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402

APP = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation"
RESULTS = HERE / "results" / "reading_audit.json"
LINE = 0.05


MEASURE_BEFORE = set("一二两三四五六七八九十几这那每半某整多猪船")  # 豬隻・船隻 are zhī too


def sentence_around(sentences: dict, r: dict) -> tuple[str, int] | None:
    """The clip's whole sentence and where the token starts in it (the first place its characters appear)."""
    s = sentences.get(r["utt"])
    if s is None:
        return None
    at = s.find(r["chars"])
    return (s, at) if at >= 0 else None


def fixed_tone(chars: str, k: int, tone: int) -> int | None:
    """`TaiwanReading.fixes` on the aligner's simplified characters (the whole sentence): the Taiwan tone, or None
    when unchanged."""
    c = chars[k]
    prev = chars[k - 1] if k > 0 else ""
    nxt = chars[k + 1] if k + 1 < len(chars) else ""
    if c == "筑" and tone == 4:
        return 2
    if c == "栅" and tone == 1:
        return 4
    if c == "识" and tone == 2:
        return 4
    if c == "质" and tone == 4 and prev != "人" and nxt != "押":
        return 2
    if c == "差" and tone == 4 and prev == "价":
        return 1
    # 只 (only, zhǐ); the simplified 只 is also the measure word 隻 (zhī) after a number, 這 / 那 / 每, 豬 or 船.
    if c == "只" and tone == 1 and prev not in MEASURE_BEFORE:
        return 3
    return None


def main():
    judge = AppJudge(APP / "ToneJudge.json")
    pairs = defaultdict(list)          # (char, written tone) → (stopped, heard, speaker)
    fixes = defaultdict(lambda: dict(before=[], after=[], spk=set()))
    sentences = {}
    for line in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines():
        utt, *rest = line.split()
        sentences[utt] = "".join(rest[0::2])
    for path in sys.argv[2:]:
        data = pickle.loads(Path(path).read_bytes())
        ranges = data["ranges"]
        for r in data["records"]:
            take = r["take"]
            if r["spk"] not in ranges or take is None or len(take.syllables) != r["n"]:
                continue
            nz = E.normalize(take, ranges[r["spk"]])
            said = E.surface(r["tones"])
            for k in judged_syllables(r["tones"], said):
                p = judge.chances(features(nz, r["tones"], k, r["pos"]))
                want = with_dip(p[said[k]], nz[k].levels, said[k])
                pairs[(r["chars"][k], said[k])].append((want < LINE, max(p, key=p.get), r["spk"]))
                around = sentence_around(sentences, r)
                t = fixed_tone(around[0], around[1] + k, r["tones"][k]) if around else None
                if t is None:
                    continue
                tones = list(r["tones"])
                tones[k] = t
                said2 = E.surface(tones)
                p2 = judge.chances(features(nz, tones, k, r["pos"]))
                want2 = with_dip(p2[said2[k]], nz[k].levels, said2[k])
                f = fixes[f"{r['chars'][k]}{r['tones'][k]}→{t}"]
                f["before"].append(want < LINE)
                f["after"].append(want2 < LINE)
                f["spk"].add(r["spk"])
    every = [s for v in pairs.values() for s, *_ in v]
    out = dict(syllables=len(every), stopped=round(100 * float(np.mean(every)), 1), candidates=[], fixes={})
    print(f"syllables {len(every)}, stopped {out['stopped']} %")
    rows = []
    for (ch, t), v in pairs.items():
        speakers = {s for *_, s in v}
        if len(v) < 6 or len(speakers) < 4:
            continue
        heard = defaultdict(int)
        for _, h, _ in v:
            heard[h] += 1
        top = max(heard, key=heard.get)
        rows.append(dict(char=ch, tone=t, n=len(v), speakers=len(speakers),
                         stopped=round(100 * float(np.mean([s for s, *_ in v])), 1),
                         heard_most=top, heard_most_share=round(100 * heard[top] / len(v), 1)))
    rows.sort(key=lambda r: -r["stopped"])
    out["candidates"] = rows[:40]
    print("\n most stopped (character, written tone): n, speakers, stopped, heard most")
    for r in rows[:25]:
        print(f"  {r['char']}{r['tone']}  n={r['n']:3d} spk={r['speakers']:3d}  {r['stopped']:5.1f} %"
              f"   {r['heard_most']} ({r['heard_most_share']} %)")
    print("\n readings changed after checking the MOE dictionary: stopped before → after")
    for name, f in sorted(fixes.items()):
        b, a = 100 * float(np.mean(f["before"])), 100 * float(np.mean(f["after"]))
        out["fixes"][name] = dict(n=len(f["before"]), speakers=len(f["spk"]), before=round(b, 1), after=round(a, 1))
        print(f"  {name}  n={len(f['before']):3d} spk={len(f['spk']):3d}  {b:5.1f} % → {a:5.1f} %")
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
