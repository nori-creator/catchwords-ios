"""Tone classifiers and the evaluation every candidate must pass before it may replace or join the app's judgement.

- TemplateClassifier: the nearest mean pitch shape per tone — the analogue of what the app does today (compare with
  the natives' band). This is the number to beat.
- SoftmaxClassifier: a small learned model (multinomial logistic regression with L2) on the 17 features. Its weights
  are a 17×5 matrix and a normalisation, so it runs on the phone as a few multiplications (or as Core ML) with no voice
  leaving it. It is the first step of the AI layer: if it does not beat the template on the lab's labelled recordings,
  a bigger self-supervised model (HuBERT / wav2vec2, see README) is the next.

Only numpy; deterministic.
"""
import json

import numpy as np

TONES = [1, 2, 3, 4, 5]


class TemplateClassifier:
    def fit(self, X, y):
        self.means = {t: X[y == t, :10].mean(axis=0) for t in TONES if np.any(y == t)}
        return self

    def predict(self, X):
        tones = list(self.means)
        d = np.stack([np.abs(X[:, :10] - self.means[t]).mean(axis=1) for t in tones], axis=1)
        return np.array(tones)[d.argmin(axis=1)]


class SoftmaxClassifier:
    def __init__(self, l2=1e-2, steps=1500, rate=0.5):
        self.l2, self.steps, self.rate = l2, steps, rate

    def fit(self, X, y):
        self.mu = X.mean(axis=0)
        self.sd = X.std(axis=0) + 1e-6
        Z = (X - self.mu) / self.sd
        self.classes = np.array(sorted(set(y.tolist())))
        Y = (y[:, None] == self.classes[None, :]).astype(float)
        n, d = Z.shape
        self.W = np.zeros((d, len(self.classes)))
        self.b = np.zeros(len(self.classes))
        for _ in range(self.steps):
            P = self._softmax(Z @ self.W + self.b)
            G = P - Y
            self.W -= self.rate * (Z.T @ G / n + self.l2 * self.W)
            self.b -= self.rate * G.mean(axis=0)
        return self

    def probabilities(self, X):
        return self._softmax(((X - self.mu) / self.sd) @ self.W + self.b)

    def predict(self, X):
        return self.classes[self.probabilities(X).argmax(axis=1)]

    def to_json(self):
        """What the phone needs: normalisation, weights, the tone of each column."""
        return json.dumps({"mu": self.mu.tolist(), "sd": self.sd.tolist(), "W": self.W.tolist(),
                           "b": self.b.tolist(), "tones": self.classes.tolist()})

    @staticmethod
    def _softmax(A):
        A = A - A.max(axis=1, keepdims=True)
        E = np.exp(A)
        return E / E.sum(axis=1, keepdims=True)


def evaluate(y_true, y_pred):
    """Accuracy, recall per tone, macro F1 and the confusion table (rows = said, columns = judged)."""
    y_true, y_pred = np.asarray(y_true), np.asarray(y_pred)
    tones = [t for t in TONES if np.any(y_true == t) or np.any(y_pred == t)]
    conf = {a: {b: int(np.sum((y_true == a) & (y_pred == b))) for b in tones} for a in tones}
    f1s, recall = [], {}
    for t in tones:
        tp = conf[t][t]
        fn = sum(conf[t].values()) - tp
        fp = sum(conf[a][t] for a in tones) - tp
        recall[t] = tp / (tp + fn) if tp + fn else 0.0
        prec = tp / (tp + fp) if tp + fp else 0.0
        f1s.append(2 * prec * recall[t] / (prec + recall[t]) if prec + recall[t] else 0.0)
    return {"accuracy": float(np.mean(y_true == y_pred)), "recall": recall,
            "macro_f1": float(np.mean(f1s)) if f1s else 0.0, "confusion": conf}
