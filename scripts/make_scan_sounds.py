#!/usr/bin/env python3
"""The 連続スキャン sounds (owner 2026-12-06: 音は「1 澄んだ粒」), made from the proposal page's Web Audio recipe
(https://claude.ai/artifact/CRuptYijBgR7dZ8nToymUM, `SND.glass`) so the app plays what the owner heard there.

  cc6-grain-1 … cc6-grain-10  one word found: a small glass bell, one step higher each word (C D E G A pentatonic, from
                              C5 up two octaves — notes that never clash however fast they come)
  cc6-grain-done              the page (or every page taken) read: the bells as a rising chord
  cc6-grain-shot              a page taken: a short bright "chi"

16-bit PCM CAF, 48 kHz stereo, peaks like the rest of the v6 kit (about 0.22). Run from the repository's root:

  python3 scripts/make_scan_sounds.py
"""
import os
import struct

import numpy as np

SR = 48_000
OUT = os.path.join("ios", "CatchWords", "Resources", "Sounds")
rng = np.random.default_rng(11)


def mtof(n: float) -> float:
    return 440.0 * 2 ** ((n - 69) / 12)


def env(length: int, att: float, dur: float, gain: float) -> np.ndarray:
    """Web Audio's exponentialRampToValueAtTime from 0.0001 to `gain` over `att`, then to 0.0001 at `dur`."""
    t = np.arange(length) / SR
    e = np.zeros(length)
    a = t < att
    e[a] = 0.0001 * (gain / 0.0001) ** (t[a] / att)
    d = (t >= att) & (t < dur)
    e[d] = gain * (0.0001 / gain) ** ((t[d] - att) / (dur - att))
    return e


def tone(buf: np.ndarray, at: float, f: float, dur: float, gain: float, att: float = 0.004) -> None:
    start = int(at * SR)
    n = int((dur + 0.05) * SR)
    t = np.arange(n) / SR
    s = np.sin(2 * np.pi * f * t) * env(n, att, dur, gain)
    end = min(len(buf), start + n)
    buf[start:end] += s[: end - start]


def highpass_noise(buf: np.ndarray, at: float, dur: float, gain: float, cutoff: float, att: float) -> None:
    start = int(at * SR)
    n = int((dur + 0.05) * SR)
    noise = rng.uniform(-1, 1, n)
    # A one-pole high-pass is enough for a 50 ms tick (Web Audio's biquad at Q 0.7 is near it).
    rc = 1 / (2 * np.pi * cutoff)
    alpha = rc / (rc + 1 / SR)
    out = np.zeros(n)
    prev_x = prev_y = 0.0
    for i, x in enumerate(noise):
        y = alpha * (prev_y + x - prev_x)
        out[i] = y
        prev_x, prev_y = x, y
    s = out * env(n, att, dur, gain)
    end = min(len(buf), start + n)
    buf[start:end] += s[: end - start]


def finish(buf: np.ndarray, peak: float) -> np.ndarray:
    # The page's bus: gain 0.85 into a gentle compressor; here only the gain (one sound at a time never reaches it),
    # then the level of the v6 kit, and 3 ms fades at both ends.
    buf = buf * 0.85
    m = float(np.abs(buf).max()) or 1.0
    buf = buf * (peak / m)
    fade = int(0.003 * SR)
    buf[:fade] *= np.linspace(0, 1, fade)
    buf[-fade:] *= np.linspace(1, 0, fade)
    return buf


def write_caf(path: str, mono: np.ndarray) -> None:
    pcm = np.clip(np.round(mono * 32767), -32768, 32767).astype("<i2")
    stereo = np.repeat(pcm[:, None], 2, axis=1).reshape(-1)
    data = stereo.tobytes()
    desc = struct.pack(">d4sIIIII", float(SR), b"lpcm", 2 | 0, 4, 1, 2, 16)  # little-endian signed integer
    with open(path, "wb") as f:
        f.write(b"caff" + struct.pack(">HH", 1, 0))
        f.write(b"desc" + struct.pack(">q", len(desc)) + desc)
        f.write(b"data" + struct.pack(">q", len(data) + 4) + struct.pack(">I", 0) + data)


# One word: the note rises a step each word (`N`), then keeps to the top five (`T`) — as on the page.
NOTES = [72, 74, 76, 79, 81, 84, 86, 88, 91, 93]


def word(note: int) -> np.ndarray:
    buf = np.zeros(int(0.55 * SR))
    f = mtof(note)
    tone(buf, 0, f, 0.45, 0.09, 0.003)
    tone(buf, 0, f * 2, 0.25, 0.025, 0.003)
    tone(buf, 0, f * 3.01, 0.09, 0.012, 0.002)
    return finish(buf, 0.22)


def done() -> np.ndarray:
    buf = np.zeros(int(1.35 * SR))
    for k, n in enumerate([72, 76, 79, 84]):
        f = mtof(n)
        tone(buf, k * 0.07, f, 1.0, 0.07)
        tone(buf, k * 0.07, f * 2, 0.5, 0.018)
    return finish(buf, 0.24)


def shot() -> np.ndarray:
    buf = np.zeros(int(0.26 * SR))
    highpass_noise(buf, 0, 0.05, 0.06, 5000, 0.002)
    tone(buf, 0.01, mtof(96), 0.18, 0.03, 0.002)
    return finish(buf, 0.18)


def main() -> None:
    for i, n in enumerate(NOTES, start=1):
        write_caf(os.path.join(OUT, f"cc6-grain-{i}.caf"), word(n))
    write_caf(os.path.join(OUT, "cc6-grain-done.caf"), done())
    write_caf(os.path.join(OUT, "cc6-grain-shot.caf"), shot())
    print("wrote", len(NOTES) + 2, "sounds to", OUT)


if __name__ == "__main__":
    main()
