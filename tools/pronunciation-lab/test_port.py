"""The app's PronunciationTests, run against the Python port: if the port behaves as the Swift does, every check that
passes in CI (iOS check, 2026-11-28) passes here too. The synthetic voice is the tests' own (a buzz with 7 harmonics
whose pitch follows the tone, a noise burst before each syllable).

    python -I tools/pronunciation-lab/test_port.py
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402

TONES = {1: [4.6, 4.6, 4.5], 2: [2.8, 3.0, 3.8, 4.5], 3: [2.0, 1.4, 1.1, 1.2], 4: [4.8, 4.0, 2.6, 1.4], 5: [2.5, 2.3]}
LENGTHS = {1: 0.26, 2: 0.28, 3: 0.33, 4: 0.22, 5: 0.15}
GAINS = {1: 0, 2: 0, 3: -4, 4: 2, 5: -6}


def interpolate(v, t):
    if len(v) == 1:
        return v[0]
    x = t * (len(v) - 1)
    i = min(len(v) - 2, int(x))
    return v[i] + (v[i + 1] - v[i]) * (x - i)


def synth(syllables, low, high, seed=1):
    rng = np.random.default_rng(seed)
    r = E.SpeakerRange.hz(low, high)
    out = [np.zeros(int(0.15 * E.SR))]
    for levels, seconds, gain_db, noise_before, gap_after in syllables:
        out.append(rng.normal(0, 0.02, int(noise_before * E.SR)))
        n = int(seconds * E.SR)
        t = np.arange(n) / max(1, n - 1)
        lv = np.array([interpolate(levels, x) for x in t])
        hz = 100 * 2 ** (np.array([r.semitones_at(x) for x in lv]) / 12)
        phase = np.cumsum(2 * math.pi * hz / E.SR)
        v = sum(0.6 / h * np.sin(h * phase) for h in range(1, 8))
        env = np.sin(math.pi * t) ** 0.5 * 10 ** (gain_db / 20)
        out.append(v * env * 0.3)
        out.append(np.zeros(int(gap_after * E.SR)))
    out.append(np.zeros(int(0.2 * E.SR)))
    x = np.concatenate(out)
    return x + rng.normal(0, 0.001, len(x))


def word(tones, low, high, slower=1.0, seed=1):
    return synth([(TONES[t], LENGTHS[t] * slower, GAINS[t], 0.06, 0.03) for t in tones], low, high, seed)


def band(tones):
    speakers = [(180, 360, 170, 380), (95, 190, 90, 200), (120, 250, 115, 260)]
    takes = []
    for i, v in enumerate(speakers):
        take = E.analyze(word(tones, v[0], v[1], seed=10 + i), len(tones))
        if take:
            takes.append(E.normalize(take, E.SpeakerRange.hz(v[2], v[3])))
    return E.make_band(takes)


def learner(tones, slower=1.0):
    take = E.analyze(word(tones, 85, 170, slower, seed=99), len(tones))
    return E.normalize(take, E.SpeakerRange.hz(80, 180)) if take else None


checks: list[tuple[str, bool]] = []


def check(name, ok):
    checks.append((name, bool(ok)))


# testTracksASteadyVoice
for hz in (90.0, 150.0, 300.0):
    t = np.arange(int(0.5 * E.SR)) / E.SR
    p = 2 * math.pi * hz * t
    s = 0.3 * (np.sin(p) + 0.5 * np.sin(2 * p) + 0.3 * np.sin(3 * p))
    found = sorted(f.f0 for f in E.yin_frames(s) if f.f0)
    check(f"steady {hz} Hz", len(found) > 30 and abs(found[len(found) // 2] - hz) < hz * 0.02)

# testSilenceHasNoPitch
quiet = np.zeros(8000)
check("silence", all(p is None for p in E.track(E.yin_frames(quiet))) and E.analyze(quiet, 1) is None)

# testCutsARisingThenFallingWordIntoTwo
take = E.analyze(word([2, 4], 100, 200), 2)
s = E.normalize(take, E.SpeakerRange.hz(100, 200)) if take else []
check("2-4 cut in two", len(s) == 2 and s[0].slope > 1 and s[1].slope < -2
      and abs(s[0].levels[0] - 2.9) <= 0.4 and abs(s[1].levels[-1] - 1.5) <= 0.4)

# testAFourthToneAfterALowThirdIsNotFoldedAnOctave
take = E.analyze(word([3, 4], 85, 170), 2)
s = E.normalize(take, E.SpeakerRange.hz(80, 180)) if take else []
check("3-4 not folded", len(s) == 2 and s[1].levels[0] > 3.8)

# testCutsAWordWithoutAGapAtTheLoudnessDip
take = E.analyze(synth([([4.6, 4.6], 0.28, 0, 0, 0), ([2.4, 2.0], 0.2, -6, 0, 0.03)], 180, 360), 2)
check("no gap: cut at the dip", take is not None and len(take.syllables) == 2
      and take.syllables[0].duration > take.syllables[1].duration)

# testTheRightTonesScoreInTheNativeRangeWhateverTheVoice
natives = band([2, 4])
sc = E.score(learner([2, 4], 1.3), natives)
check("right tones in range", sc is not None and sc.total >= E.GOOD)

# testWrongTonesScoreLowAndSayWhatToFix
ff = E.score(learner([4, 4]), natives)
check("4-4 for 2-4", ff.syllables[0].total < E.CLOSE and ff.syllables[1].total >= E.GOOD)
tf = E.score(learner([3, 4]), natives)
check("3-4 for 2-4", tf.syllables[0].total < E.CLOSE and tf.syllables[0].height_diff < 0)
to = E.score(learner([2, 1]), natives)
check("2-1 for 2-4", to.syllables[1].total < E.CLOSE)

# testMuchSlowerWordsAreToldToSpeedUp
slow = E.score(learner([2, 4], 2.2), natives)
normal = E.score(learner([2, 4], 1.2), natives)
check("much slower costs length", slow.length < 80 and normal.length >= 95)

# testLabAccuracyTable
takes = []
seed = 200
for code, lo, hi, glo, ghi in [("A", 180, 360, 170, 380), ("B", 95, 190, 90, 200), ("C", 120, 250, 115, 260)]:
    rng = E.SpeakerRange.hz(glo, ghi)
    for said in ([2, 4], [2, 4], [4, 4], [3, 4], [2, 1]):
        seed += 1
        take = E.analyze(word(said, lo, hi, seed=seed), 2)
        if take:
            takes.append(E.LabTake(code, "學校", [2, 4], said, rng, take))
summary, _ = E.evaluate_other_speakers(takes)
check("lab table", len(takes) == 15 and summary.correct == 6 and summary.correct_in_range == 6
      and summary.wrong == 9 and summary.wrong_detected == 9 and summary.wrong_located == 9)

# WrongTonePlan
check("3-3 sandhi", E.surface([3, 3]) == [2, 3] and E.surface([3, 3, 3]) == [2, 2, 3])
check("variants", [2, 3] not in E.wrong_variants([3, 3]) and E.wrong_variants([1, 1])[0] == [4, 1]
      and [3, 3] not in E.wrong_variants([3, 1]))

failed = [n for n, ok in checks if not ok]
for n, ok in checks:
    print(("ok   " if ok else "FAIL ") + n)
print(f"{len(checks) - len(failed)}/{len(checks)} checks agree with the app's tests")
sys.exit(1 if failed else 0)
