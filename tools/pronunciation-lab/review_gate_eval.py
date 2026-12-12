"""Where should the review's pass line be? (`SpeakGate.swift`; owner 2026-12-06: 「台湾人がそれを認識できるか、最低限の
合格だったら次に問題に進んで…発音にこだわりすぎると次に進まない」.)

The review asks the learner to say the word to recall it; the line only stops tries a Taiwanese listener would not take
for the word. So:

- **must pass**: natives' own tries and learners saying it right, and the mistakes a listener still understands — a
  Japanese speaker's near miss, 3+3 said without its change, a light syllable said full, the whole word slow or fast,
  a medial aspirated stop said without its breath (heard as the word, if foreign);
- **must fail**: a whole tone said as another (another word, or none: 書 shū said shù is 樹 'tree').

For each candidate rule the table gives the share that passes per case. The phone's own recognition (「その語」と
聞こえたか) is the gate's first test in the app; the lab has no recognizer, so this table is the prosody half only.

    python -I tools/pronunciation-lab/review_gate_eval.py     # uses diagnosis_eval's cache (DIAG_CACHE), makes it if missing

Result (2026-12-06, results/review_gate.md): 「音節 ≥ 65（変調の音節は除く）」 passes 99.0 % of tries said right and 92 % of near
misses, and stops 86 % of whole-tone swaps. The rules on the pitch fit alone stop a few more swaps but fail a third or more
of the near misses — too strict for a review (owner: 「発音にこだわりすぎると次に進まない」).
"""
from __future__ import annotations

import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import diagnosis_eval as DE  # noqa: E402

# The line the app uses when the phone has no recognition (SpeakGate.syllableLine, 2026-12-06): it passes nearly all
# tries said right and most near misses (the review is for remembering the word), and stops most whole-tone swaps.
CHOSEN = "音節 ≥ 65（変調の音節は除く）"
MUST_PASS = ["native", "learner-right", "3+3", "neutral-full", "slow", "fast", "breath"]
MUST_FAIL = ["tone-swap"]
EITHER = ["near-miss"]   # a Japanese speaker's near miss: a listener may or may not take it for the word


def changed(r) -> set[int]:
    """Syllables natives say in another tone than the dictionary's (3+3, 一, 不): saying the written tone is still the word."""
    return {k for k, (w, s) in enumerate(zip(r["written"], r["said"])) if w != s}


def rules():
    """name → (record) -> passed."""
    out = {}
    for floor in (0.35, 0.4, 0.45, 0.5):
        out[f"声調 ≥ {floor}（変調の音節は除く）"] = (lambda floor: lambda r: all(
            min(x.height, x.movement) >= floor for k, x in enumerate(r["sc"].syllables) if k not in changed(r)))(floor)
    for floor in (60, 62, 65):
        out[f"音節 ≥ {floor}（変調の音節は除く）"] = (lambda floor: lambda r: all(
            x.total >= floor for k, x in enumerate(r["sc"].syllables) if k not in changed(r)))(floor)
    old = {}
    for line in (50, 55, 60, 65, 70):
        old[f"総合 ≥ {line}"] = (lambda line: lambda sc: sc.total >= line)(line)
    for floor in (50, 55, 60, 62, 65):
        old[f"どの音節も ≥ {floor}"] = (lambda floor: lambda sc: min(r.total for r in sc.syllables) >= floor)(floor)
    for floor in (0.35, 0.4, 0.45, 0.5):
        # the tone itself: the lower of height and movement (the score caps a syllable under 0.5 at 60 + 50·x)
        old[f"どの音節も声調 ≥ {floor}"] = (lambda floor: lambda sc: min(min(r.height, r.movement) for r in sc.syllables) >= floor)(floor)
    for floor, line in ((55, 60), (60, 60), (60, 65), (55, 65)):
        old[f"音節 ≥ {floor} かつ 総合 ≥ {line}"] = (lambda floor, line: lambda sc: sc.total >= line and min(r.total for r in sc.syllables) >= floor)(floor, line)
    for name, f in old.items():
        out[name] = (lambda f: lambda r: f(r["sc"]))(f)
    return out


def main() -> None:
    if not DE.CACHE.exists():
        with ProcessPoolExecutor(max_workers=2) as ex:
            records = [r for rs in ex.map(DE.run_word, DE.WORDS) for r in rs]
        DE.CACHE.write_bytes(pickle.dumps(records))
    records = pickle.loads(DE.CACHE.read_bytes())
    by = defaultdict(list)
    for r in records:
        by[r["case"]].append(r)
    cases = [c for c in MUST_PASS + EITHER + MUST_FAIL if by[c]]
    print("| 線 | " + " | ".join(f"{c} ({len(by[c])})" for c in cases) + " | 正しく通す | 声調違いを止める |")
    print("|---" * (len(cases) + 3) + "|")
    best = []
    for name, rule in rules().items():
        rates = {c: float(np.mean([rule(r) for r in by[c]])) for c in cases}
        ok = np.mean([rule(r) for c in MUST_PASS for r in by[c]])
        stop = 1 - np.mean([rule(r) for c in MUST_FAIL for r in by[c]])
        best.append((min(ok, stop), name, ok, stop))
        print(f"| {name} | " + " | ".join(f"{100 * rates[c]:.0f}%" for c in cases)
              + f" | {100 * ok:.1f}% | {100 * stop:.1f}% |")
    best.sort(reverse=True)
    print("\n釣り合いのよい順（正しく通す・止める の低い方）:")
    for m, name, ok, stop in best[:6]:
        print(f"  {name:24s} 通す {100 * ok:.1f}%  止める {100 * stop:.1f}%")
    # which tone swaps get through the app's line (SpeakGate without recognition)
    name = CHOSEN
    rule = rules()[name]
    missed = defaultdict(int)
    for r in by["tone-swap"]:
        if rule(r):
            _, k, said, written = r["expect"]
            missed[(r["word"], k, said)] += 1
    print(f"\nアプリの線「{name}」で通ってしまった声調違い（語, 音節, その音節の正しい声調）:",
          dict(sorted(missed.items(), key=lambda x: -x[1])[:12]))


if __name__ == "__main__":
    main()
