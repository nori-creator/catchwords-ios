"""The fixture of `ConsonantMeasureTests`: 地圖 said right and with the medial t unaspirated (a Japanese speaker's
mistake), and what consonants.py measures for each syllable on the app's cut (SwiftF0 + YIN).

    python -I tools/pronunciation-lab/build_consonant_fixture.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import consonants as C  # noqa: E402
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import synth as S  # noqa: E402

OUT = HERE.parents[1] / "ios" / "CatchWordsTests" / "ConsonantFixture.json"


def main():
    rng = np.random.default_rng(31)
    spk = S.random_speaker(rng, "A", False)
    words = dict(S.WORDS)
    cases = []
    for label, syls in (("right", words["地圖"]), ("unaspirated", [("d", "i", 4), ("d", "u", 2)])):
        x, _ = S.synthesize(spk, syls, [4, 2], rng)
        pcm = np.clip(np.round(x * 32767), -32768, 32767).astype(np.int16)
        audio = pcm.astype(np.float64) / 32767
        take = E.analyze_frames(I.frames(audio), 2)
        onsets = []
        for k, s in enumerate(take.syllables):
            window = take.syllables[k - 1].end if k else max(0.0, s.start - 0.35)
            o = C.onset(audio, window, s.start)
            onsets.append({"vot": None if o.vot_ms is None else o.vot_ms / 1000,
                           "centroid": o.centroid_hz, "voicing": o.voicing})
        cases.append({"label": label, "zhuyin": "ㄉㄧˋ ㄊㄨˊ", "pcm": pcm.tolist(), "onsets": onsets})
        print(label, [(round(o["vot"] * 1000, 1) if o["vot"] else None) for o in onsets])
    OUT.write_text(json.dumps({"about": "地圖 right and with an unaspirated medial t (synthetic, a male voice); onsets "
                                        "measured by tools/pronunciation-lab/consonants.py. Audio = pcm / 32767.",
                               "cases": cases}, separators=(",", ":")))
    print(OUT.relative_to(HERE.parents[1]), OUT.stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
