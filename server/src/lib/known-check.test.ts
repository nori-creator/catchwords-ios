import { describe, expect, it } from "vitest";
import {
  breakWords,
  candidates,
  checkKnown,
  letters,
  tokensOf,
  unlearnedPatterns,
  usesPatternKeys,
} from "./known-check";

const set = (...w: string[]) => new Set(w);
const none = new Set<string>();

describe("known-check: reading a sentence", () => {
  it("drops marks and spaces, keeps the letters", () => {
    expect(letters("請問，你 是「陳月美」小姐嗎？")).toBe("請問你是陳月美小姐嗎");
    expect(letters("我有 30 塊。")).toBe("我有30塊");
  });

  it("uses the AI's cut when it spells the sentence, and cuts again when it does not", () => {
    const sets = { allowed: set("我們", "我", "是", "學生") };
    expect(tokensOf("我們是學生。", ["我們", "是", "學生"], sets)).toEqual({
      tokens: ["我們", "是", "學生"],
      resegmented: false,
    });
    // A word left out of the cut: the cut is not the sentence.
    expect(tokensOf("我們是學生。", ["我們", "學生"], sets)).toEqual({
      tokens: ["我們", "是", "學生"],
      resegmented: true,
    });
    // No cut given: cut here, and that is not a correction of the AI's.
    expect(tokensOf("我們是學生", null, sets).resegmented).toBe(false);
    // A "word" longer than any word is not a cut.
    expect(tokensOf("我們是學生", ["我們是學生是我們"], sets).resegmented).toBe(true);
  });

  it("cuts with the fewest unknown characters, then the fewest words, longer words first", () => {
    const has = (w: string) => ["我", "我們", "們", "是", "台灣", "人"].includes(w);
    expect(breakWords("我們是台灣人", has)).toEqual(["我們", "是", "台灣", "人"]);
    // What no word covers stays one character each.
    expect(breakWords("我們喝茶", has)).toEqual(["我們", "喝", "茶"]);
  });
});

describe("known-check: only what was learned", () => {
  it("passes a sentence made of the ledger's words", () => {
    const r = checkKnown("我喜歡喝茶。", ["我", "喜歡", "喝", "茶"], {
      allowed: set("我", "喜歡", "喝", "茶"),
      graded: none,
    });
    expect(r).toEqual({ ok: true, tokens: ["我", "喜歡", "喝", "茶"], unknown: [], assumed: [], resegmented: false });
  });

  it("names a word that is not in the ledger", () => {
    const r = checkKnown("我喝咖啡。", ["我", "喝", "咖啡"], { allowed: set("我", "喝"), graded: set("咖啡") });
    expect(r.ok).toBe(false);
    expect(r.unknown).toEqual(["咖啡"]);
    // A character no word covers is unknown too, with or without the dictionary.
    expect(checkKnown("我喝茶", null, { allowed: set("我", "喝"), graded: none }).unknown).toEqual(["茶"]);
  });

  it("does not let a fine cut hide an unlearned word", () => {
    const sets = { allowed: set("我", "馬", "上", "來", "開", "心"), graded: set("馬上", "開心") };
    expect(checkKnown("我馬上來。", ["我", "馬", "上", "來"], sets).unknown).toEqual(["馬上"]);
    expect(checkKnown("我很開心", null, { ...sets, allowed: set("我", "很", "開", "心") }).unknown).toEqual(["開心"]);
    // Once the word itself is learned, the same cut passes.
    expect(checkKnown("我馬上來。", ["我", "馬", "上", "來"], { ...sets, allowed: set("我", "馬", "上", "來", "馬上") }).ok).toBe(
      true,
    );
  });

  it("lets through a phrase of learned words that is no graded word of its own", () => {
    const allowed = set("我", "不", "是", "喝", "茶", "日本", "人");
    // 不｜是 joins to 不是, which no graded list teaches as a word.
    expect(checkKnown("我不是日本人", ["我", "不", "是", "日本", "人"], { allowed, graded: none }).ok).toBe(true);
    // The AI wrote 喝茶 as one piece: made of 喝 and 茶.
    expect(checkKnown("我喝茶", ["我", "喝茶"], { allowed, graded: none }).ok).toBe(true);
    // 日本人 is taught as a word of its own further on: not learned yet.
    expect(checkKnown("我不是日本人", ["我", "不", "是", "日本人"], { allowed, graded: set("日本人") }).unknown).toEqual([
      "日本人",
    ]);
    expect(checkKnown("我不是日本人", ["我", "不", "是", "日本", "人"], { allowed, graded: set("日本人") }).unknown).toEqual([
      "日本人",
    ]);
  });

  it("counts numbers by the numerals learned, and digits as no word", () => {
    const allowed = set("一共", "二", "十", "五", "塊");
    expect(checkKnown("一共二十五塊。", ["一共", "二十五", "塊"], { allowed, graded: none }).ok).toBe(true);
    expect(checkKnown("一共二十五塊。", ["一共", "二", "十", "五", "塊"], { allowed, graded: set("二十") }).ok).toBe(true);
    expect(checkKnown("一共三十塊。", ["一共", "三十", "塊"], { allowed, graded: none }).unknown).toEqual(["三十"]);
    expect(checkKnown("一共 30 塊。", ["一共", "30", "塊"], { allowed, graded: none }).ok).toBe(true);
    expect(checkKnown("我用 LINE。", ["我", "用", "LINE"], { allowed: set("我", "用"), graded: none }).unknown).toEqual(["LINE"]);
  });

  it("reads the first half of a two-character A-not-A as the learned word", () => {
    const allowed = set("你", "不", "喜歡", "臺灣");
    expect(checkKnown("你喜不喜歡臺灣？", ["你", "喜", "不", "喜歡", "臺灣"], { allowed, graded: none }).ok).toBe(true);
    // Not learned: 喜歡 itself is missing.
    expect(checkKnown("你喜不喜歡臺灣？", ["你", "喜", "不", "喜歡", "臺灣"], { allowed: set("你", "不", "臺灣"), graded: none }).ok).toBe(
      false,
    );
  });

  it("lets an easy word through for a learner whose ledger starts mid-way, and says which", () => {
    const r = checkKnown("我喜歡補助。", null, {
      allowed: set("我", "補助"),
      graded: set("喜歡"),
      assumed: set("喜歡"),
    });
    expect(r.ok).toBe(true);
    expect(r.assumed).toEqual(["喜歡"]);
    expect(r.unknown).toEqual([]);
  });

  it("tells the caller what to look up in the dictionary", () => {
    const got = candidates("我馬上來喝咖啡", ["我", "馬", "上", "來", "喝", "咖啡"], { allowed: set("我", "馬", "上", "來", "喝") });
    expect(got).toContain("咖啡");
    expect(got).toContain("馬上");
    expect(got).toContain("我馬");
    expect(got).not.toContain("我");
    // Nothing longer than a word, nothing across a non-Han piece.
    expect(got.every((w) => [...w].length <= 6)).toBe(true);
    expect(candidates("我有30塊", ["我", "有", "30", "塊"], { allowed: set("我", "有", "塊") })).toEqual(["我有"]);
  });
});

describe("known-check: patterns", () => {
  it("finds a pattern's fixed words in order", () => {
    expect(usesPatternKeys("雖然很貴，但是很好喝。", ["雖然", "但是"])).toBe(true);
    expect(usesPatternKeys("但是很好喝，雖然很貴。", ["雖然", "但是"])).toBe(false);
    expect(usesPatternKeys("你要不要喝茶？", ["不"])).toBe(true);
  });

  it("names an unlearned pattern only when its words can tell", () => {
    const later = [
      { id: "although", keys: ["雖然", "但是"] },
      { id: "ba", keys: ["把"] },
      { id: "because", keys: ["因為"] },
      { id: "redup", keys: [] },
    ];
    expect(unlearnedPatterns("雖然很貴，但是我喜歡。", later)).toEqual(["although"]);
    // One character alone is a word for the ledger, not a pattern the code can tell.
    expect(unlearnedPatterns("我把茶喝了。", later)).toEqual([]);
    expect(unlearnedPatterns("因為很貴，我不喝。", later)).toEqual(["because"]);
  });
});
