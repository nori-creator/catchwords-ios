"""Do the health check's colours follow teachers on real learners? (2026-12-08, OMPAL)

The pronunciation health check (`PronunciationCheckup`, lines from `checkup_lines.py`) paints one cell per tone from a
few syllables: each counts 1 when the judge's chance of the wanted tone is 0.5 or more, ½ from 0.05, 0 under; the cell
is green at a mean of 0.7 or more, red under 0.35, yellow between. Those lines were set on Taiwanese natives and on
natives' voices changed to sound wrong. OMPAL's teachers marked every learner syllable's tone right or wrong
(`ompal_prepare.py`; CC BY 4.0; the clips stay in the lab, only totals leave it), so each learner × tone has a
teachers' error rate (the share of its syllables most teachers marked wrong).

Same syllables as `ompal_eval.py tones` (the first and last 1–3 syllables of each sentence, the dip rule, each syllable
once). Reported: the rank correlation of the judge's mean credit with the teachers' error rate over learner × tone
cells (all syllables), and — drawing four syllables per cell as the check does, 50 draws — the teachers' error rate
of the cells painted green / yellow / red, how often a cell the teachers find weak (error ≥ 30 %) is painted red or
yellow, and a strong one (error ≤ 5 %) red.

    python -I ompal_checkup.py <layout dir> <aligned.jsonl> <labels.json> [workers]     # results/ompal_checkup.json
    (OMPAL_TOKENS=<file.pkl> keeps the measured syllables for a rerun)
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.stats import spearmanr

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import speaker_pass  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import tone_tokens  # noqa: E402

APP = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation"
RESULTS = HERE / "results" / "ompal_checkup.json"
GREEN, RED = 0.7, 0.35         # PronunciationCheckup's lines
SURE, LINE = 0.5, 0.05
PER_CELL = 4
DRAWS = 50


def credit(p: float) -> float:
    return 1.0 if p >= SURE else 0.5 if p >= LINE else 0.0


def colour(mean: float) -> str:
    return "green" if mean >= GREEN else "red" if mean < RED else "yellow"


def syllables(root, aligned, labels, workers):
    """(speaker, native, tone, credit, teachers' wrong share) for each judged syllable, each once."""
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        lab = labels.get(u["utt"][:-4])
        if lab and len(lab["syllables"]) == len(u["syllables"]):
            by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        ranges = {s: rg for s, rg, _ in ex.map(speaker_pass, [(s, us, root) for s, us in by.items()]) if rg}
        tokens = [t for ts in ex.map(tone_tokens, [(s, by[s], root, ranges[s]) for s in sorted(ranges)]) for t in ts]
    judge = AppJudge(APP / "ToneJudge.json")
    seen, out = set(), []
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            at = (t["utt"], t["first"] + k)
            if at in seen:
                continue
            seen.add(at)
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            want = with_dip(p[said[k]], nz[k].levels, said[k])
            lab = labels[t["utt"]]
            out.append((t["spk"], lab["native"], said[k], credit(want), lab["syllables"][t["first"] + k]["tone"]))
    return out


def main():
    root, aligned, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    workers = int(sys.argv[4]) if len(sys.argv) > 4 else 4
    cache = Path(os.environ["OMPAL_TOKENS"]) if os.environ.get("OMPAL_TOKENS") else None
    if cache and cache.exists():
        rows = pickle.loads(cache.read_bytes())
    else:
        rows = syllables(root, aligned, labels, workers)
        if cache:
            cache.write_bytes(pickle.dumps(rows))
    cells = defaultdict(list)                     # (speaker, tone) → [(credit, wrong share)]
    native_of = {}
    for spk, native, tone, c, share in rows:
        if tone in (1, 2, 3, 4):
            cells[(spk, tone)].append((c, share))
            native_of[spk] = native
    learner_cells = {k: v for k, v in cells.items() if not native_of[k[0]] and len(v) >= 8}
    native_cells = {k: v for k, v in cells.items() if native_of[k[0]] and len(v) >= PER_CELL}
    err = {k: float(np.mean([s >= 2 / 3 for _, s in v])) for k, v in learner_cells.items()}
    mean = {k: float(np.mean([c for c, _ in v])) for k, v in learner_cells.items()}
    rho = float(spearmanr([mean[k] for k in learner_cells], [err[k] for k in learner_cells]).statistic)
    out = dict(learner_cells=len(learner_cells), native_cells=len(native_cells), lines=dict(green=GREEN, red=RED),
               spearman_all_syllables=round(rho, 3), by_tone={})
    print(f"learner × tone cells {len(learner_cells)}, native cells {len(native_cells)}")
    print(f"Spearman, mean credit vs teachers' error rate (all syllables): {rho:+.3f}")
    for tone in (1, 2, 3, 4):
        ks = [k for k in learner_cells if k[1] == tone]
        if len(ks) >= 10:
            r = float(spearmanr([mean[k] for k in ks], [err[k] for k in ks]).statistic)
            out["by_tone"][str(tone)] = round(r, 3)
    print("  by tone:", out["by_tone"])
    rng = np.random.default_rng(11)
    painted = defaultdict(list)                   # colour → teachers' error rates
    weak, strong = defaultdict(int), defaultdict(int)
    for k, v in learner_cells.items():
        e = err[k]
        for _ in range(DRAWS):
            pick = rng.choice(len(v), PER_CELL, replace=False)
            col = colour(float(np.mean([v[i][0] for i in pick])))
            painted[col].append(e)
            if e >= 0.3:
                weak[col] += 1
            if e <= 0.05:
                strong[col] += 1
    natives = defaultdict(int)
    for k, v in native_cells.items():
        for _ in range(DRAWS):
            pick = rng.choice(len(v), PER_CELL, replace=False)
            natives[colour(float(np.mean([v[i][0] for i in pick])))] += 1
    def shares(d):
        n = sum(d.values())
        return {c: round(100 * d[c] / n, 1) if n else None for c in ("green", "yellow", "red")} | dict(n=n // DRAWS)
    out["teachers_error_by_colour"] = {c: dict(mean=round(100 * float(np.mean(v)), 1), cells=len(v) // DRAWS)
                                       for c, v in painted.items()}
    out["weak_cells_painted"] = shares(weak)
    out["strong_cells_painted"] = shares(strong)
    out["native_cells_painted"] = shares(natives)
    print("teachers' error rate of the cells painted (4 syllables a cell):", out["teachers_error_by_colour"])
    print("cells the teachers find weak (≥30 % wrong):", out["weak_cells_painted"])
    print("cells the teachers find strong (≤5 % wrong):", out["strong_cells_painted"])
    print("natives' cells:", out["native_cells_painted"])
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
