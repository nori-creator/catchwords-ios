"""SwiftF0 (MIT, https://github.com/lars76/swift-f0), written out step by step in numpy from its ONNX model, split the way
the iPhone runs it:

  1. front end (Swift + Accelerate): three STFTs (512, 1024, 2048 points, a frame every 256 samples centred on it),
     magnitudes through each one's 128-band filter bank, log → features [3, 128, T];
  2. network (Core ML): the CNN → pitch logits [T, 95] and a voicing logit [T];
  3. decoding (Swift): the best bin within fmin…fmax and its two neighbours, softmax-weighted on log-frequency → Hz;
     sigmoid of the voicing logit → confidence (0 when the overall best bin lies outside fmin…fmax).

`check()` compares every step with onnxruntime running the original model. `export_constants()` writes what Swift needs
(windows, filter banks, bin frequencies) and the network weights the Core ML model is built from.
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

import numpy as np

HOP = 256
SR = 16_000
FFTS = (1024, 2048, 512)          # the network's channel order


def _model():
    import onnx
    import swift_f0
    return onnx.load(os.path.join(os.path.dirname(swift_f0.__file__), "model.onnx"))


def constants() -> dict:
    from onnx import numpy_helper
    m = _model()
    c = {i.name: numpy_helper.to_array(i) for i in m.graph.initializer}

    def dense(size, idx, val, shape):
        d = np.zeros(int(size), np.float32)
        d[c[idx].astype(np.int64)] = c[val]
        return d.reshape(shape)

    return {
        "window": {1024: c["v41"], 2048: c["v161"], 512: c["v262"]},
        "bank": {1024: dense(c["v121"][0], "v123", "v124", (513, 128)),
                 2048: dense(c["v239"][0], "v241", "v242", (1025, 128)),
                 512: dense(c["v340"][0], "v342", "v343", (257, 128))},
        "bin_hz": c["v438"].astype(np.float64),
        "bin_log": c["v455"].astype(np.float64),
        "w": c,
    }


C = None


def _c():
    global C
    if C is None:
        C = constants()
    return C


def frame_count(n: int) -> int:
    return max(n // HOP, 1)


def features(audio: np.ndarray) -> np.ndarray:
    """[3, 128, T] (channel 1024, 2048, 512; band; frame)."""
    c = _c()
    x = np.asarray(audio, np.float32)
    n = len(x)
    t = frame_count(n)
    x = np.concatenate([x, np.zeros(max(HOP - n, 0), np.float32)])
    m = max(n, HOP)
    extra = (m + HOP - 1) // HOP * HOP - m
    out = []
    for nfft in FFTS:
        p = np.concatenate([np.zeros(nfft // 2, np.float32), x, np.zeros(extra + nfft // 2, np.float32)])
        frames = np.stack([p[HOP * k: HOP * k + nfft] for k in range(t)]) * c["window"][nfft]
        mag = np.abs(np.fft.rfft(frames.astype(np.float64), axis=1)).astype(np.float32)
        out.append(np.log(mag @ c["bank"][nfft] + np.float32(1e-8)).T)
    return np.stack(out).astype(np.float32)


def conv2d(x: np.ndarray, w: np.ndarray, b: np.ndarray, pads, dil=(1, 1)) -> np.ndarray:
    """x [C, H, W], w [O, C, kh, kw], ONNX pads [h_begin, w_begin, h_end, w_end]."""
    ph0, pw0, ph1, pw1 = pads
    xp = np.pad(x, ((0, 0), (ph0, ph1), (pw0, pw1)))
    o, ci, kh, kw = w.shape
    dh, dw = dil
    h = xp.shape[1] - dh * (kh - 1)
    wd = xp.shape[2] - dw * (kw - 1)
    y = np.zeros((o, h, wd), np.float32)
    for i in range(kh):
        for j in range(kw):
            patch = xp[:, i * dh: i * dh + h, j * dw: j * dw + wd]
            y += np.einsum("oc,chw->ohw", w[:, :, i, j], patch, optimize=True)
    return y + b[:, None, None]


def relu(v):
    return np.maximum(v, 0)


# (weights, bias, pads, dilation) of the body: a stem, then residual pairs.
BODY = [
    ("v353", "v354", (1, 1, 1, 1), (1, 1)),
    ("v357", "v358", (3, 1, 3, 1), (1, 1)), ("v361", "v362", (3, 1, 3, 1), (1, 1)),
    ("v366", "v367", (51, 0, 51, 0), (17, 1)), ("v370", "v371", (51, 0, 51, 0), (17, 1)),
    ("v375", "v376", (54, 0, 54, 0), (27, 1)), ("v379", "v380", (54, 0, 54, 0), (27, 1)),
    ("v384", "v385", (40, 0, 40, 0), (40, 1)), ("v388", "v389", (40, 0, 40, 0), (40, 1)),
    ("v393", "v394", (48, 0, 48, 0), (48, 1)), ("v397", "v398", (48, 0, 48, 0), (48, 1)),
    ("v402", "v403", (6, 1, 6, 1), (2, 1)), ("v406", "v407", (6, 1, 6, 1), (2, 1)),
]


def network(feat: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """features [3, 128, T] → pitch logits [T, 95], voicing logit [T]."""
    w = _c()["w"]

    def conv(x, name, bias, pads, dil=(1, 1)):
        return conv2d(x, w[name], w[bias], pads, dil)

    a = relu(conv(feat, *BODY[0][:3], BODY[0][3]))
    for k in range(1, len(BODY), 2):
        (n1, b1, p1, d1), (n2, b2, p2, d2) = BODY[k], BODY[k + 1]
        a = relu(a + conv(relu(conv(a, n1, b1, p1, d1)), n2, b2, p2, d2))
    a = a[:, :96, :]
    h = relu(conv(a, "v413", "v414", (1, 1, 0, 1)))                  # [4, 95, T]
    pitch = conv(h, "v425", "v426", (0, 0, 0, 0))[0].T              # [T, 95]
    g = conv(h, "v417", "v418", (2, 0, 2, 0)).max(axis=1)           # [4, T]
    mean = feat.mean(axis=(0, 1))[None, :]                          # [1, T]
    v = np.concatenate([g, mean], axis=0)                            # [5, T]
    v = relu(conv2d(v[:, None, :], w["v430"][:, :, None, :], w["v431"], (0, 1, 0, 1))[:, 0, :])
    voicing = conv2d(v[:, None, :], w["v434"][:, :, None, :], w["v435"], (0, 0, 0, 0))[0, 0]
    return pitch.astype(np.float32), voicing.astype(np.float32)


def decode(pitch_logits: np.ndarray, voicing: np.ndarray, fmin: float, fmax: float) -> tuple[np.ndarray, np.ndarray]:
    c = _c()
    allowed = (c["bin_hz"] >= fmin) & (c["bin_hz"] <= fmax)
    masked = np.where(allowed[None, :], pitch_logits, -np.inf)
    best = masked.argmax(axis=1)
    hz, conf = np.zeros(len(best)), np.zeros(len(best))
    for t, k in enumerate(best):
        idx = np.array([k - 1, k, k + 1])
        vals = np.array([masked[t, i] if 0 <= i < masked.shape[1] else -np.inf for i in idx], np.float64)
        e = np.exp(vals - vals.max())
        sm = e / e.sum()
        logs = c["bin_log"][np.clip(idx, 0, len(c["bin_log"]) - 1)]
        hz[t] = np.exp(np.sum(sm * logs))
        overall = int(np.argmax(pitch_logits[t]))
        conf[t] = 1 / (1 + np.exp(-voicing[t])) if allowed[overall] else 0.0
    return hz, conf


def detect(audio: np.ndarray, fmin: float = 65.0, fmax: float = 650.0):
    p, v = network(features(audio))
    return decode(p, v, fmin, fmax)


def check(seconds: float = 1.3, seed: int = 3) -> None:
    import onnxruntime as ort
    import swift_f0
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import synth as S
    rng = np.random.default_rng(seed)
    spk = S.random_speaker(rng, "A", True)
    audio, _ = S.synthesize(spk, S.WORDS[24][1], [2, 4, 4], rng)
    audio = audio.astype(np.float32)
    m = _model()
    import onnx
    for name in ("v352", "v429", "v437"):
        m.graph.output.append(onnx.helper.make_tensor_value_info(name, onnx.TensorProto.FLOAT, None))
    sess = ort.InferenceSession(m.SerializeToString())
    outs = sess.run(None, {"audio": audio[None, :], "fmin": np.array(65.0, np.float32), "fmax": np.array(650.0, np.float32)})
    names = [o.name for o in sess.get_outputs()]
    o = dict(zip(names, outs))
    feat = features(audio)
    print("features  max |Δ|", float(np.abs(feat - o["v352"][0]).max()), "shape", feat.shape, o["v352"].shape)
    p, v = network(feat)
    print("pitch logits max |Δ|", float(np.abs(p - o["v429"][0]).max()), " voicing max |Δ|", float(np.abs(v - o["v437"][0]).max()))
    hz, conf = decode(p, v, 65.0, 650.0)
    ref = swift_f0.SwiftF0(threads=1).detect(audio, SR, fmin=65.0, fmax=650.0)
    voiced = ref.confidence > 0.5
    print("Hz max relative Δ (voiced)", float(np.max(np.abs(hz[voiced] / ref.pitch_hz[voiced] - 1))),
          " confidence max |Δ|", float(np.abs(conf - ref.confidence).max()), " frames", len(hz), len(ref.pitch_hz))


if __name__ == "__main__":
    check()
