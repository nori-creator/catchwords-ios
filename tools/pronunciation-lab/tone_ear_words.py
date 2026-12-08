"""The AI ear's tone head learned from words cut out and said alone (2026-12-08).

`ompal_tone_ear.py` learned the head from whole read sentences: on real learners' sentences it found far more wrong
tones, but on syllables said alone (`cns_tone_ear.py`, 全字庫) it passed fewer right readings than the pitch judge.
A review answer is a word said alone, so here the AI ear hears what the app hears: each sentence's first and last
1–3 syllables (and short sentences whole) cut out at the aligner's times and put in 0.3 s of silence
(`cv_gate_eval.cut`, the gate's tokens), run through the AI ear (chinese-hubert-base cut at layer 10) on the cut alone.
Common Voice zh-TW speakers born in Taiwan (CC0; the clips stay in the lab, only these totals and the head's weights
are kept). 一 and 不 are left out; a 3rd tone before a 3rd in the sentence is left out (it is said as a 2nd).
Each syllable is cut twice: at the aligner's times, and at the app's own spans (`PhoneEar.spans`) — `APP_SPANS=1` learns
and judges with the app's.

    GATE_TAKES=<cvgate.pkl>,… python -I tone_ear_words.py cv <cv dir> <aligned.jsonl> <hubert dir> <out.npz> [utterances per speaker]
    python -I tone_ear_words.py ompal <layout dir> <aligned.jsonl> <labels.json> <edge tokens.pkl> <hubert dir> <out.pkl>
    python -I tone_ear_words.py head <out head.npz> <features.npz>…
    CNS_ROWS=<cns rows.pkl> python -I tone_ear_words.py rules <labels.json> <ompal cut.pkl> <edge tokens.pkl> <ToneJudge.json> <head.npz>
    GATE_TAKES=… python -I tone_ear_words.py natives <cv dir> <aligned.jsonl> <hubert dir> <ToneJudge.json> <head.npz>
    python -I tone_ear_words.py export <head.npz> <PhoneEar.json> <PhoneEarFixture.json> <features.npz>
    python -I tone_ear_words.py eval-ompal <labels.json> <ompal cut.pkl> <edge tokens.pkl> <ToneJudge.json> <head.npz>…
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from cv_gate_eval import PAD, SKIP, cut, load, tone_of, windows  # noqa: E402


def held_speaker(spk: str, every: int = 5) -> bool:
    """The Taiwanese speakers kept out for checks — the same set whichever files list them."""
    import hashlib
    return int(hashlib.md5(spk.encode()).hexdigest(), 16) % every == 0


def cut_thirds(run, thirds, x, window, next_tone_after, take=None):
    """[(k, thirds at the aligner's times, thirds at the app's spans or None)] for each syllable of the window, the AI
    ear run on the cut alone. The app's spans (`PhoneEar.spans`): from 0.12 s before the first syllable's voice, then
    from where the voice before ended, to where the syllable's voice ends — the app's own syllable finder on the cut."""
    import engine as E
    import improvement as I
    a0, b0 = window[0]["start"], window[-1]["end"]
    seg = cut(x, a0, b0)
    frames = run(seg)[4]
    centers = 0.02 * np.arange(len(frames)) + 0.0125
    if take is None:          # the app's syllable finder on the cut (slow in Python: pass the cached take)
        take = E.analyze_frames(I.frames(seg), len(window))
    app = None
    variants = {}
    if take is not None and len(take.syllables) == len(window):
        ss = take.syllables
        n = len(ss)
        app = [(max(0.0, ss[0].start - 0.12) if k == 0 else ss[k - 1].end, ss[k].end) for k in range(n)]
        if os.environ.get("SPAN_VARIANTS") == "1":
            # B: on to where the next voice starts (the last: 0.12 s past its voice) — keeps a creaky or unvoiced tail
            variants["B"] = [(app[k][0], ss[k + 1].start if k + 1 < n else ss[k].end + 0.12) for k in range(n)]
            # C: the syllable's own voice with a little room on both sides
            variants["C"] = [(max(0.0, ss[k].start - (0.12 if k == 0 else 0.06)), ss[k].end + 0.08) for k in range(n)]
            # D: the syllable's own voice only (where the tone is)
            variants["D"] = [(ss[k].start, ss[k].end) for k in range(n)]
    out = []
    for k, s in enumerate(window):
        nxt = tone_of(window[k + 1]["pinyin"]) if k + 1 < len(window) else next_tone_after
        if tone_of(s["pinyin"]) == 3 and nxt == 3:
            continue
        a, b = PAD + s["start"] - a0, PAD + s["end"] - a0
        sel = np.where((centers >= a) & (centers < b))[0]
        if len(sel) < 2:
            continue
        v_app = None
        if app is not None:
            sa = np.where((centers >= app[k][0]) & (centers < app[k][1]))[0]
            if len(sa) >= 2:
                v_app = thirds(frames[sa]).astype(np.float16)
        extra = {}
        for name, spans in variants.items():
            sv = np.where((centers >= spans[k][0]) & (centers < spans[k][1]))[0]
            if len(sv) >= 2:
                extra[name] = thirds(frames[sv]).astype(np.float16)
        if os.environ.get("SPAN_VARIANTS") == "1":
            out.append((k, thirds(frames[sel]).astype(np.float16), v_app, extra))
        else:
            out.append((k, thirds(frames[sel]).astype(np.float16), v_app))
    return out


def span_key() -> str:
    """Which cut `APP_SPANS` asks for: "" (the aligner's times), "app" (`PhoneEar.spans`), or a variant "appB"…"""
    v = os.environ.get("APP_SPANS", "")
    return "" if v in ("", "0") else "app" if v == "1" else "app" + v


def cv(root: Path, aligned: Path, hubert_dir: Path, out: Path, per: int):
    """`GATE_TAKES`: `cv_gate_eval` caches (comma-separated) whose tokens carry the app's measures of the same cuts —
    only their sentences are used, and their takes give the app's spans."""
    from tone_ai import hubert_runner, thirds
    run = hubert_runner(hubert_dir)
    takes = {}
    for path in filter(None, os.environ.get("GATE_TAKES", "").split(",")):
        for r in pickle.loads(Path(path).read_bytes())["records"]:
            if r["take"] is not None:
                takes[(r["utt"], r["pos"], r["n"])] = r["take"]
    have = {k[0] for k in takes}
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if not takes or u["utt"] in have:
            by[u["spk"]].append(u)
    spk_, tone_, pos_, n_, hub, hub_app, has_app = [], [], [], [], [], [], []
    hub_var = {"B": [], "C": [], "D": []}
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
                take = takes.get((u["utt"], pos, len(window))) if takes else None
                if takes and take is None:
                    continue
                for k, v, va, *rest in cut_thirds(run, thirds, x, window, after, take):
                    extra = rest[0] if rest else {}
                    if os.environ.get("SPAN_VARIANTS") == "1":
                        if va is None or len(extra) < 3:
                            continue
                        for name in hub_var:
                            hub_var[name].append(extra[name])
                    spk_.append(spk)
                    tone_.append(tone_of(window[k]["pinyin"]))
                    pos_.append(pos)
                    n_.append(len(window))
                    hub.append(v)
                    hub_app.append(va if va is not None else np.zeros_like(v))
                    has_app.append(va is not None)
        if i % 20 == 0:
            print(f"{i + 1}/{len(by)} speakers, {len(hub)} syllables, {time.time() - t0:.0f} s", flush=True)
    more = {f"hubert10_app{name}": np.stack(v) for name, v in hub_var.items() if v}
    np.savez(out, spk=np.array(spk_), tone=np.array(tone_), pos=np.array(pos_), n=np.array(n_),
             hubert10=np.stack(hub), hubert10_app=np.stack(hub_app), has_app=np.array(has_app), **more)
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
        for k, v, va, *rest in cut_thirds(run, thirds, cache[t["utt"]], window, after, t["take"]):
            res[(t["utt"], t["first"], len(window), k)] = v
            if va is not None:
                res[("app", t["utt"], t["first"], len(window), k)] = va
            for name, vv in (rest[0] if rest else {}).items():
                res[("app" + name, t["utt"], t["first"], len(window), k)] = vv
        if i % 1000 == 0:
            print(i, "of", len(tokens), flush=True)
    out.write_bytes(pickle.dumps(res))


def head(out: Path, paths: list[Path], app: bool = False):
    from sklearn.linear_model import LogisticRegression
    X, y, spk = [], [], []
    for p in paths:
        d = np.load(p)
        keep = np.ones(len(d["tone"]), bool) if "char" not in d.files else np.array([c not in "一不" for c in d["char"]])
        key = "hubert10"
        if app and "hubert10_" + span_key() in d.files:
            keep &= d["has_app"]
            key = "hubert10_" + span_key()
        X.append(d[key][keep].astype(np.float32))
        y.append(d["tone"][keep])
        spk.append(d["spk"][keep])
    X, y, spk = np.concatenate(X), np.concatenate(y), np.concatenate(spk)
    mean, scale = X.mean(0), X.std(0) + 1e-6
    Z = (X - mean) / scale
    test = np.array([held_speaker(str(x)) for x in spk])
    m = LogisticRegression(C=0.05, max_iter=2000).fit(Z[~test], y[~test])
    print(f"held-out natives: top tone right {np.mean(m.predict(Z[test]) == y[test]):.3f} ({test.sum()} syllables)")
    if os.environ.get("HOLD_OUT") == "1":     # for `natives`: the held-out speakers stay out of the saved head too
        mean, scale = X[~test].mean(0), X[~test].std(0) + 1e-6
        m = LogisticRegression(C=0.05, max_iter=2000).fit((X[~test] - mean) / scale, y[~test])
    else:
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
    want = span_key()
    cuts = ({k[1:]: v for k, v in cuts.items() if k[0] == want} if want
            else {k: v for k, v in cuts.items() if not str(k[0]).startswith("app")})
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


def rules(labels: dict, cut_path: Path, edges_path: Path, judge_path: Path, head_path: Path, cns_rows: Path | None):
    """Ways to add the AI ear to the gate, each on OMPAL (tokens heard alone, teachers' marks) and on 全字庫 syllables
    said alone (`cns_tone_ear.py` rows): today's gate (pitch < 0.05); the mean of the logs at the line that stops
    today's share of teacher-right syllables; "or": the gate, or the AI ear's chance of the right tone under E (the
    ear alone stops what it clearly hears as another tone); "rescue + or": as "or", but a pitch stop is let through
    when the AI ear gives the right tone R or more."""
    import engine as E
    from careful_third import with_dip
    from citation_eval import AppJudge
    from cv_tone_judge import features, judged_syllables
    from ompal_tone_ear import ear_chances
    cuts = pickle.loads(cut_path.read_bytes())
    want = span_key()
    cuts = ({k[1:]: v for k, v in cuts.items() if k[0] == want} if want
            else {k: v for k, v in cuts.items() if not str(k[0]).startswith("app")})
    ranges, tokens = pickle.loads(edges_path.read_bytes())
    judge = AppJudge(judge_path)
    h = dict(np.load(head_path))
    classes = list(h["classes"])
    om = []                                      # (group, pitch chance, ear chance)
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            key = (t["utt"], t["first"], len(t["tones"]), k)
            if key not in cuts:
                continue
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            lab = labels[t["utt"]]
            share = lab["syllables"][t["first"] + k]["tone"]
            group = ("native" if lab["native"] else "learner_right" if share == 0
                     else "learner_wrong" if share >= 2 / 3 else "learner_split")
            om.append((group, with_dip(p[said[k]], nz[k].levels, said[k]), ear_chances(h, cuts[key])[classes.index(said[k])]))
    cn = []
    if cns_rows and cns_rows.exists():
        d = pickle.loads(cns_rows.read_bytes())
        i = d["heads"].index(head_path.stem)
        cn = [(r[0], float(np.exp(r[4])), float(np.exp(r[5][i]))) for r in d["rows"]]
    gate_right = np.mean([p < 0.05 for g, p, e in om if g == "learner_right"])
    lr = np.array([np.log(max(p, 1e-6)) + np.log(max(e, 1e-6)) for g, p, e in om if g == "learner_right"]) / 2
    mean_line = float(np.quantile(lr, gate_right))
    rs = [("gate", lambda p, e: p < 0.05),
          ("mean of logs", lambda p, e: (np.log(max(p, 1e-6)) + np.log(max(e, 1e-6))) / 2 < mean_line)]
    for E_ in (0.001, 0.003, 0.01, 0.03):
        rs.append((f"or, ear < {E_}", lambda p, e, E_=E_: p < 0.05 or e < E_))
        for R in (0.5, 0.8):
            rs.append((f"rescue ≥ {R} + or, ear < {E_}", lambda p, e, E_=E_, R=R: (p < 0.05 and e < R) or e < E_))
    # a rescue only where the pitch judge is unsure (its chance of the right tone F or more): a whole tone said as
    # another (a very low chance) is never let through on the AI ear's word
    for F in (0.005, 0.01, 0.02):
        for R in (0.5, 0.8):
            rs.append((f"rescue ≥ {R} when pitch ≥ {F} + or, ear < 0.001",
                       lambda p, e, F=F, R=R: (p < 0.05 and not (e >= R and p >= F)) or e < 0.001))
    # the same, but a deep dip where a 2nd is wanted (`with_dip` sets 0.01) stays stopped
    rs.append(("rescue ≥ 0.5 when pitch > 0.01 + or, ear < 0.001",
               lambda p, e: (p < 0.05 and not (e >= 0.5 and p > 0.0101)) or e < 0.001))
    rs.append(("rescue ≥ 0.5 when pitch > 0.01 + or, ear < 0.0005",
               lambda p, e: (p < 0.05 and not (e >= 0.5 and p > 0.0101)) or e < 0.0005))
    if os.environ.get("RULE_GRID") == "1":
        for F in (0.002, 0.005, 0.01):
            for R in (0.3, 0.5):
                for E_ in (0.0005, 0.001, 0.002):
                    rs.append((f"rescue ≥ {R} when pitch > {F} + or, ear < {E_}",
                               lambda p, e, F=F, R=R, E_=E_: (p < 0.05 and not (e >= R and p > F * 1.01)) or e < E_))
    out = {}
    for name, stop in rs:
        res = {}
        for g in ("learner_right", "learner_wrong", "native"):
            v = [stop(p, e) for gg, p, e in om if gg == g]
            res[f"ompal_{g}_stopped"] = float(np.mean(v))
        for kind in ("native", "vocoded", "wrong"):
            v = [stop(p, e) for kk, p, e in cn if kk == kind]
            if v:
                res[f"cns_{kind}_stopped"] = float(np.mean(v))
        out[name] = res
        print(f"{name:30s} OMPAL right {100 * res['ompal_learner_right_stopped']:5.1f}%  wrong "
              f"{100 * res['ompal_learner_wrong_stopped']:5.1f}%  natives {100 * res['ompal_native_stopped']:4.1f}%"
              + (f"  | 全字庫 natives {100 * res['cns_native_stopped']:4.1f}%  vocoded {100 * res['cns_vocoded_stopped']:4.1f}%"
                 f"  wrong {100 * res['cns_wrong_stopped']:5.1f}%" if cn else ""), flush=True)
    return out


def export(head_path: Path, ear_json: Path, fixture_json: Path, features: Path):
    """Put the tone head into the app's `PhoneEar.json` (as `phone_heads.py` writes a head: the scaler, the weights as
    base64 float32, no per-class lines) and four syllables' inputs and log-probabilities into `PhoneEarFixture.json`
    for `PhoneEarTests`."""
    from phone_heads import b64
    h = dict(np.load(head_path))
    ear = json.loads(ear_json.read_text())
    ear["heads"]["tone"] = dict(thirds=3, classes=[str(int(c)) for c in h["classes"]], mean=b64(h["mean"]),
                                scale=b64(h["scale"]), weights=b64(h["coef"]),
                                bias=[round(float(v), 6) for v in h["intercept"]], lines=[None] * len(h["classes"]))
    ear["toneSource"] = ("tone: Common Voice zh-TW speakers born in Taiwan (CC0), words cut out and heard alone "
                         "(tools/pronunciation-lab/tone_ear_words.py)")
    ear_json.write_text(json.dumps(ear, ensure_ascii=False))
    fx = json.loads(fixture_json.read_text())
    fx["syllables"] = [s for s in fx["syllables"] if s["head"] != "tone"]
    d = np.load(features)
    want = "hubert10_" + (span_key() or "app")
    key = want if want in d.files else "hubert10"
    rng = np.random.default_rng(5)
    for tone in (1, 2, 3, 4):
        idx = np.where((d["tone"] == tone) & (d["has_app"] if "has_app" in d.files else True))[0]
        k = int(rng.choice(idx))
        x = d[key][k].astype(np.float32)
        z = (x - h["mean"]) / h["scale"]
        logits = h["coef"] @ z + h["intercept"]
        lp = logits - (np.log(np.exp(logits - logits.max()).sum()) + logits.max())
        fx["syllables"].append(dict(head="tone", pinyin=f"tone{tone}", input=b64(x),
                                    logProbabilities=[round(float(v), 5) for v in lp]))
    fixture_json.write_text(json.dumps(fx, ensure_ascii=False))
    print("tone head written; fixture syllables:", len(fx["syllables"]))


def natives(root: Path, aligned: Path, hubert_dir: Path, judge_path: Path, head_path: Path, every: int = 5):
    """Taiwanese natives the head did not learn from (every `every`-th speaker, as `head` holds them out): each gate
    token (`GATE_TAKES`, the cut heard alone, the app's spans) under today's gate and the rules of `rules` — how many
    natives' right syllables each stops."""
    import engine as E
    from careful_third import with_dip
    from citation_eval import AppJudge
    from cv_tone_judge import features, judged_syllables
    from ompal_tone_ear import ear_chances
    from tone_ai import hubert_runner, thirds
    run = hubert_runner(hubert_dir)
    judge = AppJudge(judge_path)
    h = dict(np.load(head_path))
    classes = list(h["classes"])
    data = [pickle.loads(Path(p).read_bytes()) for p in os.environ["GATE_TAKES"].split(",")]
    ranges = {}
    for d in data:
        ranges.update(d["ranges"])
    utts = {}
    for line in aligned.open():
        u = json.loads(line)
        utts[u["utt"]] = u
    held = {u["spk"] for u in utts.values() if held_speaker(u["spk"], every)}
    rows = []
    seen = set()
    for d in data:
        for r in d["records"]:
            key = (r["utt"], r["pos"], r["n"])
            if r["spk"] not in held or r["take"] is None or key in seen or r["utt"] not in utts or r["spk"] not in ranges:
                continue
            seen.add(key)
            u = utts[r["utt"]]
            syl = u["syllables"]
            window = syl[:r["n"]] if r["pos"] == "first" else syl[-r["n"]:] if r["pos"] == "last" else syl
            if len(window) != r["n"] or [tone_of(s["pinyin"]) for s in window] != list(r["tones"]):
                continue
            end = syl.index(window[-1])
            after = tone_of(syl[end + 1]["pinyin"]) if end + 1 < len(syl) else 0
            x = load(root / "test" / "wav" / r["spk"] / r["utt"])
            cut_v = {}
            for k, _, va, *rest in cut_thirds(run, thirds, x, window, after, r["take"]):
                v = (rest[0] if rest else {}).get(span_key()[3:]) if span_key() not in ("", "app") else va
                if v is not None:
                    cut_v[k] = v
            nz = E.normalize(r["take"], ranges[r["spk"]])
            said = E.surface(r["tones"])
            for k in judged_syllables(r["tones"], said):
                if k not in cut_v:
                    continue
                p = judge.chances(features(nz, r["tones"], k, r["pos"]))
                rows.append((with_dip(p[said[k]], nz[k].levels, said[k]),
                             ear_chances(h, cut_v[k])[classes.index(said[k])]))
        print(len(rows), "syllables so far", flush=True)
    stop_rules = {
        "gate": lambda p, e: p < 0.05,
        "or, ear < 0.001": lambda p, e: p < 0.05 or e < 0.001,
        "rescue ≥ 0.5 + or, ear < 0.001": lambda p, e: (p < 0.05 and e < 0.5) or e < 0.001,
        "rescue ≥ 0.5 when pitch ≥ 0.01 + or, ear < 0.001": lambda p, e: (p < 0.05 and not (e >= 0.5 and p >= 0.01)) or e < 0.001,
        "rescue ≥ 0.5 when pitch ≥ 0.02 + or, ear < 0.001": lambda p, e: (p < 0.05 and not (e >= 0.5 and p >= 0.02)) or e < 0.001,
        "rescue ≥ 0.5 when pitch > 0.01 + or, ear < 0.001": lambda p, e: (p < 0.05 and not (e >= 0.5 and p > 0.0101)) or e < 0.001,
        "rescue ≥ 0.5 when pitch > 0.01 + or, ear < 0.0005": lambda p, e: (p < 0.05 and not (e >= 0.5 and p > 0.0101)) or e < 0.0005,
    }
    out = dict(speakers=len(held), syllables=len(rows))
    for name, f in stop_rules.items():
        out[name] = float(np.mean([f(p, e) for p, e in rows]))
        print(f"{name:48s} natives' right syllables stopped {100 * out[name]:.2f}%")
    return out


def main():
    cmd = sys.argv[1]
    if cmd == "cv":
        cv(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
           int(sys.argv[6]) if len(sys.argv) > 6 else 15)
    elif cmd == "ompal":
        ompal(Path(sys.argv[2]), Path(sys.argv[3]), json.loads(Path(sys.argv[4]).read_text()), Path(sys.argv[5]),
              Path(sys.argv[6]), Path(sys.argv[7]))
    elif cmd == "head":
        head(Path(sys.argv[2]), [Path(p) for p in sys.argv[3:]], app=span_key() != "")
    elif cmd == "natives":
        res = natives(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]), Path(sys.argv[6]))
        out = HERE / "results" / "tone_ear_words.json"
        allres = json.loads(out.read_text()) if out.exists() else {}
        allres[f"held-out Taiwanese natives, gate tokens heard alone [{Path(sys.argv[6]).stem}]"] = res
        out.write_text(json.dumps(allres, ensure_ascii=False, indent=1))
    elif cmd == "export":
        export(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]))
    elif cmd == "rules":
        res = rules(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                    Path(sys.argv[6]), Path(os.environ["CNS_ROWS"]) if os.environ.get("CNS_ROWS") else None)
        out = HERE / "results" / "tone_ear_words.json"
        allres = json.loads(out.read_text()) if out.exists() else {}
        spans = f", spans {span_key()}" if span_key() else ""
        allres[f"ways to add the AI ear to the gate [{Path(sys.argv[6]).stem}]{spans}"] = res
        out.write_text(json.dumps(allres, ensure_ascii=False, indent=1))
    elif cmd == "eval-ompal":
        res = eval_ompal(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]),
                         Path(sys.argv[5]), [Path(p) for p in sys.argv[6:]])
        out = HERE / "results" / "tone_ear_words.json"
        allres = json.loads(out.read_text()) if out.exists() else {}
        spans = f", spans {span_key()}" if span_key() else ""
        allres[f"OMPAL, the gate's cut, each token heard alone{spans}"] = res
        out.write_text(json.dumps(allres, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
