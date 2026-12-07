"""The tone judge on Taiwanese syllables said alone, as the review hears a one-syllable word (2026-12-07).

`cv_tone_judge.py` learned from, and was measured on, the first and last syllables of read sentences (Common Voice
zh-TW). The review hears a word said alone. Here: every syllable of 全字庫 (CNS 11643) syllable audio — one woman and
one man, Taiwanese studio readings of each syllable with each tone (數位發展部，CNS11643中文標準交換碼全字庫網站;
政府資料開放授權條款第1版 — the audio stays in the lab, only these totals are kept).

For each recording: the app's measures (`engine.analyze_frames`, one syllable) on the speaker's range from all their
recordings (`SpeakerRange.from_speech`, like the AI voice's), then the app's judge (`ToneJudge.json`, run here as the
phone runs it). Out: per tone, how often the right reading passes the line (the chance of the written tone ≥ line),
how often the judge's top tone is the written one, and the confusions. Also each recording with its pitch replaced
(WORLD) by another tone said clearly (`cv_gate_eval.citation`): how often the line stops it.

    python -I citation_eval.py <Voice.zip> [ToneJudge.json] [--wrong]
    python -I citation_eval.py --records <Voice.zip> <cns.pkl>   # the same syllables as `cv_gate_eval` records

`--records`: each syllable as a token said alone (spk "cnsF" / "cnsM", their ranges), with one variant: its pitch
replaced (WORLD) by another tone said clearly ("word_wrong", the tone said in "said") — for `cv_tone_judge.py --cns`.
"""
from __future__ import annotations

import io
import json
import subprocess
import sys
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import cv_gate_eval as G  # noqa: E402
import cv_tone_judge as T  # noqa: E402

SR = 16_000
LINES = (0.02, 0.05, 0.1)
APP_JUDGE = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation" / "ToneJudge.json"


class AppJudge:
    """`ToneJudge.swift`: standardise, each member's ReLU layer and softmax, the members' chances averaged."""

    def __init__(self, path: Path):
        w = json.loads(path.read_text())
        self.tones = w["tones"]
        self.mean, self.scale = np.array(w["mean"]), np.array(w["scale"])
        self.members = [(np.array(m["hidden"]["weights"]), np.array(m["hidden"]["bias"]),
                         np.array(m["output"]["weights"]), np.array(m["output"]["bias"])) for m in w["members"]]

    def chances(self, feats) -> dict[int, float]:
        x = (np.array(feats, float) - self.mean) / self.scale
        total = np.zeros(len(self.tones))
        for w1, b1, w2, b2 in self.members:
            h = np.maximum(0, w1 @ x + b1)
            z = w2 @ h + b2
            e = np.exp(z - z.max())
            total += e / e.sum()
        total /= len(self.members)
        return dict(zip(self.tones, total.tolist()))


def decode(mp3: bytes) -> np.ndarray:
    out = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", "pipe:0", "-ac", "1", "-ar", str(SR), "-f", "s16le",
                          "pipe:1"], input=mp3, capture_output=True, check=True).stdout
    return np.frombuffer(out, np.int16).astype(np.float32) / 32768.0


def tone_of(name: str) -> int:
    return int(name[-1]) if name[-1].isdigit() else 1


def voices(zip_path: Path):
    """{voice: [(syllable name, samples)]} from the archive's female.zip / male.zip."""
    outer = zipfile.ZipFile(zip_path)
    out = {}
    for inner_name, voice in (("female.zip", "F"), ("male.zip", "M")):
        inner = zipfile.ZipFile(io.BytesIO(outer.read(inner_name)))
        items = []
        for info in inner.infolist():
            name = info.filename.rsplit("/", 1)[-1]
            if not name.lower().endswith(".mp3"):
                continue
            stem = name[:-4]
            if stem[:1] in "FM":
                stem = stem[1:]
            items.append((stem, decode(inner.read(info))))
        out[voice] = items
    return out


def padded(x: np.ndarray) -> np.ndarray:
    pad = np.zeros(int(0.3 * SR), np.float32)
    return np.concatenate([pad, x, pad])


def records(zip_path: Path, out: Path):
    import pickle
    r = np.random.default_rng(17)
    ranges, recs = {}, []
    for voice, items in voices(zip_path).items():
        spk = "cns" + voice
        frames, pitches = {}, []
        for stem, x in items:
            fr = I.frames(padded(x))
            frames[stem] = (x, fr)
            pitches += [p for p in E.track(fr) if p is not None]
        p = sorted(pitches)
        rng = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
        ranges[spk] = rng
        for stem, (x, fr) in frames.items():
            tone = tone_of(stem)
            if tone == 5:
                continue
            take = E.analyze_frames(fr, 1)
            if take is None:
                continue
            t2 = int(r.choice([t for t in (1, 2, 3, 4) if t != tone]))
            w = G.World(padded(x))
            wrong = w.take(1, rng, 0.3, 0.3 + len(x) / SR, G.citation(t2))
            recs.append(dict(spk=spk, utt=stem, n=1, pos="alone", tones=[tone], chars=stem, take=take, at=0,
                             said=t2, variants={"word_wrong": wrong} if wrong is not None else {}))
        print(spk, len(recs), flush=True)
    out.write_bytes(pickle.dumps(dict(ranges=ranges, records=recs)))


def main():
    if sys.argv[1] == "--records":
        records(Path(sys.argv[2]), Path(sys.argv[3]))
        return
    zip_path = Path(sys.argv[1])
    args = [a for a in sys.argv[2:] if not a.startswith("--")]
    judge = AppJudge(Path(args[0]) if args else APP_JUDGE)
    wrong = "--wrong" in sys.argv
    passed = defaultdict(lambda: Counter())
    top = defaultdict(Counter)
    stopped = defaultdict(Counter)
    lows = []
    for voice, items in voices(zip_path).items():
        pitches = []
        frames = {}
        for stem, x in items:
            fr = I.frames(padded(x))
            frames[stem] = (x, fr)
            pitches += [p for p in E.track(fr) if p is not None]
        p = sorted(pitches)
        rng = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
        print(f"voice {voice}: {len(items)} syllables, range {E.hertz(rng.low):.0f}–{E.hertz(rng.high):.0f} Hz",
              flush=True)
        for stem, (x, fr) in frames.items():
            tone = tone_of(stem)
            if tone == 5:
                continue
            take = E.analyze_frames(fr, 1)
            if take is None:
                passed[tone]["unmeasured"] += 1
                continue
            c = judge.chances(T.features(E.normalize(take, rng), [tone], 0))
            passed[tone]["n"] += 1
            for line in LINES:
                passed[tone][line] += c[tone] >= line
            top[tone][max(c, key=c.get)] += 1
            if c[tone] < 0.05:
                lows.append((voice, stem, round(c[tone], 3), max(c, key=c.get)))
            if wrong:
                w = G.World(padded(x))
                a, b = 0.3, 0.3 + len(x) / SR
                for t2 in (1, 2, 3, 4):
                    if t2 == tone:
                        continue
                    t = w.take(1, rng, a, b, G.citation(t2))
                    if t is None:
                        continue
                    c2 = judge.chances(T.features(E.normalize(t, rng), [tone], 0))
                    stopped[(tone, t2)]["n"] += 1
                    for line in LINES:
                        stopped[(tone, t2)][line] += c2[tone] < line
    print("\n1音節を1つだけ言った時（全字庫の女性・男性）: 正しい読みが通る率")
    allc = Counter()
    for tone in sorted(passed):
        c = passed[tone]
        allc.update(c)
        n = c["n"]
        print(f"  第{tone}声 ({n}): " + "  ".join(f"線 {l}: {100 * c[l] / n:5.1f}%" for l in LINES)
              + f"  一番の声調が正しい {100 * top[tone][tone] / n:5.1f}%  取り違え {dict(top[tone])}"
              + (f"  測れない {c['unmeasured']}" if c["unmeasured"] else ""))
    n = allc["n"]
    print(f"  全部 ({n}): " + "  ".join(f"線 {l}: {100 * allc[l] / n:5.1f}%" for l in LINES))
    if wrong:
        print("\n別の声調にはっきり言い換えた時（WORLD）: 止める率")
        tot = Counter()
        for key in sorted(stopped):
            c = stopped[key]
            tot.update(c)
            print(f"  第{key[0]}声 → 第{key[1]}声 ({c['n']}): "
                  + "  ".join(f"線 {l}: {100 * c[l] / c['n']:5.1f}%" for l in LINES))
        print(f"  全部 ({tot['n']}): " + "  ".join(f"線 {l}: {100 * tot[l] / tot['n']:5.1f}%" for l in LINES))
    print("\n線 0.05 を下回った正しい読み（声・音節・確率・一番の声調）:", len(lows))
    for row in lows[:40]:
        print("  ", row)


if __name__ == "__main__":
    main()
