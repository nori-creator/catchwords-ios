"""Lay out OMPAL (learners of Mandarin, with teachers' marks on every syllable) like AISHELL-3, so the lab can test the
app's judges against expert ears on real learners — the first set with learners' own mistakes.

OMPAL (Hsieh et al., Interspeech 2025; CC BY 4.0, https://github.com/phantomhsieh/OMPAL-corpus): 46 French-speaking
learners of Mandarin (first and second year) and 3 native speakers read 84 sentences in traditional characters; every
syllable of the learners carries three teachers' marks (tone / consonant / vowel: right or wrong), every sentence 1–5
ratings of accuracy, fluency and prosody. The clips stay in the lab; only totals are kept.

Readings are the app's own (`cv_read.ts` → readings.jsonl), as for Common Voice. Speakers are "O" + OMPAL's 5-digit
speaker id + "_" (7 characters: the lab scripts take the speaker from an utterance name's first 7), utterances that
speaker + OMPAL's 2-digit utterance number (「O02001_01」).

Out: <out>/test/wav/<spk>/<utt>.wav (links to OMPAL's files), <out>/test/content.txt (「utt 字 pin1 …」) and
<out>/labels.json — per utterance: native or not, the sentence ratings (mean), and per syllable the share of teachers
who marked its tone / consonant / vowel wrong.

    python -I ompal_prepare.py <OMPAL dir> <readings.jsonl> <out dir>
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from cv_prepare import HAN, numbered  # noqa: E402


def wrong_share(marks) -> float:
    marks = marks if isinstance(marks, list) else [marks]
    return sum(str(m) == "0" for m in marks) / len(marks)


def mean(x) -> float:
    x = x if isinstance(x, list) else [x]
    return sum(float(v) for v in x) / len(x)


def main():
    src, readings, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    read = {}
    for line in readings.read_text(encoding="utf-8").splitlines():
        r = json.loads(line)
        syls = [(u["c"], u["s"], numbered(u["p"]) if u["p"] else None) for u in r["units"] if HAN.match(u["c"])]
        read[r["sentence"]] = syls
    rows = {}
    for name, native in (("native_scores.json", True), ("non-native_scores-detail.json", False)):
        for utt, v in json.loads((src / name).read_text(encoding="utf-8")).items():
            rows[utt] = (native, v)
    content, labels, skipped = [], {}, 0
    for utt, (native, v) in sorted(rows.items()):
        syls = read.get(v["text"])
        chars = [c for w in v["words"] for c in w["text"]]
        if not syls or any(p is None for _, _, p in syls) or [c for c, _, _ in syls] != chars or \
                any(len(w["text"]) != 1 for w in v["words"]):
            skipped += 1
            continue
        spk5 = utt[1:6]
        spk = f"O{spk5}_"
        wav = src / "wav" / f"SPEAKER{spk5}" / f"{utt}.wav"
        if not wav.exists():
            skipped += 1
            continue
        name = f"{spk}{utt[6:]}"
        dest = out / "test" / "wav" / spk / f"{name}.wav"
        dest.parent.mkdir(parents=True, exist_ok=True)
        if not dest.exists():
            dest.symlink_to(wav.resolve())
        content.append(f"{name}.wav " + " ".join(f"{s} {p}" for _, s, p in syls))
        labels[name] = dict(ompal=utt, native=native, speaker=spk, text=v["text"],
                           accuracy=mean(v["accuracy"]), fluency=mean(v["fluency"]), prosody=mean(v["prosody"]),
                           syllables=[dict(char=c, pinyin=p, tone=wrong_share(w["tone"]),
                                           consonant=wrong_share(w["phoneme_consonant"]),
                                           vowel=wrong_share(w["phoneme_vowel"]))
                                      for (c, _, p), w in zip(syls, v["words"])])
    (out / "test").mkdir(parents=True, exist_ok=True)
    (out / "test" / "content.txt").write_text("\n".join(content) + "\n", encoding="utf-8")
    (out / "labels.json").write_text(json.dumps(labels, ensure_ascii=False), encoding="utf-8")
    print(f"{len(content)} utterances ({sum(l['native'] for l in labels.values())} native), skipped {skipped}")


if __name__ == "__main__":
    main()
