import { z } from "zod";
import { registerRule } from "./book-deep";
import { explainLanguage } from "./explain-languages";

/**
 * **文法の頁（学習モード）** — the AI writes one grammar point: the page (ひとことで → 図で見る → 形 → 例文 →
 * 使い方のポイント → 似た型との違い → 間違えやすい所) and its drill (型のドリル: わかる → まねる → 型で言う →
 * 言い直す → 質問だけ). Owner, 2026-12-06:
 *
 * > 「学習モードで文法の勉強をレベル1からそのレベルごとに、勉強できるようにしたい。…文法の解説を詳しく図解とかで、
 * > MTC の授業のように詳しく解説して、アウトプットは…その型を使って、真似てアウトプットするっていうのを文法でもやりたい」
 *
 * - **The contract is the iOS app's** (`ios/CatchWords/Models/Grammar.swift`, camelCase keys). The bundled sample
 *   `ios/CatchWords/Resources/Study/grammar-ja.json` (5 points) is the reference: `parseGrammarPoint` returns each of
 *   them unchanged (`grammar-points.test.ts`).
 * - **No textbook text.** Every Chinese sentence is written new for the app; a textbook's 原文・例句・解釋・練習 are
 *   never put in the app or this repository (CLAUDE.md 11-27 / 12-06 第6の指示 — the textbook gives at most the names
 *   and order of the patterns). The prompt says so.
 * - **上塗り**: given the words the learner knows, the sentences use only those, the pattern's words and very basic
 *   grammar words — the pattern is the only new thing.
 * - The diagram is drawn by the app from a few Chinese words (an image AI miscounts and turns arrows round), so the AI
 *   only picks its kind by meaning and fills the fields of that kind.
 * - The drill is judged on the phone by the pattern's words **in order** (`DrillJudge.hasKeys`, the formula's keys
 *   when a sentence has no `keys`). The parser keeps only what that check can pass, so the app never shows a sentence
 *   the learner could not be marked right on.
 *
 * Pure functions only (the prompt and the parser). No endpoint or table yet: the caller passes the reader-language
 * rule (`explanationLanguageRule`) as `langRule`, like `buildBookDeepPrompt`.
 */

// ── The cleaned point (the iOS contract) ──────────────────────────────────────────────────────────

export const GRAMMAR_PART_KINDS = ["key", "slot", "word", "plain"] as const;
export type GrammarPartKind = (typeof GRAMMAR_PART_KINDS)[number];

export const GRAMMAR_DIAGRAM_KINDS = ["timeline", "lanes", "scale", "fork", "becomes"] as const;
export type GrammarDiagramKind = (typeof GRAMMAR_DIAGRAM_KINDS)[number];

export const GRAMMAR_REGISTERS = ["written", "spoken", "none"] as const;
export type GrammarRegister = (typeof GRAMMAR_REGISTERS)[number];

/** A piece of a formula: the pattern's word (blue), a box for what goes in, another fixed word (bold), a muted mark. */
export type GrammarPart = { text: string; kind: GrammarPartKind };
/** A point on the diagram: Chinese, with a short note in the reader's language. */
export type DiagramPoint = { zh: string; note: string };
/** A branch / lane: the pattern's word on it, and what it says. */
export type DiagramTagged = { tag: string; zh: string };
export type DiagramStep = { zh: string; note: string; on: boolean };

export type GrammarDiagram =
  | { kind: "timeline"; caption: string; start: DiagramPoint; end: DiagramPoint; span: string }
  | { kind: "lanes"; caption: string; who: string; rows: DiagramTagged[] }
  | { kind: "scale"; caption: string; steps: DiagramStep[] }
  | { kind: "fork"; caption: string; start: DiagramPoint; expected: DiagramTagged; actual: DiagramTagged }
  | { kind: "becomes"; caption: string; start: DiagramPoint; end: DiagramPoint };

export type GrammarForm = { label: string; parts: GrammarPart[]; example: string };
export type GrammarExample = { zh: string; marks: string[]; meaning: string };
export type GrammarContrast = { pattern: string; main: boolean; note: string; example: string };
export type GrammarMistake = { wrong: string; right: string; why: string };

/** `keys` only when the sentence says the pattern in another form than the formula (沒有…的必要, 被…列為). */
export type GrammarDrillItem = { zh: string; cue: string; keys?: string[] };
export type GrammarDrillRephrase = { from: string; to: string; keys?: string[] };
export type GrammarDrillQuestion = { ask: string; answer: string; keys?: string[] };
export type GrammarDrill = {
  items: GrammarDrillItem[];
  rephrase: GrammarDrillRephrase[];
  questions: GrammarDrillQuestion[];
};

export type GrammarPoint = {
  id: string;
  pattern: string;
  pinyin: string;
  /** TOCFL level 1–6 (an estimate). */
  level: number;
  register: GrammarRegister;
  formula: GrammarPart[];
  /** One line, one `**…**` mark at most. */
  gist: string;
  diagram: GrammarDiagram | null;
  diagramNote: string;
  forms: GrammarForm[];
  examples: GrammarExample[];
  /** `**…**` marks allowed. */
  points: string[];
  contrasts: GrammarContrast[];
  mistakes: GrammarMistake[];
  drill: GrammarDrill;
};

/** Examples and drill sentences: at most this many characters, punctuation included (two lines on the phone). */
export const GRAMMAR_SENTENCE_MAX = 28;
/** The known words written into the prompt (a level-5 learner knows thousands; the prompt stays readable). */
export const GRAMMAR_KNOWN_WORDS_MAX = 2000;

export const GRAMMAR_LIMITS = {
  forms: 3,
  parts: 10,
  examples: 3,
  points: 4,
  contrasts: 3,
  mistakes: 3,
  items: 10,
  rephrase: 2,
  questions: 2,
  steps: 5,
  keys: 6,
} as const;
const LIMIT = GRAMMAR_LIMITS;
/** With spare sentences asked for (`grammarPointPrompt`'s `onlyKnown`): read them all, the caller keeps what passes. */
const SPARE: { [K in keyof typeof GRAMMAR_LIMITS]: number } = {
  ...GRAMMAR_LIMITS,
  examples: 6,
  items: 16,
  rephrase: 4,
  questions: 4,
};

/** Below these, the point is not a page (`parseGrammarPoint` returns null and the caller may ask again). */
export const GRAMMAR_MIN_EXAMPLES = 2;
export const GRAMMAR_MIN_ITEMS = 4;
const MIN_EXAMPLES = GRAMMAR_MIN_EXAMPLES;
const MIN_ITEMS = GRAMMAR_MIN_ITEMS;

// ── The AI's raw answer (lenient: a broken piece is dropped, not the whole answer) ─────────────────

/**
 * Any value → a string ("" when it is not text). Every reader ends in `.catch` — in this zod a missing key fails even
 * `z.unknown()`, and `.catch` reads it as the fallback (as `dictionary-lookup.ts` does).
 */
const text = z
  .unknown()
  .transform((v) => (typeof v === "string" ? v : typeof v === "number" && Number.isFinite(v) ? String(v) : ""))
  .catch("");

/** A list read item by item: a broken item is dropped, a non-list is empty. */
function list<T extends z.ZodTypeAny>(item: T) {
  return z
    .unknown()
    .transform((v): z.output<T>[] => {
      if (!Array.isArray(v)) return [];
      return v.flatMap((x) => {
        const r = item.safeParse(x);
        return r.success ? [r.data as z.output<T>] : [];
      });
    })
    .catch([]);
}

/** true / "true" / "yes" / 1 → true; anything else → false. */
const flag = z
  .unknown()
  .transform((v) =>
    typeof v === "boolean" ? v : typeof v === "number" ? v !== 0 : typeof v === "string" ? /^(true|yes|1|on)$/i.test(v.trim()) : false,
  )
  .catch(false);

const lower = z
  .unknown()
  .transform((v) => (typeof v === "string" ? v.trim().toLowerCase() : ""))
  .catch("");

const PartReply = z.object({ text, kind: lower });

/** A diagram point; a bare string is read as its Chinese. */
const PointReply = z
  .union([z.string().transform((zh) => ({ zh, note: "" })), z.object({ zh: text, note: text })])
  .optional()
  .catch(undefined);
const TaggedReply = z.object({ tag: text, zh: text });
const StepReply = z.object({ zh: text, note: text, on: flag });

const DiagramReply = z.object({
  kind: lower,
  caption: text,
  start: PointReply,
  end: PointReply,
  span: text,
  who: text,
  rows: list(TaggedReply),
  steps: list(StepReply),
  expected: TaggedReply.optional().catch(undefined),
  actual: TaggedReply.optional().catch(undefined),
});

const DrillReply = z.object({
  items: list(z.object({ zh: text, cue: text, keys: list(text) })),
  rephrase: list(z.object({ from: text, to: text, keys: list(text) })),
  questions: list(z.object({ ask: text, answer: text, keys: list(text) })),
});

/** The AI's answer for one point (the contract's keys; `diagram_note` is read too). */
export const GrammarPointReplySchema = z.object({
  id: text,
  pattern: text,
  pinyin: text,
  level: z.unknown().optional(),
  register: lower,
  formula: list(PartReply),
  gist: text,
  diagram: DiagramReply.nullable().optional().catch(null),
  diagramNote: text,
  diagram_note: text,
  forms: list(z.object({ label: text, parts: list(PartReply), example: text })),
  examples: list(z.object({ zh: text, marks: list(text), meaning: text })),
  points: list(text),
  contrasts: list(z.object({ pattern: text, main: flag, note: text, example: text })),
  mistakes: list(z.object({ wrong: text, right: text, why: text })),
  drill: DrillReply.catch({ items: [], rephrase: [], questions: [] }),
  /** Each Chinese sentence with spaces between its words (`onlyKnown` only), for the code's check (`known-check.ts`). */
  segs: list(text),
});
export type GrammarPointReply = z.infer<typeof GrammarPointReplySchema>;

// ── The prompt ────────────────────────────────────────────────────────────────────────────────────

export type GrammarPointInput = {
  /** The pattern as it is named (自…至今, 一面A一面B). */
  pattern: string;
  /** The level the learner studies it at (TOCFL 1–6), when known. */
  level?: number;
  /** The reader's language as the prompt calls it (日本語). */
  nl: string;
  /** The learned language as the prompt calls it (台湾華語(繁体字)). */
  targetName: string;
  /** The words the learner already knows (上塗り: the sentences use only these + the pattern + basic grammar words). */
  knownWords?: string[];
  /** The reader's language code (`profiles.ui_language`): adds that language's writing rule (`contentStyle`). */
  explainLang?: string;
  /** `explanationLanguageRule(...)` from the caller (as in `buildBookDeepPrompt`). */
  langRule?: string;
  /**
   * The course's rule (owner 2026-12-09: 「習ったことない単語は出てこない」): the sentences use **only** `knownWords` and
   * the pattern's own words — no "basic grammar words" beyond the list. The caller checks every sentence in code
   * (`known-check.ts`) and drops what does not pass, so the prompt also asks for spare sentences and for each
   * sentence's words (`segs`).
   */
  onlyKnown?: boolean;
  /** The words new in the learner's lesson (a part of `knownWords`): the sentences use them where they fit. */
  lessonWords?: string[];
  /** What the pattern is in the learner's course, in one or two lines (its form and what it does), so the page is about that use. */
  about?: string;
};

/** The words to write into the prompt: trimmed, once each, in the caller's order, capped. */
function knownWordList(words: readonly string[] | undefined): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  for (const w of words ?? []) {
    const t = (w ?? "").trim();
    if (!t || seen.has(t)) continue;
    seen.add(t);
    out.push(t);
    if (out.length >= GRAMMAR_KNOWN_WORDS_MAX) break;
  }
  return out;
}

const SHAPE =
  `{"pattern":"","pinyin":"","level":1,"register":"none",` +
  `"formula":[{"text":"","kind":"key"},{"text":"","kind":"slot"}],"gist":"",` +
  `"diagram":{"kind":"timeline","caption":"","start":{"zh":"","note":""},"end":{"zh":"","note":""},"span":""},"diagramNote":"",` +
  `"forms":[{"label":"","parts":[{"text":"","kind":"key"}],"example":""}],` +
  `"examples":[{"zh":"","marks":[""],"meaning":""}],"points":[""],` +
  `"contrasts":[{"pattern":"","main":true,"note":"","example":""}],"mistakes":[{"wrong":"","right":"","why":""}],` +
  `"drill":{"items":[{"zh":"","cue":""}],"rephrase":[{"from":"","to":""}],"questions":[{"ask":"","answer":""}]}}`;

/** The one prompt for a grammar point (Japanese, like the other prompt builders). */
export function grammarPointPrompt(input: GrammarPointInput): string {
  const pattern = input.pattern.trim();
  const { nl, targetName } = input;
  const level = input.level === undefined ? null : clampLevel(input.level, 3);
  const known = knownWordList(input.knownWords);
  const style = input.explainLang ? (explainLanguage(input.explainLang)?.contentStyle ?? "") : "";
  const readsChinese = (input.explainLang ?? "").trim().toLowerCase().startsWith("zh");
  const max = GRAMMAR_SENTENCE_MAX;
  const strict = input.onlyKnown === true && known.length > 0;
  const lessonWords = knownWordList(input.lessonWords).filter((w) => known.includes(w));
  // Spare sentences: the caller drops the ones with an unlearned word.
  const counts = strict
    ? { examples: "5つ", items: "12〜14文", rephrase: "3つ", questions: "3つ" }
    : { examples: "ちょうど3つ", items: "7〜10文", rephrase: "2つ", questions: "2つ" };

  const lead =
    `${targetName}の文法の型「${pattern}」の頁を書いてください。学習者は${nl}で読み、図でこの型を理解してから、` +
    `型を使った文をまねて声に出し、自分で言えるようになるまで練習します（型のドリル）。` +
    (level
      ? `この型を学ぶ学習者の級は TOCFL ${level} 級ほど。説明と文はこの級の学習者に分かるように書く。`
      : "") +
    (input.about?.trim() ? `\nこの型は、学習者の教科書では次の使い方で出てくる。この使い方の頁にする: ${input.about.trim()}` : "");

  const chinese = [
    `【中国語の文】`,
    `- 中国語の文（examples・forms の example・contrasts の example・mistakes・diagram の zh・drill のすべての文）は、` +
      `**この頁のために新しく書いた文**にする。教科書・辞書・文法書・授業の本文・例句・練習問題の文を写さない` +
      `（語を少し替えて似せるのもしない）。`,
    `- 台湾の人がふだん使う言い方・語彙と、繁体字（台湾の字形）で書く。大陸だけの言い方・簡体字にしない。` +
      `どの文も、台湾の人が実際によく言う自然な文で、よくある場面にする（珍しい場面・作り話めいた場面を作らない）。`,
    `- examples の zh と drill の文（items の zh・rephrase の from と to・questions の ask と answer）は、` +
      `どれも**句読点を含めて${max}字以内**。`,
    strict
      ? `- **習った語だけ**: 中国語の文と句に使う語は、下の「学習者が習った語」と、この型の語（「${pattern}」）**だけ**。` +
        `一覧に無い語は、どんなにやさしい語でも使わない（的・了・很・也・都・嗎・呢・吧 なども、一覧にある時だけ）。` +
        `人の名前・地名も一覧の物だけ。数は一覧にある数字の組み合わせだけ。一覧の語を組み合わせて別の語を作らない` +
        `（馬 と 上 を習っていても 馬上 は使えない）。一覧の語だけで自然に言えない文は書かず、別の文にする。` +
        `この後、どの文もコードで確かめ、一覧に無い語のある文は捨てる。\n` +
        `  学習者が習った語: ${known.join("、")}` +
        (lessonWords.length > 0 ? `\n  このうち、この課で新しく習った語（合う所で使う）: ${lessonWords.join("、")}` : "")
      : known.length > 0
      ? `- **上塗り**: 文に使う語は、下の「学習者が知っている語」と、この型の語（「${pattern}」）と、ごく基本の文法の語` +
        `（的・了・是・不・沒・很・也・都・在・嗎・呢・吧 と、代名詞・数字）だけにする。新しく出てくるのはこの型だけ` +
        `（ほかの新しい語を足さない）。知っている語だけで言えない文は書かず、別の文にする。\n` +
        `  学習者が知っている語: ${known.join("、")}`
      : `- 文の語は${level ? ` TOCFL ${level} 級までの` : ""}やさしい語を選び、型より難しい語で文を重くしない。`,
    `- 返す前に確かめて直す: どの中国語の文も文法的に正しく、台湾の人が自然に言う文か。marks が zh の中に順に入っているか。` +
      `items の zh・rephrase の to・questions の answer に型の語が formula の順に全部入っているか。`,
  ];

  const explain = [
    `【解説】`,
    `- 解説（gist・diagram の caption と note・diagramNote・points・forms の label・slot の名前・examples の meaning・` +
      `contrasts の note・mistakes の why）は**${nl}だけ**で書く。${nl}の文の中に中国語の句を${nl}の語のように混ぜない` +
      `（型の語に触れる時だけ「」で引く）。${targetName}の語順を写した直訳にせず、${nl}でいちばん自然な言い方にする。`,
    `- 短く: gist は1文、diagramNote は1〜2文、points は1項目1文、note・why は1文。誇張しない。`,
    style ? `- ${style}` : "",
    readsChinese ? `- 読む人は中文をそのまま読めるので、examples の meaning は空文字にする。` : "",
  ];

  const fields = [
    `【各欄】`,
    `- pattern: 型の名前（「${pattern}」のまま）。pinyin: 型の語の拼音（声調記号つき、入る所は「…」。例: zì … zhìjīn）。`,
    `- level: この型そのものの TOCFL の級の目安（1〜6 の整数）${level ? `。迷ったら ${level}` : ""}。`,
    `- ${registerRule(pattern)}`,
    `- formula: 型の公式を左から順に [{text, kind}]。kind は "key"（型の決まった語。中国語そのまま。「／」「…」・記号を` +
      `入れない — 決まった語が離れていれば別の key に分ける）/ "slot"（入る物の箱。text は入る物の${nl}の` +
      `ふだんの言葉の短い名前: 動詞・名詞・もの・人・場所・時・動作・様子・起点・結果 など。VP・NP・V・N・S のような文法の` +
      `記号は使わない。同じ種類の箱が2つある時や、解説で指す時は A・B を付ける: 動作A・動作B、ものA・分類B。` +
      `どう名付けても分かりにくい時だけ A・B だけ。解説の中で入る所を指す時も slot と同じ名前で書く）/ "word"（型ではないが一緒に決まって使う中国語の語）/ "plain"（S・句読点など、` +
      `薄く出す物）。key は1つ以上。`,
    `- gist: この型が何を言う型か（${nl}で1文）。いちばん大事な語句を1か所だけ ** で囲む。`,
    `- diagram: 図の種類を**意味で**選ぶ。zh は中国語の短い語句、note・caption は${nl}で短く。その種類に無い欄は書かない。`,
    `  - "timeline"（ある時から今まで・続いている時間）: {kind, caption, start:{zh,note}, end:{zh,note}, span}。` +
      `span はその間ずっと続く事。`,
    `  - "lanes"（同じ人が2つの事を同時に）: {kind, caption, who, rows:[{tag,zh},{tag,zh}]}。rows はちょうど2つ` +
      `（tag はその行の型の語、zh は動作）。`,
    `  - "scale"（程度・必要・量の強さ）: {kind, caption, steps:[{zh,note,on}]}。弱い → 強い の順に3〜5段、` +
      `on はこの型が言う側の段で true。`,
    `  - "fork"（予想と実際・反対の結果・対比）: {kind, caption, start:{zh,note}, expected:{tag,zh}, actual:{tag,zh}}。` +
      `start は前提、expected は予想した事、actual は実際に起きた事（tag はその枝の型の語）。`,
    `  - "becomes"（A が B になる・B に指定される）: {kind, caption, start:{zh,note}（A）, end:{zh,note}（B）}。`,
    `  どれも合わない時だけ null。`,
    `- diagramNote: 図の読み方（${nl}で1〜2文）。`,
    `- forms: 形 1〜3（肯定・否定・疑問・受け身・単独で など、この型でよく使う形だけ）: {label（${nl}）, ` +
      `parts（formula と同じ形）, example（その形の短い中国語。無ければ ""）}。`,
    `- examples: 例文${counts.examples} {zh, marks, meaning}。marks は zh の中の型の語を、zh に出る順に、zh に書いたとおりの字で` +
      `（例: 自…至今 → ["自","至今"]）。meaning は${nl}の自然な訳。`,
    `- points: 使い方のポイント 2〜4（${nl}で1項目1文。後ろに何が来るか・使う場面・よく一緒に使う語・話す時の言い方）。` +
      `要の語句を ** で囲んでよい（1項目に1か所まで）。`,
    `- contrasts: 似た型との違い 2〜3 {pattern, main, note, example}。**最初はこの型自身（main: true）**、続けて学習者が` +
      `取り違えやすい型や同じ意味の話し言葉の言い方（main: false）。note は違い（${nl}で短く）、example は短い中国語の句。`,
    `- mistakes: 間違えやすい所 1〜3 {wrong, right, why}。wrong は学習者がよく言う間違った文、right は直した文（どちらも中国語）、` +
      `why は理由（${nl}で1文）。`,
    `- drill（型のドリル。学習者がまねて声に出す）:`,
    `  - items: ${counts.items} {zh, cue, keys?}。それぞれ型を使った別の場面の文。cue はその文の中身を思い出す手がかりの中国語の語` +
      ` 2〜3 個を「 · 」でつないだ物（型の語は入れない。例: 1985年 · 開業 · 同一條街）。zh には formula の key の語が全部、` +
      `formula の順に入る。key と違う形で言う文だけ、keys にその文に入っている型の語を順に書く` +
      `（例: 有 の代わりに 沒有 → ["沒有","的必要"]、被…列為 → ["列為"]）。`,
    `  - rephrase: ${counts.rephrase} {from, to, keys?}。from はこの型を使わない、ふだんの話し言葉の自然な文（**型の決まった語を入れない**）。` +
      `to は同じ意味をこの型で言った文。`,
    `  - questions: ${counts.questions} {ask, answer, keys?}。ask は台湾の人がふだんする自然な質問、answer はその答えをこの型で言った文。`,
    strict
      ? `- segs: この頁に書いた**すべての中国語の文と句**（examples の zh・forms の example・contrasts の example・mistakes の ` +
        `wrong と right・diagram の zh・drill の zh・cue・from・to・ask・answer）を、語と語の間に半角の空白を入れて書いた物の配列` +
        `（例: "請問 你 是 王 先生 嗎"）。句読点は入れない。空白を取ると元の文の字になるように。語は辞書の見出し語の単位` +
        `（我們・喜歡・不客氣 は1語。習った語を割らない・つなげない）。`
      : "",
  ].filter((l) => l !== "");

  return [
    lead,
    input.langRule ?? "",
    chinese.join("\n"),
    explain.filter(Boolean).join("\n"),
    fields.join("\n"),
    `**出力は JSON オブジェクト1つだけ**（前置き・コードフェンス不要。キーは下のとおり）: ` +
      `${strict ? SHAPE.replace(/\}$/, `,"segs":["語 語 語"]}`) : SHAPE}` +
      ` — 例の空の値は形を示すだけ。全部を内容で埋める。`,
  ]
    .filter((s) => s.trim().length > 0)
    .join("\n\n");
}

// ── Cleaning ──────────────────────────────────────────────────────────────────────────────────────

/** Trimmed, without `**` marks (fields that do not draw them). */
function plain(s: string): string {
  return s.replace(/\*\*/g, "").trim();
}

/** Trimmed, keeping at most `maxPairs` `**…**` marks (an unpaired `**` removes them all). */
function marked(s: string, maxPairs: number): string {
  const t = s.replace(/\*{4}/g, "").trim();
  const count = t.split("**").length - 1;
  if (count === 0) return t;
  if (count % 2 === 1) return t.replace(/\*\*/g, "").trim();
  let pairs = 0;
  return t.replace(/\*\*([^*]+?)\*\*/g, (whole: string, inner: string) => (++pairs <= maxPairs ? whole : inner));
}

/** Each word found in `text` after the one before (the app's `DrillJudge.hasKeys`, on characters). */
export function wordsInOrder(text: string, words: readonly string[]): boolean {
  let from = 0;
  for (const w of words) {
    const at = text.indexOf(w, from);
    if (at < 0) return false;
    from = at + w.length;
  }
  return true;
}

export function clampLevel(v: unknown, fallback = 3): number {
  const n =
    typeof v === "number" ? v : typeof v === "string" ? Number.parseFloat(v.replace(/[^\d.]/g, "")) : Number.NaN;
  if (!Number.isFinite(n)) return fallback;
  return Math.min(6, Math.max(1, Math.round(n)));
}

/** FNV-1a (32 bits) over UTF-8. */
function fnv1a(s: string, seed: number): number {
  let h = seed >>> 0;
  for (const b of new TextEncoder().encode(s)) {
    h ^= b;
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h;
}

/**
 * A stable ASCII id for a pattern (the same pattern always gives the same id; "..." and "…", spaces, are the same).
 * Two 32-bit hashes, so a few thousand patterns do not meet.
 */
export function grammarPointId(pattern: string): string {
  const key = pattern
    .normalize("NFC")
    .replace(/\s+/g, "")
    .replace(/\.{2,}|⋯+|…+/g, "…");
  const a = fnv1a(key, 0x811c9dc5).toString(36).padStart(7, "0");
  const b = fnv1a(key, 0x01234567).toString(36).padStart(7, "0");
  return `g-${a}${b}`;
}

const ID_RE = /^[a-z0-9][a-z0-9_-]{1,47}$/;

function tidyParts(parts: GrammarPointReply["formula"]): GrammarPart[] {
  const out: GrammarPart[] = [];
  for (const p of parts) {
    const t = plain(p.text);
    if (!t) continue;
    const kind = (GRAMMAR_PART_KINDS as readonly string[]).includes(p.kind) ? (p.kind as GrammarPartKind) : "plain";
    out.push({ text: t, kind });
  }
  return out.slice(0, LIMIT.parts);
}

function tidyDiagram(d: GrammarPointReply["diagram"]): GrammarDiagram | null {
  if (!d) return null;
  const caption = plain(d.caption);
  const point = (p: { zh: string; note: string } | undefined): DiagramPoint | null =>
    p && plain(p.zh) ? { zh: plain(p.zh), note: plain(p.note) } : null;
  const tagged = (t: { tag: string; zh: string } | undefined): DiagramTagged | null =>
    t && plain(t.zh) ? { tag: plain(t.tag), zh: plain(t.zh) } : null;
  switch (d.kind) {
    case "timeline": {
      const start = point(d.start);
      const end = point(d.end);
      const span = plain(d.span);
      return start && end && span ? { kind: "timeline", caption, start, end, span } : null;
    }
    case "lanes": {
      const who = plain(d.who);
      const rows = d.rows.map(tagged).filter((r): r is DiagramTagged => !!r);
      return who && rows.length >= 2 ? { kind: "lanes", caption, who, rows: rows.slice(0, 2) } : null;
    }
    case "scale": {
      const steps = d.steps
        .filter((s) => plain(s.zh))
        .map((s) => ({ zh: plain(s.zh), note: plain(s.note), on: s.on }))
        .slice(0, LIMIT.steps);
      return steps.length >= 3 ? { kind: "scale", caption, steps } : null;
    }
    case "fork": {
      const start = point(d.start);
      const expected = tagged(d.expected);
      const actual = tagged(d.actual);
      return start && expected && actual ? { kind: "fork", caption, start, expected, actual } : null;
    }
    case "becomes": {
      const start = point(d.start);
      const end = point(d.end);
      return start && end ? { kind: "becomes", caption, start, end } : null;
    }
    default:
      return null;
  }
}

/** The given keys (trimmed, non-empty), or undefined when none — the formula's keys are used then. */
function givenKeys(keys: string[]): string[] | undefined {
  const out = keys.map(plain).filter(Boolean).slice(0, LIMIT.keys);
  return out.length > 0 ? out : undefined;
}

/** A cue's words joined with " · " (the AI may use ・ 、 / or spaces). */
function tidyCue(s: string): string {
  const t = plain(s);
  const sep = /[·・‧•、，,／/|]/.test(t) ? /\s*[·・‧•、，,／/|]\s*/ : /\s+/;
  return t
    .split(sep)
    .map((w) => w.trim())
    .filter(Boolean)
    .join(" · ");
}

function containsAll(text: string, words: readonly string[]): boolean {
  const unique = [...new Set(words)];
  return unique.length > 0 && unique.every((w) => text.includes(w));
}

function tidyDrill(d: GrammarPointReply["drill"], formulaKeys: string[], cap: typeof SPARE = LIMIT): GrammarDrill {
  const items: GrammarDrillItem[] = [];
  const seenItems = new Set<string>();
  for (const it of d.items) {
    const zh = plain(it.zh);
    const cue = tidyCue(it.cue);
    const keys = givenKeys(it.keys);
    if (!zh || !cue || seenItems.has(zh)) continue;
    if (!wordsInOrder(zh, keys ?? formulaKeys)) continue;
    seenItems.add(zh);
    items.push(keys ? { zh, cue, keys } : { zh, cue });
  }

  const rephrase: GrammarDrillRephrase[] = [];
  for (const r of d.rephrase) {
    const from = plain(r.from);
    const to = plain(r.to);
    const keys = givenKeys(r.keys);
    if (!from || !to || from === to) continue;
    if (!wordsInOrder(to, keys ?? formulaKeys)) continue;
    // `from` is the sentence to say again *with* the pattern: it must not already say it.
    if (containsAll(from, formulaKeys) || (keys && containsAll(from, keys))) continue;
    rephrase.push(keys ? { from, to, keys } : { from, to });
  }

  const questions: GrammarDrillQuestion[] = [];
  for (const q of d.questions) {
    const ask = plain(q.ask);
    const answer = plain(q.answer);
    const keys = givenKeys(q.keys);
    if (!ask || !answer) continue;
    if (!wordsInOrder(answer, keys ?? formulaKeys)) continue;
    questions.push(keys ? { ask, answer, keys } : { ask, answer });
  }

  return {
    items: items.slice(0, cap.items),
    rephrase: rephrase.slice(0, cap.rephrase),
    questions: questions.slice(0, cap.questions),
  };
}

function tidyExamples(list: GrammarPointReply["examples"], formulaKeys: string[], cap: typeof SPARE = LIMIT): GrammarExample[] {
  const out: GrammarExample[] = [];
  const seen = new Set<string>();
  for (const e of list) {
    const zh = plain(e.zh);
    if (!zh || seen.has(zh)) continue;
    // No marks: the formula's keys, when the sentence says them in order.
    const given = e.marks.map(plain).filter(Boolean);
    const marks = given.length > 0 ? given : formulaKeys;
    if (!wordsInOrder(zh, marks)) continue;
    seen.add(zh);
    out.push({ zh, marks: [...marks], meaning: plain(e.meaning) });
  }
  return out.slice(0, cap.examples);
}

/** The pattern itself first (main), then the others; one row alone compares nothing. */
function tidyContrasts(list: GrammarPointReply["contrasts"]): GrammarContrast[] {
  const rows: GrammarContrast[] = [];
  const seen = new Set<string>();
  for (const c of list) {
    const pattern = plain(c.pattern);
    const note = plain(c.note);
    if (!pattern || !note || seen.has(pattern)) continue;
    seen.add(pattern);
    rows.push({ pattern, main: c.main, note, example: plain(c.example) });
  }
  if (rows.length < 2) return [];
  const mainAt = Math.max(0, rows.findIndex((c) => c.main));
  const ordered = [rows[mainAt]!, ...rows.filter((_, i) => i !== mainAt)];
  return ordered.slice(0, LIMIT.contrasts).map((c, i) => ({ ...c, main: i === 0 }));
}

/**
 * Reads the AI's answer for the pattern `pattern` into the iOS contract. Broken pieces are dropped (an example whose
 * marks are not in its sentence in order, a drill sentence without the pattern's words in order, a rephrase whose
 * `from` already says the pattern, a diagram missing a field its kind needs → null). Returns null when the page would
 * not stand: no key in the formula, fewer than 2 examples, or fewer than 4 drill sentences.
 */
export function parseGrammarPoint(raw: unknown, pattern: string, opts: { spare?: boolean } = {}): GrammarPoint | null {
  const cap = opts.spare ? SPARE : LIMIT;
  const r = GrammarPointReplySchema.safeParse(raw);
  if (!r.success) return null;
  const d = r.data;

  const name = plain(pattern) || plain(d.pattern);
  if (!name) return null;

  const formula = tidyParts(d.formula);
  const formulaKeys = formula.filter((p) => p.kind === "key").map((p) => p.text);
  if (formulaKeys.length === 0) return null;

  const examples = tidyExamples(d.examples, formulaKeys, cap);
  if (examples.length < MIN_EXAMPLES) return null;

  const drill = tidyDrill(d.drill, formulaKeys, cap);
  if (drill.items.length < MIN_ITEMS) return null;

  const id = d.id.trim().toLowerCase();
  const register = (GRAMMAR_REGISTERS as readonly string[]).includes(d.register)
    ? (d.register as GrammarRegister)
    : "none";

  const forms: GrammarForm[] = [];
  for (const f of d.forms) {
    const label = plain(f.label);
    const parts = tidyParts(f.parts);
    if (!label || parts.length === 0) continue;
    forms.push({ label, parts, example: plain(f.example) });
  }

  const points: string[] = [];
  for (const p of d.points) {
    const t = marked(p, 2);
    if (t && !points.includes(t)) points.push(t);
  }

  const mistakes: GrammarMistake[] = [];
  for (const m of d.mistakes) {
    const wrong = plain(m.wrong);
    const right = plain(m.right);
    const why = plain(m.why);
    if (wrong && right && why && wrong !== right) mistakes.push({ wrong, right, why });
  }

  return {
    id: ID_RE.test(id) ? id : grammarPointId(name),
    pattern: name,
    pinyin: plain(d.pinyin),
    level: clampLevel(d.level),
    register,
    formula,
    gist: marked(d.gist, 1),
    diagram: tidyDiagram(d.diagram),
    diagramNote: plain(d.diagramNote || d.diagram_note),
    forms: forms.slice(0, LIMIT.forms),
    examples,
    points: points.slice(0, LIMIT.points),
    contrasts: tidyContrasts(d.contrasts),
    mistakes: mistakes.slice(0, LIMIT.mistakes),
    drill,
  };
}

/** The AI's word cuts (`segs`): each line's words, keyed by the line's letters (`known-check.ts` reads them). */
export function grammarSegs(raw: unknown): string[][] {
  const r = GrammarPointReplySchema.safeParse(raw);
  if (!r.success) return [];
  return r.data.segs.map((line) => line.split(/\s+/).filter(Boolean)).filter((w) => w.length > 0);
}
