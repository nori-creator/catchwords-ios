import { describe, expect, it } from "vitest";
import type { UsageChunk, WordContrast } from "./extras";
import { LEVEL_EXTRAS_KEYS, splitLevelExtras } from "./level-content";
import {
  STUDY_BLANK,
  STUDY_PACK_KEY,
  StudyPackSchema,
  buildStudyPackPrompt,
  cachedStudyPack,
  formulaFixedWords,
  hasFormulaWords,
  normalizeBlank,
  parseStudyPack,
  studyChunks,
  studyContrastWords,
  type StudyPackContext,
} from "./study-pack";

/** カードの型（`usage_chunks` の1つ）。slot の部品は [ ] に入っている語。 */
function chunk(
  parts: Array<string | [string, "slot"]>,
  formula?: Array<string | [string, "slot"]>,
  ja = "",
): UsageChunk {
  const part = (p: string | [string, "slot"]) =>
    typeof p === "string" ? { text: p, pos: "" } : { text: p[0], pos: "", slot: true };
  return {
    parts: parts.map(part),
    ja,
    ...(formula
      ? { formula: formula.map((f) => (typeof f === "string" ? { text: f } : { text: f[0], slot: true })) }
      : {}),
  };
}

const CARD_CHUNKS: UsageChunk[] = [
  chunk(["政府", "補助"], undefined, "政府の補助"), // 公式が無い — 使わない
  chunk(["申請", "補助"], ["申請", ["名詞", "slot"], "補助"], "補助金を申請する"),
  chunk(["補助", ["學費", "slot"]], ["補助", ["名詞", "slot"]], "学費を補助する"),
  chunk(["補助", ["房租", "slot"]], ["補助", ["名詞", "slot"]], "家賃を補助する"), // 3つ目 — 使わない
];

const CONTRASTS: WordContrast[] = [
  { word: "補助", pinyin: "", zhuyin: "", gloss: "補助", note: "いちばん広い", self: true },
  { word: "補貼", pinyin: "", zhuyin: "", gloss: "補填", note: "足りない分を埋める" },
  { word: "津貼", pinyin: "", zhuyin: "", gloss: "手当", note: "給料とは別の手当" },
];

const chunks = studyChunks(CARD_CHUNKS);
const ctx: StudyPackContext = {
  headword: "補助",
  chunks,
  contrastWords: ["補貼", "津貼"],
  readerLang: "ja",
};

const opt = (text: string, why = "意味が違う") => ({ text, why });

/** 決まりを全部守った返事。 */
function goodReply() {
  return {
    drill: [
      {
        chunk: "申請補助",
        examples: [
          { zh: "我想申請租屋補助。", ja: "家賃補助を申請したい。" },
          { zh: "她申請了學費補助。", ja: "彼女は学費の補助を申請した。" },
          { zh: "你可以申請政府補助。", ja: "政府の補助を申請できます。" },
        ],
        swaps: [
          { cue: "租屋", cue_ja: "家賃", zh: "申請租屋補助" },
          { cue: "學費", cue_ja: "学費", zh: "申請學費補助" },
          { cue: "育兒", cue_ja: "子育て", zh: "申請育兒補助" },
        ],
      },
      {
        chunk: "補助學費",
        examples: [
          { zh: "公司補助交通費。", ja: "会社が交通費を補助する。" },
          { zh: "學校補助午餐費。", ja: "学校が昼食代を補助する。" },
          { zh: "政府會補助一半學費。", ja: "政府が学費の半分を補助する。" },
        ],
        swaps: [
          { cue: "交通費", cue_ja: "交通費", zh: "補助交通費" },
          { cue: "醫藥費", cue_ja: "医療費", zh: "補助醫藥費" },
          { cue: "午餐費", cue_ja: "昼食代", zh: "補助午餐費" },
        ],
      },
    ],
    choices: [
      {
        chunk: "申請補助",
        ja: "補助金を申請する",
        far: [opt("領取薪水"), opt("參加比賽"), opt("申請簽證")],
        near: [opt("申請補貼"), opt("申請津貼"), opt("要求補助")],
        one: [opt("申請輔助"), opt("補助申請"), opt("申請補充")],
      },
      {
        chunk: "補助學費",
        ja: "学費を補助する",
        far: [opt("繳交學費"), opt("借錢買書"), opt("增加房租")],
        near: [opt("補貼學費"), opt("協助學費"), opt("補助學生")],
        one: [opt("輔助學費"), opt("學費補助"), opt("補充學費")],
      },
    ],
    contrast: {
      conclusion: [
        { when: "足りない分・差額を埋める時", word: "補貼" },
        { when: "政府や団体がお金を出して支える時", word: "補助" },
        { when: "給料とは別に出る手当", word: "津貼" },
      ],
      quiz: [
        { zh: "政府每個月＿＿低收入家庭。", answer: "補貼", options: ["補貼", "補助"], ja: "政府は毎月低所得世帯を補填する。", why: "足りない分を埋める" },
        { zh: "我申請了學費＿＿。", answer: "補助", options: ["補助", "津貼"], ja: "学費の補助を申請した。", why: "支援の制度" },
        { zh: "公司每個月給員工交通＿＿。", answer: "津貼", options: ["津貼", "補助", "補貼"], ja: "会社は毎月社員に交通手当を出す。", why: "給料とは別の手当" },
      ],
    },
    questions: [
      { chunk: "申請補助", q: "你申請過什麼補助嗎？", q_ja: "何か補助を申請したことがありますか？", model: "我申請過租屋補助。", model_ja: "家賃補助を申請したことがあります。" },
      { chunk: "補助學費", q: "你的公司補助什麼？", q_ja: "あなたの会社は何を補助しますか？", model: "我的公司補助交通費。", model_ja: "私の会社は交通費を補助します。" },
    ],
  };
}

describe("材料にする型と似た語", () => {
  it("公式のある型だけを、カードの順に2つまで（[ ] に入っている語と決まった語も）", () => {
    expect(chunks.map((c) => c.text)).toEqual(["申請補助", "補助學費"]);
    expect(chunks[0]).toMatchObject({ fixed: ["申請", "補助"], fillers: [], ja: "補助金を申請する" });
    expect(chunks[1]).toMatchObject({ fixed: ["補助"], fillers: ["學費"] });
    // [ ] の無い公式・決まった語の無い公式は使わない。
    expect(studyChunks([chunk(["刪減"], ["刪減"]), chunk(["學費"], [["名詞", "slot"]])])).toEqual([]);
  });

  it("決まった語は句読点で分け、文に同じ順に入っているかを見る", () => {
    const fixed = formulaFixedWords([{ text: "除非" }, { text: "条件", slot: true }, { text: "，否則" }, { text: "結果", slot: true }]);
    expect(fixed).toEqual(["除非", "否則"]);
    expect(hasFormulaWords("除非下雨，否則我們會去。", fixed)).toBe(true);
    expect(hasFormulaWords("否則我們會去，除非下雨。", fixed)).toBe(false);
    expect(hasFormulaWords("她申請了學費補助。", ["申請", "補助"])).toBe(true);
    expect(hasFormulaWords("任何句子", [])).toBe(false);
  });

  it("似た語: 見出し語の行を除き、読む人の言語でない説明は渡さない", () => {
    const list = studyContrastWords(
      [...CONTRASTS, { word: "協助", pinyin: "", zhuyin: "", gloss: "協力", note: "指一起幫忙完成某件事情的時候使用。" }],
      "補助",
      "ja",
    );
    expect(list.map((c) => c.word)).toEqual(["補貼", "津貼", "協助"]);
    expect(list[2].note).toBe("");
    expect(list[0].note).toBe("足りない分を埋める");
  });
});

describe("指示文", () => {
  const base = {
    headword: "補助",
    meaning: "補助（金）",
    nl: "日本語",
    targetName: "台湾華語(繁体字)",
    langRule: "",
    styleRule: "",
    levelRule: "例文のレベル（目安）: …",
    chunks,
  };

  it("型と公式・数・決まりが入る", () => {
    const p = buildStudyPackPrompt({ ...base, contrasts: studyContrastWords(CONTRASTS, "補助", "ja") });
    expect(p).toContain("「申請補助」 公式: 申請 ＋ [名詞] ＋ 補助");
    expect(p).toContain("今の型の [ ] の語: 學費");
    expect(p).toContain("ちょうど3つ");
    expect(p).toContain("台湾の人が実際にそう言う台湾華語");
    expect(p).toContain("教科書・辞書の例文を写さない");
    expect(p).toContain("どの選択肢も ja には合わない");
    expect(p).toContain("1字だけ違う・語順が違う");
    expect(p).toContain("答えが全部「補助」にならないように");
    expect(p).toContain(`空欄「${STUDY_BLANK}」を**1つだけ**`);
    expect(p).toContain("- 補貼（補填）: 足りない分を埋める");
    expect(p).toContain('"contrast":{');
    expect(p).toContain("自分のこと");
  });

  it("似た語が無ければ区別を書かせない", () => {
    const p = buildStudyPackPrompt({ ...base, contrasts: [] });
    expect(p).toContain("contrast: 書かない");
    expect(p).not.toContain('"contrast":{');
    expect(p).not.toContain("## 区別する似た語");
  });
});

describe("返事を読む（parseStudyPack）", () => {
  it("決まりを守った返事はそのまま残り、置く形（StudyPackSchema）に合う", () => {
    const pack = parseStudyPack(goodReply(), ctx);
    expect(pack).not.toBeNull();
    expect(pack!.v).toBe(1);
    expect(pack!.drill.map((d) => d.chunk)).toEqual(["申請補助", "補助學費"]);
    expect(pack!.drill[0].formula).toEqual([{ text: "申請" }, { text: "名詞", slot: true }, { text: "補助" }]);
    expect(pack!.drill.every((d) => d.examples.length === 3 && d.swaps.length === 3)).toBe(true);
    expect(pack!.choices.map((c) => [c.far.length, c.near.length, c.one.length])).toEqual([
      [3, 3, 3],
      [3, 3, 3],
    ]);
    expect(pack!.contrast?.conclusion.map((l) => l.word)).toEqual(["補貼", "補助", "津貼"]);
    expect(pack!.contrast?.quiz).toHaveLength(3);
    expect(pack!.questions).toHaveLength(2);
    expect(StudyPackSchema.safeParse(pack).success).toBe(true);
  });

  it("ドリルが1つも残らなければ null（崩れた返事・空も）", () => {
    expect(parseStudyPack(null, ctx)).toBeNull();
    expect(parseStudyPack("nope", ctx)).toBeNull();
    expect(parseStudyPack({ drill: [{ chunk: "不在的型", examples: [], swaps: [] }] }, ctx)).toBeNull();
  });

  it("ドリル: カードに無い型・同じ型の2つ目は落とし、カードの順に並べる", () => {
    const r = goodReply();
    r.drill.reverse();
    r.drill.push({ ...r.drill[0], chunk: "申請簽證" });
    r.drill.push({ ...r.drill[1] });
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.drill.map((d) => d.chunk)).toEqual(["申請補助", "補助學費"]);
  });

  it("お手本の文: 型の語が同じ順に無い・長すぎる・同じ文は落とし、2つ未満ならその型を落とす", () => {
    const r = goodReply();
    r.drill[0].examples = [
      { zh: "我想申請租屋補助。", ja: "家賃補助を申請したい。" },
      { zh: "補助可以申請嗎？", ja: "順が逆" },
      { zh: "我想申請租屋補助！", ja: "同じ文" },
      { zh: "我們全家人上個月一起去區公所申請了很多種不同的補助。", ja: "長すぎる" },
    ];
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.drill.map((d) => d.chunk)).toEqual(["補助學費"]);
    // ドリルに残らなかった型の問題・質問も落ちる。
    expect(pack.choices.map((c) => c.chunk)).toEqual(["補助學費"]);
    expect(pack.questions.map((q) => q.chunk)).toEqual(["補助學費"]);
  });

  it("入れ替える語: 型に cue が無い・今の [ ] の語と同じ・決まった語が無いものは落とす", () => {
    const r = goodReply();
    r.drill[1].swaps = [
      { cue: "交通費", cue_ja: "交通費", zh: "補助交通費" },
      { cue: "學費", cue_ja: "学費", zh: "補助學費" }, // 今の [ ] の語
      { cue: "房租", cue_ja: "家賃", zh: "補助醫藥費" }, // cue が無い
      { cue: "書費", cue_ja: "本代", zh: "支付書費" }, // 決まった語が無い
      { cue: "午餐費", cue_ja: "昼食代", zh: "補助午餐費" },
    ];
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.drill[1].swaps.map((s) => s.cue)).toEqual(["交通費", "午餐費"]);
  });

  it("選ぶ問題: 答えと同じ・難しさをまたいで同じ・空の選択肢は落とし、3つ残らない難しさは空", () => {
    const r = goodReply();
    r.choices[0].far = [opt("申請補助"), opt("領取薪水"), opt("參加比賽"), opt("申請簽證")]; // 答えと同じ物は落ちて3つ
    r.choices[0].near = [opt("申請補貼"), opt("領取薪水"), opt(""), opt("要求補助")]; // 2つしか残らない
    r.choices[0].one = [opt("申請輔助"), opt("補助申請"), opt("申請補充")];
    const pack = parseStudyPack(r, ctx)!;
    const c = pack.choices[0];
    expect(c.far.map((o) => o.text)).toEqual(["領取薪水", "參加比賽", "申請簽證"]);
    expect(c.near).toEqual([]);
    expect(c.one).toHaveLength(3);
  });

  it("選ぶ問題: ドリルに無い型・訳の無い問題・どの難しさも残らない問題は落とす", () => {
    const r = goodReply();
    r.choices.push({ ...r.choices[0], chunk: "申請簽證" });
    r.choices[1].ja = "";
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.choices.map((c) => c.chunk)).toEqual(["申請補助"]);
    const r2 = goodReply();
    r2.choices[0].far = [opt("申請補助")];
    r2.choices[0].near = [];
    r2.choices[0].one = [opt("申請補助"), opt("申請補助")];
    expect(parseStudyPack(r2, ctx)!.choices.map((c) => c.chunk)).toEqual(["補助學費"]);
  });

  it("区別の小テスト: 答えが選択肢に無い・選択肢が似た語の外・空欄が2つ・空欄の外に選択肢・見出し語の無い選択肢は落とす", () => {
    const r = goodReply();
    r.contrast.quiz = [
      { zh: "政府每個月__低收入家庭。", answer: "補貼", options: ["補貼", "補助"], ja: "a", why: "b" }, // 空欄の書き方はそろえる
      { zh: "我申請了學費＿＿。", answer: "補助", options: ["津貼", "補貼"], ja: "a", why: "b" }, // 答えが無い・見出し語が無い
      { zh: "我申請了學費＿＿。", answer: "補助", options: ["補助", "協助"], ja: "a", why: "b" }, // 似た語の外
      { zh: "公司＿＿員工＿＿。", answer: "津貼", options: ["津貼", "補助"], ja: "a", why: "b" }, // 空欄が2つ
      { zh: "補助和＿＿不一樣。", answer: "津貼", options: ["津貼", "補助"], ja: "a", why: "b" }, // 答えが見える
      { zh: "公司每個月給員工交通＿＿。", answer: "津貼", options: ["津貼", "補助", "補助"], ja: "a", why: "b" },
    ];
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.contrast?.quiz.map((q) => q.zh)).toEqual([`政府每個月${STUDY_BLANK}低收入家庭。`, "公司每個月給員工交通＿＿。"]);
    expect(pack.contrast?.quiz[1].options).toEqual(["津貼", "補助"]);
  });

  it("区別の小テスト: 答えが全部見出し語なら使わない（結論は残す）", () => {
    const r = goodReply();
    r.contrast.quiz = [
      { zh: "我申請了學費＿＿。", answer: "補助", options: ["補助", "津貼"], ja: "a", why: "b" },
      { zh: "政府提供育兒＿＿。", answer: "補助", options: ["補助", "補貼"], ja: "a", why: "b" },
    ];
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.contrast?.quiz).toEqual([]);
    expect(pack.contrast?.conclusion).toHaveLength(3);
  });

  it("区別の結論: 似た語の外の語・同じ語の2行目は落とし、2行未満なら空。結論も小テストも無ければ区別ごと無い", () => {
    const r = goodReply();
    r.contrast.conclusion = [
      { when: "支える時", word: "補助" },
      { when: "もう一度", word: "補助" },
      { when: "協力する時", word: "協助" },
    ];
    r.contrast.quiz = [];
    expect(parseStudyPack(r, ctx)!.contrast).toBeUndefined();
  });

  it("カードに似た語が無ければ、AI が書いた区別も使わない", () => {
    const pack = parseStudyPack(goodReply(), { ...ctx, contrastWords: [] })!;
    expect(pack.contrast).toBeUndefined();
    expect("contrast" in pack).toBe(false);
  });

  it("質問: ドリルに無い型・お手本に型の語が無いものは落とし、2つまで", () => {
    const r = goodReply();
    r.questions = [
      { chunk: "申請簽證", q: "你辦過簽證嗎？", q_ja: "", model: "我辦過。", model_ja: "" },
      { chunk: "申請補助", q: "你申請過什麼補助嗎？", q_ja: "", model: "我沒有。", model_ja: "" },
      ...goodReply().questions,
      { chunk: "申請補助", q: "你想申請什麼補助？", q_ja: "", model: "我想申請育兒補助。", model_ja: "" },
    ];
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.questions.map((q) => q.model)).toEqual(["我申請過租屋補助。", "我的公司補助交通費。"]);
  });

  it("訳・説明が読む人の言語でなければ空にする（文は残す）。かなの入った中国語の文は落とす", () => {
    const r = goodReply();
    r.drill[0].examples[0].ja = "我想申請租屋補助。"; // 訳していない写し
    r.drill[0].examples[1].zh = "彼女は學費補助を申請した。";
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.drill[0].examples[0]).toEqual({ zh: "我想申請租屋補助。", ja: "" });
    expect(pack.drill[0].examples.map((e) => e.zh)).not.toContain("彼女は學費補助を申請した。");
    const en = parseStudyPack(goodReply(), { ...ctx, readerLang: "en" })!;
    // 日本語で書かれた訳は英語の読み手には出さない。
    expect(en.drill[0].examples.every((e) => e.ja === "")).toBe(true);
    // 問題文になる訳が使えない選ぶ問題は落ちる。
    expect(en.choices).toEqual([]);
  });

  it("印（**）と改行を外し、空欄の書き方をそろえる", () => {
    const r = goodReply();
    r.drill[0].examples[0] = { zh: "我想**申請**租屋補助。", ja: "家賃補助を\n申請したい。" };
    const pack = parseStudyPack(r, ctx)!;
    expect(pack.drill[0].examples[0]).toEqual({ zh: "我想申請租屋補助。", ja: "家賃補助を 申請したい。" });
    expect(normalizeBlank("我申請了學費（ ）。")).toBe("我申請了學費＿＿。");
    expect(normalizeBlank("我申請了學費＿＿＿。")).toBe("我申請了學費＿＿。");
  });
});

describe("置いてある材料（cachedStudyPack）と置き場", () => {
  const pack = parseStudyPack(goodReply(), ctx)!;

  it("今の版の形で、型が今のカードにまだあれば使う", () => {
    expect(cachedStudyPack(JSON.parse(JSON.stringify(pack)), chunks)).toEqual(pack);
  });

  it("↻ で型が替わった・版が違う・形が崩れた物は使わない（作り直す）", () => {
    const now = studyChunks([chunk(["撐", ["傘", "slot"]], ["撐", ["名詞", "slot"]]), ...CARD_CHUNKS.slice(1)]);
    expect(now.map((c) => c.text)).toEqual(["撐傘", "申請補助"]);
    expect(cachedStudyPack(pack, now)).toBeNull();
    expect(cachedStudyPack({ ...pack, v: 2 }, chunks)).toBeNull();
    expect(cachedStudyPack({ ...pack, drill: [] }, chunks)).toBeNull();
    expect(cachedStudyPack(null, chunks)).toBeNull();
    expect(cachedStudyPack("x", chunks)).toBeNull();
  });

  it("帯の行（例文・チャンクと同じ置き場）に書ける鍵", () => {
    expect(STUDY_PACK_KEY).toBe("study_pack");
    expect(LEVEL_EXTRAS_KEYS).toContain(STUDY_PACK_KEY);
    expect(Object.keys(splitLevelExtras({ [STUDY_PACK_KEY]: pack, taiwan_note: "n" }).level)).toEqual([STUDY_PACK_KEY]);
  });
});
