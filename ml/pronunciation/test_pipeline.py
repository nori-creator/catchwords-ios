"""Checks the AI-layer pipeline end to end on synthetic voices (run: python3 -I test_pipeline.py from this folder, or
pytest). Real accuracy is only ever claimed from the lab's labelled recordings and Common Voice — synthetic voices only
prove the pieces fit and the evaluation is honest (new speakers in the test set, never seen in training).
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import prosody_ref as pr  # noqa: E402
from tone_features import speaker_range, syllable_rows  # noqa: E402
from tone_models import SoftmaxClassifier, TemplateClassifier, evaluate  # noqa: E402
from tone_sandhi import said_tones  # noqa: E402

SHAPES = {1: [4.6, 4.6, 4.5], 2: [2.8, 3.0, 3.8, 4.5], 3: [2.0, 1.4, 1.1, 1.2], 4: [4.8, 4.0, 2.6, 1.4]}
LENGTHS = {1: 0.26, 2: 0.28, 3: 0.33, 4: 0.22}
GAINS = {1: 0, 2: 0, 3: -4, 4: 2}
SPEAKERS = [(85, 170), (100, 205), (180, 360), (150, 300), (120, 250), (200, 410)]


def test_sandhi_matches_the_swift_rules():
    assert said_tones("你好", [3, 3]) == [2, 3]
    assert said_tones("一樣", [1, 4]) == [2, 4]
    assert said_tones("一起", [1, 3]) == [4, 3]
    assert said_tones("一天", [1, 1]) == [4, 1]
    assert said_tones("統一", [3, 1]) == [3, 1]
    assert said_tones("第一", [4, 1]) == [4, 1]
    assert said_tones("十一", [2, 1]) == [2, 1]
    assert said_tones("一月", [1, 4]) == [1, 4]
    assert said_tones("不要", [4, 4]) == [2, 4]
    assert said_tones("不好", [4, 3]) == [4, 3]
    assert said_tones("一起走", [1, 3, 3]) == [4, 2, 3]
    assert said_tones("水餃子", [3, 3]) == [3, 3]


def make_set(speakers, words, seed):
    rng = np.random.default_rng(seed)
    X, y = [], []
    for lo, hi in speakers:
        for _ in range(words):
            tones = [int(t) for t in rng.choice([1, 2, 3, 4], size=2)]
            sylls = []
            for t in tones:
                shift = rng.normal(0, 0.25)
                shape = [min(5.2, max(0.8, v + shift + rng.normal(0, 0.15))) for v in SHAPES[t]]
                sylls.append((shape, LENGTHS[t] * rng.uniform(0.8, 1.25), GAINS[t], 0.05))
            x = pr.synth(sylls, f_lo=lo, f_hi=hi, seed=int(rng.integers(1 << 30)))
            take = pr.analyze(x, 2)
            _, pitch, _ = pr.track(x)
            rng_st = speaker_range(pitch)
            if len(take) != 2 or rng_st is None:
                continue
            rows = syllable_rows(take, *rng_st)
            if rows is None:
                continue
            X.append(rows)
            y.extend(tones)
    return np.vstack(X), np.array(y)


def test_models_on_new_speakers():
    X_train, y_train = make_set(SPEAKERS[:4], 14, seed=1)
    X_test, y_test = make_set(SPEAKERS[4:], 14, seed=2)
    template = evaluate(y_test, TemplateClassifier().fit(X_train, y_train).predict(X_test))
    model = SoftmaxClassifier().fit(X_train, y_train)
    learned = evaluate(y_test, model.predict(X_test))
    print(f"template {template['accuracy']:.3f}  learned {learned['accuracy']:.3f}  (test syllables {len(y_test)})")
    assert template["accuracy"] > 0.8
    assert learned["accuracy"] > 0.8
    assert '"tones": [1, 2, 3, 4]' in model.to_json()


if __name__ == "__main__":
    test_sandhi_matches_the_swift_rules()
    test_models_on_new_speakers()
    print("ok")
