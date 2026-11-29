"""The tones a word is *said* with (変調), the Python twin of ios/CatchWords/Services/Pronunciation/ToneSandhi.swift.

Dictionaries (教育部) write each character's own tone; natives say 3+3 as 2+3, 一 and 不 change with what follows.
Training labels must be the said tones, or a model learns to call a correct 2nd tone in 你好 a mistake.
Keep this in step with the Swift file (tests in test_pipeline.py mirror PronunciationTests.testToneSandhi…).
"""

YI = "一"
BU = "不"
NUMBER_CHARS = set("零〇一二三四五六七八九十百千萬万兩两幾几")
DATE_CHARS = set("月號号日")


def said_tones(chars, tones):
    """chars: the characters (str or list); tones: 1–4, 5 = neutral, one per character. Returns the said tones.
    A reading whose length does not match the characters is returned as written."""
    chars = list(chars)
    tones = list(tones)
    if len(chars) != len(tones):
        return tones
    said = list(tones)
    n = len(chars)
    # 一 and 不 first (their result decides whether a 3rd follows a 3rd).
    for i, c in enumerate(chars):
        if c == YI and tones[i] == 1:
            nxt = tones[i + 1] if i + 1 < n else None
            prev = chars[i - 1] if i > 0 else None
            if nxt is None:
                continue  # 統一: kept at the end
            if prev is not None and (prev in NUMBER_CHARS or prev == "第"):
                continue  # 十一, 第一
            if i + 1 < n and chars[i + 1] in DATE_CHARS:
                continue  # 一月
            said[i] = 2 if nxt in (4, 5) else 4
        elif c == BU and tones[i] == 4:
            if i + 1 < n and tones[i + 1] == 4:
                said[i] = 2
    # 3 + 3: every 3rd before a 3rd becomes a 2nd (judged on the tones as said after 一/不).
    base = list(said)
    for i in range(n - 1):
        if base[i] == 3 and base[i + 1] == 3:
            said[i] = 2
    return said
