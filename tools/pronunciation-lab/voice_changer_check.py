"""Does a voice changer keep the tones? (2026-12-07)

The owner's idea: hear the model in a voice like one's own. A speech-to-speech voice changer (ElevenLabs Voice Changer,
`eleven_multilingual_sts_v2`) keeps the source's pronunciation and timing and replaces the voice. Here: a Taiwanese
Mandarin voice reading ten words (`source.mp3`) and the same audio in a Japanese man's voice (`converted.mp3`), each
word cut at the same times, measured as the app measures and judged by the app's tone judge (`ToneJudge.json`) on each
voice's own range. Out: per syllable the tone each one is heard as, the chance of the tone said, the pitch levels.

    python -I voice_changer_check.py <dir with source.mp3 and converted.mp3>

The audio stays out of the repository. `WORDS` are the pilot's words and the times the text-to-speech reported.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import cv_tone_judge as T  # noqa: E402
import citation_eval as C  # noqa: E402

SR = 16_000
LINE = 0.05
WORDS = [("老師", [3, 1], 0.0, 1.12), ("學生", [2, 1], 1.12, 2.08), ("電話", [4, 4], 2.08, 3.04),
         ("可以", [3, 3], 3.04, 3.84), ("謝謝", [4, 5], 3.84, 4.64), ("麻煩", [2, 2], 4.64, 5.52),
         ("馬上", [3, 4], 5.52, 6.48), ("漂亮", [4, 4], 6.48, 7.36), ("圖書館", [2, 1, 3], 7.36, 8.32),
         ("珍珠奶茶", [1, 1, 3, 2], 8.32, 9.44)]


def load(path: Path) -> np.ndarray:
    out = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", str(path), "-ac", "1", "-ar", str(SR), "-f", "s16le",
                          "pipe:1"], capture_output=True, check=True).stdout
    return np.frombuffer(out, np.int16).astype(np.float32) / 32768.0


def measure(path: Path):
    """The voice's range from the whole file, and each word's syllables on it."""
    x = load(path)
    p = sorted(v for v in E.track(I.frames(C.padded(x))) if v is not None)
    rng = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
    out = {}
    for word, tones, a, b in WORDS:
        take = E.analyze_frames(I.frames(C.padded(x[int(a * SR):int(b * SR)])), len(tones))
        out[word] = None if take is None else E.normalize(take, rng)
    return rng, out


def main():
    d = Path(sys.argv[1])
    judge = C.AppJudge(C.APP_JUDGE)
    (r1, src), (r2, cvt) = measure(d / "source.mp3"), measure(d / "converted.mp3")
    print(f"source {E.hertz(r1.low):.0f}–{E.hertz(r1.high):.0f} Hz, converted {E.hertz(r2.low):.0f}–{E.hertz(r2.high):.0f} Hz")
    n = same = pass_src = pass_cvt = 0
    diffs = []
    for word, tones, _, _ in WORDS:
        s, c = src[word], cvt[word]
        if s is None or c is None:
            print(word, "not measured")
            continue
        said = E.surface(tones)
        for k in range(len(tones)):
            cs, cc = judge.chances(T.features(s, tones, k)), judge.chances(T.features(c, tones, k))
            ts, tc = max(cs, key=cs.get), max(cc, key=cc.get)
            diffs.append(float(np.mean(np.abs(np.array(s[k].levels) - np.array(c[k].levels)))))
            n += 1
            same += ts == tc
            pass_src += cs.get(said[k], 0) >= LINE
            pass_cvt += cc.get(said[k], 0) >= LINE
            print(f"{word}[{k}] said {said[k]}: source heard as {ts} ({cs.get(said[k], 0):.2f}), converted as {tc} "
                  f"({cc.get(said[k], 0):.2f}); levels {np.round(s[k].levels[::3], 1).tolist()} → "
                  f"{np.round(c[k].levels[::3], 1).tolist()}")
    print(f"\n{n} syllables: same top tone {same}; pass {LINE}: source {pass_src}, converted {pass_cvt}; "
          f"mean level difference {np.mean(diffs):.2f} (1–5 scale)")


if __name__ == "__main__":
    main()
