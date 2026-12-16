"""A tone judge for the review's spoken answers, learned from Taiwanese natives' real voices (a proposal, 2026-12-06).

The review knows the word, so it knows every syllable's tone and its neighbours'. The question for each syllable is
the listener's: which tone does this pitch sound like here? The band score (`ProsodyScore`) asks something else — "how
close is it to these natives' curves" — and a word said alone, clearly, is far from natives' sentences, while a whole
tone said as another can stay inside a wide band.

The judge: for one syllable, the app's own measures (`engine.analyze_frames` → `normalize`: ten pitch levels on the
speaker's 1–5 scale, length share, loudness) of it and of its neighbours, and the neighbours' tones as the word writes
them (coarticulation: a 2nd tone after a 1st rises less); out: the chance of each of the five tones. The syllable's own
tone is never an input. A small network (one hidden layer) the phone runs in microseconds; trained on the
`cv_gate_eval.py` tokens of Common Voice zh-TW speakers born in Taiwan (CC0; only the weights leave the lab).

Training adds, per token, the same voice with one syllable's pitch replaced (WORLD) by a tone said clearly — the right one
(label: the right tone) and a wrong one (label: the tone said) — so the judge learns that a clear, textbook tone is still
that tone, and the speaker's scale is jittered (a glide measures a range ±20 % wider or narrower than speech does).

Evaluation: five folds by speaker (a speaker is never both trained on and judged). For each line (the right tone's chance
under which a syllable fails, set where a share of natives' syllables fall):
- natives' tokens that pass (every syllable, except 3+3's first, over the line), clear-right tokens that pass,
- clear-wrong and native-wrong tokens stopped at the changed syllable.
The band score of today (`SpeakGate.syllableLine`, bands of 24 other natives of the same tones and place) on the same
tokens for comparison.

    python -I cv_tone_judge.py <cvgate.pkl> [out.json]
    python -I cv_tone_judge.py --export <cvgate.pkl> <line> <sure>   # ToneJudge.json for the app + the test fixture
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402

TONES = [1, 2, 3, 4, 5]
PLACES = ["first", "last", "alone"]
HIDDEN = 48
MEMBERS = 5
JITTER_SCALE = (0.8, 1.25)
JITTER_SHIFT = 0.35
SYNTHETIC = Path(os.environ.get("DIAG_CACHE", "/tmp/diagnosis_eval.pkl"))
# Caches (`cv_gate_eval.py extract-more`) whose natives are judged by the fold that never heard their speaker, and never
# trained on: the same held-out tokens for a judge without them and (as `--more`) with them.
JUDGE_ONLY = [Path(p) for p in os.environ.get("JUDGE_ONLY", "").split(",") if p]
# Experiment (TONE_PLACE=1): two more inputs — the word starts / ends what was said. The natives' tokens are the first
# or last words of a sentence, or a short sentence whole; a word in the review is always said alone (both true).
PLACE = os.environ.get("TONE_PLACE", "") == "1"
# Experiment (YIBU=<yibu_eval.py cache>): the changed 一 / 不 of the same speakers, judged out of fold at that syllable
# (natives' own, the word said alone as natives say it, and with 一 / 不 as the dictionary writes it); YIBU_TRAIN=1 also
# trains on them in fold (natives and `word_right` labelled with the tones natives say, `word_written` with the written
# tone at 一 / 不).
YIBU = [Path(p) for p in os.environ.get("YIBU", "").split(",") if p]
YIBU_TRAIN = os.environ.get("YIBU_TRAIN", "") == "1"
# SENT_ROWS=<sentence_judge.py extract cache>: also learn from 3-syllable stretches cut from the middle of read sentences
# (each fold without its judged speakers; their own rng, so the word rows stay exactly as without them)
SENT_ROWS = os.environ.get("SENT_ROWS", "")


def jittered(rng: E.SpeakerRange, r: np.random.Generator) -> E.SpeakerRange:
    span = max(rng.high - rng.low, E.MINIMUM_SPAN) * r.uniform(*JITTER_SCALE)
    middle = (rng.low + rng.high) / 2 + r.uniform(-JITTER_SHIFT, JITTER_SHIFT) * span / 4
    return E.SpeakerRange(middle - span / 2, middle + span / 2)


def one_hot(v, values):
    return [1.0 if v == x else 0.0 for x in values]


def features(take: list[E.NormSyl], tones: list[int], k: int, place: str = "alone",
             said: list[int] | None = None) -> list[float]:
    """Syllable k of a word: its pitch, its place in the word, its neighbours' pitch and written (said) tones.
    `said`: the tones as natives say them when 3 + 3 alone does not give them (一, 不: `yibu_eval.surface`)."""
    said = said if said is not None else E.surface(tones)
    s = take[k]
    word_mean = float(np.mean([np.mean(t.levels) for t in take]))
    lv = np.array(s.levels)
    out = list(lv)                                   # 10: the pitch on the speaker's scale
    out += list(lv - word_mean)                      # 10: against the word's own mean
    # No length in seconds: a word said alone is slower than these sentences' words (only its share of the word).
    out += [s.slope, s.share if len(take) > 1 else 0.5, s.mean_loudness / 10.0, word_mean]
    for j in (k - 1, k + 1):                          # neighbours: mean, their near edge, slope, tone written
        if 0 <= j < len(take):
            t = take[j]
            edge = t.levels[-1] if j < k else t.levels[0]
            out += [1.0, float(np.mean(t.levels)) - word_mean, edge - lv[0 if j < k else -1], t.slope]
            out += one_hot(said[j], TONES)
        else:
            out += [0.0, 0.0, 0.0, 0.0] + [0.0] * 5
    out += [len(take) == 1, k == 0, k == len(take) - 1]
    if PLACE:
        out += [place in ("first", "alone"), place in ("last", "alone")]
    return out


AUGMENT = os.environ.get("TONE_AUGMENT", "clear,word").split(",")
RIGHT = ("native", "vocoded", "clear_right", "word_right")
WRONG = ("clear_wrong", "native_wrong", "word_wrong")
EITHER = ("word_near",)


def labelled(rec):
    """(take, labels) for training: the natives' own token, and the variants `AUGMENT` names with the tone said on each
    syllable (a whole word said alone: every syllable; one syllable replaced: that syllable only)."""
    said = E.surface(rec["tones"])
    out = []
    place = rec.get("pos", "alone")
    if rec["take"] is not None:
        out.append((rec["take"], {k: said[k] for k in range(rec["n"])}, place))
    v = rec["variants"]
    if not v:
        return out
    k = rec["at"]
    if "clear" in AUGMENT:
        for name, label in (("clear_right", said[k]), ("clear_wrong", rec["said"])):
            if v.get(name) is not None:
                out.append((v[name], {k: label}, place))
    if "word" in AUGMENT:
        for name in ("word_right", "word_wrong"):
            if v.get(name) is not None:
                labels = {j: said[j] for j in range(rec["n"])}
                if name == "word_wrong":
                    labels[k] = rec["said"]
                out.append((v[name], labels, "alone"))
    # Experiment (TONE_AUGMENT=clear,word,written): the word said alone with the syllable natives change said as the
    # dictionary writes it (`cv_gate_eval.py extract-written`), labelled with the tone written — for a drill on the
    # rule that has to hear whether the change was made. The neighbours' tones in the inputs stay as natives say them.
    if "written" in AUGMENT and v.get("word_written") is not None and rec.get("written_at") is not None:
        labels = {j: said[j] for j in range(rec["n"])}
        labels[rec["written_at"]] = rec["tones"][rec["written_at"]]
        out.append((v["word_written"], labels, "alone"))
    return out


def rows_of(records, ranges, r, jitter: bool, use_variants: bool = True):
    """Training rows: (features, tone said, speaker)."""
    X, y, spk = [], [], []
    for rec in records:
        rng = ranges[rec["spk"]]
        rr = jittered(rng, r) if jitter else rng
        items = labelled(rec) if use_variants else \
            [(rec["take"], {k: t for k, t in enumerate(E.surface(rec["tones"]))}, rec.get("pos", "alone"))] \
            if rec["take"] is not None else []
        for take, labels, place in items:
            nz = E.normalize(take, rr)
            for k, label in labels.items():
                X.append(features(nz, rec["tones"], k, place))
                y.append(label)
                spk.append(rec["spk"])
    return np.array(X, np.float32), np.array(y), np.array(spk)


def yibu_records(paths, fold) -> list[dict]:
    """`yibu_eval.py` records of the speakers in `fold`, with the tones natives say as `surface`."""
    out = []
    for path in paths:
        for rec in pickle.loads(path.read_bytes())["records"]:
            if rec["spk"] in fold:
                out.append(dict(rec, surface=rec["said"]))
    return out


def yibu_rows(records, ranges, r, jitter: bool):
    """Training rows from `yibu_records`: every syllable of the natives' token and of `word_right` with the tones natives
    say, `word_written` the same but the 一 / 不 with its written tone."""
    X, y, spk = [], [], []
    for rec in records:
        rng = ranges[rec["spk"]]
        rr = jittered(rng, r) if jitter else rng
        items = [(rec["take"], dict(enumerate(rec["surface"])))]
        v = rec["variants"]
        items.append((v.get("word_right"), dict(enumerate(rec["surface"]))))
        written = dict(enumerate(rec["surface"]))
        written[rec["k"]] = rec["tones"][rec["k"]]
        items.append((v.get("word_written"), written))
        for take, labels in items:
            if take is None or len(take.syllables) != rec["n"]:
                continue
            nz = E.normalize(take, rr)
            for k, label in labels.items():
                X.append(features(nz, rec["tones"], k, "alone", said=rec["surface"]))
                y.append(label)
                spk.append(rec["spk"])
    return X, y, spk


def yibu_judged(model, rec, ranges) -> list[dict]:
    """Out of fold, at the 一 / 不: the tone heard and the chance of the tone natives say, per take."""
    rng = ranges[rec["spk"]]
    k = rec["k"]
    col = {t: i for i, t in enumerate(model.classes_.tolist())}
    out = []
    for name, take in [("native", rec["take"])] + [(n, rec["variants"].get(n)) for n in ("word_right", "word_written")]:
        if take is None or len(take.syllables) != rec["n"]:
            continue
        f = features(E.normalize(take, rng), rec["tones"], k, "alone", said=rec["surface"])
        p = model.predict_proba(np.array([f], np.float32))[0]
        out.append(dict(spk=rec["spk"], ch=rec["ch"], said=rec["surface"][k], written=rec["tones"][k], name=name,
                        heard=int(model.classes_[p.argmax()]), p=float(p[col[rec["surface"][k]]])))
    return out


def yibu_report(rows, line: float = 0.2) -> dict:
    """The drill's reading (`ToneRuleDrill.spoken`): made = heard as the tone natives say; not made = heard as the written
    tone and that chance under `line`; else unclear."""
    groups = defaultdict(list)
    for x in rows:
        groups[(f"{x['ch']}→{x['said']}", x["name"])].append(x)
        groups[("all", x["name"])].append(x)
    print(f"\n一・不（判定しない人の声）: 変えた / 変えていない / どちらとも言えない（線 {line}）")
    out = {}
    for (rule, name), g in sorted(groups.items()):
        made = np.mean([x["heard"] == x["said"] for x in g])
        not_made = np.mean([x["heard"] == x["written"] and x["p"] < line for x in g])
        out[f"{rule} / {name}"] = dict(n=len(g), made=round(100 * made, 1), not_made=round(100 * not_made, 1))
        print(f"  {rule:6s} {name:12s} ({len(g):4d}): {100 * made:5.1f}%  {100 * not_made:5.1f}%  "
              f"{100 * (1 - made - not_made):5.1f}%")
    return out


def make_model():
    """`MEMBERS` small networks that differ only in their start (and the rows held back to stop training), their
    chances averaged: on two held-out folds of speakers the average passed more right readings (98.4 % vs 97.9 %), near
    misses (96.4 vs 95.2) and natives' syllables (89.8 vs 87.8) at the same stop rate for a whole tone said as another
    (88.1 vs 88.2, line 0.05) than one network; a loudness contour as more inputs did not (near misses 93.9)."""
    from sklearn.ensemble import VotingClassifier
    from sklearn.neural_network import MLPClassifier
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    members = [(f"m{i}", MLPClassifier((HIDDEN,), alpha=3e-3, max_iter=400, early_stopping=True, random_state=i))
               for i in range(MEMBERS)]
    return make_pipeline(StandardScaler(), VotingClassifier(members, voting="soft"))


def chance(model, take, tones, k):
    p = model.predict_proba(np.array([features(take, tones, k)], np.float32))[0]
    return dict(zip(model.classes_.tolist(), p.tolist()))


def folds(spk: np.ndarray, n: int = 5) -> dict:
    names = sorted(set(spk))
    r = np.random.default_rng(11)
    order = r.permutation(len(names))
    return {names[i]: int(j % n) for j, i in enumerate(order)}


def chances_all(model, rec, ranges):
    """Out-of-fold: for the token and each variant, every syllable's chance of the tone natives say there."""
    rng = ranges[rec["spk"]]
    said = E.surface(rec["tones"])
    items = [("native", rec["take"])] + [(k, v) for k, v in rec["variants"].items()]
    feats, where = [], []
    for name, take in items:
        if take is None:
            continue
        nz = E.normalize(take, rng)
        place = "alone" if name.startswith("word_") else rec.get("pos", "alone")
        for j in range(rec["n"]):
            feats.append(features(nz, rec["tones"], j, place))
            where.append((name, j))
    if not feats:
        return {}
    p = model.predict_proba(np.array(feats, np.float32))
    col = {t: i for i, t in enumerate(model.classes_.tolist())}
    out = defaultdict(lambda: [0.0] * rec["n"])
    heard = defaultdict(lambda: [0] * rec["n"])
    for (name, j), row in zip(where, p):
        out[name][j] = float(row[col[said[j]]]) if said[j] in col else 0.0
        heard[name][j] = int(model.classes_[row.argmax()])
    return dict(p=dict(out), heard=dict(heard))


def evaluate(cache: Path, out: Path | None, more: list[Path] = (), always: list[Path] = ()):
    """Five folds by speaker. `more` (`cv_gate_eval.py extract-more`): other tokens of the same speakers, added to the
    training folds only — the judged tokens are `cache`'s alone, so the numbers compare with the judge without them;
    their natives of the held-out fold are judged too ("more natives")."""
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], data["records"]
    records = [r for r in records if r["spk"] in ranges]
    fold = folds(np.array([r["spk"] for r in records]))
    extra = [r for m in more for r in pickle.loads(m.read_bytes())["records"] if r["spk"] in fold]
    only = [r for m in JUDGE_ONLY for r in pickle.loads(m.read_bytes())["records"] if r["spk"] in fold]
    held_natives = []
    fixed = []   # other speakers (citation syllables, `citation_eval.py --records`): in every fold's training
    for a in always:
        d = pickle.loads(a.read_bytes())
        ranges = {**ranges, **d["ranges"]}
        fixed += d["records"]
    r = np.random.default_rng(5)
    rows = []
    yibu = yibu_records(YIBU, fold) if YIBU else []
    yibu_rows_out = []
    for f in range(5):
        train = [x for x in records if fold[x["spk"]] != f] + [x for x in extra if fold[x["spk"]] != f] + fixed
        test = [x for x in records if fold[x["spk"]] == f]
        if not test or not train:
            continue
        X1, y1, _ = rows_of(train, ranges, r, jitter=False)
        X2, y2, _ = rows_of(train, ranges, r, jitter=True)
        if YIBU_TRAIN:
            mine = [x for x in yibu if fold[x["spk"]] != f]
            for jitter in (False, True):
                Xy, yy, _ = yibu_rows(mine, ranges, r, jitter)
                if Xy:
                    X1, y1 = np.vstack([X1, np.array(Xy, np.float32)]), np.concatenate([y1, np.array(yy)])
        if SENT_ROWS:
            import sentence_judge as SJ
            sent = pickle.loads(Path(SENT_ROWS).read_bytes())
            mine = dict(sent, takes={s: v for s, v in sent["takes"].items() if fold.get(s) != f})
            rs = np.random.default_rng(5 + f)
            Xs1, ys1 = SJ.training_rows(mine, rs, False)
            Xs2, ys2 = SJ.training_rows(mine, rs, True)
            X1, y1 = np.vstack([X1, Xs1, Xs2]), np.concatenate([y1, ys1, ys2])
        model = make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
        for rec in (x for x in yibu if fold[x["spk"]] == f):
            yibu_rows_out += yibu_judged(model, rec, ranges)
        acc = model.score(*rows_of(test, ranges, r, jitter=False, use_variants=False)[:2])
        print(f"fold {f}: train rows {len(y1) + len(y2)}, natives' syllables right {100 * acc:.1f}%", flush=True)
        for rec in test:
            c = chances_all(model, rec, ranges)
            if c:
                rows.append(dict(spk=rec["spk"], n=rec["n"], pos=rec["pos"], tones=rec["tones"], at=rec.get("at"),
                                 said=rec.get("said"), written_at=rec.get("written_at"), **c))
        for rec in (x for x in extra + only if fold[x["spk"]] == f and x["take"] is not None):
            c = chances_all(model, dict(rec, variants={}), ranges)
            if c:
                held_natives.append(dict(spk=rec["spk"], n=rec["n"], pos=rec["pos"], tones=rec["tones"], **c))
    if out:
        out.with_suffix(".rows.pkl").write_bytes(pickle.dumps(rows))
        if held_natives:
            out.with_suffix(".held.pkl").write_bytes(pickle.dumps(held_natives))
    table = report(rows)
    change_report(rows)
    yibu_table = yibu_report(yibu_rows_out) if yibu_rows_out else None
    if held_natives:
        print("\nmore natives (held-out speakers' other sentences): pass at line "
              + "  ".join(f"{line}: {100 * (1 - np.mean([gate_fails(x, 'native', line) for x in held_natives])):.1f}%"
                          for line in (0.02, 0.05, 0.1)) + f"  ({len(held_natives)})")
        held_report(held_natives)
    if SYNTHETIC.exists() and not more:
        X1, y1, _ = rows_of(records, ranges, r, jitter=False)
        X2, y2, _ = rows_of(records, ranges, r, jitter=True)
        synthetic_check(make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2])), SYNTHETIC)
    band = band_baseline(records, ranges)
    if out:
        out.write_text(json.dumps(dict(judge=table, band=band, augment=AUGMENT, yibu=yibu_table,
                                       yibu_train=YIBU_TRAIN, sentence_rows=bool(SENT_ROWS)), ensure_ascii=False, indent=1))
    return rows


def held_report(held):
    """The held-out natives' other tokens by place and length — a short sentence recorded whole ("alone", 2–5
    syllables) is the nearest real voice to a word said alone in the review: syllables heard as the tone said, and
    tokens that pass."""
    groups = defaultdict(list)
    for x in held:
        groups[(x["pos"], x["n"])].append(x)
    print("  by place and length: syllables heard as said, tokens passing at 0.02 / 0.05")
    for key in sorted(groups):
        g = groups[key]
        top = np.mean([h == t for x in g for h, t in zip(x["heard"]["native"], E.surface(x["tones"]))])
        passing = "  ".join(f"{line}: {100 * (1 - np.mean([gate_fails(x, 'native', line) for x in g])):5.1f}%"
                            for line in (0.02, 0.05))
        print(f"  {key[0]:5s} {key[1]}: ({len(g):5d}, {len({x['spk'] for x in g}):3d} speakers) heard as said "
              f"{100 * top:5.1f}%  {passing}")


def change_report(rows):
    """The syllables natives change (3 + 3's first; the pass line leaves them out): can a drill on the rule tell the
    change made from the change not made? The natives' own token, the word said alone as natives say it
    (`word_right`), and the word said alone with that syllable as the dictionary writes it (`word_written`,
    `cv_gate_eval.py extract-written`): the tone heard on that syllable and the chance of the tone natives say."""
    groups = defaultdict(list)
    for x in rows:
        said = E.surface(x["tones"])
        changed = [k for k in range(x["n"]) if said[k] != x["tones"][k]]
        if not changed:
            continue
        k = x.get("written_at") if x.get("written_at") is not None else changed[0]
        for name in ("native", "word_right", "word_written"):
            if name in x["p"]:
                groups[name].append((x["heard"][name][k] == said[k], x["heard"][name][k] == x["tones"][k], x["p"][name][k]))
    if not groups:
        return
    print("\n変調の音節（3声＋3声の前の字）: 言う声調に聞こえた / 辞書の声調に聞こえた / 言う声調の確率が線より下")
    for name, v in groups.items():
        p = np.array([c for _, _, c in v])
        print(f"  {name:12s} ({len(v):4d}): {100 * np.mean([a for a, _, _ in v]):5.1f}%  {100 * np.mean([b for _, b, _ in v]):5.1f}%  "
              + "  ".join(f"<{line}: {100 * np.mean(p < line):5.1f}%" for line in (0.05, 0.1, 0.2, 0.3, 0.5)))
        both = np.mean([b and c < 0.2 for _, b, c in v])
        print(f"  {'':12s}         辞書の声調に聞こえ、言う声調の確率 < 0.2: {100 * both:5.1f}%")


def gate_fails(row, name, line):
    """SpeakGate without recognition: some judged syllable under the line."""
    said = E.surface(row["tones"])
    ks = judged_syllables(row["tones"], said)
    p = row["p"][name]
    return any(p[k] < line for k in ks)


def report(rows, lines=(0.02, 0.03, 0.05, 0.08, 0.1, 0.15, 0.2), by_length_line=0.05):
    names = [n for n in RIGHT + EITHER + WRONG if any(n in x["p"] for x in rows)]
    print("\n線   " + "  ".join(f"{n}({'通す' if n not in WRONG else '止める'})" for n in names))
    table = {}
    for line in lines:
        rates = {}
        for name in names:
            v = [gate_fails(x, name, line) for x in rows if name in x["p"]]
            rates[name] = float(np.mean(v) if name in WRONG else 1 - np.mean(v))
        table[str(line)] = rates
        print(f"{line:4.2f} " + "  ".join(f"{100 * rates[n]:6.1f}%" for n in names))
    print(f"\n語の長さ・場所ごと（線 {by_length_line}）")
    groups = defaultdict(list)
    for x in rows:
        groups[(x["pos"], x["n"])].append(x)
    for key in sorted(groups):
        g = groups[key]
        parts = []
        for name in names:
            v = [gate_fails(x, name, by_length_line) for x in g if name in x["p"]]
            if v:
                parts.append(f"{name} {100 * (np.mean(v) if name in WRONG else 1 - np.mean(v)):5.1f}%")
        print(f"  {key[0]:5s} {key[1]}: ({len(g)}) " + "  ".join(parts))
    print("\n認識が別の声調を聞いた時に「正しい」と見直す線（変えた音節の確率 ≥ 線）")
    for sure in (0.3, 0.4, 0.5, 0.6, 0.7):
        parts = []
        for name in ("word_right", "clear_right", "word_wrong", "clear_wrong", "word_near"):
            v = [x["p"][name][x["at"]] >= sure for x in rows if name in x["p"] and x["at"] is not None]
            if v:
                parts.append(f"{name} {100 * np.mean(v):5.1f}%")
        print(f"  {sure:.1f}: " + "  ".join(parts))
    return table


def band_baseline(records, ranges, limit=E.PATTERN_LIMIT):
    """Today's check (`SpeakGate.syllableLine`): every judged syllable ≥ 65 against a band. Sentence tokens against up
    to 24 other natives' tokens of the same tones, length and place; words said alone against up to 24 other speakers'
    words said alone (like natives' lab recordings), and against one other speaker's (like the AI voice today)."""
    sentence, alone = defaultdict(list), defaultdict(list)
    for x in records:
        if x["take"] is not None:
            sentence[(x["n"], x["pos"], tuple(x["tones"]))].append((x["spk"], x["take"]))
        if x["variants"].get("word_right") is not None:
            alone[(x["n"], tuple(x["tones"]))].append((x["spk"], x["variants"]["word_right"]))
    r = np.random.default_rng(3)
    counts = defaultdict(lambda: [0, 0])

    def band_of(pool, x, size):
        others = [o for o in pool if o[0] != x["spk"]]
        if len(others) < min(size, 2):
            return None
        others = [others[i] for i in r.permutation(len(others))[:size]]
        return E.make_band([E.normalize(t, ranges[s]) for s, t in others])

    for x in records:
        rng = ranges[x["spk"]]
        said = E.surface(x["tones"])
        ks = judged_syllables(x["tones"], said)

        def fails(t, band):
            sc = E.score(E.normalize(t, rng), band)
            return None if sc is None else any(sc.syllables[k].total < E.CLOSE for k in ks)

        jobs = [("sentence", band_of(sentence[(x["n"], x["pos"], tuple(x["tones"]))], x, limit),
                 ["native", "vocoded", "clear_right", "clear_wrong", "native_wrong"])]
        if x["variants"]:
            pool = alone[(x["n"], tuple(x["tones"]))]
            jobs += [("alone 24", band_of(pool, x, limit), ["word_right", "word_near", "word_wrong"]),
                     ("alone 1", band_of(pool, x, 1), ["word_right", "word_near", "word_wrong"])]
        for label, band, names in jobs:
            if band is None:
                continue
            for name in names:
                t = x["take"] if name == "native" else x["variants"].get(name)
                if t is None:
                    continue
                v = fails(t, band)
                if v is None:
                    continue
                c = counts[(label, name)]
                c[0] += 1
                c[1] += v if name in WRONG else (not v)
    print("\n今の判定（帯・音節 ≥ 65）:")
    out = {}
    for (label, name), v in sorted(counts.items()):
        if v[0]:
            out[f"{label}/{name}"] = round(v[1] / v[0], 4)
            print(f"  {label:9s} {name:13s} {'止める' if name in WRONG else '通す'} {100 * v[1] / v[0]:5.1f}% ({v[0]})")
    return out


def judged_syllables(written, said):
    """The syllables the review checks: not the ones natives change (3+3's first, 一, 不) and not a neutral one (a
    neutral syllable said full is still the word)."""
    return [k for k in range(len(said)) if said[k] == written[k] and said[k] != 5]


def synthetic_check(model, path: Path, lines=(0.05, 0.1, 0.15, 0.2)):
    """The same judge on `diagnosis_eval.py`'s synthetic words said alone (ranges from a glide, learners' cases)."""
    records = pickle.loads(path.read_bytes())
    by = defaultdict(list)
    for r in records:
        ks = judged_syllables(r["written"], r["said"])
        p = [chance(model, r["take"], r["written"], k).get(r["said"][k], 0.0) for k in ks]
        at = r["expect"][1] if r["case"] == "tone-swap" else None
        by[r["case"]].append((p, ks, at))
    print("\n合成の声（1語だけ）: 線ごとに 通す（tone-swap は 止める）")
    for line in lines:
        row = []
        for case, v in by.items():
            if case == "tone-swap":
                rate = np.mean([p[ks.index(at)] < line if at in ks else False for p, ks, at in v])
            else:
                rate = np.mean([all(x >= line for x in p) for p, _, _ in v])
            row.append(f"{case} {100 * rate:.0f}%")
        print(f"  {line:4.2f}: " + "  ".join(row))


def export(cache: Path, line: float, sure: float):
    """Trains on every speaker and writes the app's weights and the fixture `ToneJudgeTests` checks the phone against."""
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], [r for r in data["records"] if r["spk"] in data["ranges"]]
    r = np.random.default_rng(5)
    X1, y1, _ = rows_of(records, ranges, r, jitter=False, use_variants=True)
    X2, y2, _ = rows_of(records, ranges, r, jitter=True, use_variants=True)
    model = make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
    scaler, vote = model.steps[0][1], model.steps[1][1]
    assert vote.classes_.tolist() == TONES
    members = []
    for mlp in vote.estimators_:
        # each member learned the tones as 0…4 (the vote's own labels), in `TONES` order
        assert mlp.classes_.tolist() == list(range(len(TONES))) and mlp.out_activation_ == "softmax"
        members.append(dict(hidden=dict(weights=np.round(mlp.coefs_[0].T, 7).tolist(),
                                         bias=np.round(mlp.intercepts_[0], 7).tolist()),
                            output=dict(weights=np.round(mlp.coefs_[1].T, 7).tolist(),
                                        bias=np.round(mlp.intercepts_[1], 7).tolist())))
    w = dict(tones=TONES, mean=scaler.mean_.tolist(), scale=scaler.scale_.tolist(), members=members,
             line=line, sure=sure,
             source="Common Voice Scripted Speech 27.0 zh-TW, speakers born in Taiwan (CC0); cv_tone_judge.py",
             speakers=len(ranges), rows=int(len(y1) + len(y2)))
    app = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation" / "ToneJudge.json"
    app.write_text(json.dumps(w, separators=(",", ":")))
    # The fixture: a made-up word (no voice of anyone in it), its inputs and chances.
    fr = np.random.default_rng(1)
    cases = []
    for tones in ([1], [2, 4], [3, 3], [4, 5], [3, 2, 1]):
        take = []
        start = 0.0
        for t in E.surface(tones):   # the shapes natives say (3+3's first as a 2nd)
            base = {1: 4.3, 2: 2.8, 3: 1.8, 4: 4.2, 5: 2.3}[t] + fr.normal(0, 0.2)
            slope = {1: 0.0, 2: 1.4, 3: -0.8, 4: -2.4, 5: -0.4}[t]
            levels = [base + slope * k / 9 + fr.normal(0, 0.05) for k in range(10)]
            dur = float(fr.uniform(0.18, 0.32))
            take.append(E.NormSyl(levels, [float(-6 + fr.normal(0, 2)) for _ in range(10)], 0.0, dur,
                                  float(-8 + fr.normal(0, 2)), start, start + dur))
            start += dur + 0.03
        total = sum(t.duration for t in take)
        for t in take:
            t.share = t.duration / total
        said = E.surface(tones)
        feats = [features(take, tones, k) for k in range(len(take))]
        cases.append(dict(take=[dict(levels=t.levels, loudness=t.loudness, share=t.share, duration=t.duration,
                                     meanLoudness=t.mean_loudness, start=t.start, end=t.end) for t in take],
                          said=said, features=[list(map(float, f)) for f in feats],
                          chances=model.predict_proba(np.array(feats, np.float32)).tolist()))
    fixture = HERE.parents[1] / "ios" / "CatchWordsTests" / "ToneJudgeFixture.json"
    fixture.write_text(json.dumps(cases))
    for c in cases:
        print("  fixture", c["said"], [round(row[t - 1], 3) for row, t in zip(c["chances"], c["said"])])
    print("wrote", app, app.stat().st_size, "bytes and", fixture)


def citation_holdout(cache: Path, cns: Path, more: list[Path] = ()):
    """Syllables said alone by a voice the judge never heard (全字庫: train with one voice, judge the other), with and
    without the other voice in training: the right reading's chance ≥ line, the top tone, and a whole other tone said
    clearly (WORLD) stopped."""
    data = pickle.loads(cache.read_bytes())
    d = pickle.loads(cns.read_bytes())
    ranges = {**data["ranges"], **d["ranges"]}
    base = [x for x in data["records"] if x["spk"] in data["ranges"]]
    base += [x for m in more for x in pickle.loads(m.read_bytes())["records"] if x["spk"] in data["ranges"]]
    r = np.random.default_rng(5)
    voices = sorted({x["spk"] for x in d["records"]})
    for held in voices:
        test = [x for x in d["records"] if x["spk"] == held]
        other = [x for x in d["records"] if x["spk"] != held]
        for label, train in (("CV だけ", base), ("CV ＋ もう1人の全字庫", base + other)):
            X1, y1, _ = rows_of(train, ranges, r, jitter=False)
            X2, y2, _ = rows_of(train, ranges, r, jitter=True)
            model = make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
            by = defaultdict(lambda: defaultdict(list))
            for x in test:
                t = x["tones"][0]
                c = chance(model, E.normalize(x["take"], ranges[held]), x["tones"], 0)
                by[t]["p"].append(c.get(t, 0.0))
                by[t]["top"].append(max(c, key=c.get) == t)
                v = x["variants"].get("word_wrong")
                if v is not None:
                    c2 = chance(model, E.normalize(v, ranges[held]), x["tones"], 0)
                    by[t]["wrong"].append(c2.get(t, 0.0))
                    by[(t, x["said"])]["wrong"].append(c2.get(t, 0.0))
            print(f"\n{held} を判定（学習: {label}）", flush=True)
            for t in (1, 2, 3, 4):
                g = by[t]
                print(f"  第{t}声 ({len(g['p'])}): 通す 0.02 {100 * np.mean(np.array(g['p']) >= 0.02):5.1f}%"
                      f"  0.05 {100 * np.mean(np.array(g['p']) >= 0.05):5.1f}%  一番 {100 * np.mean(g['top']):5.1f}%"
                      f"  別の声調を止める 0.05 {100 * np.mean(np.array(g['wrong']) < 0.05):5.1f}%"
                      f"  0.02 {100 * np.mean(np.array(g['wrong']) < 0.02):5.1f}%", flush=True)
            for a, b in ((3, 2), (2, 3)):
                w = by[(a, b)]["wrong"]
                if w:
                    print(f"  第{a}声を第{b}声で言った ({len(w)}): 止める 0.05 {100 * np.mean(np.array(w) < 0.05):5.1f}%")
            allp = np.concatenate([np.array(by[t]["p"]) for t in (1, 2, 3, 4)])
            allw = np.concatenate([np.array(by[t]["wrong"]) for t in (1, 2, 3, 4)])
            print(f"  全部: 通す 0.05 {100 * np.mean(allp >= 0.05):5.1f}%  止める 0.05 {100 * np.mean(allw < 0.05):5.1f}%",
                  flush=True)


if __name__ == "__main__":
    if sys.argv[1] == "--cns":   # --cns <cache> <cns.pkl> [more.pkl…]
        citation_holdout(Path(sys.argv[2]), Path(sys.argv[3]), [Path(a) for a in sys.argv[4:]])
    elif sys.argv[1] == "--with":   # --with <cache> <out.json> <always.pkl> [more.pkl…]
        evaluate(Path(sys.argv[2]), Path(sys.argv[3]), [Path(a) for a in sys.argv[5:]], [Path(sys.argv[4])])
    elif sys.argv[1] == "--more":   # --more <cache> <out.json> <more.pkl>…
        evaluate(Path(sys.argv[2]), Path(sys.argv[3]), [Path(a) for a in sys.argv[4:]])
    elif sys.argv[1] == "--export":
        export(Path(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]))
    else:
        evaluate(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) > 2 else None)
