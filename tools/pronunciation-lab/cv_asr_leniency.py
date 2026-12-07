"""Does a speech recognizer let a tone said wrong through? (a stand-in for the iPhone's recognition, `SpeakGate`;
2026-12-06)

The review passes a spoken answer the phone's recognition takes for the word, whatever the pitch. A recognizer reads a
word with its language model, so it may write the right word for a tone said wrong. The iPhone's recognition cannot run
here (the lab's 「復習の合格ライン」 counts it on the phone: `GateLab.Leniency`); a public one, Whisper, stands in.

Common Voice zh-TW speakers of one held-out fold (fold 0 of `cv_tone_judge.folds`; the tone judge is trained without
them). Words: the segmenter's (jieba) 1–3 syllable words of each sentence, cut at the aligner's boundaries. For each,
the same audio `cv_gate_eval.token_pass` makes: the word said alone (WORLD, slower) right, with one whole tone said as
another, with a near miss; and the sentence cut itself. Each goes through Whisper and the judge. Only totals are kept.

    python -I cv_asr_leniency.py run <cvgate.pkl> <cv dir> <aligned.jsonl> <whisper dir> <out.pkl> [speakers] [per]
    python -I cv_asr_leniency.py report <out.pkl> [strict lines…]
    NBEST=5 python -I cv_asr_leniency.py run …; python -I cv_asr_leniency.py nbest <out.pkl>   # the top candidates

(`VARIANTS=word_right,word_wrong` keeps only those; the audio and the sample stay the same.)

`word_sound` (2026-12-07): the word said alone with one syllable's consonant or vowel changed — that syllable cut from
another sentence of the same speaker whose syllable differs from it only in its initial or only in its final (never by
a sound most Taiwanese speakers do not keep apart: zh/z, ch/c, sh/s, -eng/-en, -ing/-in), then every syllable given the
word's own tones. The tone judge cannot hear such a change; this counts what the recognizer's other candidates let
through (`SpeakGate.rescued`).
"""

import json
import os
import pickle
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
import jieba
from pypinyin import Style, lazy_pinyin

jieba.setLogLevel(60)
WORD_MIN = 1
VARIANTS = os.environ.get("VARIANTS", "native,word_right,word_wrong,word_near").split(",")
NBEST = int(os.environ.get("NBEST", "1"))   # >1: also keep the recognizer's other beams (`nbest`)
SAVED_ONLY = os.environ.get("SAVED_ONLY") == "1"   # only the rows a stopped run recognized (no new recognition)

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB))
import cv_gate_eval as G  # noqa: E402
import cv_tone_judge as J  # noqa: E402

E, I = G.E, G.I


def wave(w: G.World, rng, spans, stretch):
    """World.word, but the waveform."""
    f0, sp, ap, t = w.f0, w.sp, w.ap, w.t
    if stretch != 1.0:
        idx = np.clip(np.round(np.arange(int(len(f0) * stretch)) / stretch).astype(int), 0, len(f0) - 1)
        f0, sp, ap = f0[idx], sp[idx], ap[idx]
        t = np.arange(len(f0)) * 0.005
    f0 = f0.copy()
    for a, b, contour in spans:
        a, b = a * stretch, b * stretch
        inside = (t >= a) & (t < b) & (f0 > 0)
        if inside.sum() < 4:
            return None
        lv = np.interp(np.linspace(0, len(contour) - 1, inside.sum()), np.arange(len(contour)), contour)
        target = np.log2([E.hertz(rng.semitones_at(v)) for v in lv])
        tt = t[inside]
        ww = np.clip(np.minimum(tt - a, b - tt) / 0.015, 0, 1)
        old = np.log2(f0[inside])
        f0[inside] = 2 ** (old + ww * (target - old))
    return w.pw.synthesize(np.ascontiguousarray(f0), np.ascontiguousarray(sp), np.ascontiguousarray(ap), G.SR,
                           frame_period=5.0).astype(np.float32)


INITIALS = ("zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s")


def toneless(pinyin):
    return pinyin[:-1] if pinyin[-1:].isdigit() else pinyin


def split(syllable):
    """(initial, final) of a toneless pinyin syllable (y and w belong to the final)."""
    for i in INITIALS:
        if syllable.startswith(i) and len(syllable) > len(i):
            return i, syllable[len(i):]
    return "", syllable


def plain(syllable):
    """`SpeakGate.plain`: the sounds most Taiwanese speakers do not keep apart, merged."""
    for a, b in (("zh", "z"), ("ch", "c"), ("sh", "s")):
        if syllable.startswith(a):
            syllable = b + syllable[len(a):]
    if syllable.endswith("eng") or syllable.endswith("ing"):
        syllable = syllable[:-1]
    return syllable


def sound_neighbours(target, have):
    """The syllables among `have` that differ from `target` only in the initial or only in the final, and not by a
    Taiwanese merger."""
    ti, tf = split(target)
    out = []
    for q in have:
        if q == target or plain(q) == plain(target):
            continue
        qi, qf = split(q)
        if (qi == ti) != (qf == tf):
            out.append(q)
    return sorted(out)


def splice(x, win, k, donor):
    """The word's audio with syllable `k` replaced by `donor`, padded as `G.cut`, and the syllables' bounds in it."""
    a0, b0 = win[0]["start"], win[-1]["end"]
    sk, ek = win[k]["start"], win[k]["end"]
    f = int(0.005 * G.SR)

    def faded(y):
        y = y.copy()
        if len(y) > 2 * f:
            ramp = np.linspace(0, 1, f, dtype=np.float32)
            y[:f] *= ramp
            y[-f:] *= ramp[::-1]
        return y

    before = x[int(a0 * G.SR):int(sk * G.SR)]
    after = x[int(ek * G.SR):int(b0 * G.SR)]
    body = np.concatenate([faded(before) if len(before) else before, faded(donor), faded(after) if len(after) else after])
    fade = int(G.FADE * G.SR)
    if len(body) > 2 * fade:
        ramp = np.linspace(0, 1, fade, dtype=np.float32)
        body[:fade] *= ramp
        body[-fade:] *= ramp[::-1]
    pad = np.zeros(int(G.PAD * G.SR), np.float32)
    shift = len(donor) / G.SR - (ek - sk)
    bounds = []
    for j, syl in enumerate(win):
        a, b = syl["start"] - a0, syl["end"] - a0
        if j == k:
            b = a + len(donor) / G.SR
        elif j > k:
            a, b = a + shift, b + shift
        bounds.append((G.PAD + a, G.PAD + b))
    return np.concatenate([pad, body, pad]), bounds


def run(argv):
    cache, cvdir, aligned, whisper, out = map(Path, argv[:5])
    n_spk = int(argv[5]) if len(argv) > 5 else 40
    per = int(argv[6]) if len(argv) > 6 else 8
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], [r for r in data["records"] if r["spk"] in data["ranges"]]
    fold = J.folds(np.array([r["spk"] for r in records]))
    model_path = out.with_suffix(".model.pkl")
    if model_path.exists():
        model = pickle.loads(model_path.read_bytes())
    else:
        r = np.random.default_rng(5)
        train = [x for x in records if fold[x["spk"]] != 0]
        X1, y1, _ = J.rows_of(train, ranges, r, jitter=False)
        X2, y2, _ = J.rows_of(train, ranges, r, jitter=True)
        model = J.make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
        model_path.write_bytes(pickle.dumps(model))
        print("judge trained on", len(y1) + len(y2), "rows", flush=True)
    col = {t: i for i, t in enumerate(model.classes_.tolist())}

    utts = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        utts[u["spk"]].append(u)
    test = sorted(s for s in ranges if fold.get(s) == 0 and s in utts)
    r = np.random.default_rng(17)
    speakers = [test[i] for i in sorted(r.choice(len(test), min(n_spk, len(test)), replace=False))]

    clips, rows = [], []
    rs = np.random.default_rng(29)   # the sound swaps' own draws: the words and the other variants stay the same
    for spk in speakers:
        rng = ranges[spk]
        inventory = defaultdict(list)
        if "word_sound" in VARIANTS:
            for u2 in utts[spk]:
                for s2 in u2["syllables"]:
                    if s2["end"] - s2["start"] >= 0.08:
                        inventory[toneless(s2["pinyin"])].append((u2["utt"], s2))
        cands = []
        for u in utts[spk]:
            syl = u["syllables"]
            i0 = 0
            for word in jieba.cut("".join(s["char"] for s in syl)):
                win = syl[i0:i0 + len(word)]
                i0 += len(word)
                if not (WORD_MIN <= len(word) <= 3) or "".join(s["char"] for s in win) != word:
                    continue
                if any(s["char"] in G.SKIP for s in win):
                    continue
                cands.append((u, "word", win))
        for i in r.permutation(len(cands))[:per]:
            u, pos, win = cands[i]
            x = G.load(cvdir / "test" / "wav" / spk / u["utt"])
            n = len(win)
            tones = [G.tone_of(s["pinyin"]) for s in win]
            said = E.surface(tones)
            options = G.swaps(tones)
            ks = sorted({k for k, _ in options if said[k] != 5})
            if not ks:
                continue
            k = int(ks[r.integers(len(ks))])
            t2 = int([t for kk, t in options if kk == k][r.integers(len([t for kk, t in options if kk == k]))])
            a0, b0 = win[0]["start"], win[-1]["end"]
            seg = G.cut(x, a0, b0)
            w = G.World(seg)
            bounds = [(G.PAD + s["start"] - a0, G.PAD + s["end"] - a0) for s in win]
            alone, shaped = G.said_alone(said, r)
            stretch = float(r.uniform(1.0, 1.6))

            def word_with(c):
                shapes = list(alone)
                if c is not None:
                    shapes[k] = c
                return wave(w, rng, [(p, q, cc) for (p, q), cc in zip(bounds, shapes)], stretch)

            # The contours are drawn either way (the sample stays the same); only the wanted variants are synthesized.
            wrong, near = shaped(k, G.citation(t2)), shaped(k, G.NEAR_MISS[said[k]])
            audio = {"native": seg}
            for name, c in (("word_right", None), ("word_wrong", wrong), ("word_near", near)):
                audio[name] = word_with(c) if name in VARIANTS else None
            swap = None
            if "word_sound" in VARIANTS:
                audio["word_sound"] = None
                sounds = [(j, q) for j in range(n)
                          for q in sound_neighbours(toneless(win[j]["pinyin"]), inventory)]
                if sounds:
                    j, q = sounds[int(rs.integers(len(sounds)))]
                    utt2, s2 = inventory[q][int(rs.integers(len(inventory[q])))]
                    x2 = x if utt2 == u["utt"] else G.load(cvdir / "test" / "wav" / spk / utt2)
                    donor = x2[int(s2["start"] * G.SR):int(s2["end"] * G.SR)]
                    seg2, bounds2 = splice(x, win, j, donor)
                    w2 = G.World(seg2)
                    audio["word_sound"] = wave(w2, rng, [(p, q2, cc) for (p, q2), cc in zip(bounds2, alone)], stretch)
                    swap = (j, toneless(win[j]["pinyin"]), q)
            for name, y in audio.items():
                if y is None or name not in VARIANTS:
                    continue
                take = E.analyze_frames(I.frames(y), n)
                p = None
                if take is not None:
                    nz = E.normalize(take, rng)
                    pr = model.predict_proba(np.array([J.features(nz, tones, j) for j in range(n)], np.float32))
                    p = [float(pr[j][col[said[j]]]) if said[j] in col else 0.0 for j in range(n)]
                rows.append(dict(spk=spk, chars="".join(s["char"] for s in win), pinyin=[s["pinyin"] for s in win],
                                 tones=tones, said=said, at=k, t2=t2, variant=name, p=p,
                                 swap=swap if name == "word_sound" else None))
                clips.append(y)
        print(spk, len(rows), flush=True)

    import torch
    from transformers import WhisperForConditionalGeneration, WhisperProcessor
    torch.set_num_threads(4)
    proc = WhisperProcessor.from_pretrained(whisper)
    asr = WhisperForConditionalGeneration.from_pretrained(whisper, dtype=torch.float32).eval()
    B = max(2, 16 // NBEST)   # beams take NBEST times the memory
    prompt_ids = [proc.tokenizer.convert_tokens_to_ids(t)
                  for t in ("<|startoftranscript|>", "<|zh|>", "<|transcribe|>", "<|notimestamps|>")]
    # What the recognizer wrote so far, by row (the audio is made the same way each run): a stopped run goes on from here.
    done_path = out.with_suffix(".asr.pkl")
    done = pickle.loads(done_path.read_bytes()) if done_path.exists() else {}
    for i in range(0, len(clips), B):
        batch = clips[i:i + B]
        if all(i + j in done for j in range(len(batch))):
            for j in range(len(batch)):
                rows[i + j].update(done[i + j])
            continue
        if SAVED_ONLY:
            continue
        feats = proc([c for c in batch], sampling_rate=G.SR, return_tensors="pt").input_features
        with torch.no_grad():
            if NBEST > 1:
                # Whisper's own generate copies each clip `num_return_sequences` times and returns each copy's best
                # (five times the same text); the plain beam search returns the beams themselves.
                from transformers import GenerationMixin
                prompt = torch.tensor([prompt_ids] * len(batch))
                ids = GenerationMixin.generate(asr, input_features=feats, decoder_input_ids=prompt, num_beams=NBEST,
                                               num_return_sequences=NBEST, max_new_tokens=24)
            else:
                ids = asr.generate(feats, language="zh", task="transcribe", max_new_tokens=24)
        texts = proc.batch_decode(ids, skip_special_tokens=True)
        for j in range(len(batch)):
            got = {"text": texts[j * NBEST]}
            if NBEST > 1:
                got["nbest"] = texts[j * NBEST:(j + 1) * NBEST]
            rows[i + j].update(got)
            done[i + j] = got
        done_path.write_bytes(pickle.dumps(done))
        if (i // B) % 5 == 0:
            print(f"asr {i + len(batch)}/{len(clips)}", flush=True)
    if SAVED_ONLY:
        rows = [x for x in rows if "text" in x]
    out.write_bytes(pickle.dumps(rows))
    print("rows:", len(rows))

# MARK: - report




HAN = re.compile("[\\u3400-\\u9fff]")
LINE, SURE = 0.05, 0.5
# The tone judge's line on a word only one of the recognizer's other candidates had (`SpeakGate.rescueLine`).
RESCUE = 0.2


def py(s):
    return lazy_pinyin(s, style=Style.TONE3, neutral_tone_with_five=True)


def heard(row):
    text = row.get("text", "").strip()
    if not text:
        return "empty", []
    han = "".join(HAN.findall(text))
    if not han:
        return "other", []
    tgt, rec = py(row["chars"]), py(han)
    if han == row["chars"] or rec == tgt:
        return "word", []
    if len(rec) == len(tgt) and all(a[:-1] == b[:-1] for a, b in zip(rec, tgt)):
        return "tone", [i for i, (a, b) in enumerate(zip(rec, tgt)) if a != b]
    return "other", []


def decide(row, strict=None):
    kind, diffs = heard(row)
    p = row["p"]
    ks = J.judged_syllables(row["tones"], row["said"])
    if kind == "word":
        if strict is not None and p is not None and any(p[k] < strict for k in ks):
            return False
        return True
    if kind == "tone":
        return p is not None and all(p[d] >= SURE for d in diffs)
    if kind == "other":
        return False
    return p is None or not any(p[k] < LINE for k in ks)   # no recognition: the judge alone


def report(argv):
    rows = pickle.loads(Path(argv[0]).read_bytes())
    stricts = [float(x) for x in argv[1:]] or [0.005, 0.01, 0.02, 0.03, 0.05]
    by = defaultdict(list)
    for r in rows:
        by[r["variant"]].append(r)
    print("rows", len(rows), "speakers", len({r["spk"] for r in rows}))
    print("\nwhat the recognizer heard (%):")
    for v in [v for v in ("native", "word_right", "word_near", "word_wrong") if by[v]]:
        c = Counter(heard(r)[0] for r in by[v])
        n = len(by[v])
        print(f"  {v:11s} n={n:4d} " + "  ".join(f"{k} {100 * c[k] / n:5.1f}" for k in ("word", "tone", "other", "empty")))
    ww = [r for r in by["word_wrong"] if heard(r)[0] == "tone"]
    hit = sum(1 for r in ww if r["at"] in heard(r)[1])
    print(f"  word_wrong heard as another tone: the changed syllable among them {hit}/{len(ww)}")
    print("\nby length, word_wrong heard as the word (%):")
    for n in (1, 2, 3):
        xs = [r for r in by["word_wrong"] if len(r["tones"]) == n]
        if xs:
            print(f"  {n}: {100 * sum(heard(r)[0] == 'word' for r in xs) / len(xs):5.1f}  (n={len(xs)})")
    print("\nthe review's decision (% passed):")
    for s in [None] + stricts:
        cells = []
        for v in [v for v in ("native", "word_right", "word_near", "word_wrong") if by[v]]:
            xs = by[v]
            cells.append(f"{v} {100 * sum(decide(r, s) for r in xs) / len(xs):5.1f}")
        print(f"  judge on a recognized word {'off' if s is None else f'< {s}':8s}: " + "  ".join(cells))
    print("\nexamples of word_wrong heard as the word:")
    for r in [r for r in by["word_wrong"] if heard(r)[0] == "word"][:12]:
        print("  ", r["chars"], r["pinyin"], "syllable", r["at"], "said as tone", r["t2"], "->", r["text"].strip(),
              "p", [round(x, 3) for x in (r["p"] or [])])

def paired(rows, strict=0.02):
    """Of the words whose right reading the recognizer wrote as the word: how often it wrote the tone-swapped one as the
    word too, how many of those the judge stops at `strict`, and how many right ones it keeps."""
    pairs = defaultdict(dict)
    for r in rows:
        pairs[(r["spk"], r["chars"], r["at"], r["t2"])][r["variant"]] = r
    ok = [p for p in pairs.values() if "word_right" in p and "word_wrong" in p and heard(p["word_right"])[0] == "word"]
    lenient = [p for p in ok if heard(p["word_wrong"])[0] == "word"]
    return dict(right_heard=len(ok), swapped_heard_too=len(lenient),
                judge_stops=sum(not decide(p["word_wrong"], strict) for p in lenient),
                judge_keeps_right=sum(decide(p["word_right"], strict) for p in ok))


def kind_of(text, chars):
    """`heard` for one candidate text."""
    return heard(dict(text=text, chars=chars))


def nbest_decide(row, k, line=RESCUE, strict=0.02):
    """The review's decision (`SpeakGate.decide`) with the recognizer's top `k` candidates: when the best text does not
    pass (another word, or the word in other tones the judge is not sure of), the first of the other candidates that is
    the word, or the word with only tones differing, decides — the word when every judged syllable's right tone has a
    chance of `line` or more; the word in other tones when, besides, every syllable written differently is at `SURE`."""
    if decide(row, strict):
        return True
    kind, _ = heard(row)
    p = row["p"]
    if kind not in ("other", "tone") or k <= 1 or p is None:
        return False
    ks = J.judged_syllables(row["tones"], row["said"])
    for t in row.get("nbest", [])[1:k]:
        kk, diffs = kind_of(t, row["chars"])
        if kk == "word":
            return not any(p[j] < line for j in ks)
        if kk == "tone":
            return all(p[d] >= SURE for d in diffs) and not any(p[j] < line for j in ks)
    return False


def nbest_report(argv):
    rows = pickle.loads(Path(argv[0]).read_bytes())
    by = defaultdict(list)
    for r in rows:
        by[r["variant"]].append(r)
    names = [v for v in ("word_right", "word_near", "word_wrong", "word_sound") if by[v]]
    print("rows", len(rows), "speakers", len({r["spk"] for r in rows}))
    print("\nthe best text (%):")
    for v in names:
        c = Counter(heard(r)[0] for r in by[v])
        n = len(by[v])
        print(f"  {v:11s} n={n:4d} " + "  ".join(f"{x} {100 * c[x] / n:5.1f}" for x in ("word", "tone", "other", "empty")))
    print("\nbest text another word, the word among the top k (%):")
    for v in names:
        other = [r for r in by[v] if heard(r)[0] == "other"]
        cells = []
        for k in (2, 3, 5):
            hit = sum(any(kind_of(t, r["chars"])[0] in ("word", "tone") for t in r.get("nbest", [])[1:k]) for r in other)
            cells.append(f"top{k} {100 * hit / max(len(other), 1):5.1f}")
        print(f"  {v:11s} ({len(other)}) " + "  ".join(cells))
    print("\nthe review's decision (% passed):")
    for k in (1, 2, 3, 5):
        cells = [f"{v} {100 * sum(nbest_decide(r, k) for r in by[v]) / len(by[v]):5.1f}" for v in names]
        print(f"  {'today' if k == 1 else f'top {k}':6s}: " + "  ".join(cells))
    print("\nthe judge's line on a rescued word, top 5 (% passed):")
    for line in (0.05, 0.1, 0.2, 0.3):
        cells = [f"{v} {100 * sum(nbest_decide(r, 5, line) for r in by[v]) / len(by[v]):5.1f}" for v in names]
        print(f"  {line:4.2f}  : " + "  ".join(cells))
    print("\nlowest chance among the judged syllables, best text another word and the word among the top 5:")
    for v in names:
        lows = sorted(min([r["p"][j] for j in J.judged_syllables(r["tones"], r["said"])] or [1.0])
                      for r in by[v] if heard(r)[0] == "other" and r["p"] is not None
                      and any(kind_of(t, r["chars"])[0] in ("word", "tone") for t in r.get("nbest", [])[1:5]))
        if lows:
            q = [lows[int(f * (len(lows) - 1))] for f in (0.05, 0.25, 0.5)]
            under = sum(x < RESCUE for x in lows)
            print(f"  {v:11s} n={len(lows):3d}  5% {q[0]:.3f}  25% {q[1]:.3f}  50% {q[2]:.3f}  under {RESCUE}: {under}")
    out = {}
    for k in (1, 2, 3, 5):
        out[k] = {v: round(100 * sum(nbest_decide(r, k) for r in by[v]) / len(by[v]), 1) for v in names}
    return out


if __name__ == "__main__":
    if sys.argv[1] == "run":
        run(sys.argv[2:])
    elif sys.argv[1] == "nbest":
        print(json.dumps(nbest_report(sys.argv[2:])))
    else:
        report(sys.argv[2:])
        print("paired (strict 0.02):", paired(pickle.loads(Path(sys.argv[2]).read_bytes())))
