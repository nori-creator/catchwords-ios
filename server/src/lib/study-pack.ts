import { z } from "zod";
import type { UsageChunk, WordContrast } from "./extras";
import { wordsInOrder } from "./grammar-points";
import { STUDY_PACK_KEY } from "./level-content";
import { looksWrongForReader } from "./note-language";

/**
 * **単語帳の予習・復習の練習の材料**（`getStudyPack`、`study-pack.functions.ts`）。オーナー 2026-12-05〜06:
 *
 * > 「一番重要なのは、この単語をチャンクとして使えること…この単語の公式、型…他の似た単語との区別が最も重要…実際に
 * > 発音とかタイプ、入力する問題をメインにしてほしい」「復習の選択肢は記憶の段階ごとに難しく、似たようなもの、共通の
 * > 部分があって一箇所だけ違うような選択肢にして」「理解する → 真似る → 型、写真、質問だけ → 写真と質問だけ → 質問だけ」
 *
 * 1語ぶんの材料を AI に1回で書かせ、サーバが確かめて整え、**帯の行**（`word_level_content`、例文・チャンクと同じく
 * 表示言語 × レベルの帯で共有 — `docs/sharing-rules.md`）の `extras.study_pack` に置く。2人目からは AI を呼ばない。
 *
 * - **型のドリル**（drill）: よく使う型（`usage_chunks[].formula` のある物）の上から2つ。型ごとにお手本の文3つと、
 *   公式の [ ] に入れ替える語3つ。アプリは「わかる → まねる → 型で言う → 質問だけ」に使う。
 * - **選ぶ問題**（choices）: 訳 → 中国語の型の4択。間違いの選択肢を3つの難しさで（far はっきり違う・near 1語だけ
 *   違う・one 1字・語順・取り違えやすい語）。段が上がるほど違いが1か所になる（12-05 第7版の返事）。
 * - **似た語の区別**（contrast）: 結論（「こういう時 → この語」）と、空欄の文で選ぶ小テスト。似た語の無い語には無い。
 * - **自分のことを言う質問**（questions）: 型を使って答える質問と、お手本の答え。
 *
 * 文は全部 AI が新しく書く（教科書の文は使わない — CLAUDE.md 11-27）。決まりのうちコードで確かめられる物
 * （型の語が同じ順に入っているか・選択肢が答えと同じでないか・空欄が1つか…）は `parseStudyPack` が確かめ、
 * 合わない物は落とす。残りで使えればその材料を使う。アプリの声の判定（`DrillJudge.hasKeys`）も型の語を同じ順に
 * 探すので、ここで同じ確かめをしておけば、学習者が正しく言っても「言えた」にならない文は出ない。
 *
 * ここは外の世界に触れない（指示文と読み取りだけ）。DB と AI は `study-pack.functions.ts`。
 */

// ── 材料の形（アプリとの約束） ─────────────────────────────────────────────────────────────────────

export const STUDY_PACK_VERSION = 1 as const;
export { STUDY_PACK_KEY };

/** 型のドリルに使う型の数（よく使う順の上から）。 */
export const STUDY_DRILL_CHUNKS = 2;
/** 型ごとに書かせるお手本の文・入れ替える語・難しさごとの間違いの選択肢・質問の数。 */
export const STUDY_EXAMPLES = 3;
export const STUDY_SWAPS = 3;
export const STUDY_DISTRACTORS = 3;
export const STUDY_QUESTIONS = 2;
/** 長さ（句読点・空白を除いた字数）。 */
export const STUDY_EXAMPLE_MAX = 18;
export const STUDY_SWAP_MAX = 16;
export const STUDY_CHOICE_MAX = 24;
export const STUDY_QUIZ_MAX = 30;
export const STUDY_QUESTION_MAX = 30;
/** 読む人の言語の1行（訳・なぜ・場面）の長さの上限（文字）。超えた行は使わない。 */
export const STUDY_LINE_MAX = 120;
/** 似た語の小テストの空欄。 */
export const STUDY_BLANK = "＿＿";

/** 確かめて残った物がこれより少なければ、その項目は使わない。 */
const MIN_EXAMPLES = 2;
const MIN_SWAPS = 2;
const MIN_CONCLUSION = 2;
const MAX_CONCLUSION = 4;
const MIN_QUIZ = 2;
const MAX_QUIZ = 5;
const MAX_CONTRAST_WORDS = 3;

export type StudyFormulaPart = { text: string; slot?: boolean };
export type StudyExample = { zh: string; ja: string };
export type StudySwap = { cue: string; cue_ja: string; zh: string };
export type StudyDrill = {
  /** 型の字（`usage_chunks[i].parts` をつないだ物 — iOS の `UsageChunk.text`）。 */
  chunk: string;
  /** その型の公式（カードの `usage_chunks[i].formula` の写し。作った時の物）。 */
  formula: StudyFormulaPart[];
  examples: StudyExample[];
  swaps: StudySwap[];
};
export type StudyChoiceOption = { text: string; why: string };
export type StudyChoice = {
  chunk: string;
  /** 答え（chunk）の意味（読む人の言語）。問題文になる。 */
  ja: string;
  /** 3つずつ。足りない難しさは空（アプリはその段では別の難しさを使う）。 */
  far: StudyChoiceOption[];
  near: StudyChoiceOption[];
  one: StudyChoiceOption[];
};
export type StudyContrastLine = { when: string; word: string };
export type StudyContrastQuiz = { zh: string; answer: string; options: string[]; ja: string; why: string };
export type StudyContrast = { conclusion: StudyContrastLine[]; quiz: StudyContrastQuiz[] };
export type StudyQuestion = { chunk: string; q: string; q_ja: string; model: string; model_ja: string };
export type StudyPack = {
  v: typeof STUDY_PACK_VERSION;
  drill: StudyDrill[];
  choices: StudyChoice[];
  /** 似た語の無い語には無い。 */
  contrast?: StudyContrast;
  questions: StudyQuestion[];
};

const S = z.string();
const FormulaSchema = z.array(z.object({ text: S, slot: z.boolean().optional() }));
const OptionSchema = z.object({ text: S, why: S });

/** 置いた材料の形（帯の行から読んだ物を確かめる）。 */
export const StudyPackSchema: z.ZodType<StudyPack> = z.object({
  v: z.literal(STUDY_PACK_VERSION),
  drill: z
    .array(
      z.object({
        chunk: S,
        formula: FormulaSchema,
        examples: z.array(z.object({ zh: S, ja: S })),
        swaps: z.array(z.object({ cue: S, cue_ja: S, zh: S })),
      }),
    )
    .min(1),
  choices: z.array(
    z.object({ chunk: S, ja: S, far: z.array(OptionSchema), near: z.array(OptionSchema), one: z.array(OptionSchema) }),
  ),
  contrast: z
    .object({
      conclusion: z.array(z.object({ when: S, word: S })),
      quiz: z.array(z.object({ zh: S, answer: S, options: z.array(S), ja: S, why: S })),
    })
    .optional(),
  questions: z.array(z.object({ chunk: S, q: S, q_ja: S, model: S, model_ja: S })),
});

// ── 材料にする型と似た語 ────────────────────────────────────────────────────────────────────────

const HAN = /\p{Script=Han}/u;
const KANA = /[\u3040-\u30ff]/;

/** 文字と数字だけ（句読点・空白・記号を除く）。型の語を探す・長さを数える・同じ物を見分けるのに使う。 */
export function letters(s: string): string {
  return (s ?? "").replace(/[^\p{L}\p{N}]+/gu, "");
}

/** 型の字（`parts` をつないだ物）。 */
export function chunkText(c: Pick<UsageChunk, "parts">): string {
  return (c.parts ?? []).map((p) => p.text ?? "").join("").trim();
}

/**
 * 公式の**決まった語**（[ ] の外の語）。「，否則」「因為 …」のような句読点・記号は区切りとして外し、語だけを順に。
 * 文にこの語が同じ順に入っていれば、その型を使った文（アプリの `DrillJudge.hasKeys` と同じ考え）。
 */
export function formulaFixedWords(formula: readonly StudyFormulaPart[]): string[] {
  return formula
    .filter((f) => !f.slot)
    .flatMap((f) => (f.text ?? "").split(/[^\p{L}\p{N}]+/u))
    .filter((w) => w.length > 0);
}

/** 文に公式の決まった語が同じ順に入っているか（句読点・空白は見ない）。 */
export function hasFormulaWords(sentence: string, fixed: readonly string[]): boolean {
  return fixed.length > 0 && wordsInOrder(letters(sentence), fixed);
}

/** 材料にする型1つ。 */
export type StudyChunk = {
  text: string;
  formula: StudyFormulaPart[];
  /** 決まった語（`formulaFixedWords`）。 */
  fixed: string[];
  /** 今の型の [ ] に入っている語（入れ替える語はこれ以外）。 */
  fillers: string[];
  /** 型の訳・ひと言解説（読む人の言語。指示文の手がかり）。 */
  ja: string;
  note: string;
};

/**
 * カードの型から、ドリルに使う型を選ぶ: **公式のある型**（入れ替える所 [ ] と決まった語が両方ある物）を、カードの
 * 順（よく使う順）に上から `max` 個。同じ字の型は1つ。
 */
export function studyChunks(chunks: readonly UsageChunk[] | null | undefined, max = STUDY_DRILL_CHUNKS): StudyChunk[] {
  const out: StudyChunk[] = [];
  for (const c of chunks ?? []) {
    if (out.length >= max) break;
    const text = chunkText(c);
    if (!text || !HAN.test(text) || out.some((o) => o.text === text)) continue;
    const formula: StudyFormulaPart[] = (c.formula ?? [])
      .map((f) => ({ text: (f.text ?? "").trim(), ...(f.slot ? { slot: true } : {}) }))
      .filter((f) => f.text.length > 0);
    if (!formula.some((f) => f.slot)) continue;
    const fixed = formulaFixedWords(formula);
    if (fixed.length === 0 || !fixed.some((w) => HAN.test(w))) continue;
    out.push({
      text,
      formula,
      fixed,
      fillers: (c.parts ?? []).filter((p) => p.slot).map((p) => (p.text ?? "").trim()).filter(Boolean),
      ja: (c.ja ?? "").trim(),
      note: (c.note ?? "").trim(),
    });
  }
  return out;
}

export type StudyContrastWord = { word: string; gloss: string; note: string };

/**
 * カードの「似た語との違い」（`word_contrasts`）から、区別する語を選ぶ: 見出し語の行（self）を除き、漢字の語を
 * 3つまで。読む人の言語で書かれていない説明・訳は渡さない（指示文に別の言語を混ぜない）。
 */
export function studyContrastWords(
  list: readonly WordContrast[] | null | undefined,
  headword: string,
  readerLang: string,
): StudyContrastWord[] {
  const out: StudyContrastWord[] = [];
  for (const c of list ?? []) {
    const word = (c.word ?? "").trim();
    if (!word || !HAN.test(word) || word === headword || c.self || out.some((o) => o.word === word)) continue;
    const gloss = (c.gloss ?? "").trim();
    const note = (c.note ?? "").trim();
    out.push({
      word,
      gloss: looksWrongForReader(gloss, readerLang, word, { hanOnlyOk: true }) ? "" : gloss,
      note: looksWrongForReader(note, readerLang) ? "" : note,
    });
    if (out.length >= MAX_CONTRAST_WORDS) break;
  }
  return out;
}

// ── 指示文 ──────────────────────────────────────────────────────────────────────────────────────

export type StudyPackInput = {
  headword: string;
  /** 意味（読む人の言語）。分かっていれば渡す。 */
  meaning?: string | null;
  /** 読む人の言語の名前（「日本語」など）。 */
  nl: string;
  /** 学ぶ言語の名前（「台湾華語(繁体字)」）。 */
  targetName: string;
  /** 説明を書く言語の決まり（`explanationLanguageRule`）。 */
  langRule: string;
  /** 訳・説明の自然さ（`readerStyleRule`）。 */
  styleRule: string;
  /** 文のレベル（帯の代表の級 — `exampleLevelRule`）。 */
  levelRule: string;
  chunks: readonly StudyChunk[];
  contrasts: readonly StudyContrastWord[];
};

/** 公式を1行で（申請 ＋ [名詞] ＋ 補助）。 */
export function formulaLine(formula: readonly StudyFormulaPart[]): string {
  return formula.map((f) => (f.slot ? `[${f.text}]` : f.text)).join(" ＋ ");
}

const SHAPE_DRILL =
  `"drill":[{"chunk":"","examples":[{"zh":"","ja":""}],"swaps":[{"cue":"","cue_ja":"","zh":""}]}],` +
  `"choices":[{"chunk":"","ja":"","far":[{"text":"","why":""}],"near":[{"text":"","why":""}],"one":[{"text":"","why":""}]}]`;
const SHAPE_CONTRAST = `"contrast":{"conclusion":[{"when":"","word":""}],"quiz":[{"zh":"","answer":"","options":[""],"ja":"","why":""}]}`;
const SHAPE_QUESTIONS = `"questions":[{"chunk":"","q":"","q_ja":"","model":"","model_ja":""}]`;

/** 1語ぶんの材料を書かせる1回の指示。 */
export function buildStudyPackPrompt(d: StudyPackInput): string {
  const h = d.headword;
  const nl = d.nl;
  const withContrast = d.contrasts.length > 0;
  const chunkLines = d.chunks
    .map(
      (c, i) =>
        `${i + 1}. 「${c.text}」 公式: ${formulaLine(c.formula)}` +
        (c.ja ? ` — 訳: ${c.ja}` : "") +
        (c.fillers.length > 0 ? ` — 今の型の [ ] の語: ${c.fillers.join("・")}` : "") +
        (c.note ? ` — メモ: ${c.note}` : ""),
    )
    .join("\n");
  const contrastLines = d.contrasts
    .map((c) => `- ${c.word}${c.gloss ? `（${c.gloss}）` : ""}${c.note ? `: ${c.note}` : ""}`)
    .join("\n");
  const first = d.chunks[0]?.text ?? h;

  const common = [
    `- 中国語の文・句は全部、**台湾の人が実際にそう言う台湾華語**（繁体字・台湾の語彙と言い方。大陸の語・簡体字は使わない）。`,
    `- 文に使う語は**よく使うやさしい語だけ**。上のレベルを超える語を使わない（見出し語と型の語はそのまま）。`,
    `- **教科書・辞書の例文を写さない**。どの文も新しく書く。`,
    `- 訳と説明（ja・cue_ja・q_ja・model_ja・why・when）は**${nl}で**、どれも**1行・短く**、直訳ではなくその言語で自然な言い方。` +
      `欄の名前が "ja" でも中身は${nl}。`,
  ].join("\n");

  const drill = [
    `- drill: 上の型ごとに1つ、上の順に。`,
    `  - chunk: 上の型の字をそのまま（例: 「${first}」）。`,
    `  - examples: **ちょうど${STUDY_EXAMPLES}つ**の {zh, ja}。zh はその型を使った短い自然な文（句読点を除いて${STUDY_EXAMPLE_MAX}字まで）。` +
      `**公式の決まった語（[ ] の外の語）を、字を変えずに同じ順に**含める（語の間に「了」などが入るなら、決まった語が切れない形で）。` +
      `3つは [ ] に入る語も場面も変える。ja はその文の自然な訳。`,
    `  - swaps: **ちょうど${STUDY_SWAPS}つ**の {cue, cue_ja, zh}。cue は公式の [ ] に台湾の人がよく入れる**別の語**` +
      `（今の型の [ ] の語とは違う語）、cue_ja はその意味、zh はその語を入れて言った型（文ではなく型。${STUDY_SWAP_MAX}字まで）。` +
      `zh には cue と、公式の決まった語を同じ順に含める。`,
    `- choices: drill の型ごとに1つ。「訳を見て、中国語の型を4つから選ぶ」問題。{chunk, ja, far, near, one}。`,
    `  - ja: 答え（chunk）の意味（${nl}の短い句）。`,
    `  - far・near・one: 間違いの選択肢を**それぞれちょうど${STUDY_DISTRACTORS}つ**。各 {text, why}。text は中国語の型の形` +
      `（${STUDY_CHOICE_MAX}字まで）、why は**なぜ ja に合わないか**を${nl}で1行。`,
    `    - far: はっきり違う（別の動詞・名詞。部品を1つだけ共有してもよい）。`,
    `    - near: 型の形は同じで**1語だけ違う**（一緒に使わない語・ja に合わない似た語）。`,
    `    - one: **1字だけ違う・語順が違う・見出し語を取り違えやすい語に替えた**物。`,
    `    - **どの選択肢も ja には合わない**こと: 不自然な中国語か、別の意味になる物。正しい言い換え・同じ意味で言える型を` +
      `選択肢にしない。答え（chunk）と同じ物、選択肢どうしで同じ物を書かない。`,
  ].join("\n");

  const contrast = withContrast
    ? [
        `- contrast: 「${h}」と上の似た語の区別。{conclusion, quiz}。`,
        `  - conclusion: ${MIN_CONCLUSION}〜${MAX_CONCLUSION}行の {when, word}。1語に1行（「${h}」も入れる）。word は「${h}」か上の似た語、` +
          `when は「こういう時 → この語」の「こういう時」を${nl}で短く。**決め手になる違いの行を最初に**。`,
        `  - quiz: 3〜${MAX_QUIZ}文の {zh, answer, options, ja, why}。zh は空欄「${STUDY_BLANK}」を**1つだけ**含む台湾華語の文` +
          `（${STUDY_QUIZ_MAX}字まで）。options は「${h}」と上の似た語から2〜3語（**「${h}」を必ず含め**、答えも含める）。` +
          `空欄に自然に入るのは**ちょうど1語**。**答えが全部「${h}」にならないように**（少なくとも1文は似た語が答え）。` +
          `空欄の外に選択肢の語を書かない。ja は空欄に答えを入れた文の訳、why はなぜその語か（${nl}で1行）。`,
      ].join("\n")
    : `- contrast: 書かない（区別する似た語が無い）。`;

  const questions =
    `- questions: **ちょうど${STUDY_QUESTIONS}つ**の {chunk, q, q_ja, model, model_ja}。chunk は drill の型のどれか。` +
    `q は学習者に**自分のこと**を聞く台湾華語の短い質問（その型を使って答えられる物）、model はその型を使った` +
    `お手本の答え（決まった語を同じ順に。${STUDY_QUESTION_MAX}字まで）。q_ja・model_ja はその訳。`;

  const shape = `{${SHAPE_DRILL},${withContrast ? `${SHAPE_CONTRAST},` : ""}${SHAPE_QUESTIONS}}`;

  return [
    `${d.targetName}の単語「${h}」${d.meaning ? `（意味: ${d.meaning}）` : ""}を、単語帳で学ぶ学習者が予習・復習で` +
      `**型（チャンク）として声に出して使えるようにする**ための練習の材料を書いてください。${d.langRule}\n${d.styleRule}\n${d.levelRule}`,
    `## この語の型（公式。よく使う順）\n${chunkLines}`,
    withContrast ? `## 区別する似た語\n${contrastLines}` : "",
    `## 共通の決まり\n${common}`,
    `## 書く物\n${drill}\n${contrast}\n${questions}`,
    `**出力は JSON オブジェクト1つだけ**（前置き・コードフェンス不要）: ${shape} — 例の空の値は形を示すだけ。全部を内容で埋める。`,
  ]
    .filter((s) => s.trim().length > 0)
    .join("\n\n");
}

// ── 返事を読む ────────────────────────────────────────────────────────────────────────────────

const Str = z.string().catch("");
const EMPTY_OPTION = { text: "", why: "" };
const ReplyOption = z.object({ text: Str, why: Str }).catch(EMPTY_OPTION);
const ReplyOptions = z.array(ReplyOption).catch([]);

/** AI の返事の形（崩れた所は空にして読む — 確かめは `parseStudyPack`）。 */
export const StudyPackReplySchema = z
  .object({
    drill: z
      .array(
        z
          .object({
            chunk: Str,
            examples: z.array(z.object({ zh: Str, ja: Str }).catch({ zh: "", ja: "" })).catch([]),
            swaps: z.array(z.object({ cue: Str, cue_ja: Str, zh: Str }).catch({ cue: "", cue_ja: "", zh: "" })).catch([]),
          })
          .catch({ chunk: "", examples: [], swaps: [] }),
      )
      .catch([]),
    choices: z
      .array(
        z
          .object({ chunk: Str, ja: Str, far: ReplyOptions, near: ReplyOptions, one: ReplyOptions })
          .catch({ chunk: "", ja: "", far: [], near: [], one: [] }),
      )
      .catch([]),
    contrast: z
      .object({
        conclusion: z.array(z.object({ when: Str, word: Str }).catch({ when: "", word: "" })).catch([]),
        quiz: z
          .array(
            z
              .object({ zh: Str, answer: Str, options: z.array(Str).catch([]), ja: Str, why: Str })
              .catch({ zh: "", answer: "", options: [], ja: "", why: "" }),
          )
          .catch([]),
      })
      .nullable()
      .optional()
      .catch(null),
    questions: z
      .array(
        z
          .object({ chunk: Str, q: Str, q_ja: Str, model: Str, model_ja: Str })
          .catch({ chunk: "", q: "", q_ja: "", model: "", model_ja: "" }),
      )
      .catch([]),
  })
  .catch({ drill: [], choices: [], contrast: null, questions: [] });
export type StudyPackReply = z.infer<typeof StudyPackReplySchema>;

export type StudyPackContext = {
  headword: string;
  /** 材料にする型（`studyChunks`）。 */
  chunks: readonly StudyChunk[];
  /** 区別する似た語（見出し語を除く — `studyContrastWords` の語）。 */
  contrastWords: readonly string[];
  /** 読む人の言語（`profiles.ui_language`）。 */
  readerLang: string;
};

/** 中国語の文・句: 印（`**`）と空白を外す。 */
function zhText(s: string): string {
  return (s ?? "").replace(/\*\*/g, "").replace(/\s+/g, "").trim();
}

/** 中国語の文として使えるか: 漢字があり、かなが無く、字数が上限まで。 */
function zhOk(s: string, max: number): boolean {
  return s.length > 0 && HAN.test(s) && !KANA.test(s) && letters(s).length <= max;
}

/** 読む人の言語の1行: 印と改行を外す。長すぎる行は空。 */
function lineText(s: string): string {
  const t = (s ?? "").replace(/\*\*/g, "").replace(/\s+/g, " ").trim();
  return t.length > STUDY_LINE_MAX ? "" : t;
}

/** 読む人の言語の1行。その言語で書かれていない・長すぎる行は空（`looksWrongForReader`）。 */
function readerLine(s: string, readerLang: string, source?: string, short = false): string {
  const t = lineText(s);
  return t && looksWrongForReader(t, readerLang, source ?? null, { hanOnlyOk: short }) ? "" : t;
}

/** AI が書いた型の字から、その型を探す（句読点・空白は見ない）。 */
function findChunk<T>(list: readonly T[], raw: string, textOf: (t: T) => string): T | undefined {
  const want = letters(raw);
  return want ? list.find((c) => letters(textOf(c)) === want) : undefined;
}
const chunkOf = (c: StudyChunk) => c.text;
const drillOf = (d: StudyDrill) => d.chunk;

/** 型のドリル: 型ごとにお手本の文と入れ替える語を確かめる。カードの順（よく使う順）に並べる。 */
export function tidyDrill(reply: StudyPackReply["drill"], ctx: StudyPackContext): StudyDrill[] {
  const byChunk = new Map<string, StudyDrill>();
  for (const item of reply) {
    const c = findChunk(ctx.chunks, item.chunk, chunkOf);
    if (!c || byChunk.has(c.text)) continue;
    const examples: StudyExample[] = [];
    const seenExamples = new Set<string>();
    for (const e of item.examples) {
      const zh = zhText(e.zh);
      if (!zhOk(zh, STUDY_EXAMPLE_MAX) || !hasFormulaWords(zh, c.fixed) || seenExamples.has(letters(zh))) continue;
      seenExamples.add(letters(zh));
      examples.push({ zh, ja: readerLine(e.ja, ctx.readerLang, zh) });
      if (examples.length >= STUDY_EXAMPLES) break;
    }
    const swaps: StudySwap[] = [];
    const fillers = new Set(c.fillers.map(letters));
    const seenCues = new Set<string>();
    for (const s of item.swaps) {
      const cue = zhText(s.cue);
      const zh = zhText(s.zh);
      const key = letters(cue);
      if (!key || !HAN.test(cue) || KANA.test(cue) || fillers.has(key) || seenCues.has(key)) continue;
      if (!zhOk(zh, STUDY_SWAP_MAX) || !letters(zh).includes(key) || !hasFormulaWords(zh, c.fixed)) continue;
      seenCues.add(key);
      swaps.push({ cue, cue_ja: readerLine(s.cue_ja, ctx.readerLang, cue, true), zh });
      if (swaps.length >= STUDY_SWAPS) break;
    }
    if (examples.length < MIN_EXAMPLES || swaps.length < MIN_SWAPS) continue;
    byChunk.set(c.text, { chunk: c.text, formula: c.formula.map((f) => ({ ...f })), examples, swaps });
  }
  return ctx.chunks.map((c) => byChunk.get(c.text)).filter((d): d is StudyDrill => !!d);
}

/**
 * 選ぶ問題: 間違いの選択肢は空でない・答えと違う・難しさをまたいでも同じ物が無い（字だけで比べる）。難しさごとに
 * ちょうど3つ残らなければ、その難しさは空。どの難しさも空なら問題ごと落とす。
 */
export function tidyChoices(
  reply: StudyPackReply["choices"],
  drill: readonly StudyDrill[],
  ctx: StudyPackContext,
): StudyChoice[] {
  const out: StudyChoice[] = [];
  for (const item of reply) {
    const d = findChunk(drill, item.chunk, drillOf);
    if (!d || out.some((o) => o.chunk === d.chunk)) continue;
    const ja = readerLine(item.ja, ctx.readerLang, d.chunk, true);
    if (!ja) continue;
    const seen = new Set<string>([letters(d.chunk)]);
    const level = (list: StudyPackReply["choices"][number]["far"]): StudyChoiceOption[] => {
      const kept: StudyChoiceOption[] = [];
      for (const o of list) {
        const text = zhText(o.text);
        const key = letters(text);
        if (!zhOk(text, STUDY_CHOICE_MAX) || seen.has(key)) continue;
        seen.add(key);
        kept.push({ text, why: readerLine(o.why, ctx.readerLang, text) });
        if (kept.length >= STUDY_DISTRACTORS) break;
      }
      return kept.length === STUDY_DISTRACTORS ? kept : [];
    };
    const far = level(item.far);
    const near = level(item.near);
    const one = level(item.one);
    if (far.length + near.length + one.length === 0) continue;
    out.push({ chunk: d.chunk, ja, far, near, one });
  }
  return out;
}

/** 空欄の書き方をそろえる（「__」「＿＿＿」「（ ）」→「＿＿」）。 */
export function normalizeBlank(s: string): string {
  return (s ?? "").replace(/[_＿]{2,}|（\s*）|\(\s*\)/g, STUDY_BLANK);
}

/**
 * 似た語の区別: 結論の語・小テストの答えと選択肢は「見出し語 ＋ 似た語」の中だけ、空欄はちょうど1つ、空欄の外に
 * 選択肢の語を書かない（答えが見えてしまう）、選択肢に見出し語を必ず含む。答えが全部見出し語の小テストは使わない
 * （オーナー 12-05「一つの例文だけだと見出しの単語を使うからユーザーが考えなくなる」）。結論も小テストも残らなければ null。
 */
export function tidyContrast(reply: StudyPackReply["contrast"], ctx: StudyPackContext): StudyContrast | null {
  if (!reply || ctx.contrastWords.length === 0) return null;
  const h = ctx.headword;
  const allowed = new Set([h, ...ctx.contrastWords]);

  let conclusion: StudyContrastLine[] = [];
  for (const line of reply.conclusion) {
    const word = zhText(line.word);
    if (!allowed.has(word) || conclusion.some((l) => l.word === word)) continue;
    const when = readerLine(line.when, ctx.readerLang, word);
    if (!when) continue;
    conclusion.push({ when, word });
    if (conclusion.length >= MAX_CONCLUSION) break;
  }
  // 1語に1行なので、2行あれば似た語の行が必ずある。
  if (conclusion.length < MIN_CONCLUSION) conclusion = [];

  let quiz: StudyContrastQuiz[] = [];
  for (const item of reply.quiz) {
    const zh = normalizeBlank(zhText(item.zh));
    if (zh.split(STUDY_BLANK).length !== 2 || !zhOk(zh, STUDY_QUIZ_MAX)) continue;
    if (quiz.some((q) => letters(q.zh) === letters(zh))) continue;
    const answer = zhText(item.answer);
    const options = [...new Set(item.options.map(zhText).filter(Boolean))];
    if (!allowed.has(answer) || options.length < 2 || options.length > 3) continue;
    if (!options.every((o) => allowed.has(o)) || !options.includes(answer) || !options.includes(h)) continue;
    if (options.some((o) => zh.includes(o))) continue;
    const filled = zh.replace(STUDY_BLANK, answer);
    quiz.push({
      zh,
      answer,
      options,
      ja: readerLine(item.ja, ctx.readerLang, filled),
      why: readerLine(item.why, ctx.readerLang, filled),
    });
    if (quiz.length >= MAX_QUIZ) break;
  }
  if (quiz.length < MIN_QUIZ || quiz.every((q) => q.answer === h)) quiz = [];

  return conclusion.length > 0 || quiz.length > 0 ? { conclusion, quiz } : null;
}

/** 自分のことを言う質問: 型はドリルの型のどれか、お手本の答えに型の決まった語が同じ順に入っている。 */
export function tidyQuestions(
  reply: StudyPackReply["questions"],
  drill: readonly StudyDrill[],
  ctx: StudyPackContext,
): StudyQuestion[] {
  const out: StudyQuestion[] = [];
  for (const item of reply) {
    const d = findChunk(drill, item.chunk, drillOf);
    const c = d ? ctx.chunks.find((x) => x.text === d.chunk) : undefined;
    if (!d || !c) continue;
    const q = zhText(item.q);
    const model = zhText(item.model);
    if (!zhOk(q, STUDY_QUESTION_MAX) || !zhOk(model, STUDY_QUESTION_MAX)) continue;
    if (!hasFormulaWords(model, c.fixed) || out.some((o) => letters(o.q) === letters(q))) continue;
    out.push({
      chunk: d.chunk,
      q,
      q_ja: readerLine(item.q_ja, ctx.readerLang, q),
      model,
      model_ja: readerLine(item.model_ja, ctx.readerLang, model),
    });
    if (out.length >= STUDY_QUESTIONS) break;
  }
  return out;
}

/**
 * 返事を読んで確かめる。合わない物は落とし、**型のドリルが1つでも残れば**材料として使う（選ぶ問題・区別・質問は
 * 残った物だけ）。ドリルが1つも残らなければ null（作れなかった）。
 */
export function parseStudyPack(raw: unknown, ctx: StudyPackContext): StudyPack | null {
  const r = StudyPackReplySchema.parse(raw ?? {});
  const drill = tidyDrill(r.drill, ctx);
  if (drill.length === 0) return null;
  const contrast = tidyContrast(r.contrast, ctx);
  return {
    v: STUDY_PACK_VERSION,
    drill,
    choices: tidyChoices(r.choices, drill, ctx),
    ...(contrast ? { contrast } : {}),
    questions: tidyQuestions(r.questions, drill, ctx),
  };
}

/**
 * 帯の行に置いてある材料を使えるか: 今の版の形で、ドリルの型が**今のカードの型にまだある**（↻ で使い方を作り直すと
 * 型が替わる — その時は作り直す）。使えなければ null。
 */
export function cachedStudyPack(raw: unknown, chunks: readonly StudyChunk[]): StudyPack | null {
  const r = StudyPackSchema.safeParse(raw);
  if (!r.success) return null;
  const now = new Set(chunks.map((c) => c.text));
  return r.data.drill.every((d) => now.has(d.chunk)) ? r.data : null;
}
