"""Builds the AI layer's ear for the iPhone: TencentGameMate/chinese-hubert-base (MIT) cut after one layer, as a Core ML
program, so tone, consonant and vowel judges can run on the phone and the learner's voice never leaves it.

  <out>/ChineseHuBERT<L>.mlpackage    waveform (16 kHz, any length from 0.4 to 8 s) → that layer's frames (50 per second)
  <out>/ChineseHuBERT<L>Fixture.json  a recording and the frames PyTorch gives for it, for the iPhone's unit test

The layers after <L> are dropped (the judges read layer <L> only), which also makes the model smaller and faster.
Weights are stored as `--bits` (16: float16; 8: 8-bit per channel; 4: a 16-value palette per group of channels).
`--check` measures, in PyTorch, how far the stored weights move the frames from the original (the same rounding
applied to a copy of the network), so the size can be chosen by numbers before any phone is involved.

    python -I build_hubert_coreml.py <hubert dir> <layer> <out dir> [--bits 16|8|4] [--check <wav>...]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np

SR = 16_000


def truncated(model_dir: Path, layer: int):
    import torch
    from transformers import HubertModel

    model = HubertModel.from_pretrained(str(model_dir)).eval()
    full = model
    model = HubertModel.from_pretrained(str(model_dir)).eval()
    model.encoder.layers = torch.nn.ModuleList(list(model.encoder.layers)[:layer])

    class Ear(torch.nn.Module):
        def __init__(self, m):
            super().__init__()
            self.m = m

        def forward(self, wave):
            x = (wave - wave.mean(dim=1, keepdim=True)) / (wave.std(dim=1, keepdim=True) + 1e-7)
            return self.m(x).last_hidden_state

    return Ear(model).eval(), full


def same_as_full(ear, full, layer: int, wave: np.ndarray) -> float:
    import torch

    x = torch.from_numpy(wave.astype(np.float32))[None]
    with torch.inference_mode():
        a = ear(x)[0].numpy()
        xn = (x - x.mean()) / (x.std() + 1e-7)
        b = full(xn, output_hidden_states=True).hidden_states[layer][0].numpy()
    return float(np.abs(a - b).max())


def rounded_copy(ear, bits: int):
    """The network with its weights rounded the way Core ML will store them (linear layers and convolutions)."""
    import copy

    import torch

    m = copy.deepcopy(ear)
    with torch.no_grad():
        for mod in m.modules():
            if not isinstance(mod, (torch.nn.Linear, torch.nn.Conv1d)) or mod.weight.numel() < 4096:
                continue
            w = mod.weight.data
            flat = w.reshape(w.shape[0], -1)
            if bits == 16:
                q = flat.half().float()
            elif bits == 8:
                scale = flat.abs().amax(dim=1, keepdim=True) / 127 + 1e-12
                q = torch.round(flat / scale).clamp(-127, 127) * scale
            else:
                q = torch.empty_like(flat)
                for g in range(0, flat.shape[0], 16):
                    block = flat[g:g + 16].reshape(-1)
                    centers = torch.quantile(block, torch.linspace(0.02, 0.98, 2 ** bits))
                    for _ in range(8):
                        idx = (block[:, None] - centers[None]).abs().argmin(1)
                        for k in range(len(centers)):
                            sel = idx == k
                            if sel.any():
                                centers[k] = block[sel].mean()
                    idx = (block[:, None] - centers[None]).abs().argmin(1)
                    q[g:g + 16] = centers[idx].reshape(-1, flat.shape[1])
            mod.weight.data = q.reshape(w.shape)
    return m


def convert(ear, bits: int, out: Path):
    import coremltools as ct
    import torch

    example = torch.zeros(1, SR)
    traced = torch.jit.trace(ear, example)
    length = ct.RangeDim(lower_bound=int(0.4 * SR), upper_bound=8 * SR, default=SR)
    mlmodel = ct.convert(traced, inputs=[ct.TensorType(name="wave", shape=(1, length), dtype=np.float32)],
                         outputs=[ct.TensorType(name="frames", dtype=np.float32)],
                         minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16,
                         convert_to="mlprogram")
    if bits == 8:
        from coremltools.optimize.coreml import (OpLinearQuantizerConfig, OptimizationConfig,
                                                 linear_quantize_weights)
        mlmodel = linear_quantize_weights(mlmodel, OptimizationConfig(
            global_config=OpLinearQuantizerConfig(mode="linear_symmetric", granularity="per_channel")))
    elif bits == 4:
        from coremltools.optimize.coreml import OpPalettizerConfig, OptimizationConfig, palettize_weights
        mlmodel = palettize_weights(mlmodel, OptimizationConfig(
            global_config=OpPalettizerConfig(nbits=4, mode="kmeans", granularity="per_grouped_channel", group_size=16)))
    mlmodel.author = "TencentGameMate/chinese-hubert-base (MIT), cut and converted for CatchWords"
    mlmodel.short_description = "Chinese HuBERT frames (50/s) of one layer, for the on-device pronunciation judges"
    mlmodel.save(str(out))


def main():
    import torch
    from scipy.io import wavfile

    ap = argparse.ArgumentParser()
    ap.add_argument("model_dir", type=Path)
    ap.add_argument("layer", type=int)
    ap.add_argument("out", type=Path)
    ap.add_argument("--bits", type=int, default=8, choices=[16, 8, 4])
    ap.add_argument("--check", type=Path, nargs="*", default=[])
    ap.add_argument("--no-convert", action="store_true")
    a = ap.parse_args()
    torch.set_num_threads(2)
    ear, full = truncated(a.model_dir, a.layer)
    waves = []
    for p in a.check:
        _, x = wavfile.read(p)
        waves.append(x.astype(np.float32) / 32768)
    if waves:
        print(f"cut network vs full model, layer {a.layer}: max difference {same_as_full(ear, full, a.layer, waves[0]):.2e}")
        r = rounded_copy(ear, a.bits)
        for w in waves:
            x = torch.from_numpy(w)[None]
            with torch.inference_mode():
                f0, f1 = ear(x)[0].numpy(), r(x)[0].numpy()
            cos = (f0 * f1).sum(1) / (np.linalg.norm(f0, axis=1) * np.linalg.norm(f1, axis=1))
            print(f"{a.bits}-bit weights: frame cosine to the original mean {cos.mean():.4f}, min {cos.min():.4f}")
    if a.no_convert:
        return
    a.out.mkdir(parents=True, exist_ok=True)
    pkg = a.out / f"ChineseHuBERT{a.layer}.mlpackage"
    convert(ear, a.bits, pkg)
    size = sum(f.stat().st_size for f in pkg.rglob("*") if f.is_file())
    print(f"saved {pkg} ({size / 1e6:.1f} MB)")
    if waves:
        w = waves[0][: 2 * SR]
        with torch.inference_mode():
            frames = ear(torch.from_numpy(w)[None])[0].numpy()
        (a.out / f"ChineseHuBERT{a.layer}Fixture.json").write_text(json.dumps(
            dict(layer=a.layer, sampleRate=SR, wave=[round(float(v), 6) for v in w],
                 frames=frames.shape[0], dims=frames.shape[1],
                 checkRows=[0, frames.shape[0] // 2, frames.shape[0] - 1],
                 check=[[round(float(v), 4) for v in frames[i]] for i in (0, frames.shape[0] // 2, frames.shape[0] - 1)])))


if __name__ == "__main__":
    main()
