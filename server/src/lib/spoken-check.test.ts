import { describe, expect, it } from "vitest";
import {
  SpokenCheckInput,
  buildSpokenCheckPrompt,
  cleanChinese,
  cleanNote,
  keysInOrder,
  maxCharsFor,
  parseSpokenCheck,
  scoreOf,
  type SpokenCheckFacts,
} from "./spoken-check";

const said: SpokenCheckFacts = SpokenCheckInput.parse({
  heard: "比起咖啡我更喜歡喝茶了",
  alternatives: ["比起咖啡我更喜歡喝查了"],
  formula: "比起 ＋ [名詞A]，更 ＋ 喜歡 ＋ [名詞B]",
  keys: ["比起", "更"],
  headword: "比起",
});

const ctx = { nl: "日本語", langRule: "解説は日本語で書く。", maxChars: maxCharsFor("ja") };

describe("spoken-check input", () => {
  it("takes the recognised text and the pattern, and nothing that is a voice", () => {
    expect(said.expected).toBeNull();
    expect(said.question).toBeNull();
    expect(said.alternatives).toHaveLength(1);
    const withAudio = SpokenCheckInput.parse({ heard: "我喜歡茶", audio: "UklGR..." }) as Record<string, unknown>;
    expect(withAudio.audio).toBeUndefined();
    expect(withAudio.keys).toEqual([]);
    expect(() => SpokenCheckInput.parse({ heard: "" })).toThrow();
    expect(() => SpokenCheckInput.parse({ heard: "字".repeat(81) })).toThrow();
    // A written sentence may be longer (a line of a composition), a spoken one may not.
    expect(SpokenCheckInput.parse({ heard: "字".repeat(81), mode: "written" }).mode).toBe("written");
    expect(() => SpokenCheckInput.parse({ heard: "字".repeat(121), mode: "written" })).toThrow();
    expect(said.mode).toBe("spoken");
    expect(() => SpokenCheckInput.parse({ heard: "我喜歡茶", alternatives: ["a", "b", "c", "d", "e"] })).toThrow();
  });
});

describe("spoken-check prompt", () => {
  it("gives the AI what was heard, the pattern, and the rule that the fix uses the pattern", () => {
    const text = buildSpokenCheckPrompt(said, ctx);
    expect(text).toContain("音声認識の1番目の候補: 比起咖啡我更喜歡喝茶了");
    expect(text).toContain("ほかの候補: 比起咖啡我更喜歡喝查了");
    expect(text).toContain("学んでいる型: 比起 ＋ [名詞A]，更 ＋ 喜歡 ＋ [名詞B]（決まった語: 比起・更）");
    expect(text).toContain("手本の文は無い");
    expect(text).toContain("必ずその型を使って書く");
    expect(text).toContain("学習者の間違いではない");
    expect(text).toContain("発音・声調・句読点・字の書き方は添削しない");
    expect(text).toContain("answered: null");
    expect(text).not.toContain("手本の文と違っていても");
  });

  it("asks for two versions: the learner's sentence fixed as little as possible, and a native's own", () => {
    const text = buildSpokenCheckPrompt(said, ctx);
    expect(text).toContain("【添削は2通り】");
    expect(text).toContain("corrected（あなたの文を直すと）");
    expect(text).toContain("できるだけそのまま残し");
    expect(text).toContain("natural（ネイティブならこう言う）");
    expect(text).toContain("学んでいる型にしばられない");
  });

  it("a written sentence is read as it was written, with no speech-recognition rules", () => {
    const f = SpokenCheckInput.parse({ mode: "written", heard: "我再圖書館看書", alternatives: ["我在圖書館看書"], keys: ["在"] });
    const text = buildSpokenCheckPrompt(f, ctx);
    expect(text).toContain("学習者が書いた文: 我再圖書館看書");
    expect(text).toContain("そのままの字で");
    expect(text).not.toContain("音声認識");
    expect(text).not.toContain("ほかの候補");
    // The AI's rereading is not used: what was written stays, and its wrong character can be named.
    const c = parseSpokenCheck(
      {
        said: "我在圖書館看書",
        intent: "図書館で本を読む、と言いたい。",
        issues: [{ kind: "vocabulary", level: "minor", wrong: "再", right: "在", why: "「再」は「もう一度」、場所を言う時は「在」を使います。" }],
        pattern: { use: "right", note: "" },
        corrected: "我在圖書館看書。",
        natural: null,
        naturalWhy: "",
      },
      f,
      "ja",
    );
    expect(c?.said).toBe("我再圖書館看書");
    expect(c?.issues.map((i) => i.wrong)).toEqual(["再"]);
    expect(c?.corrected).toBe("我在圖書館看書。");
  });

  it("says so when there is a model sentence or a question, and no pattern", () => {
    const f = SpokenCheckInput.parse({ heard: "我想去圖書館", expected: "我想去圖書館看書", question: "你週末想做什麼？" });
    const text = buildSpokenCheckPrompt(f, ctx);
    expect(text).toContain("手本の文（学習者はこの文を言おうとした）: 我想去圖書館看書");
    expect(text).toContain("聞かれた質問: 你週末想做什麼？");
    expect(text).toContain("手本の文と違っていても、正しい文は正しい");
    expect(text).toContain("answered: 聞かれた質問に答えていれば true");
    expect(text).toContain("- pattern: null。");
    expect(text).not.toContain("必ずその型を使って書く");
  });
});

describe("spoken-check notes", () => {
  it("keeps an explanation in the reader's language even when it quotes Chinese", () => {
    expect(cleanNote("「了」は変化を表すので、好みを言う文には付けません。", "ja", 110)).toBeTruthy();
    expect(cleanNote("“了” marks a change, so it does not go on a sentence about what you like.", "en", 260)).toBeTruthy();
    expect(cleanNote("「了」表示變化，說喜好的時候不加。", "zh-TW", 110)).toBeTruthy();
    // Japanese for an English reader, Chinese only for a Japanese reader: not theirs.
    expect(cleanNote("「了」は変化を表します。", "en", 260)).toBeNull();
    expect(cleanNote("「了」表示變化，說喜好的時候不加。", "en", 260)).toBeNull();
    expect(cleanNote("**太長**" + "あ".repeat(400), "ja", 110)).toBeNull();
    expect(cleanNote(null, "ja", 110, true)).toBe("");
    expect(cleanNote("", "ja", 110)).toBeNull();
    expect(cleanNote("**変化**を表します", "ja", 110)).toBe("変化を表します");
  });

  it("takes a Chinese sentence and nothing else", () => {
    expect(cleanChinese("比起咖啡，我更喜歡喝茶。")).toBe("比起咖啡，我更喜歡喝茶。");
    expect(cleanChinese("コーヒーより茶が好き")).toBeNull();
    expect(cleanChinese("I like tea")).toBeNull();
    expect(cleanChinese(null)).toBeNull();
    expect(cleanChinese("字".repeat(81))).toBeNull();
  });
});

describe("spoken-check scores", () => {
  it("come from the number and weight of the mistakes, and from how the pattern was used", () => {
    const g = { kind: "grammar", level: "major", wrong: "a", right: "b", why: "c" } as const;
    const v = { kind: "vocabulary", level: "minor", wrong: "a", right: "b", why: "c" } as const;
    expect(scoreOf([], "grammar")).toBe(100);
    expect(scoreOf([g, v], "grammar")).toBe(70);
    expect(scoreOf([g, v], "vocabulary")).toBe(88);
    expect(scoreOf([g, g, g, g], "grammar")).toBe(0);
    expect(scoreOf([], "grammar", { use: "wrong", note: "" })).toBe(60);
    expect(scoreOf([], "grammar", { use: "missing", note: "" })).toBe(40);
    expect(scoreOf([], "grammar", { use: "right", note: "" })).toBe(100);
    expect(scoreOf([g, g], "grammar", { use: "wrong", note: "" })).toBe(40);
  });
});

describe("spoken-check answer", () => {
  const good = {
    said: "比起咖啡我更喜歡喝茶了",
    intent: "コーヒーよりお茶のほうが好きだ、と言いたい。",
    issues: [
      {
        kind: "grammar",
        level: "major",
        wrong: "喝茶了",
        right: "喝茶",
        why: "「了」は変化や完了を表します。いつもの好みを言う文には付けません。",
      },
    ],
    pattern: { use: "right", note: "" },
    answered: null,
    corrected: "比起咖啡，我更喜歡喝茶。",
    natural: null,
    naturalWhy: "",
  };

  it("keeps a correction whose parts are in the sentence and whose notes are the reader's", () => {
    const c = parseSpokenCheck(good, said, "ja");
    expect(c).not.toBeNull();
    expect(c?.said).toBe("比起咖啡我更喜歡喝茶了");
    expect(c?.issues).toHaveLength(1);
    expect(c?.grammar).toBe(70);
    expect(c?.vocabulary).toBe(100);
    expect(c?.pattern).toEqual({ use: "right", note: "" });
    expect(c?.corrected).toBe("比起咖啡，我更喜歡喝茶。");
    expect(c?.natural).toBeNull();
    expect(c?.answered).toBeNull();
  });

  it("a right sentence has no mistakes, no corrected sentence, and full marks", () => {
    const c = parseSpokenCheck(
      { ...good, said: "比起咖啡我更喜歡喝茶", issues: [], corrected: "比起咖啡，我更喜歡喝茶。" },
      SpokenCheckInput.parse({ ...said, heard: "比起咖啡我更喜歡喝茶" }),
      "ja",
    );
    expect(c?.issues).toEqual([]);
    expect(c?.corrected).toBeNull();
    expect(c?.grammar).toBe(100);
    expect(c?.vocabulary).toBe(100);
  });

  it("drops a mistake that is not in what was said, or explained in another language", () => {
    const c = parseSpokenCheck(
      {
        ...good,
        issues: [
          { kind: "grammar", level: "major", wrong: "很喜歡", right: "更喜歡", why: "この文には無い部分です。" },
          { kind: "vocabulary", level: "minor", wrong: "咖啡", right: "紅茶", why: "This note is in English." },
          { kind: "spelling", level: "minor", wrong: "喝茶", right: "喝查", why: "字の間違いです。" },
          good.issues[0],
        ],
      },
      said,
      "ja",
    );
    expect(c?.issues.map((i) => i.wrong)).toEqual(["喝茶了"]);
  });

  it("is not usable when it names a mistake and gives no corrected sentence", () => {
    expect(parseSpokenCheck({ ...good, corrected: null }, said, "ja")).toBeNull();
    expect(parseSpokenCheck({ ...good, corrected: "比起咖啡我更喜歡喝茶了" }, said, "ja")).toBeNull();
    expect(parseSpokenCheck("not json", said, "ja")).toBeNull();
  });

  it("keeps what was heard when the AI rewrote the sentence into another one", () => {
    const c = parseSpokenCheck({ ...good, said: "我喜歡茶", issues: [], corrected: null }, said, "ja");
    expect(c?.said).toBe(said.heard);
  });

  it("a pattern used wrongly lowers the grammar mark and carries how to use it", () => {
    const c = parseSpokenCheck(
      {
        ...good,
        issues: [],
        pattern: { use: "wrong", note: "「比起」の後に比べる相手、「更」の後に好きな方を置きます。" },
      },
      said,
      "ja",
    );
    expect(c?.pattern?.use).toBe("wrong");
    expect(c?.pattern?.note).toContain("比起");
    expect(c?.grammar).toBe(60);
    expect(c?.corrected).toBe("比起咖啡，我更喜歡喝茶。");
  });

  it("a more natural sentence needs its reason, and the answer to a question is kept only with a question", () => {
    const asked = SpokenCheckInput.parse({ ...said, question: "你喜歡喝什麼？" });
    const c = parseSpokenCheck(
      { ...good, answered: true, natural: "比起咖啡，我比較喜歡喝茶。", naturalWhy: "会話では「比較」をよく使います。" },
      asked,
      "ja",
    );
    expect(c?.answered).toBe(true);
    expect(c?.natural).toBe("比起咖啡，我比較喜歡喝茶。");
    // The native's own sentence is free of the pattern; whether it kept the pattern's words is read here, not by the AI.
    expect(c?.naturalUsesPattern).toBe(false);
    expect(
      parseSpokenCheck({ ...good, natural: "比起咖啡，我更愛喝茶。", naturalWhy: "「愛」は強い好みを言います。" }, said, "ja")
        ?.naturalUsesPattern,
    ).toBe(true);
    expect(parseSpokenCheck(good, said, "ja")?.naturalUsesPattern).toBeNull();
    expect(keysInOrder("我更喜歡茶，比起咖啡", ["比起", "更"])).toBe(false);
    expect(parseSpokenCheck({ ...good, natural: "比起咖啡，我比較喜歡喝茶。", naturalWhy: "" }, said, "ja")?.natural)
      .toBeNull();
    expect(parseSpokenCheck({ ...good, answered: true }, said, "ja")?.answered).toBeNull();
  });
});
