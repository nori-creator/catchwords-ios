import { describe, expect, it } from "vitest";
import { betterKept, grammarCandidates, grammarRowKey, keepLearned, ledgerAt, ledgerWordsForPrompt, partsOfLevel, type LedgerRow } from "./course";
import { grammarPointPrompt, grammarSegs, parseGrammarPoint, type GrammarPoint } from "./grammar-points";

const row = (headword: string, level: number | null, part: number | null, lesson: number | null, status: "known" | "unknown" = "known"): LedgerRow => ({
  headword,
  status,
  level,
  part,
  lesson,
});

// A made-up course (not a textbook's list): lesson 1 then lesson 2 of volume 1-1, and one word of 1-2.
const ROWS: LedgerRow[] = [
  ...["我", "你", "他", "是", "不", "要", "喝", "茶", "咖啡", "好", "嗎", "人", "臺灣", "喜歡", "這"].map((w) => row(w, 1, 1, 1)),
  ...["家", "有", "幾", "個", "照片", "看", "一", "二", "三"].map((w) => row(w, 1, 1, 2)),
  row("吃", 1, 2, 1),
];

describe("course: levels and parts", () => {
  it("has three volumes for levels 1–4 and two for 5–6", () => {
    expect([1, 2, 3, 4, 5, 6].map(partsOfLevel)).toEqual([3, 3, 3, 3, 2, 2]);
  });
});

describe("course: the ledger", () => {
  it("holds the words up to the lesson, and knows the later ones", () => {
    const l1 = ledgerAt(ROWS, { level: 1, part: 1, lesson: 1 });
    expect(l1.allowed.has("喝")).toBe(true);
    expect(l1.allowed.has("家")).toBe(false);
    expect(l1.later.has("家")).toBe(true);
    expect(l1.later.has("吃")).toBe(true);
    expect(l1.lesson).toContain("咖啡");
    const l2 = ledgerAt(ROWS, { level: 1, part: 1, lesson: 2 });
    expect(l2.allowed.has("喝")).toBe(true);
    expect(l2.allowed.has("家")).toBe(true);
    expect(l2.lesson).toEqual(["家", "有", "幾", "個", "照片", "看", "一", "二", "三"]);
    expect(ledgerAt(ROWS, { level: 1, part: 2, lesson: 1 }).allowed.has("吃")).toBe(true);
  });

  it("leaves out a word the learner said they do not know, and counts it as unknown", () => {
    const l = ledgerAt([...ROWS, row("咖啡", null, null, null, "unknown")], { level: 1, part: 1, lesson: 2 });
    expect(l.allowed.has("咖啡")).toBe(false);
    expect(l.later.has("咖啡")).toBe(true);
  });

  it("writes this lesson's words first into the prompt", () => {
    const words = ledgerWordsForPrompt(ROWS, { level: 1, part: 1, lesson: 2 });
    expect(words.slice(0, 3)).toEqual(["家", "有", "幾"]);
    expect(words).toContain("喝");
    expect(words).not.toContain("吃");
  });
});

/** A grammar point as the AI might answer for lesson 2 (made-up sentences), with one sentence using an unlearned word. */
function reply(extraItem = "你吃不吃？"): Record<string, unknown> {
  return {
    pattern: "A不A",
    pinyin: "A bù A",
    level: 1,
    register: "spoken",
    formula: [
      { text: "A", kind: "slot" },
      { text: "不", kind: "key" },
      { text: "A", kind: "slot" },
    ],
    gist: "**はい・いいえ**で答える質問を作る型。",
    diagram: null,
    diagramNote: "",
    forms: [{ label: "質問", parts: [{ text: "不", kind: "key" }], example: "你要不要喝茶？" }],
    examples: [
      { zh: "你要不要喝茶？", marks: ["不"], meaning: "お茶を飲みますか。" },
      { zh: "他是不是臺灣人？", marks: ["不"], meaning: "彼は台湾人ですか。" },
      { zh: "你吃不吃？", marks: ["不"], meaning: "食べますか。" },
      { zh: "你有沒有照片？", marks: [], meaning: "写真はありますか。" },
    ],
    points: ["動詞を**肯定と否定**で並べます。"],
    contrasts: [
      { pattern: "A不A", main: true, note: "ふつうの質問", example: "你喝不喝茶？" },
      { pattern: "嗎", main: false, note: "文の最後に付ける", example: "你喝茶嗎？" },
      { pattern: "還是", main: false, note: "どちらかを聞く", example: "你喝茶還是咖啡？" },
    ],
    mistakes: [{ wrong: "你要不要喝茶嗎？", right: "你要不要喝茶？", why: "嗎 は付けません。" }],
    drill: {
      items: [
        { zh: "你喝不喝咖啡？", cue: "咖啡" },
        { zh: "這是不是茶？", cue: "茶" },
        { zh: "你看不看照片？", cue: "照片 · 看" },
        { zh: "他要不要喝茶？", cue: "他 · 茶" },
        { zh: "你喜不喜歡臺灣？", cue: "臺灣" },
        { zh: extraItem, cue: "吃" },
      ],
      rephrase: [{ from: "你喝茶嗎？", to: "你喝不喝茶？" }],
      questions: [{ ask: "你喝不喝茶？", answer: "我不喝茶。" }],
    },
    segs: [
      "你 要 不 要 喝 茶",
      "他 是 不 是 臺灣 人",
      "你 吃 不 吃",
      "你 有 沒有 照片",
      "你 喝 不 喝 茶",
      "你 喝 茶 嗎",
      "你 喝 茶 還是 咖啡",
      "你 要 不 要 喝 茶 嗎",
      "你 喝 不 喝 咖啡",
      "這 是 不 是 茶",
      "你 看 不 看 照片",
      "他 要 不 要 喝 茶",
      "你 喜 不 喜歡 臺灣",
      "我 不 喝 茶",
    ],
  };
}

describe("course: a grammar page made only of learned words", () => {
  const at = { level: 1, part: 1, lesson: 2 };
  const ledger = ledgerAt(ROWS, at);
  const sets = { allowed: ledger.allowed, graded: new Set([...ledger.later, "沒有", "還是"]) };

  it("keeps the sentences of learned words and drops the others", () => {
    const raw = reply();
    const point = parseGrammarPoint(raw, "A不A", { spare: true })!;
    // 你有沒有照片 says no 不: the parser drops it before the check.
    expect(point.examples).toHaveLength(3);
    const kept = keepLearned(point, grammarSegs(raw), sets);
    expect(kept.point).not.toBeNull();
    expect(kept.point!.examples.map((e) => e.zh)).toEqual(["你要不要喝茶？", "他是不是臺灣人？"]);
    expect(kept.point!.drill.items.map((i) => i.zh)).not.toContain("你吃不吃？");
    expect(kept.point!.drill.items).toHaveLength(5);
    // A pattern not learned yet is not compared with.
    expect(kept.point!.contrasts.map((c) => c.pattern)).toEqual(["A不A", "嗎"]);
    expect(kept.unknown).toContain("吃");
    expect(kept.unknown).toContain("還是");
    expect(kept.dropped).toBeGreaterThan(0);
  });

  it("gives up when too few drill sentences are left, and picks the better of two tries", () => {
    const raw = reply();
    const thin = structuredClone(raw) as { drill: { items: unknown[] } };
    thin.drill.items = thin.drill.items.slice(4);
    const point = parseGrammarPoint(thin, "A不A", { spare: true });
    // Two drill sentences only: not a page.
    expect(point).toBeNull();
    const ok = keepLearned(parseGrammarPoint(raw, "A不A", { spare: true })!, grammarSegs(raw), sets);
    const none = { point: null, dropped: 9, checked: 9, unknown: [], assumed: [] };
    expect(betterKept(none, ok)).toBe(ok);
    expect(betterKept(ok, none)).toBe(ok);
  });

  it("asks the dictionary about the words not in the ledger, once each", () => {
    const raw = reply();
    const point = parseGrammarPoint(raw, "A不A", { spare: true }) as GrammarPoint;
    const c = grammarCandidates(point, grammarSegs(raw), sets);
    expect(c).toContain("吃");
    expect(c).toContain("還是");
    expect(new Set(c).size).toBe(c.length);
  });

  it("asks the AI for spare sentences, their words, and nothing outside the ledger", () => {
    const text = grammarPointPrompt({
      pattern: "A不A",
      nl: "日本語",
      targetName: "台湾華語",
      knownWords: ledgerWordsForPrompt(ROWS, at),
      lessonWords: ledger.lesson,
      onlyKnown: true,
      about: "動詞を肯定と否定で並べて質問する。",
    });
    expect(text).toContain("習った語だけ");
    expect(text).toContain("一覧に無い語は、どんなにやさしい語でも使わない");
    expect(text).toContain("この課で新しく習った語（合う所で使う）: 家、有、幾");
    expect(text).toContain("例文5つ");
    expect(text).toContain("segs");
    expect(text).toContain("教科書では次の使い方で出てくる");
    expect(text).not.toContain("吃");
  });
});

describe("course: where a written grammar page goes", () => {
  it("into the row the app asked for, so the waiting row becomes ready and no second row appears", () => {
    expect(grammarRowKey("L1-1", "v-bu-v")).toBe("L1-1");
    expect(grammarRowKey("  L5-3 ", "hui-v")).toBe("L5-3");
  });
  it("into the page's own row when the app named none", () => {
    expect(grammarRowKey(undefined, "v-bu-v")).toBe("v-bu-v");
    expect(grammarRowKey("", "v-bu-v")).toBe("v-bu-v");
    expect(grammarRowKey(null, "v-bu-v")).toBe("v-bu-v");
  });
});
