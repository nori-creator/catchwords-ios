import { describe, expect, it } from "vitest";
import {
  PronExplainInput,
  buildPronExplainPrompt,
  cleanLine,
  maxCharsFor,
  parsePronExplanation,
  tryFactLines,
  weekFactLines,
  type PronTryFacts,
  type PronWeekFacts,
} from "./pron-explain";

const shuijiao: PronTryFacts = {
  kind: "try",
  word: "水餃",
  syllables: [
    { char: "水", pinyin: "shuǐ", written: 3, said: 2, heard: 3, chance: 0.03 },
    { char: "餃", pinyin: "jiǎo", written: 3, said: 3, heard: 3, chance: 0.92 },
  ],
  score: 64,
  understood: true,
  issues: [{ kind: "sandhi33", syllable: 0, mine: 0.2, model: 1.1 }],
  cause: "rule",
};

const week: PronWeekFacts = {
  kind: "week",
  days: 5,
  tries: 84,
  skills: [
    { skill: "tone", now: 78, before: 71 },
    { skill: "sandhi", now: 52, before: null },
    { skill: "vowel", now: null, before: null },
  ],
  slips: [{ wanted: 2, heard: 3, count: 9 }],
  issues: [{ kind: "riseShort", count: 12 }],
  listening: [{ a: 2, b: 3, wrong: 0.4 }],
  sentence: { rate: 3.1, pauses: 2.4 },
  understood: { yes: 30, of: 41 },
};

describe("pron-explain input", () => {
  it("takes a try and a week, and nothing that is not numbers and the word", () => {
    expect(PronExplainInput.parse(shuijiao).kind).toBe("try");
    expect(PronExplainInput.parse(week).kind).toBe("week");
    // No voice, no free text: an unknown field is dropped, an unknown issue kind is refused.
    const withAudio = PronExplainInput.parse({ ...shuijiao, audio: "UklGR..." }) as Record<string, unknown>;
    expect(withAudio.audio).toBeUndefined();
    expect(() => PronExplainInput.parse({ ...shuijiao, issues: [{ kind: "free text", syllable: 0, mine: 1, model: 1 }] }))
      .toThrow();
    expect(() => PronExplainInput.parse({ ...shuijiao, word: "一二三四五六七八九十一二三" })).toThrow();
  });
});

describe("pron-explain facts", () => {
  it("writes a try as plain lines: tones, the change, the issue with both numbers, the cause", () => {
    const text = tryFactLines(shuijiao).join("\n");
    expect(text).toContain("語: 水餃（shuǐ jiǎo）");
    expect(text).toContain("この語の中では 第2声 で言う（変調）");
    expect(text).toContain("聞こえた声調 第3声");
    expect(text).toContain("1音節目: 3声＋3声の前の字を第2声に変えていない（あなた 0.2、台湾の人 1.1");
    expect(text).toContain("確かめた原因: 変調のルールを使っていない");
  });

  it("writes a week with this week and last, leaving out elements not measured", () => {
    const text = weekFactLines(week).join("\n");
    expect(text).toContain("直近7日のうち 5 日、言った回数 84 回");
    expect(text).toContain("- 声調: 78 / 71");
    expect(text).toContain("- 変調・軽声: 52 / なし");
    expect(text).not.toContain("母音");
    expect(text).toContain("第2声 のはずが 第3声 に: 9 回");
    expect(text).toContain("第2声 と 第3声: 40% 取り違え");
    expect(text).toContain("通じた回数: 30 / 41");
  });

  it("puts the Taiwan rules and the JSON shape in both prompts", () => {
    const ctx = { nl: "日本語", langRule: "日本語で書く。", maxChars: 70 };
    const a = buildPronExplainPrompt(shuijiao, ctx);
    expect(a).toContain("あなたは声を聞いていません");
    expect(a).toContain("第3声の終わりを上げるよう勧めない");
    expect(a).toContain('{"advice": "...", "why": "..."}');
    const b = buildPronExplainPrompt(week, ctx);
    expect(b).toContain("tone_pair");
    expect(b).toContain('"practice"');
  });
});

describe("pron-explain answer", () => {
  it("keeps a Japanese try answer, strips Markdown", () => {
    const got = parsePronExplanation(
      { advice: "**水（shuǐ）** は第2声で、下から上へ上げて言いましょう。", why: "3声が続くと前の字は第2声になります。" },
      shuijiao,
      "ja",
    );
    expect(got).toEqual({
      kind: "try",
      advice: "水（shuǐ） は第2声で、下から上へ上げて言いましょう。",
      why: "3声が続くと前の字は第2声になります。",
    });
  });

  it("lets the word's own characters into an English answer, but not other Chinese", () => {
    const ok = parsePronExplanation(
      { advice: "Say 水 (shuǐ) as a 2nd tone: start low and rise.", why: "" },
      shuijiao,
      "en",
    );
    expect(ok?.kind).toBe("try");
    const bad = parsePronExplanation({ advice: "Say it like 你好 (nǐ hǎo).", why: "" }, shuijiao, "en");
    expect(bad).toBeNull();
  });

  it("drops an answer in another language or far too long", () => {
    expect(parsePronExplanation({ advice: "Say it rising.", why: "" }, shuijiao, "ja")).toBeNull();
    expect(parsePronExplanation({ advice: "あ".repeat(200), why: "" }, shuijiao, "ja")).toBeNull();
    expect(parsePronExplanation({ why: "なぜ" }, shuijiao, "ja")).toBeNull();
  });

  it("keeps a week answer and only a practice from the list", () => {
    const answer = {
      good: "声調が先週より上がりました。",
      focus: "第2声の上がりが足りない事が多いです。",
      why: "日本語には語の中で大きく上げる動きが少ないからです。",
      plan: "毎日5分、2つの声調を聞き分けてから言いましょう。",
      practice: "tone_pair",
    };
    expect(parsePronExplanation(answer, week, "ja")).toEqual({ kind: "week", ...answer });
    expect(parsePronExplanation({ ...answer, practice: "dance" }, week, "ja")).toMatchObject({ practice: null });
  });

  it("reads Chinese for the Taiwanese reader and refuses kana there", () => {
    expect(cleanLine("第二聲要從低往上揚。", "zh-TW", maxCharsFor("zh-TW"))).toBe("第二聲要從低往上揚。");
    expect(cleanLine("第2声で上げましょう。", "zh-TW", maxCharsFor("zh-TW"))).toBeNull();
  });
});
