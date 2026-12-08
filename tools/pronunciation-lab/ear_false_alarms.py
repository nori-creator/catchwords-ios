"""When should the AI ear (`PhoneEar`) name a consonant or vowel as wrong? Its line is set so 5 % of natives' right
syllables fall under it, per head — but a 2-syllable word has four judgements, so many natives' words got a mistake
named. This compares rules on Taiwanese natives (Common Voice 台灣華語, speakers born in Taiwan, CC0) held out by speaker.

The heads are trained the way `phone_heads.py --taiwan` ships them (AISHELL-3 + the other Taiwanese folds, layer 10,
logistic C = 0.02). Each fold's lines come from the other folds' held-out natives. A judgement is under the line
(`wrong`), and a mistake is *named* by the rule — named mistakes score 35 and are shown as 「〜に聞こえます」, the rest
under the line score 70 (close).

- app (before): named when under the line and heard as any other sound (not the Taiwan twin); under the line heard as
  itself scored 35 too.
- list: named only when heard as a sound learners say for it (`phone_ai.INITIAL_PAIRS` / `FINAL_PAIRS`, the Japanese
  speakers' vowels `JP_FINAL`, and the Taiwan twin of one of those).
- list or sure m: also named when another sound is at least e^m times as likely as the wanted one.

Natives: the share of right syllables named, and of 2-syllable words (two neighbouring syllables of a speaker) with any
named or any 35. Mistakes: of natives' syllables with the sound a learner says instead (another syllable's sound — the
upper bound; an in-between sound is harder), the share named; and of close sounds not on the list (the two sounds each
sound's right syllables are most often taken for), the share named.

    python -I ear_false_alarms.py <aishell tone_features.npz> <cv tone_features.npz>   # results/ear_false_alarms.json
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import phone_ai as P  # noqa: E402
import tone_ai as T  # noqa: E402

LAYER, DIMS, C = 10, 768, 0.02
HEADS = {"initial": 2, "final": 3}
MERGED = {frozenset(p) for p in [("zh", "z"), ("ch", "c"), ("sh", "s"), ("-i(zh)", "-i(z)"), ("eng", "en"),
                                 ("ing", "in")]}
# Japanese speakers: 知・四 with their own シ・ス (the apical vowels toward i / u, or e / er), e like エ, ou / uo like オ.
JP_FINAL = [("-i(zh)", "i"), ("-i(z)", "u"), ("-i(zh)", "e"), ("-i(zh)", "er"), ("e", "ei"), ("ou", "o"), ("uo", "o")]
PAIRS = {"initial": list(P.INITIAL_PAIRS), "final": list(P.FINAL_PAIRS) + JP_FINAL}
RULES = {"app (before)": dict(listed=False), "list": dict(listed=True), "list or sure 3": dict(listed=True, sure=3.0),
         "list or sure 5 (app)": dict(listed=True, sure=5.0), "list or sure 7": dict(listed=True, sure=7.0)}


def merged(a, b):
    return a == b or frozenset((a, b)) in MERGED


def mix_ups(head):
    out = {}
    for w, s in PAIRS[head]:
        out.setdefault(w, set()).add(s)
    return out


def held_out(a, c, head, n):
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    ya = np.array([p[0] if head == "initial" else p[1] for p in map(P.split, a["pinyin"])])
    yc = np.array([p[0] if head == "initial" else p[1] for p in map(P.split, c["pinyin"])])
    classes = sorted(k for k in set(ya) if (ya == k).sum() >= 30)
    ka, kc = np.isin(ya, classes), np.isin(yc, classes)
    Xa = a[f"hubert{LAYER}"][ka][:, : n * DIMS].astype(np.float32)
    Xc = c[f"hubert{LAYER}"][kc][:, : n * DIMS].astype(np.float32)
    fold = T.folds(c["spk"][kc])
    held = np.zeros((kc.sum(), len(classes)))
    for f in range(5):
        m = make_pipeline(StandardScaler(), LogisticRegression(C=C, max_iter=2000))
        m.fit(np.vstack([Xa, Xc[fold != f]]), np.concatenate([ya[ka], yc[kc][fold != f]]))
        idx = [classes.index(k) for k in m[-1].classes_]
        held[np.where(fold == f)[0][:, None], idx] = m.predict_proba(Xc[fold == f])
        print(head, "fold", f, flush=True)
    return dict(classes=classes, keep=kc, y=yc[kc], logp=np.log(held + 1e-9), fold=fold)


def evaluate(d, head, listed, sure=None, q=0.05):
    classes, y, logp, fold = d["classes"], d["y"], d["logp"], d["fold"]
    idx = {k: i for i, k in enumerate(classes)}
    lines = {f: {k: float(np.quantile(logp[(fold != f) & (y == k), i], q)) for i, k in enumerate(classes)
                 if ((fold != f) & (y == k)).sum() >= 25} for f in range(5)}
    heard = np.array(classes)[logp.argmax(1)]
    usual = mix_ups(head)

    def judge(k, want):
        line = lines[fold[k]].get(want)
        if line is None:
            return False, False
        lp, h = logp[k, idx[want]], heard[k]
        wrong = lp < line
        named = wrong and h != want and not merged(want, h)
        if named and listed:
            named = any(merged(s, h) for s in usual.get(want, ())) or (sure is not None and logp[k, idx[h]] - lp >= sure)
        low = named if listed else (wrong and not (h != want and merged(want, h)))
        return named, low

    nat = np.array([judge(k, y[k]) for k in range(len(y))])
    caught = {}
    for want, said in PAIRS[head]:
        if want in idx and said in idx and not merged(want, said) and (y == said).sum() >= 25:
            caught[f"{want}<-{said}"] = float(np.mean([judge(k, want)[0] for k in np.where(y == said)[0]]))
    listed_pairs = set(PAIRS[head])
    close = []
    for k in classes:
        if (y == k).sum() < 25:
            continue
        others = logp[y == k].copy()
        others[:, idx[k]] = -np.inf
        for t in np.argsort(-np.exp(others).mean(0))[:2]:
            o = classes[t]
            if (k, o) not in listed_pairs and not merged(k, o) and (y == o).sum() >= 25:
                close.append(float(np.mean([judge(j, k)[0] for j in np.where(y == o)[0]])))
    return dict(named=nat[:, 0], low=nat[:, 1], natives_named=float(nat[:, 0].mean()),
                natives_low=float(nat[:, 1].mean()), mix_ups_named=float(np.mean(list(caught.values()))),
                close_unlisted_named=float(np.mean(close)), n_close=len(close),
                weakest=sorted(caught.items(), key=lambda t: t[1])[:5])


def words(spk, parts):
    named = np.zeros(len(spk), bool)
    low = np.zeros(len(spk), bool)
    for d, r in parts:
        named[np.where(d["keep"])[0]] |= r["named"]
        low[np.where(d["keep"])[0]] |= r["low"]
    pair = spk[:-1] == spk[1:]
    return float(np.mean((named[:-1] | named[1:])[pair])), float(np.mean((low[:-1] | low[1:])[pair]))


def main():
    a, c = np.load(sys.argv[1]), np.load(sys.argv[2])
    data = {head: held_out(a, c, head, n) for head, n in HEADS.items()}
    out = {}
    for name, kw in RULES.items():
        r = {head: evaluate(data[head], head, **kw) for head in HEADS}
        wn, wl = words(c["spk"], [(data[h], r[h]) for h in HEADS])
        out[name] = {"natives' 2-syllable words named": round(wn, 4), "natives' 2-syllable words with a 35": round(wl, 4)}
        for head in HEADS:
            out[name][head] = {k: (round(v, 4) if isinstance(v, float) else v) for k, v in r[head].items()
                               if k not in ("named", "low")}
        print(f"{name:22s} natives' words named {wn * 100:4.1f}%  with a 35 {wl * 100:4.1f}%  |  mix-ups named "
              f"{r['initial']['mix_ups_named'] * 100:4.1f} / {r['final']['mix_ups_named'] * 100:4.1f}%  close unlisted "
              f"{r['initial']['close_unlisted_named'] * 100:4.1f} / {r['final']['close_unlisted_named'] * 100:4.1f}%",
              flush=True)
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "ear_false_alarms.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
