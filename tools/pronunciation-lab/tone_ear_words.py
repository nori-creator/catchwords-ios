"""The AI ear's tone head learned from words cut out and said alone (2026-12-08).

`ompal_tone_ear.py` learned the head from whole read sentences: on real learners' sentences it found far more wrong
tones, but on syllables said alone (`cns_tone_ear.py`, 全字庫) it passed fewer right readings than the pitch judge.
A review answer is a word said alone, so here the AI ear hears what the app hears: each sentence's first and last
1–3 syllables (and short sentences whole) cut out at the aligner's times and put in 0.3 s of silence
(`cv_gate_eval.cut`, the gate's tokens), run through the AI ear (chinese-hubert-base cut at layer 10) on the cut alone.
Common Voice zh-TW speakers born in Taiwan (CC0; the clips stay in the lab, only these totals and the head's weights
are kept). 一 and 不 are left out; a 3rd tone before a 3rd in the sentence is left out (it is said as a 2nd).

    python -I tone_ear_words.py cv <cv dir> <aligned.jsonl> <hubert dir> <out.npz> [utterances per speaker]
    python -I tone_ear_words.py ompal <layout dir> <aligned.jsonl> <labels.json> <edge tokens.pkl> <hubert dir> <out.pkl>
    python -I tone_ear_words.py head <out head.npz> <features.npz>…
    python -I tone_ear_words.py eval-ompal <labels.json> <ompal cut.pkl> <edge tokens.pkl> <ToneJudge.json> <head.npz>…
"""
from __future__ import annotations

import json
import pickle
import sys
import time
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from cv_gate_eval import PAD, SKIP, cut, load, tone_of, windows  # noqa: E402


def cut_thirds(run, thirds, x, window, next_tone_after):
    """[(k, thirds)] for each syllable of the window, the AI ear run on the cut alone."""
    a0, b0 = window[0]["start"], window[-1]["end"]
    seg = cut(x, a0, b0)
    frames = run(seg)[4]
    centers = 0.02 * np.arange(len(frames)) + 0.0125
    out = []
    for k, s in enumerate(window):
        nxt = tone_of(window[k + 1]["pinyin"]) if k + 1 < len(window) else next_tone_after
        if tone_of(s["pinyin"]) == 3 and nxt == 3:
            continue
        a, b = PAD + s["start"] - a0, PAD + s["end"] - a0
        sel = np.where((centers >= a) & (centers < b))[0]
        if len(sel) >= 2:
            out.append((k, thirds(frames[sel]).astype(np.float16)))
    return out


def cv(root: Path, aligned: Path, hubert_dir: Path, out: Path, per: int):
    from tone_ai import hubert_runner, thirds
    run = hubert_runner(hubert_dir)
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        by[u["spk"]].append(u)
    spk_, tone_, pos_, n_, hub = [], [], [], [], []
    t0 = time.time()
    for i, spk in enumerate(sorted(by)):
        for u in sorted(by[spk], key=lambda u: u["utt"])[:per]:
            syl = u["syllables"]
            x = load(root / "test" / "wav" / spk / u["utt"])
            for pos, window in windows(syl):
                if any(s["char"] in SKIP for s in window):
                    continue
                end = syl.index(window[-1])
                after = tone_of(syl[end + 1]["pinyin"]) if end + 1 < len(syl) else 0
                for k, v in cut_thirds(run, thirds, x, window, after):
                    spk_.append(spk)
                    tone_.append(tone_of(window[k]["pinyin"]))
                    pos_.append(pos)
                    n_.append(len(window))
                    hub.append(v)
        if i % 20 == 0:
            print(f"{i + 1}/{len(by)} speakers, {len(hub)} syllables, {time.time() - t0:.0f} s", flush=True)
    np.savez(out, spk=np.array(spk_), tone=np.array(tone_), pos=np.array(pos_), n=np.array(n_),
             hubert10=np.stack(hub))
    print("saved", len(hub))


def ompal(root: Path, aligned: Path, labels: dict, edge_tokens: Path, hubert_dir: Path, out: Path):
    """(utt, first, n, k) → thirds, each OMPAL edge token (`ompal_eval.tone_tokens`) cut and heard alone."""
    from tone_ai import hubert_runner, thirds
    run = hubert_runner(hubert_dir)
    _, tokens = pickle.loads(edge_tokens.read_bytes())
    utts = {json.loads(l)["utt"][:-4]: json.loads(l) for l in aligned.open()}
    res = {}
    cache = {}
    for i, t in enumerate(tokens):
        u = utts[t["utt"]]
        if t["utt"] not in cache:
            cache.clear()
            cache[t["utt"]] = load(root / "test" / "wav" / u["spk"] / u["utt"])
        syl = u["syllables"]
        window = syl[t["first"]:t["first"] + len(t["tones"])]
        end = t["first"] + len(window) - 1
        after = tone_of(syl[end + 1]["pinyin"]) if end + 1 < len(syl) else 0
        for k, v in cut_thirds(run, thirds, cache[t["utt"]], window, after):
            res[(t["utt"], t["first"], len(window), k)] = v
        if i % 1000 == 0:
            print(i, "of", len(tokens), flush=True)
    out.write_bytes(pickle.dumps(res))


def head(out: Path, paths: list[Path]):
    from sklearn.linear_model import LogisticRegression
    X, y, spk = [], [], []
    for p in paths:
        d = np.load(p)
        keep = np.ones(len(d["tone"]), bool) if "char" not in d.files else np.array([c not in "一不" for c in d["char"]])
        X.append(d["hubert10"][keep].astype(np.float32))
        y.append(d["tone"][keep])
        spk.append(d["spk"][keep])
    X, y, spk = np.concatenate(X), np.concatenate(y), np.concatenate(spk)
    mean, scale = X.mean(0), X.std(0) + 1e-6
    Z = (X - mean) / scale
    speakers = sorted(set(spk))
    test = np.isin(spk, speakers[::5])
    m = LogisticRegression(C=0.05, max_iter=2000).fit(Z[~test], y[~test])
    print(f"held-out natives: top tone right {np.mean(m.predict(Z[test]) == y[test]):.3f} ({test.sum()} syllables)")
    m = LogisticRegression(C=0.05, max_iter=2000).fit(Z, y)
    np.savez(out, mean=mean, scale=scale, coef=m.coef_, intercept=m.intercept_, classes=m.classes_)
    print("saved", out, X.shape)


def eval_ompal(labels: dict, cut_path: Path, edges_path: Path, judge_path: Path, heads: list[Path]) -> dict:
    """The gate's cut on OMPAL (`ompal_tone_ear.score_edges`), the AI ear hearing each token alone: today's gate at
    0.05, and for each head the AI ear and both (the mean of the logs) at the line that stops the same share of
    teacher-right syllables as today's gate."""
    import engine as E
    from careful_third import with_dip
    from citation_eval import AppJudge
    from cv_tone_judge import features, judged_syllables
    from ompal_eval import auc
    from ompal_tone_ear import ear_chances
    cuts = pickle.loads(cut_path.read_bytes())
    ranges, tokens = pickle.loads(edges_path.read_bytes())
    judge = AppJudge(judge_path)
    hs = [(p.stem, dict(np.load(p))) for p in heads]
    rows = []
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            key = (t["utt"], t["first"], len(t["tones"]), k)
            if key not in cuts:
                continue
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            pitch = np.log(max(with_dip(p[said[k]], nz[k].levels, said[k]), 1e-6))
            lab = labels[t["utt"]]
            share = lab["syllables"][t["first"] + k]["tone"]
            group = ("native" if lab["native"] else "learner_right" if share == 0
                     else "learner_wrong" if share >= 2 / 3 else "learner_split")
            ears = [np.log(max(ear_chances(h, cuts[key])[list(h["classes"]).index(said[k])], 1e-6)) for _, h in hs]
            rows.append((group, pitch, ears))
    result = {}
    base = np.array([r[1] for r in rows if r[0] == "learner_right"])
    gate_right = float(np.mean(base < np.log(0.05)))
    variants = [("gate", lambda r: r[1], np.log(0.05))]
    for i, (name, _) in enumerate(hs):
        variants.append((f"AI ear [{name}]", lambda r, i=i: r[2][i], None))
        variants.append((f"both [{name}]", lambda r, i=i: 0.5 * r[1] + 0.5 * r[2][i], None))
    for name, f, line in variants:
        arr = defaultdict(list)
        for r in rows:
            arr[r[0]].append(f(r))
        arr = {k: np.array(v) for k, v in arr.items()}
        if line is None:
            line = float(np.quantile(arr["learner_right"], gate_right))
        out = dict(auc=auc(-arr["learner_wrong"], -arr["learner_right"]), line=float(line),
                   right=float(np.mean(arr["learner_right"] < line)), wrong=float(np.mean(arr["learner_wrong"] < line)),
                   native=float(np.mean(arr["native"] < line)), n={k: len(v) for k, v in arr.items()})
        result[name] = out
        print(f"{name:28s} AUC {out['auc']:.3f}  right {100 * out['right']:.1f}%  wrong {100 * out['wrong']:.1f}%  "
              f"natives {100 * out['native']:.1f}%", flush=True)
    return result


def main():
    cmd = sys.argv[1]
    if cmd == "cv":
        cv(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
           int(sys.argv[6]) if len(sys.argv) > 6 else 15)
    elif cmd == "ompal":
        ompal(Path(sys.argv[2]), Path(sys.argv[3]), json.loads(Path(sys.argv[4]).read_text()), Path(sys.argv[5]),
              Path(sys.argv[6]), Path(sys.argv[7]))
    elif cmd == "head":
        head(Path(sys.argv[2]), [Path(p) for p in sys.argv[3:]])
    elif cmd == "eval-ompal":
        res = eval_ompal(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]),
                         Path(sys.argv[5]), [Path(p) for p in sys.argv[6:]])
        out = HERE / "results" / "tone_ear_words.json"
        allres = json.loads(out.read_text()) if out.exists() else {}
        allres["OMPAL, the gate's cut, each token heard alone"] = res
        out.write_text(json.dumps(allres, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
