"""Characters Taiwanese say two ways: does the gate stop natives who use the other reading? (2026-12-08)

`TW_CHARS` (server/src/lib/tw-reading.server.ts) gives the MOE dictionary's Taiwan reading where it differs from the
mainland one (期 qí, 播 bò, 息 xí...). Many Taiwanese also say the mainland reading — younger speakers, broadcast and
borrowed words. The review's pass line asks "would a Taiwanese understand it", so a reading natives themselves use
should pass. This runs the app's tone judge (`ToneJudge.json`, dip rule, line 0.05) over every judged syllable of these
characters in the Common Voice zh-TW gate tokens (speakers born in Taiwan; CC0; the clips stay in the lab, only totals
leave it): how often natives are heard in the Taiwan tone and in the mainland tone, and the share stopped when the
gate asks for the Taiwan tone only and when it takes either.

    python -I reading_variants.py <cv gate cache.pkl> [more caches...]     # results/reading_variants.json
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
RESULTS = HERE / "results" / "reading_variants.json"
LINE = 0.05

# Simplified character (as in the aligner's text): (the tone the reading writes, the other tone natives may say). From
# `TW_CHARS` where the Taiwan and mainland readings differ in tone, plus 載 (pinyin-pro writes 下載 zài; many Taiwanese
# say zǎi). 髮 is left out: its simplified 发 is also 發 (fā).
CHARS = {
    "期": (2, 1), "企": (4, 3), "危": (2, 1), "微": (2, 1), "拥": (3, 1), "帆": (2, 1), "综": (4, 1), "夕": (4, 1),
    "究": (4, 1), "播": (4, 1), "叔": (2, 1), "绩": (1, 4), "突": (2, 1), "惜": (2, 1), "昔": (2, 1), "息": (2, 1),
    "熄": (2, 1), "寂": (2, 4), "迹": (1, 4), "击": (2, 1), "伪": (4, 3), "档": (4, 3), "卓": (1, 2), "载": (4, 3),
}


def main():
    judge = AppJudge(APP / "ToneJudge.json")
    rows = defaultdict(list)          # char → (heard Taiwan, heard mainland, stopped Taiwan only, stopped either, speaker)
    baseline = []
    for path in sys.argv[1:]:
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
                c = r["chars"][k]
                if c not in CHARS:
                    baseline.append(with_dip(p[said[k]], nz[k].levels, said[k]) < LINE)
                    continue
                tw, ml = CHARS[c]
                # Only where the reading writes the first tone and neither is changed by 3 + 3.
                if r["tones"][k] != tw or 3 in (tw, ml) and (
                        k > 0 and r["tones"][k - 1] == 3 or k + 1 < len(said) and r["tones"][k + 1] == 3):
                    continue
                want_tw = with_dip(p[tw], nz[k].levels, tw)
                want_ml = with_dip(p[ml], nz[k].levels, ml)
                top = max(p, key=p.get)
                rows[c].append((top == tw, top == ml, want_tw < LINE, max(want_tw, want_ml) < LINE, r["spk"]))
    out = dict(baseline_stopped=round(100 * float(np.mean(baseline)), 1), baseline_n=len(baseline), chars={})
    print(f"every other judged syllable: stopped {out['baseline_stopped']} % ({len(baseline)})")
    print("\n char (written, other): n, speakers, heard written / other, stopped written only → either")
    for c, v in sorted(rows.items(), key=lambda kv: -np.mean([x[2] for x in kv[1]])):
        a = np.array([x[:4] for x in v], dtype=float)
        spk = len({x[4] for x in v})
        d = dict(taiwan=CHARS[c][0], mainland=CHARS[c][1], n=len(v), speakers=spk,
                 heard_taiwan=round(100 * a[:, 0].mean(), 1), heard_mainland=round(100 * a[:, 1].mean(), 1),
                 stopped_taiwan_only=round(100 * a[:, 2].mean(), 1), stopped_either=round(100 * a[:, 3].mean(), 1))
        out["chars"][c] = d
        print(f"  {c} ({d['taiwan']},{d['mainland']})  n={d['n']:3d} spk={spk:3d}  heard {d['heard_taiwan']:5.1f} / "
              f"{d['heard_mainland']:5.1f} %   stopped {d['stopped_taiwan_only']:5.1f} → {d['stopped_either']:5.1f} %")
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
