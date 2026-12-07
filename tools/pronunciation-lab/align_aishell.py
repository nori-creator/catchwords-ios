"""Cut AISHELL-3's read sentences (Apache 2.0, native Mandarin, pinyin with the tones as said) into syllables with a
CTC forced alignment, so the lab can test the app's measures on real native voices.

The aligner is a wav2vec2 character model for Mandarin (jonatasgrosman/wav2vec2-large-xlsr-53-chinese-zh-cn, Apache
2.0; its ONNX int8 export from onnx-community) run with onnxruntime — no GPU, nothing leaves the lab. Each character
gets the frames (20 ms) the best path through the CTC trellis gives it; a syllable runs from its character's first
frame to the next character's first frame (at most 0.45 s), and its voiced part is found again with the app's pitch
track when it is measured.

    python -I tools/pronunciation-lab/align_aishell.py <aishell3 dir> <model dir> <out.jsonl> [max utterances] [per speaker]
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np
from scipy.io import wavfile

FRAME = 0.02


def load_content(path: Path) -> dict[str, list[tuple[str, str]]]:
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        parts = line.strip().split()
        if len(parts) < 3 or len(parts) % 2 == 0:
            continue
        utt, rest = parts[0], parts[1:]
        out[utt] = [(rest[i], rest[i + 1]) for i in range(0, len(rest), 2)]
    return out


def ctc_align(logp: np.ndarray, tokens: list[int], blank: int = 0) -> list[tuple[int, int]] | None:
    """The most likely frames for each token (Viterbi on the CTC trellis with blanks between tokens)."""
    T, n = logp.shape[0], len(tokens)
    S = 2 * n + 1
    if T < n:
        return None
    labels = [blank if s % 2 == 0 else tokens[s // 2] for s in range(S)]
    NEG = -1e30
    dp = np.full((T, S), NEG)
    back = np.zeros((T, S), dtype=np.int8)
    dp[0, 0] = logp[0, labels[0]]
    dp[0, 1] = logp[0, labels[1]]
    for t in range(1, T):
        prev = dp[t - 1]
        stay = prev
        step = np.concatenate([[NEG], prev[:-1]])
        skip = np.concatenate([[NEG, NEG], prev[:-2]])
        can_skip = np.array([s % 2 == 1 and s >= 2 and labels[s] != labels[s - 2] for s in range(S)])
        skip = np.where(can_skip, skip, NEG)
        best = np.maximum(np.maximum(stay, step), skip)
        back[t] = np.where(best == stay, 0, np.where(best == step, 1, 2))
        dp[t] = best + logp[t, labels]
    s = S - 1 if dp[T - 1, S - 1] >= dp[T - 1, S - 2] else S - 2
    path = [0] * T
    for t in range(T - 1, -1, -1):
        path[t] = s
        s -= int(back[t, s])
    spans: list[list[int]] = [[] for _ in range(n)]
    for t, s in enumerate(path):
        if s % 2 == 1:
            spans[s // 2].append(t)
    if any(not sp for sp in spans):
        return None
    return [(sp[0], sp[-1]) for sp in spans]


def main():
    root, model_dir, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    limit = int(sys.argv[4]) if len(sys.argv) > 4 else 10**9
    import onnxruntime as ort
    vocab = json.loads((model_dir / "vocab.json").read_text(encoding="utf-8"))
    sess = ort.InferenceSession(str(model_dir / "model_int8.onnx"), providers=["CPUExecutionProvider"])
    in_name = sess.get_inputs()[0].name
    content = load_content(root / "test" / "content.txt")
    done = set()
    if out.exists():
        done = {json.loads(l)["utt"] for l in out.read_text(encoding="utf-8").splitlines() if l.strip()}
    n = 0
    per_speaker = int(sys.argv[5]) if len(sys.argv) > 5 else 10**9
    files = []
    for spk in sorted((root / "test" / "wav").iterdir()):
        files += sorted(spk.glob("*.wav"))[:per_speaker]
    with out.open("a", encoding="utf-8") as fo:
        for wav in files:
            if n >= limit:
                break
            utt = wav.name
            if utt in done or utt not in content:
                continue
            syls = content[utt]
            tokens = [vocab.get(ch) for ch, _ in syls]
            if any(t is None for t in tokens):
                continue
            sr, x = wavfile.read(wav)
            x = x.astype(np.float32) / 32768
            v = (x - x.mean()) / (x.std() + 1e-7)
            logits = sess.run(None, {in_name: v[None, :]})[0][0]
            logits = logits - logits.max(axis=1, keepdims=True)
            logp = logits - np.log(np.exp(logits).sum(axis=1, keepdims=True))
            spans = ctc_align(logp, tokens, blank=vocab.get("<pad>", 0))
            if spans is None:
                continue
            starts = [a * FRAME for a, _ in spans]
            ends = [min(starts[k + 1] if k + 1 < len(starts) else (b + 1) * FRAME + 0.25, starts[k] + 0.45)
                    for k, (_, b) in enumerate(spans)]
            fo.write(json.dumps({"utt": utt, "spk": utt[:7], "syllables": [
                {"char": ch, "pinyin": py, "start": round(s, 3), "end": round(e, 3)}
                for (ch, py), s, e in zip(syls, starts, ends)]}, ensure_ascii=False) + "\n")
            n += 1
            if n % 50 == 0:
                print(n, utt, flush=True)
    print("aligned", n)


if __name__ == "__main__":
    main()
