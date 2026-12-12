"""The consonant and vowel AI (`PhoneEar`) the way the app will use it: a short recording of a word, cut into syllables
by the app's own pitch analysis, not by a forced aligner.

`phone_ai.py` measured the heads on syllables cut by forced alignment inside whole read sentences. On the phone the
recording is one word with silence around it, and the syllables come from `ProsodyAnalyzer` (where the voice is) —
`PhoneEar.spans` looks for each syllable from where the voice before it ended. This asks whether that still works.

  aishell  speakers the heads never heard (fold 0 of `tone_ai.folds`; the heads are trained again without them):
           two-syllable stretches cut from their sentences with silence added, analysed as the app does (SwiftF0 + YIN,
           `engine.analyze_frames`), HuBERT run on the clip alone. Per span kind — the app's spans, the aligner's spans
           on the same clip, and the whole-sentence features of `phone_ai.py` — the share of natives' right sounds
           called wrong (target ≈ 5 %) and, for the learners' confusions, the share caught.
  lab      a lab export (設定 › 開発者 › 発音ラボ › 書き出し, 「音声も」): natives' right readings — the share of sounds
           called wrong — and 「音を変える」 readings — whether the changed sound is caught and the others are left alone.
           The pass line is the same as the tones': 95 % of right sounds kept, 90 % of changed sounds caught.

    python -I lab_phone.py aishell <aishell3> <aligned.jsonl> <hubert dir> <tone_features.npz> <PhoneEar.json> [stretches]
    python -I lab_phone.py lab <export.json> <hubert dir> <PhoneEar.json>
"""
from __future__ import annotations

import base64
import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import phone_ai as P  # noqa: E402

LEAD = 0.12
PAD = 0.3


# MARK: - The heads (PhoneEar.json)

def floats(b64: str) -> np.ndarray:
    return np.frombuffer(base64.b64decode(b64), dtype="<f4").astype(np.float64)


def load_ear(path: Path) -> dict:
    ear = json.loads(Path(path).read_text(encoding="utf-8"))
    for h in ear["heads"].values():
        h["mean"], h["scale"] = floats(h["mean"]), floats(h["scale"])
        h["weights"] = floats(h["weights"]).reshape(len(h["classes"]), -1)
        h["bias"] = np.array(h["bias"])
    return ear


def log_probs(h: dict, x: np.ndarray) -> np.ndarray:
    n = len(h["mean"])
    z = (x[:n] - h["mean"]) / np.where(h["scale"] == 0, 1, h["scale"])
    logits = h["weights"] @ z + h["bias"]
    logits -= logits.max()
    return logits - np.log(np.exp(logits).sum())


def thirds_in(frames: np.ndarray, start: float, end: float):
    centers = 0.02 * np.arange(len(frames)) + 0.0125
    sel = np.where((centers >= start) & (centers < end))[0]
    if len(sel) < 2:
        return None
    idx = np.array_split(sel, 3) if len(sel) >= 3 else [sel] * 3
    return np.concatenate([frames[i].mean(axis=0) for i in idx])


def app_spans(syllables) -> list[tuple[float, float]]:
    """`PhoneEar.spans`: from where the voice before ended (the first: LEAD before its voice) to its voice's end."""
    return [(max(0.0, s.start - LEAD) if k == 0 else syllables[k - 1].end, s.end) for k, s in enumerate(syllables)]


def hubert(model_dir: Path):
    import torch

    import build_hubert_coreml as B

    ear, _ = B.truncated(model_dir, 10)
    torch.set_num_threads(2)

    def run(x: np.ndarray) -> np.ndarray:
        with torch.inference_mode():
            return ear(torch.from_numpy(x.astype(np.float32))[None])[0].numpy()

    return run


def analyse(x: np.ndarray, n: int):
    import experiments as X
    import fusion

    return E.analyze_frames(fusion.frames(x.astype(np.float64), X.swiftf0_detect), n)


# MARK: - Counting

class Tally:
    """Natives' right sounds called wrong, and per (wanted, said) confusion the share caught."""

    def __init__(self):
        self.right = defaultdict(lambda: [0, 0])   # part → [flagged, n]
        self.hit = defaultdict(lambda: [0, 0])     # part → [argmax == wanted, n]
        self.caught = defaultdict(lambda: [0, 0])  # "part want<-said" → [caught, n]

    def add(self, ear: dict, x: np.ndarray, ini: str, fin: str):
        for part, sound in (("initial", ini), ("final", fin)):
            h = ear["heads"][part]
            if sound not in h["classes"]:
                continue
            lp = log_probs(h, x)
            k = h["classes"].index(sound)
            if h["lines"][k] is not None:
                self.right[part][0] += lp[k] < h["lines"][k]
                self.right[part][1] += 1
            self.hit[part][0] += int(np.argmax(lp)) == k
            self.hit[part][1] += 1
            for want, said in (P.INITIAL_PAIRS if part == "initial" else P.FINAL_PAIRS):
                if said != sound or want not in h["classes"]:
                    continue
                j = h["classes"].index(want)
                if h["lines"][j] is None:
                    continue
                key = f"{part} {want}<-{said}"
                self.caught[key][0] += lp[j] < h["lines"][j]
                self.caught[key][1] += 1

    def summary(self) -> dict:
        out = {}
        for part in ("initial", "final"):
            f, n = self.right[part]
            a, m = self.hit[part]
            pairs = {k.split(" ", 1)[1]: v for k, v in self.caught.items() if k.startswith(part) and v[1] >= 15}
            out[part] = dict(right_called_wrong=round(f / max(1, n), 4), n=n, accuracy=round(a / max(1, m), 4),
                             mean_caught=round(float(np.mean([c / t for c, t in pairs.values()])), 4) if pairs else None,
                             caught={k: dict(caught=round(c / t, 3), n=t) for k, (c, t) in sorted(pairs.items())})
        return out


def heads_without(features: Path, ear: dict, fold_out: int) -> dict:
    """The same heads trained again without the speakers of `fold_out` (the lines kept: they were set on held-out
    speakers already)."""
    import phone_heads as PH
    import tone_ai as T

    d = np.load(features)
    H = d["hubert10"].astype(np.float32)
    fold = T.folds(d["spk"])
    parts = [P.split(p) for p in d["pinyin"]]
    out = json.loads(json.dumps({k: v for k, v in ear.items() if k != "heads"}))
    out["heads"] = {}
    for name, h in ear["heads"].items():
        y = np.array([a if name == "initial" else b for a, b in parts])
        keep = np.isin(y, h["classes"]) & (fold != fold_out)
        n = h["thirds"] * 768
        m = PH.make().fit(H[keep][:, :n], y[keep])
        assert list(m.classes_) == h["classes"], name
        sc, lr = m.named_steps["standardscaler"], m.named_steps["logisticregression"]
        out["heads"][name] = dict(h, mean=sc.mean_, scale=sc.scale_, weights=lr.coef_, bias=lr.intercept_)
        print(f"{name}: trained without fold {fold_out}", flush=True)
    return out, d, fold


def aishell(root: Path, aligned: Path, model_dir: Path, features: Path, ear_path: Path, limit: int):
    import tone_ai as T
    from scipy.io import wavfile

    ear, d, fold = heads_without(features, load_ear(ear_path), 0)
    spk_fold = dict(zip(d["spk"], fold))
    # Whole-sentence features of the held-out speakers: the number phone_ai.py measures, for the same heads.
    whole = Tally()
    for k in np.where(fold == 0)[0]:
        ini, fin = P.split(d["pinyin"][k])
        whole.add(ear, d["hubert10"][k].astype(np.float64), ini, fin)
    run = hubert(model_dir)
    app, aligner = Tally(), Tally()
    done = failed = 0
    for u in T.syllables(aligned):
        if spk_fold.get(u["spk"]) != 0:
            continue
        sr, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        x = x.astype(np.float64) / 32768
        syl = u["syllables"]
        for k in range(0, len(syl) - 1, 3):
            a, b = syl[k], syl[k + 1]
            i0, i1 = int(max(0, a["start"] - 0.02) * sr), int(min(len(x) / sr, b["end"] + 0.02) * sr)
            pad = np.zeros(int(PAD * sr))
            clip = np.concatenate([pad, x[i0:i1], pad])
            take = analyse(clip, 2)
            if take is None:
                failed += 1
                continue
            frames = run(clip)
            offset = PAD - i0 / sr
            for s, span_app, (ini, fin) in zip((a, b), app_spans(take.syllables),
                                                (P.split(a["pinyin"]), P.split(b["pinyin"]))):
                xa = thirds_in(frames, *span_app)
                xb = thirds_in(frames, s["start"] + offset, s["end"] + offset)
                if xa is None or xb is None:
                    continue
                app.add(ear, xa, ini, fin)
                aligner.add(ear, xb, ini, fin)
            done += 1
            if done % 50 == 0:
                # Saved as it goes: a long run that is stopped still leaves its numbers.
                save(dict(stretches=done, analysis_failed=failed, partial=True, whole_sentence=whole.summary(),
                          clip_aligner_spans=aligner.summary(), clip_app_spans=app.summary()), quiet=True)
                print(f"{done} stretches", flush=True)
            if done >= limit:
                break
        if done >= limit:
            break
    save(dict(stretches=done, analysis_failed=failed, whole_sentence=whole.summary(),
              clip_aligner_spans=aligner.summary(), clip_app_spans=app.summary()))


def save(result: dict, quiet: bool = False):
    if not quiet:
        for name in ("whole_sentence", "clip_aligner_spans", "clip_app_spans"):
            for part in ("initial", "final"):
                r = result[name][part]
                print(f"{name:20s} {part:7s} right called wrong {r['right_called_wrong']:.3f} (n {r['n']})  "
                      f"accuracy {r['accuracy']:.3f}  mean caught {r['mean_caught']}")
    out = HERE / "results" / "lab_phone_aishell.json"
    out.write_text(json.dumps(result, ensure_ascii=False, indent=1))
    if not quiet:
        print(f"wrote {out}")


# MARK: - The lab's export

_INITIALS = [("zh", "ㄓ"), ("ch", "ㄔ"), ("sh", "ㄕ"), ("b", "ㄅ"), ("p", "ㄆ"), ("m", "ㄇ"), ("f", "ㄈ"), ("d", "ㄉ"),
             ("t", "ㄊ"), ("n", "ㄋ"), ("l", "ㄌ"), ("g", "ㄍ"), ("k", "ㄎ"), ("h", "ㄏ"), ("j", "ㄐ"), ("q", "ㄑ"),
             ("x", "ㄒ"), ("r", "ㄖ"), ("z", "ㄗ"), ("c", "ㄘ"), ("s", "ㄙ")]
_FINALS = {"a": "ㄚ", "o": "ㄛ", "e": "ㄜ", "ai": "ㄞ", "ei": "ㄟ", "ao": "ㄠ", "ou": "ㄡ", "an": "ㄢ", "en": "ㄣ",
           "ang": "ㄤ", "eng": "ㄥ", "ong": "ㄨㄥ", "i": "ㄧ", "ia": "ㄧㄚ", "ie": "ㄧㄝ", "iao": "ㄧㄠ", "iu": "ㄧㄡ",
           "ian": "ㄧㄢ", "in": "ㄧㄣ", "iang": "ㄧㄤ", "ing": "ㄧㄥ", "iong": "ㄩㄥ", "u": "ㄨ", "ua": "ㄨㄚ",
           "uo": "ㄨㄛ", "uai": "ㄨㄞ", "ui": "ㄨㄟ", "uan": "ㄨㄢ", "un": "ㄨㄣ", "uang": "ㄨㄤ", "ü": "ㄩ",
           "üe": "ㄩㄝ", "üan": "ㄩㄢ", "ün": "ㄩㄣ"}
_STANDALONE = [("a", "ㄚ"), ("o", "ㄛ"), ("e", "ㄜ"), ("ai", "ㄞ"), ("ei", "ㄟ"), ("ao", "ㄠ"), ("ou", "ㄡ"),
               ("an", "ㄢ"), ("en", "ㄣ"), ("ang", "ㄤ"), ("eng", "ㄥ"), ("er", "ㄦ"), ("yi", "ㄧ"), ("ya", "ㄧㄚ"),
               ("ye", "ㄧㄝ"), ("yao", "ㄧㄠ"), ("you", "ㄧㄡ"), ("yan", "ㄧㄢ"), ("yin", "ㄧㄣ"), ("yang", "ㄧㄤ"),
               ("ying", "ㄧㄥ"), ("yong", "ㄩㄥ"), ("yu", "ㄩ"), ("yue", "ㄩㄝ"), ("yuan", "ㄩㄢ"), ("yun", "ㄩㄣ"),
               ("wu", "ㄨ"), ("wa", "ㄨㄚ"), ("wo", "ㄨㄛ"), ("wai", "ㄨㄞ"), ("wei", "ㄨㄟ"), ("wan", "ㄨㄢ"),
               ("wen", "ㄨㄣ"), ("wang", "ㄨㄤ"), ("weng", "ㄨㄥ")]
_BUZZ = {"zh", "ch", "sh", "r", "z", "c", "s"}


def _zhuyin_table() -> dict:
    out = {zy: base for base, zy in _STANDALONE}
    for ini, zy in _INITIALS:
        if ini in _BUZZ:
            out.setdefault(zy, ini + "i")
        for fin, fz in _FINALS.items():
            written = fin.replace("ü", "u") if ini in "jqx" else fin
            out.setdefault(zy + fz, ini + written)
    return out


ZHUYIN = _zhuyin_table()


def bases(zhuyin: str) -> list[str] | None:
    """A space-separated zhuyin reading → toneless pinyin per syllable (the lab's prompts are written that way)."""
    out = []
    for s in zhuyin.split():
        core = "".join(c for c in s if c not in "ˊˇˋ˙ˉ")
        if core not in ZHUYIN:
            return None
        out.append(ZHUYIN[core])
    return out


def changed_base(base: str, part: str, said_from: str, said_to: str) -> str | None:
    """`SoundChangePlan`: the syllable with its consonant or vowel part said as another (pinyin, toneless)."""
    if part == "initial":
        return said_to + base[len(said_from):] if base.startswith(said_from) else None
    glide = {b: f for b, f in [("yi", "i"), ("ya", "ia"), ("ye", "ie"), ("yao", "iao"), ("you", "iu"), ("yan", "ian"),
                               ("yin", "in"), ("yang", "iang"), ("ying", "ing"), ("yong", "iong"), ("yu", "ü"),
                               ("yue", "üe"), ("yuan", "üan"), ("yun", "ün"), ("wu", "u"), ("wa", "ua"), ("wo", "uo"),
                               ("wai", "uai"), ("wei", "ui"), ("wan", "uan"), ("wen", "un"), ("wang", "uang"),
                               ("weng", "ueng")]}
    if base in glide:
        ini, fin = "", glide[base]
    else:
        ini = next((i for i, _ in _INITIALS if base.startswith(i)), "")
        fin = base[len(ini):]
        if ini in ("j", "q", "x") and fin.startswith("u"):
            fin = "ü" + fin[1:]
    if fin != said_from:
        return None
    if not ini:
        return {f: b for b, f in glide.items()}.get(said_to, said_to)
    return ini + (said_to.replace("ü", "u") if ini in ("j", "q", "x") else said_to)


def lab(export: Path, model_dir: Path, ear_path: Path):
    import lab_export as LX

    ear = load_ear(ear_path)
    run = hubert(model_dir)
    right = Tally()
    changes = defaultdict(lambda: [0, 0])   # "initial zh<-z" → [caught, n]
    untouched = Tally()
    skipped = 0
    for take, audio in LX.load(export):
        b = bases(take.meta.get("zhuyin") or "") if take.meta.get("zhuyin") else None
        if audio is None or b is None or len(b) != len(take.take.syllables) or not take.is_correct:
            skipped += 1
            continue
        frames = run(audio)
        for span, base in zip(app_spans(take.take.syllables), b):
            x = thirds_in(frames, *span)
            if x is not None:
                right.add(ear, x, *P.split(base))
    for s in LX.sound_changes(export):
        b = bases(s["zhuyin"] or "")
        if s["audio"] is None or b is None:
            skipped += 1
            continue
        take = analyse(s["audio"], len(b))
        said = changed_base(b[s["syllable"]], s["part"], s["said_from"], s["said_to"])
        if take is None or said is None:
            skipped += 1
            continue
        frames = run(s["audio"])
        for k, (span, base) in enumerate(zip(app_spans(take.syllables), b)):
            x = thirds_in(frames, *span)
            if x is None:
                continue
            if k != s["syllable"]:
                untouched.add(ear, x, *P.split(base))
                continue
            want, got = P.split(base), P.split(said)
            part = 0 if s["part"] == "initial" else 1
            h = ear["heads"][s["part"]]
            if want[part] not in h["classes"] or h["lines"][h["classes"].index(want[part])] is None:
                continue
            j = h["classes"].index(want[part])
            lp = log_probs(h, x)
            key = f"{s['part']} {want[part]}<-{got[part]}"
            changes[key][0] += lp[j] < h["lines"][j]
            changes[key][1] += 1
    caught = sum(c for c, _ in changes.values()), sum(n for _, n in changes.values())
    result = dict(right=right.summary(), changed_caught=round(caught[0] / max(1, caught[1]), 4), changed=caught[1],
                  per_change={k: dict(caught=c, n=n) for k, (c, n) in sorted(changes.items())},
                  other_syllables_of_changed_words=untouched.summary(), skipped=skipped)
    print(json.dumps(result, ensure_ascii=False, indent=1))


def selftest():
    assert bases("ㄓ ㄉㄠˋ") == ["zhi", "dao"]
    assert bases("ㄌㄩˋ") == ["lü"] and bases("ㄑㄩˋ") == ["qu"] and bases("ㄩˊ") == ["yu"]
    assert changed_base("zhi", "initial", "zh", "z") == "zi"
    assert changed_base("ping", "final", "ing", "in") == "pin"
    assert changed_base("qu", "final", "ü", "i") == "qi"
    assert changed_base("yu", "final", "ü", "u") == "wu"
    assert changed_base("lü", "final", "ü", "u") == "lu"
    assert P.split("zi") == ("z", "-i(z)") and P.split("lu") == ("l", "u")
    print("ok")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "aishell":
        aishell(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]), Path(sys.argv[6]),
                int(sys.argv[7]) if len(sys.argv) > 7 else 600)
    elif cmd == "lab":
        lab(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))
    elif cmd == "--selftest":
        selftest()
    else:
        print(__doc__)
