import { z } from "zod";
import { fitsReaderLanguage } from "./meaning-language";
import { explainScript, type ExplainLang } from "./explain-languages";

/**
 * **声に出した文の添削**（`checkSpokenSentence`、`spoken-check.functions.ts`）の決まり。外の世界に触れない。
 *
 * ## なぜ（オーナー 2026-12-09）
 * 「ユーザーが言ったことを認識して、それが文法的に語彙的に合ってるかどうか…文法面、語彙面と発音、この3つで
 * フィードバック」「ユーザーがアウトプットしたものを、添削してほしい…どこが間違っていて、文法的な解説、語彙解説、
 * どういうふうに言うと自然かとか解説もしてほしい。必ずその指定のその学習している型を使って言いたい…具体的に添削、
 * わかりやすく詳しく」。
 *
 * 学習（型のドリル・予習と復習のじっくり・文法）で学習者が声に出した文を、端末の音声認識が文字にする。その文字と、
 * 学んでいる型（公式と決まった語）・手本の文・聞かれた質問を受けて、文章の AI が添削する:
 * 言った文 → どこが違うか（文法／語彙、直した形、解説）→ 型の使い方 → 直した文 → もっと自然な言い方と理由。
 *
 * - **声は受け取らない。** 受け取るのは認識された文字（と、認識のほかの候補）だけ。発音は端末が測る。
 * - 音声認識は同じ音の別の字を書く（他／她・在／再・的／得／地）。それは学習者の間違いに数えない。
 * - **添削は2通り**（オーナー 2026-12-10:「その人の文を使った添削と、最も自然な文の添削、2つ乗っけてほしい。その人の
 *   言いたいことを作った文をもとに少し直すものと、その最も自然な言い方とか、その一からネイティブが言うようなもの」）:
 *   `corrected` = 学習者の語と語順をできるだけ残し、間違いの所だけを直した文（型の練習の回は、必ずその型を使う —
 *   12-09 の決まりのまま）。`natural` = 台湾の人が同じ事を言うなら、という文を一から（型にしばらない。型の語が
 *   順に入っているかはここで確かめて `naturalUsesPattern` に書く）。
 * - **書いた文も同じ決まりで添削する**（`mode: "written"`。聽寫の短文・作文）: 音声認識の聞き間違いの決まりを外し、
 *   書かれた字をそのまま読む。
 * - 点数は AI に付けさせない: AI は間違いを1つずつ挙げて重さ（major / minor）を付け、点はここで決まった式で出す
 *   （文章の AI に点を付けさせると、同じ文でも揺れる）。
 */

const Line = (max: number) => z.string().trim().min(1).max(max);

/** 声に出した文の長さの上限（字）。書いた文はこれより長くてよい（`WRITTEN_MAX`）。 */
export const SPOKEN_MAX = 80;
export const WRITTEN_MAX = 120;

export const SpokenCheckInput = z
  .object({
    /** `spoken`: 端末の音声認識が書いた文。`written`: 学習者が打った・書いた文（聞き間違いの決まりを使わない）。 */
    mode: z.enum(["spoken", "written"]).default("spoken"),
    /** 端末の音声認識が書いた文（1番目の候補）。書いた文なら、その文そのもの。 */
    heard: Line(WRITTEN_MAX),
    /** 認識のほかの候補（確からしい順）。 */
    alternatives: z.array(Line(80)).max(4).default([]),
    /** 手本の文（まねる・指定の形で言う）。自分の文で答える時は無い。 */
    expected: Line(WRITTEN_MAX).nullable().default(null),
    /** 学んでいる型（公式）: 「比起 ＋ [名詞A]，更 ＋ 喜歡 ＋ [名詞B]」。 */
    formula: Line(160).nullable().default(null),
    /** 型の決まった語（順に）。 */
    keys: z.array(Line(12)).max(8).default([]),
    /** 聞かれた質問（質問に答える時）。 */
    question: Line(80).nullable().default(null),
    /** 練習している語（単語帳の語）。 */
    headword: Line(12).nullable().default(null),
  })
  .refine((v) => v.mode === "written" || [...v.heard].length <= SPOKEN_MAX, {
    message: "a spoken sentence is at most 80 characters",
    path: ["heard"],
  });
export type SpokenCheckFacts = z.infer<typeof SpokenCheckInput>;

export const SPOKEN_ISSUE_KINDS = ["grammar", "vocabulary"] as const;
export const SPOKEN_ISSUE_LEVELS = ["major", "minor"] as const;
export const SPOKEN_PATTERN_USES = ["right", "wrong", "missing"] as const;

export type SpokenIssue = {
  kind: (typeof SPOKEN_ISSUE_KINDS)[number];
  level: (typeof SPOKEN_ISSUE_LEVELS)[number];
  /** 言った文の中のその部分。 */
  wrong: string;
  /** 直した形。 */
  right: string;
  /** なぜ違うか・どう使うか（読む人の言語）。 */
  why: string;
};

export type SpokenCheck = {
  /** 学習者が言ったと AI が読んだ文（同じ音の字の違いを直した物）。 */
  said: string;
  /** 言いたかった事（読む人の言語、1文）。 */
  intent: string;
  /** 0〜100。間違いの数と重さから（`scoreOf`）。 */
  grammar: number;
  vocabulary: number;
  issues: SpokenIssue[];
  /** 型の使い方。型を渡されなかった時は null。 */
  pattern: { use: (typeof SPOKEN_PATTERN_USES)[number]; note: string } | null;
  /** 質問に答えているか。質問が無い時は null。 */
  answered: boolean | null;
  /** あなたの文を直すと: 学習者の語と語順を残し、間違いの所だけを直した文（型の回は型を使う）。直す所が無ければ null。 */
  corrected: string | null;
  /** ネイティブならこう言う: 台湾の人が同じ事を言うなら、という文（型にしばらない）。corrected（無ければ said）と同じなら null。 */
  natural: string | null;
  naturalWhy: string;
  /** natural に型の決まった語が順に入っているか。natural が無い・型の決まった語が無い時は null。 */
  naturalUsesPattern: boolean | null;
};

const HAN = /[㐀-䶿一-鿿々]/;
const HAN_ALL = /[㐀-䶿一-鿿々]/g;
/** 中国語の文に付く記号（言語の確かめから外す）。 */
const CJK_MARKS = /[「」『』《》〈〉“”‘’，。、：；！？（）()［］\[\]＋+…—\-·・\s]/g;

/** 解説1つの長さの上限（字数）。日本語・中文は短く、ほかの言語は長め。 */
export function maxCharsFor(reader: ExplainLang | string): number {
  return reader === "ja" || reader === "zh-TW" ? 160 : 360;
}

function facts(f: SpokenCheckFacts): string[] {
  const written = f.mode === "written";
  const lines = [written ? `- 学習者が書いた文: ${f.heard}` : `- 音声認識の1番目の候補: ${f.heard}`];
  if (!written && f.alternatives.length) lines.push(`- ほかの候補: ${f.alternatives.join(" ／ ")}`);
  if (f.formula) {
    lines.push(
      `- 学んでいる型: ${f.formula}${f.keys.length ? `（決まった語: ${f.keys.join("・")}）` : ""}`,
    );
  } else if (f.keys.length) {
    lines.push(`- 学んでいる型の決まった語: ${f.keys.join("・")}`);
  }
  if (f.headword) lines.push(`- 練習している語: ${f.headword}`);
  if (f.expected) lines.push(`- 手本の文（学習者はこの文を言おうとした）: ${f.expected}`);
  else lines.push(written ? "- 手本の文は無い（学習者は自分の文を作って書いた）" : "- 手本の文は無い（学習者は自分の文を作って言った）");
  if (f.question) lines.push(`- 聞かれた質問: ${f.question}`);
  return lines;
}

export function buildSpokenCheckPrompt(
  f: SpokenCheckFacts,
  ctx: { nl: string; langRule: string; maxChars: number },
): string {
  const hasPattern = Boolean(f.formula) || f.keys.length > 0;
  const written = f.mode === "written";
  const saidRules = written
    ? [
        "【書いた文を読む】",
        "- 学習者が書いた文を、**そのままの字で** said に書く（直さない・足さない・削らない）。",
        "- 別の字を書いた所（同じ音の別の字: 在／再、的／得／地、做／作 など。存在しない字・簡体字）は、語彙の",
        '  間違い（kind: "vocabulary"、多くは minor）として issues に挙げる。',
        "- 句読点は添削しない。",
      ]
    : [
        "【言った文を決める】",
        "- 音声認識は、同じ音の別の字を書くことがある（他／她／它、在／再、的／得／地、做／作、那／哪 など）。",
        "  声調を無視して同じ音の字の違いは、**学習者の間違いではない**。候補・型・手本・質問から、学習者が言った文を",
        "  決めて said に書く（繁體字）。",
        "- 学習者の発音が少し違うと、認識は**音の近い別の語**を書くこともある。文として意味の通らない所は、音の近い語",
        "  （声調だけ違う・zh／z、ch／c、sh／s、-n／-ng、n／l／r の違い）で、型・手本・質問・前後に合う物があれば、",
        "  学習者はその語を言ったとみなす（それは発音の事で、文法・語彙の間違いではない）。",
        "- 学習者が言っていない語を said に足さない。学習者の間違いを said の中で先に直さない（間違いはそのまま残す）。",
        "  語が抜けた・別の語を言った・語順が違う所は、そのまま said に残して issues に挙げる。",
        "- 発音・声調・句読点・字の書き方は添削しない（発音は端末が別に測る）。",
      ];
  return [
    "あなたは台湾華語（繁體中文・台湾の言い方）を教える、経験の長い先生です。",
    written
      ? "学習者が、学んだ語や型を使って1文を書きました。"
      : "学習者が、学んでいる型を使って1文を声に出して言い、端末の音声認識がそれを文字にしました。",
    `その文を添削してください。解説は${ctx.nl}で、初心者にも分かるように具体的に書きます。`,
    "",
    "【受け取った物】",
    ...facts(f),
    "",
    ...saidRules,
    "",
    "【添削は2通り】",
    "- **corrected（あなたの文を直すと）**: 学習者の文の語と語順を**できるだけそのまま残し**、間違いの所だけを直した1文。",
    "  正しい所には手を付けない（言い換えない・良くしようとしない）。" +
      (hasPattern
        ? "学習者は**「学んでいる型」を使って言おうとしている**ので、corrected は必ずその型を使って書く" +
          "（型を別の言い方に置き換えない。型を使っていない時は、同じ内容をその型に入れる）。"
        : ""),
    "- **natural（ネイティブならこう言う）**: 同じ場面で同じ事を台湾の人が言うなら、という一番自然な1文を**一から**書く。",
    "  学習者の語や語順、学んでいる型にしばられない（その型が一番自然なら、そのまま使ってよい）。",
    "",
    "【添削の決まり】",
    "- **文法を厳しく見る**: 語順、足りない語・余分な語、量詞、了・過・著・在、不・沒、補語（得・到・完・好・起來 など）、",
    "  把・被、介詞（在・跟・對・給・從 など）、組になる語（因為…所以、雖然…但是、不但…而且、即使…也 など）、",
    "  疑問の形（嗎・呢・V不V）、是…的。型に入れる物の品詞・場所・組になる語が合っているかを必ず見る。",
    "- **語彙を厳しく見る**: 意味の合わない語、一緒に使わない組み合わせ（搭配）、場面に合わない硬さ（書き言葉を会話で、",
    "  その逆）、台湾でふつう使わない言い方（視頻 → 影片、土豆 → 馬鈴薯 など。minor）、存在しない語。",
    "- 台湾の人が自然に言う文は直さない。正しい文への好みの言い換えは issues に入れず、natural に書く。",
    "- 間違いが無ければ issues は空の配列、corrected は null。無い間違いを作らない。",
    "- issues は大事な順に4つまで。1つの間違いに1つ:",
    '  - kind: "grammar"（文法）か "vocabulary"（語彙）',
    '  - level: "major"（意味が変わる・通じにくい・はっきりした文法の間違い）か "minor"（通じるが不自然）',
    "  - wrong: said の中のその部分を、そのままの字で（語が足りない時は、入るべき所のすぐ前か後ろの語）",
    "  - right: その部分を直した形（中国語だけ）",
    `  - why: なぜ違うのか、正しくはどう使うのかの解説（${ctx.nl}、${ctx.maxChars}字以内）。文法なら決まりそのもの`,
    "    （何の後に何が来るか・どんな時に使うか）、語彙なら2つの語の意味と使い分けを書く。「不自然です」だけで",
    "    終わらせない。①どこがなぜ違うか ②正しい決まり ③その決まりの短い正しい例（中国語の句）の順に、",
    "    文法の用語を知らない人にも分かる言葉で書く。中国語の語を挙げる時は「」で囲む。",
    hasPattern
      ? '- pattern: 型の使い方。use は "right"（正しく使えた）・"wrong"（使ったが使い方が違う）・"missing"（型を' +
        `使っていない）。note: "wrong" か "missing" の時に、この型で言いたい事をどう言うか（${ctx.nl}、` +
        `${ctx.maxChars}字以内。型のどこに何を入れるかを具体的に）。"right" なら空の文字列。`
      : "- pattern: null。",
    `- intent: 学習者が言いたかった事（${ctx.nl}、1文）。`,
    "- corrected: 上の決まりで間違いを全部直した1文（中国語、繁體字）。直す所が無ければ null。",
    "- natural: 上の決まりで一から書いた1文（中国語、繁體字）。corrected（無ければ said）と同じ文になるなら null。",
    `  naturalWhy: corrected（無ければ said）とどこが違い、なぜその方が自然か（${ctx.nl}、${ctx.maxChars}字以内。`,
    "  台湾の人がどんな場面でそう言うかを具体的に）。natural が null なら空の文字列。",
    f.expected
      ? "- 手本の文と違っていても、正しい文は正しい（手本と違う事だけを理由に間違いにしない）。"
      : "",
    f.question
      ? '- answered: 聞かれた質問に答えていれば true、関係の無い事を言っていれば false。'
      : "- answered: null。",
    "- 励ましの決まり文句・絵文字・Markdown（** や #）を書かない。",
    `- ${ctx.langRule}`,
    "",
    "JSON だけを返す:",
    '{"said": "...", "intent": "...", "issues": [{"kind": "grammar", "level": "major", "wrong": "...", "right": "...", "why": "..."}],',
    ' "pattern": {"use": "right", "note": ""} | null, "answered": true | false | null,',
    ' "corrected": "..." | null, "natural": "..." | null, "naturalWhy": "..."}',
  ]
    .filter((l) => l !== "")
    .join("\n")
    .replace(/\n\n\n+/g, "\n\n");
}

// MARK: - Checking what the AI wrote

/** 1行に整える: 前後の空白・Markdown の印を落とす。 */
function tidy(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  return raw
    .replace(/\*\*|__|`/g, "")
    .replace(/^#+\s*/, "")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * 解説の1つ: 読む人の言語で書かれ、長すぎない物だけ通す。解説は中国語の語を引くので、漢字と中国語の記号を
 * 外した残りで言語を確かめる（繁體中文で読む人には、そのまま確かめる）。
 */
export function cleanNote(
  raw: unknown,
  reader: ExplainLang | string,
  max: number,
  allowEmpty = false,
): string | null {
  if (raw == null && allowEmpty) return "";
  const s = tidy(raw);
  if (s == null) return null;
  if (!s) return allowEmpty ? "" : null;
  // 少しの超えは許す（AI は字数を数え違える）。2倍を超えたら使わない。
  if ([...s].length > max * 2) return null;
  if (explainScript(reader) === "han") return fitsReaderLanguage(s, reader) ? s : null;
  const probe = s.replace(HAN_ALL, "").replace(CJK_MARKS, "");
  // 中国語だけの「解説」は、読む人の言語ではない。
  if ([...probe].length < 2) return null;
  return fitsReaderLanguage(probe, reader) ? s : null;
}

/** 中国語の1文: 漢字があり、かな・ハングルが無く、長すぎない。 */
export function cleanChinese(raw: unknown, max = 80): string | null {
  const s = tidy(raw);
  if (!s || [...s].length > max) return null;
  if (!HAN.test(s) || /[ぁ-ゟァ-ヺ가-힯]/.test(s)) return null;
  return s;
}

const hanOf = (s: string) => (s.match(HAN_ALL) ?? []).join("");

/** 型の決まった語が、この順に文に入っているか（`grammar-points.ts` の `wordsInOrder` と同じ決まり）。 */
export function keysInOrder(sentence: string, keys: readonly string[]): boolean {
  let from = 0;
  for (const k of keys) {
    const at = sentence.indexOf(k, from);
    if (at < 0) return false;
    from = at + k.length;
  }
  return true;
}

/**
 * 間違いの数と重さから点（0〜100）。major 1つ −30、minor 1つ −12。型の使い方が違えば文法は 60 まで、
 * 使っていなければ 40 まで。**数は Claude の案**（先生の点と比べて決め直す）。
 */
export function scoreOf(
  issues: SpokenIssue[],
  kind: SpokenIssue["kind"],
  pattern: SpokenCheck["pattern"] = null,
): number {
  let score = 100;
  for (const i of issues) if (i.kind === kind) score -= i.level === "major" ? 30 : 12;
  if (kind === "grammar" && pattern) {
    if (pattern.use === "wrong") score = Math.min(score, 60);
    if (pattern.use === "missing") score = Math.min(score, 40);
  }
  return Math.max(0, score);
}

export function parseSpokenCheck(
  raw: unknown,
  f: SpokenCheckFacts,
  reader: ExplainLang | string,
): SpokenCheck | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const max = maxCharsFor(reader);

  // 言った文: AI が読み直した物。認識された文と長さが大きく違う時（言っていない事を足した・削った）は、
  // 認識された文のままにする。
  const heardHan = hanOf(f.heard).length;
  // 書いた文は、書かれた字のまま（AI の読み直しを使わない）。
  let said = f.mode === "written" ? f.heard : (cleanChinese(o.said, WRITTEN_MAX) ?? f.heard);
  const saidHan = hanOf(said).length;
  if (heardHan > 0 && (saidHan < heardHan * 0.6 || saidHan > heardHan * 1.5 + 1)) said = f.heard;

  const issues: SpokenIssue[] = [];
  for (const item of Array.isArray(o.issues) ? o.issues.slice(0, 6) : []) {
    if (!item || typeof item !== "object") continue;
    const it = item as Record<string, unknown>;
    const kind = SPOKEN_ISSUE_KINDS.find((k) => k === it.kind);
    const level = SPOKEN_ISSUE_LEVELS.find((k) => k === it.level) ?? "minor";
    const wrong = cleanChinese(it.wrong, 40);
    const right = cleanChinese(it.right, 40);
    const why = cleanNote(it.why, reader, max);
    if (!kind || !wrong || !right || !why || wrong === right) continue;
    // 言った文に無い部分を「間違い」と言う物は使わない（AI が先に直した文を見ている）。
    if (!hanOf(said).includes(hanOf(wrong))) continue;
    issues.push({ kind, level, wrong, right, why });
    if (issues.length === 4) break;
  }

  const hasPattern = Boolean(f.formula) || f.keys.length > 0;
  let pattern: SpokenCheck["pattern"] = null;
  if (hasPattern && o.pattern && typeof o.pattern === "object") {
    const p = o.pattern as Record<string, unknown>;
    const use = SPOKEN_PATTERN_USES.find((k) => k === p.use);
    if (use) {
      const note = use === "right" ? "" : (cleanNote(p.note, reader, max, true) ?? "");
      pattern = { use, note };
    }
  }

  let corrected = cleanChinese(o.corrected, WRITTEN_MAX);
  if (corrected && hanOf(corrected) === hanOf(said)) corrected = null;
  // 間違いを挙げたのに直した文が無い・直した文があるのに間違いが無い: どちらも添削として使えない。
  const needsFix = issues.length > 0 || (pattern != null && pattern.use !== "right");
  if (needsFix && !corrected) return null;
  if (!needsFix) corrected = null;

  let natural = cleanChinese(o.natural, WRITTEN_MAX);
  if (natural && hanOf(natural) === hanOf(corrected ?? said)) natural = null;
  const naturalWhy = natural ? (cleanNote(o.naturalWhy, reader, max, true) ?? "") : "";
  if (natural && !naturalWhy) natural = null;
  const naturalUsesPattern = natural && f.keys.length > 0 ? keysInOrder(natural, f.keys) : null;

  const intent = cleanNote(o.intent, reader, max, true) ?? "";
  const answered = f.question && typeof o.answered === "boolean" ? o.answered : null;

  return {
    said,
    intent,
    grammar: scoreOf(issues, "grammar", pattern),
    vocabulary: scoreOf(issues, "vocabulary"),
    issues,
    pattern,
    answered,
    corrected,
    natural,
    naturalWhy,
    naturalUsesPattern,
  };
}
