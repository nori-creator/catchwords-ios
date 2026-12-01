import { describe, expect, it } from "vitest";
import { bookDeepSectionPrompt, buildBookDeepPrompt, parseBookDeep, tidyContrasts, tidyOrigin } from "./book-deep";
import { normalizeExtras } from "./extras";

const base = { headword: "非", nl: "日本語", targetName: "台湾華語(繁体字)" };

describe("単語帳の語の詳しい解説（book-deep）", () => {
  it("指示に4つの観点が入る（ニュアンス・場面・違い・由来）", () => {
    const p = buildBookDeepPrompt({ ...base, langRule: "", styleRule: "" });
    expect(p).toContain("意味（訳）だけでは伝わらない細かいニュアンス");
    expect(p).toContain("訳・意味の言い換えを書かない");
    expect(p).toContain("usage_scenes");
    expect(p).toContain("一般化して書く");
    expect(p).toContain("最初に「非」自身の1行");
    expect(p).toContain("「ほぼ同じ」");
    expect(p).toContain("もとの意味");
    expect(p).toContain("** で囲む");
    expect(p).toContain("作り話の語源を書かない");
  });

  it("ニュアンスの作り直しは書き言葉か話し言葉かも受ける（崩れた値は捨てる）", () => {
    const c = bookDeepSectionPrompt("core_nuance", base);
    expect(c.rule).toContain("register");
    const ok = c.schema.safeParse({ core_nuance: { core: "硬い否定" }, register: "written" });
    expect(ok.success && (ok.data as { register?: string }).register).toBe("written");
    const bad = c.schema.safeParse({ core_nuance: { core: "硬い否定" }, register: "formal" });
    expect(bad.success && (bad.data as { register?: string }).register).toBeUndefined();
  });

  it("使う場面: 空と同じ行を落とし、3つまで", () => {
    const out = parseBookDeep({ usage_scenes: ["意見に反対する時", " ", "意見に反対する時", "a", "b", "c"] }, "非");
    expect(out.usage_scenes).toEqual(["意見に反対する時", "a", "b"]);
    const s = bookDeepSectionPrompt("usage_scenes", base);
    expect(s.schema.safeParse({ usage_scenes: [] }).success).toBe(false);
  });

  it("返事を読む: 見出し語の行は最初に1つ、note の無い行・同じ語は落とす", () => {
    const out = parseBookDeep(
      {
        core_nuance: { core: " 「〜ではない」。文語的。 ", scenes: ["掲示で", " ", "規約で"] },
        word_contrasts: [
          { word: "非", note: "硬い言い方", self: true },
          { word: "不是", pinyin: "bú shì", note: "口語" },
          { word: "不是", note: "二度目" },
          { word: "沒有", note: "" },
          { word: "abc", note: "英字" },
        ],
        char_origin: { chars: [{ char: "非", meaning: "背く", story: "二つの羽が背き合う形" }, { char: "X", meaning: "?" }], why: "背き合う → 否定" },
      },
      "非",
    );
    // 11-30 の版の場面（core_nuance.scenes）は受けない — 場面は別の項目（usage_scenes）。
    expect(out.core_nuance).toEqual({ core: "「〜ではない」。文語的。", scenes: [] });
    expect(out.word_contrasts.map((c) => c.word)).toEqual(["非", "不是"]);
    expect(out.word_contrasts[0]?.self).toBe(true);
    expect(out.char_origin?.chars.map((c) => c.char)).toEqual(["非"]);
  });

  it("似た語が無ければ見出し語だけの比べは出さない", () => {
    expect(tidyContrasts([{ word: "非", pinyin: "", zhuyin: "", gloss: "", note: "硬い", self: true }], "非")).toEqual([]);
  });

  it("由来の字は見出し語の順に並べる", () => {
    const o = tidyOrigin(
      { chars: [{ char: "減", meaning: "へる", story: "" }, { char: "刪", meaning: "けずる", story: "" }], why: "削って減らす" },
      "刪減",
    );
    expect(o?.chars.map((c) => c.char)).toEqual(["刪", "減"]);
  });

  it("崩れた返事は空（ほかの欄は残す）", () => {
    const out = parseBookDeep({ core_nuance: "文字列", word_contrasts: "x", char_origin: { why: "なぜ" } }, "刪減");
    expect(out.core_nuance).toBeNull();
    expect(out.word_contrasts).toEqual([]);
    expect(out.char_origin).toEqual({ chars: [], why: "なぜ" });
  });

  it("作り直しの形: 空の答えは受けない", () => {
    const s = bookDeepSectionPrompt("word_contrast", base);
    expect(s.schema.safeParse({ word_contrasts: [] }).success).toBe(false);
    const c = bookDeepSectionPrompt("core_nuance", base);
    expect(c.schema.safeParse({ core_nuance: { core: "", scenes: [] } }).success).toBe(false);
  });

  it("保存の形（extras）が新しい欄と型の公式を落とさない", () => {
    const ex = normalizeExtras({
      core_nuance: { core: "核", scenes: ["場面"] },
      word_contrasts: [{ word: "不是", pinyin: "bú shì", zhuyin: "ㄅㄨˊ ㄕˋ", gloss: "〜ではない", note: "口語" }],
      char_origin: { chars: [{ char: "非", meaning: "背く", story: "" }], why: "" },
      usage_chunks: [{ parts: [{ text: "非", pos: "Vs" }, { text: "會員", pos: "N" }], ja: "非会員", formula: [{ text: "非" }, { text: "名詞", slot: true }] }],
    });
    expect(ex?.core_nuance?.core).toBe("核");
    expect(ex?.word_contrasts[0].zhuyin).toBe("ㄅㄨˊ ㄕˋ");
    expect(ex?.char_origin?.chars[0].char).toBe("非");
    expect(ex?.usage_chunks[0].formula).toEqual([{ text: "非" }, { text: "名詞", slot: true }]);
  });
});
