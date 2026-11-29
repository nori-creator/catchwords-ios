"""Builds what the iPhone needs to run SwiftF0 (MIT, https://github.com/lars76/swift-f0), from its ONNX model:

  ios/CatchWords/Resources/Pronunciation/SwiftF0Network.mlpackage   the CNN as a Core ML program (float 32)
  ios/CatchWords/Resources/Pronunciation/SwiftF0Frontend.json       windows, filter banks, bin frequencies
  ios/CatchWordsTests/SwiftF0Fixture.json                           a recording and what each step must give for it

The numpy version (`swiftf0_ref`) matches onnxruntime to 1e-5 on every step; the fixture is made with it, so the
iPhone's unit test checks the Swift front end, the Core ML network, the decoding and the 10 ms fusion separately.

    python -I tools/pronunciation-lab/build_swiftf0.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import fusion  # noqa: E402
import swiftf0_ref as R  # noqa: E402

ROOT = HERE.parents[1]
RES = ROOT / "ios" / "CatchWords" / "Resources" / "Pronunciation"
FIXTURE = ROOT / "ios" / "CatchWordsTests" / "SwiftF0Fixture.json"


def f32(v) -> list:
    return [float(np.float32(x)) for x in np.asarray(v).ravel()]


def frontend_json() -> dict:
    c = R.constants()
    banks = {}
    for nfft, m in c["bank"].items():
        rows, cols = np.nonzero(m)
        banks[str(nfft)] = {"bins": int(m.shape[0]), "rows": rows.tolist(), "cols": cols.tolist(),
                            "values": f32(m[rows, cols])}
    return {
        "about": "SwiftF0 (MIT, Lars Nieradzik, github.com/lars76/swift-f0): front end of the pitch model. "
                 "Built by tools/pronunciation-lab/build_swiftf0.py.",
        "hop": R.HOP, "ffts": list(R.FFTS), "bands": 128,
        "windows": {str(k): f32(v) for k, v in c["window"].items()},
        "banks": banks,
        "binHz": [float(v) for v in c["bin_hz"]],
        "binLog": [float(v) for v in c["bin_log"]],
    }


# MARK: - The network as a Core ML program

def build_mlpackage(path: Path) -> None:
    import coremltools as ct
    from coremltools.converters.mil import Builder as mb
    from coremltools.converters.mil.mil import types, get_new_symbol

    w = R.constants()["w"]
    T = get_new_symbol()

    def conv(x, name, bias, pads, dil=(1, 1)):
        # ONNX pads are [h_begin, w_begin, h_end, w_end]; Core ML's are [h_begin, h_end, w_begin, w_end].
        h0, w0, h1, w1 = pads
        return mb.conv(x=x, weight=w[name], bias=w[bias], strides=[1, 1], pad_type="custom",
                       pad=[h0, h1, w0, w1], dilations=list(dil))

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 128, T), dtype=types.fp32)],
                opset_version=ct.target.iOS17)
    def prog(features):
        a = mb.relu(x=conv(features, *R.BODY[0][:3], R.BODY[0][3]))
        for k in range(1, len(R.BODY), 2):
            (n1, b1, p1, d1), (n2, b2, p2, d2) = R.BODY[k], R.BODY[k + 1]
            inner = conv(mb.relu(x=conv(a, n1, b1, p1, d1)), n2, b2, p2, d2)
            a = mb.relu(x=mb.add(x=a, y=inner))
        a = mb.slice_by_index(x=a, begin=[0, 0, 0, 0], end=[1, 12, 96, 1],
                              begin_mask=[True, True, True, True], end_mask=[True, True, False, True])
        h = mb.relu(x=conv(a, "v413", "v414", (1, 1, 0, 1)))                      # [1, 4, 95, T]
        pitch = conv(h, "v425", "v426", (0, 0, 0, 0))                              # [1, 1, 95, T]
        g = mb.reduce_max(x=conv(h, "v417", "v418", (2, 0, 2, 0)), axes=[2], keep_dims=False)   # [1, 4, T]
        mean = mb.reduce_mean(x=features, axes=[1, 2], keep_dims=True)            # [1, 1, 1, T]
        mean = mb.squeeze(x=mean, axes=[2])                                        # [1, 1, T]
        v = mb.concat(values=[g, mean], axis=1)                                    # [1, 5, T]
        v = mb.relu(x=mb.conv(x=v, weight=w["v430"], bias=w["v431"], strides=[1], pad_type="custom", pad=[1, 1]))
        voicing = mb.conv(x=v, weight=w["v434"], bias=w["v435"], strides=[1], pad_type="valid")   # [1, 1, T]
        return mb.identity(x=pitch, name="pitch"), mb.identity(x=voicing, name="voicing")

    model = ct.convert(
        prog, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.iOS17,
        inputs=[ct.TensorType(name="features", shape=(1, 3, 128, ct.RangeDim(lower_bound=1, upper_bound=4096, default=64)))],
    )
    model.short_description = ("SwiftF0 pitch network (MIT, Lars Nieradzik, github.com/lars76/swift-f0). "
                               "Input: log filter-bank features [1, 3, 128, frames]; outputs: pitch logits over 95 bins, "
                               "voicing logit. Built by tools/pronunciation-lab/build_swiftf0.py.")
    model.save(str(path))


# MARK: - The fixture

def fixture() -> dict:
    import synth as S
    rng = np.random.default_rng(29)
    spk = S.random_speaker(rng, "A", True)
    spk.creaky = True
    x, _ = S.synthesize(spk, S.WORDS[24][1], [2, 4, 4], rng)        # 捷運站, a creaky female voice
    x = x[: int(1.4 * E.SR)]
    pcm = np.clip(np.round(x * 32767), -32768, 32767).astype(np.int16)
    audio = pcm.astype(np.float32) / 32767
    feat = R.features(audio)
    pitch, voicing = R.network(feat)
    hz, conf = R.decode(pitch, voicing, E.MIN_F0, E.MAX_F0)
    ts = np.arange(len(hz)) * 0.016
    grid = fusion.on_grid(audio, ts, hz, conf)
    fused = fusion.fuse(grid, E.yin_frames(audio))
    step_f = 37
    step_p = 7
    return {
        "about": "A synthetic word (捷運站, a creaky female voice) and what SwiftF0 and the fusion give for it, from "
                 "tools/pronunciation-lab (numpy SwiftF0 = onnxruntime to 1e-5). Audio = pcm / 32767.",
        "pcm": pcm.tolist(),
        "frames": int(feat.shape[2]),
        "featureStep": step_f, "features": f32(feat.ravel()[::step_f]),
        "pitchStep": step_p, "pitch": f32(pitch.T.ravel()[::step_p]),     # [95][T] flattened, like the model's output
        "voicing": f32(voicing),
        "hz": [float(v) for v in hz], "confidence": [float(v) for v in conf],
        "fused": [{"f0": None if f.f0 is None else float(f.f0), "aperiodicity": float(f.aperiodicity),
                   "db": float(f.db)} for f in fused],
    }


def main() -> None:
    RES.mkdir(parents=True, exist_ok=True)
    (RES / "SwiftF0Frontend.json").write_text(json.dumps(frontend_json(), separators=(",", ":")))
    build_mlpackage(RES / "SwiftF0Network.mlpackage")
    FIXTURE.write_text(json.dumps(fixture(), separators=(",", ":")))
    for p in (RES / "SwiftF0Frontend.json", FIXTURE):
        print(p.relative_to(ROOT), p.stat().st_size // 1024, "KB")
    size = sum(f.stat().st_size for f in (RES / "SwiftF0Network.mlpackage").rglob("*") if f.is_file())
    print("ios/CatchWords/Resources/Pronunciation/SwiftF0Network.mlpackage", size // 1024, "KB")


if __name__ == "__main__":
    main()
