"""Does the review gate stop a Taiwanese native's light 得 / 地 when the reading says dé / dì? (2026-12-08)

The sentence reader (`server/src/lib/sentence-readings.server.ts`) took the dictionary's readings for 得 after a verb
(跑得很快 pǎo dé hěn kuài) and 地 after a manner word (高興地笑 gāoxìng dì xiào). Natives say both light (˙ㄉㄜ in the MOE
dictionary). The gate checks the tone of every syllable of an answer up to 6 syllables against these readings
(`SpeakGate.toneMiss`), leaving out only the light (neutral) ones and the changed ones (3 + 3, 一, 不) — so with dé it
asks the tone judge for a 2nd where the learner rightly said a light de.

The fix is in the reader (`fixContext`: 得 after a verb, 地 after a listed manner word → de). This measures what it
changes, on Common Voice zh-TW speakers born in Taiwan (CC0; the clips stay in the lab, only totals leave it):

- **light**: the 得 / 地 the old reader wrote dé / dì and the new one writes de — natives say them light;
- **word**: the ones both write dé / dì (取得, 值得, 得到, 土地, 地方…) — natives say the full tone (the control).

Each token is the 得 / 地 with the syllable before and after (where there is one, and no 一 / 不), cut at the aligner's
boundaries, judged with the app's weights (`ToneJudge.json`, dip rule) as an answer said alone, as the gate does. The
number: the share the gate would stop (the chance of the written tone under its line, 0.05).

    python -I de_particle.py <cv dir> <aligned.jsonl> <ranges cache.pkl> <old readings.jsonl> <new readings.jsonl> [workers]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import SKIP, cut, load, tone_of  # noqa: E402
from cv_tone_judge import features  # noqa: E402

APP = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation"
LINE = 0.05
RESULTS = HERE / "results" / "de_particle.json"
PARTICLES = {"得": 2, "地": 4}


def han_readings(path: Path) -> dict[str, list[str | None]]:
    """Simplified Han characters of each sentence (as the aligner has them) → the reading of each."""
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        r = json.loads(line)
        units = [u for u in r["units"] if u.get("p")]
        key = "".join(u.get("s", u["c"]) for u in units)
        out[key] = [u["p"] for u in units]
    return out


def groups_of(utt, old, new) -> list[tuple[int, str, str]]:
    """(index, character, group) of each 得 / 地 after another syllable that the old reader wrote dé / dì."""
    syl = utt["syllables"]
    key = "".join(s["char"] for s in syl)
    if key not in old or key not in new or len(old[key]) != len(syl):
        return []
    out = []
    for i, s in enumerate(syl):
        ch = s["char"]
        if ch not in PARTICLES or i == 0 or tone_of(s["pinyin"]) != PARTICLES[ch]:
            continue
        after = new[key][i] or ""
        out.append((i, ch, "light" if after == "de" else "word"))
    return out


def speaker_tokens(args):
    spk, utts, cv, old, new = args
    out = []
    for u in utts:
        found = groups_of(u, old, new)
        if not found:
            continue
        x = load(cv / "test" / "wav" / spk / u["utt"])
        syl = u["syllables"]
        for i, ch, group in found:
            a, b = i - 1, min(i + 1, len(syl) - 1)
            window = syl[a:b + 1]
            if any(s["char"] in SKIP for s in window):
                continue
            n = len(window)
            take = E.analyze_frames(I.frames(cut(x, window[0]["start"], window[-1]["end"])), n)
            if take is None or len(take.syllables) != n:
                continue
            out.append(dict(spk=spk, ch=ch, group=group, k=i - a, tones=[tone_of(s["pinyin"]) for s in window],
                            chars="".join(s["char"] for s in window), take=take))
    return out


def main():
    cv, aligned, ranges_path = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    old, new = han_readings(Path(sys.argv[4])), han_readings(Path(sys.argv[5]))
    workers = int(sys.argv[6]) if len(sys.argv) > 6 else 4
    ranges = pickle.loads(ranges_path.read_bytes())["ranges"]
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["spk"] in ranges and any(s["char"] in PARTICLES for s in u["syllables"]):
            by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        tokens = [t for ts in ex.map(speaker_tokens, [(s, by[s], cv, old, new) for s in sorted(by)]) for t in ts]
    judge = AppJudge(APP / "ToneJudge.json")
    rows = defaultdict(list)
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        k = t["k"]
        p = judge.chances(features(nz, t["tones"], k, "alone"))
        want = with_dip(p[said[k]], nz[k].levels, said[k])
        rows[(t["ch"], t["group"])].append(dict(stopped=want < LINE, want=want, heard=max(p, key=p.get),
                                                neutral=p.get(5, 0.0), spk=t["spk"]))
    result = {}
    print(" char  group   n    speakers  stopped (written tone < 0.05)  median P(written)  heard as (shares)")
    for (ch, group), rs in sorted(rows.items()):
        heard = defaultdict(int)
        for r in rs:
            heard[r["heard"]] += 1
        share = {str(t): round(100 * v / len(rs), 1) for t, v in sorted(heard.items())}
        stopped = 100 * np.mean([r["stopped"] for r in rs])
        med = float(np.median([r["want"] for r in rs]))
        spk = len({r["spk"] for r in rs})
        result[f"{ch} / {group}"] = dict(n=len(rs), speakers=spk, stopped=round(stopped, 1),
                                         median_written=round(med, 3), heard=share)
        print(f"  {ch}    {group:6s} {len(rs):4d}  {spk:6d}     {stopped:6.1f} %                    {med:6.3f}"
              f"            {share}")
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
