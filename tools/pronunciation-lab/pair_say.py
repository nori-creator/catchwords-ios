"""A "say one of two tones" drill: which of the two does the app's judge hear?

    python -I pair_say.py <cns.pkl>          # `citation_eval.py --records` of the two 全字庫 voices
    PAIR_DIP=0 python -I pair_say.py ...     # the network alone, without the app's dip rule (`ToneJudge.withDip`)

Every syllable was said carefully in its own tone. For each pair (a, b): the share of a's syllables where the judge
(`ToneJudge.json`, the weights in the app) gives a the larger chance than b — a forced choice between the two — and the
shares where the gap is clear (one chance at least `CLEAR` times the other), right and wrong: a drill can ask again
when the gap is not clear. The recordings stay out of the repository (數位發展部，CNS11643中文標準交換碼全字庫網站)."""
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import cv_tone_judge as J  # noqa: E402
from citation_eval import APP_JUDGE, AppJudge  # noqa: E402
from careful_third import with_dip  # noqa: E402

CLEAR = 3.0


def main():
    d = pickle.loads(Path(sys.argv[1]).read_bytes())
    judge = AppJudge(APP_JUDGE)
    per = defaultdict(list)   # (speaker, tone said) → each syllable's chances
    for rec in d["records"]:
        nz = E.normalize(rec["take"], d["ranges"][rec["spk"]])
        c = judge.chances(J.features(nz, rec["tones"], 0))
        if os.environ.get("PAIR_DIP", "1") != "0":
            # 言い分け compares each word's wanted chance after the dip rule (`ToneContrastDrill.heard`)
            levels = nz[0].levels
            c = {t: with_dip(c[t], levels, t) for t in (1, 2, 3, 4)}
        per[(rec["spk"], rec["tones"][0])].append(c)
    for spk in sorted({s for s, _ in per}):
        print(spk)
        for a in (1, 2, 3, 4):
            row = []
            for b in (1, 2, 3, 4):
                if a == b:
                    row.append("   —            ")
                    continue
                v = per[(spk, a)]
                right = np.mean([c[a] > c[b] for c in v])
                clear_right = np.mean([c[a] >= CLEAR * c[b] for c in v])
                clear_wrong = np.mean([c[b] >= CLEAR * c[a] for c in v])
                row.append(f"{100 * right:5.1f} ({100 * clear_right:4.1f}/{100 * clear_wrong:4.1f})")
            print(f"  said {a} (n={len(per[(spk, a)]):3d}) against 1..4: " + "  ".join(row))
    print(f"cell: the tone said gets the larger chance  (clearly right / clearly wrong at a {CLEAR:g}x gap)")


if __name__ == "__main__":
    main()
