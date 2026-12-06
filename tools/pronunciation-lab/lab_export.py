"""Read the lab's export (設定 › 開発者 › 発音ラボ › 書き出し, format `catchwords-pronunciation-lab-1`) and print the
accuracy table three ways:

  1. as the app measured it (the numbers stored in the file — the lab's 精度 tab, 「ほかのネイティブ」);
  2. measured again here from the audio with the app's pitch tracker (YIN) — should agree with 1;
  3. measured again with SwiftF0 + YIN (`fusion.py`) — how the app measures since 2026-11-29 (SwiftF0Tests).

2 and 3 need the export 「音声も」; each speaker's range is the one the app measured from their 「あー」.

    python -I tools/pronunciation-lab/lab_export.py pronunciation-lab-2026….json
    python -I tools/pronunciation-lab/lab_export.py --selftest     # a synthetic export, read back
"""
from __future__ import annotations

import base64
import io
import json
import sys
import wave
from pathlib import Path
from typing import Optional

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402


def _take_from_json(t: dict) -> E.ProsodyTake:
    return E.ProsodyTake(
        [E.SyllableProsody(s["pitch"], s["loudness"], s["duration"], s["meanLoudness"], s["start"], s["end"])
         for s in t["syllables"]],
        t["pitchPercentiles"],
    )


def _wav(b64: str) -> np.ndarray:
    with wave.open(io.BytesIO(base64.b64decode(b64))) as w:
        assert w.getframerate() == E.SR and w.getnchannels() == 1 and w.getsampwidth() == 2, "16 kHz mono 16-bit"
        pcm = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2")
    return pcm.astype(np.float64) / 32768.0


def load(path: Path) -> list[tuple[E.LabTake, Optional[np.ndarray]]]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if data.get("format") != "catchwords-pronunciation-lab-1":
        raise SystemExit(f"not a lab export: {data.get('format')}")
    out = []
    for entry in data["takes"]:
        t = entry["take"]
        if t.get("sound"):
            # 「音を変える」: a consonant or vowel changed on purpose with the tones kept — for the consonant and vowel
            # judges (`sound_changes`), never a right reading in the tone table.
            continue
        take = E.LabTake(t["speaker"], t["headword"], list(t["correctTones"]), list(t["saidTones"]),
                         E.SpeakerRange(t["range"]["low"], t["range"]["high"]), _take_from_json(t["take"]),
                         meta={"id": t.get("id"), "gender": t.get("gender"), "heard": t.get("heard"),
                               "zhuyin": t.get("zhuyin")})
        out.append((take, _wav(entry["wavBase64"]) if entry.get("wavBase64") else None))
    return out


def sound_changes(path: Path) -> list[dict]:
    """The 「音を変える」 recordings: who, the word, which syllable's consonant (initial) or vowel (final) was said as
    what, and the audio — a same-word test of the consonant and vowel judges on Taiwanese voices (`phone_ai.py`)."""
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    out = []
    for entry in data.get("takes", []):
        t = entry["take"]
        if not t.get("sound"):
            continue
        s = t["sound"]
        out.append(dict(id=t.get("id"), speaker=t["speaker"], headword=t["headword"], zhuyin=t.get("zhuyin"),
                        tones=list(t["correctTones"]), syllable=int(s["syllable"]), part=s["part"], said_from=s["from"],
                        said_to=s["to"], audio=_wav(entry["wavBase64"]) if entry.get("wavBase64") else None))
    return out


def reanalyzed(rows, frames) -> tuple[list[E.LabTake], int]:
    takes, failed = [], 0
    for take, audio in rows:
        if audio is None:
            continue
        new = E.analyze_frames(frames(audio), len(take.correct_tones))
        if new is None:
            failed += 1
            continue
        takes.append(E.LabTake(take.speaker, take.headword, take.correct_tones, take.said_tones, take.range, new,
                               take.meta))
    return takes, failed


def line(name: str, s: E.Summary, failed: int = 0) -> str:
    def pct(v):
        return "—" if v is None else f"{v * 100:.1f}%"
    ok_r = s.correct_rate is not None and s.correct_rate >= 0.95
    ok_d = s.detect_rate is not None and s.detect_rate >= 0.90
    return (f"{name:28s} 正しい読み→範囲内 {s.correct_in_range}/{s.correct} = {pct(s.correct_rate)}{' ✓' if ok_r else ''}   "
            f"変えた声調→見抜く {s.wrong_detected}/{s.wrong} = {pct(s.detect_rate)}{' ✓' if ok_d else ''}   "
            f"場所も {s.wrong_located}/{s.wrong}   比べられない {s.unjudged}   測れない {failed}")


def report(path: Path) -> None:
    rows = load(path)
    speakers = sorted({t.speaker for t, _ in rows})
    print(f"{path.name}: {len(rows)} 回・{len(speakers)} 人（{', '.join(speakers)}）・音声つき {sum(a is not None for _, a in rows)} 回")
    sounds = sound_changes(path)
    if sounds:
        print(f"音を変えた録音 {len(sounds)} 回（声調の表には入れない。子音・母音の判定の試験に使う）")
    stored, _ = E.evaluate_other_speakers([t for t, _ in rows])
    print(line("1 アプリの数値のまま", stored))
    if not any(a is not None for _, a in rows):
        print("（音声なしの書き出し: 2・3 は「音声も」で書き出すと出ます）")
        return
    yin, f1 = reanalyzed(rows, E.yin_frames)
    print(line("2 測り直し（今の YIN）", E.evaluate_other_speakers(yin)[0], f1))
    import experiments as X
    import fusion
    sf, f2 = reanalyzed(rows, lambda a: fusion.frames(a, X.swiftf0_detect))
    summary, results = E.evaluate_other_speakers(sf)
    print(line("3 測り直し（SwiftF0＋YIN）", summary, f2))
    base = {t.meta.get("id"): v for t, v in E.evaluate_other_speakers(yin)[1]}
    flips = []
    for t, v in results:
        b = base.get(t.meta.get("id"))
        if v is None or b is None:
            continue
        before = b.in_range if t.is_correct else b.detected
        after = v.in_range if t.is_correct else v.detected
        if before != after:
            flips.append(f"  {t.speaker} {t.headword} {'正' if t.is_correct else '変' + str(t.said_tones)}: "
                         f"{'○' if before else '×'} → {'○' if after else '×'}  ({b.score.total} → {v.score.total} 点)")
    if flips:
        print("YIN だけと SwiftF0＋YIN で判定が変わった録音:")
        print("\n".join(flips))


def selftest() -> None:
    """A synthetic panel written in the app's format, read back: the stored numbers and the re-analysis agree."""
    import tempfile
    import synth as S
    rng = np.random.default_rng(42)
    entries = []
    for i, female in enumerate([True, False, True]):
        spk = S.random_speaker(rng, "ABC"[i], female)
        g = S.glide(spk, rng)
        rng_range = E.SpeakerRange.from_glide([p for p in E.track(E.yin_frames(g)) if p is not None])
        for word, syls in S.WORDS[:10]:
            right = [t for _, _, t in syls]
            for said in [right, E.wrong_variants(right)[0]]:
                x, _ = S.synthesize(spk, syls, said, rng)
                take = E.analyze(x, len(syls))
                if take is None:
                    continue
                pcm = (np.clip(x, -1, 1) * 32767).astype("<i2")
                buf = io.BytesIO()
                with wave.open(buf, "wb") as w:
                    w.setnchannels(1)
                    w.setsampwidth(2)
                    w.setframerate(E.SR)
                    w.writeframes(pcm.tobytes())
                entries.append({"take": {
                    "id": f"{spk.code}-{word}-{said}", "at": "2026-11-29T00:00:00Z", "speaker": spk.code,
                    "gender": "female" if female else "male", "headword": word, "correctTones": right,
                    "saidTones": said, "range": {"low": rng_range.low, "high": rng_range.high},
                    "take": {"syllables": [{"pitch": s.pitch, "loudness": s.loudness, "duration": s.duration,
                                            "meanLoudness": s.mean_loudness, "start": s.start, "end": s.end}
                                           for s in take.syllables], "pitchPercentiles": take.pitch_percentiles}},
                    "wavBase64": base64.b64encode(buf.getvalue()).decode()})
    # A 「音を変える」 take: its tones are the word's own, yet it must stay out of the tone table.
    sound = json.loads(json.dumps(entries[0]))
    sound["take"]["id"] += "-sound"
    sound["take"]["saidTones"] = sound["take"]["correctTones"]
    sound["take"]["sound"] = {"syllable": 0, "part": "initial", "from": "zh", "to": "z"}
    entries.append(sound)
    f = Path(tempfile.mkdtemp()) / "pronunciation-lab-selftest.json"
    f.write_text(json.dumps({"format": "catchwords-pronunciation-lab-1", "exportedAt": "2026-11-29T00:00:00Z",
                             "appVersion": "selftest", "takes": entries}))
    assert len(load(f)) == len(entries) - 1 and len(sound_changes(f)) == 1
    report(f)


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--selftest":
        selftest()
    elif len(sys.argv) > 1:
        report(Path(sys.argv[1]))
    else:
        print(__doc__)
