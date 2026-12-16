"""Lay out Common Voice zh-TW (Taiwanese natives) like AISHELL-3, so every lab script runs on Taiwanese voices unchanged.

Common Voice Scripted Speech 27.0 – Chinese (Taiwan), from the Mozilla Data Collective (CC0; its terms forbid
re-hosting the data and trying to find out who a speaker is — the clips stay in the lab and are never committed).
We take the validated clips (two other people confirmed the reading) of speakers who gave a birthplace in Taiwan
(the `accents` field, 「出生地：臺北市」…), and only sentences whose every character has a reading.

Readings are the app's own: `server/src/lib/sentence-readings.server.ts` (pinyin-pro, then the Taiwan readings of the
MOE dictionary), written by `cv_read.ts` into readings.jsonl. The aligner wants simplified characters, so each
character also carries its simplified form (opencc, one character for one).

Out: <out>/test/wav/<spk>/<utt>.wav (16 kHz mono) and <out>/test/content.txt in AISHELL-3's format
(「utt 字 pin1 字 pin2 …」). <spk> is "C" + the first 6 hex digits of Common Voice's anonymous client id, and each
utterance name starts with it (the lab scripts take the speaker from the first 7 characters).

    python -I cv_prepare.py <cv-corpus tar.gz> <readings.jsonl> <out dir> [clips per speaker]
"""
from __future__ import annotations

import csv
import io
import json
import random
import re
import subprocess
import sys
import tarfile
import unicodedata
from collections import defaultdict
from pathlib import Path

HAN = re.compile(r"[㐀-鿿豈-﫿]")
BAD = re.compile(r"[A-Za-z0-9０-９Ａ-Ｚａ-ｚ]")
TONES = {"̄": 1, "́": 2, "̌": 3, "̀": 4}


def numbered(syllable: str) -> str | None:
    """「xià」→「xia4」, 「de」→「de5」, ü → v (AISHELL-3's spelling)."""
    tone = 5
    base = []
    for ch in unicodedata.normalize("NFD", syllable.lower()):
        if ch in TONES:
            tone = TONES[ch]
        elif ch == "̈":
            if not base or base[-1] != "u":
                return None
            base[-1] = "v"
        elif "a" <= ch <= "z":
            base.append(ch)
        else:
            return None
    word = "".join(base)
    return f"{word}{tone}" if word else None


def main():
    tar_path, readings, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    per_speaker = int(sys.argv[4]) if len(sys.argv) > 4 else 15
    read = {}
    for line in readings.read_text(encoding="utf-8").splitlines():
        r = json.loads(line)
        units = r["units"]
        if any(BAD.search(u["c"]) for u in units):
            continue
        syls = []
        for u in units:
            if not HAN.match(u["c"]):
                continue
            p = numbered(u["p"]) if u["p"] else None
            if p is None:
                syls = None
                break
            syls.append((u["s"], p))
        if syls and 2 <= len(syls) <= 24:
            read[r["sentence"]] = syls

    with tarfile.open(tar_path) as tar:
        tsv = next(m for m in tar.getmembers() if m.name.endswith("/validated.tsv"))
        rows = list(csv.DictReader(io.TextIOWrapper(tar.extractfile(tsv), encoding="utf-8"), delimiter="\t"))
        clips_dir = tsv.name.rsplit("/", 1)[0] + "/clips/"
        by_spk = defaultdict(list)
        for r in rows:
            accents = [a.strip() for a in (r.get("accents") or "").split("|") if a.strip()]
            if not accents or not all(a.startswith("出生地：") for a in accents):
                continue
            if r["sentence"] in read:
                by_spk[r["client_id"]].append(r)
        rng = random.Random(11)
        chosen = {}
        names = {}
        for cid in sorted(by_spk):
            spk = "C" + cid[:6]
            if spk in names.values():
                continue
            names[cid] = spk
            picks = by_spk[cid][:]
            rng.shuffle(picks)
            for r in picks[:per_speaker]:
                clip = r["path"]
                utt = spk + clip.rsplit("_", 1)[-1].replace(".mp3", "") + ".wav"
                chosen[clips_dir + clip] = (spk, utt, read[r["sentence"]])
        print(f"{len(rows)} validated clips; {len(by_spk)} speakers born in Taiwan with readable sentences; "
              f"taking {len(chosen)} clips", flush=True)

        wav_root = out / "test" / "wav"
        content = []
        done = 0
        for m in tar:
            if m.name not in chosen:
                continue
            spk, utt, syls = chosen[m.name]
            dest = wav_root / spk / utt
            dest.parent.mkdir(parents=True, exist_ok=True)
            if not dest.exists():
                mp3 = tar.extractfile(m).read()
                subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", "pipe:0", "-ac", "1", "-ar", "16000",
                                "-sample_fmt", "s16", str(dest)], input=mp3, check=True)
            content.append(utt + " " + " ".join(f"{c} {p}" for c, p in syls))
            done += 1
            if done % 500 == 0:
                print(done, flush=True)
    (out / "test" / "content.txt").write_text("\n".join(content) + "\n", encoding="utf-8")
    print("clips", done, "speakers", len({c.split()[0][:7] for c in content}))


if __name__ == "__main__":
    main()
