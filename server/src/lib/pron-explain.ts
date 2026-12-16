import { z } from "zod";
import { keepReaderLanguage } from "./meaning-language";
import type { ExplainLang } from "./explain-languages";

/**
 * **発音の「説明する AI」**（`explainPronunciation`、`pron-explain.functions.ts`）の決まり。外の世界に触れない。
 *
 * ## なぜ（発音機能の再設計 12/7 の柱1・順7、オーナー 12/7「3. はい」）
 * 測るのは端末（声調の判定・AI の耳・合格ライン）、言葉にするのはサーバーの文章の AI。声を文章の AI に聞かせて
 * 採点させると決まり文句の診断を返す、という研究があるので、**AI には端末で測った数だけを渡す**。声は送らない。
 * 渡すのは、練習した語とその読み、音節ごとの声調（辞書・この語で言う声調・聞こえた声調）とその声調らしさ、
 * 点数、直す所（種類・音節・あなたの数・台湾の人の数）、確かめた原因。週のまとめは、その週の数の合計だけ。
 *
 * - `try`: 1回の発音の後に「AI に説明してもらう」を押した時。次にどう言うかの1文と、なぜの1文。
 * - `week`: 毎日の発音練習の「今週のまとめ」。良くなった所・今いちばん直す所・なぜ・今週やる事と練習1つ。
 *
 * AI は**数から言える事だけ**を書く（新しい数・新しい間違いを作らない、点を付け直さない）。台湾で区別しない音
 * （zh/z・ch/c・sh/s・-n/-ng・-in/-ing）は直させない。会話の第3声は低く抑える形が正しい（上げさせない）。
 */

export const PRON_SKILLS = ["tone", "sandhi", "consonant", "vowel", "stress", "rhythm"] as const;
export type PronSkill = (typeof PRON_SKILLS)[number];

/** iOS の `SpeakIssue.Kind` と同じ名前。 */
export const PRON_ISSUE_KINDS = [
  "pitchLow",
  "pitchHigh",
  "riseShort",
  "riseWrongWay",
  "fallShort",
  "startLow",
  "notLowEnough",
  "tailRise",
  "notLevel",
  "sandhi33",
  "followShape",
  "neutralLong",
  "syllableLong",
  "syllableShort",
  "tempoSlow",
  "tempoFast",
  "louder",
  "softer",
  "breathShort",
  "breathLong",
  "consonantSound",
  "vowelSound",
] as const;
export type PronIssueKind = (typeof PRON_ISSUE_KINDS)[number];

/** iOS の `ToneTriage.Cause` と同じ名前（声調の間違いの原因を確かめた時）。 */
export const PRON_CAUSES = ["memory", "rule", "hearing", "saying"] as const;

/** 週のまとめが勧められる練習（iOS が名前とボタンを出す。AI は名前を書かない）。 */
export const PRON_PRACTICES = [
  "tone_pair",
  "tone_rule",
  "tone_say",
  "contrast",
  "trace",
  "sentence",
  "memory",
  "checkup",
] as const;
export type PronPractice = (typeof PRON_PRACTICES)[number];

const Tone = z.number().int().min(0).max(5);
const FullTone = z.number().int().min(1).max(4);
const Score = z.number().int().min(0).max(100);

const Syllable = z.object({
  char: z.string().min(1).max(2),
  pinyin: z.string().max(10),
  /** 辞書の声調（0 と 5 は軽声）。 */
  written: Tone,
  /** この語の中で台湾の人が言う声調（変調の後）。 */
  said: Tone,
  /** 判定がいちばんそれらしいとした声調（測れなかった音節は null）。 */
  heard: Tone.nullable(),
  /** 言うべき声調らしさ 0〜1（判定の確率）。 */
  chance: z.number().min(0).max(1).nullable(),
});

const Issue = z.object({
  kind: z.enum(PRON_ISSUE_KINDS),
  /** 0 から数えた音節。語全体の事は null。 */
  syllable: z.number().int().min(0).max(11).nullable(),
  mine: z.number().finite(),
  model: z.number().finite(),
});

export const PronTryInput = z.object({
  kind: z.literal("try"),
  word: z.string().min(1).max(12),
  syllables: z.array(Syllable).min(1).max(12),
  score: Score,
  /** 端末の音声認識に「その語」と伝わったか（認識の結果が無い時は null）。 */
  understood: z.boolean().nullable(),
  issues: z.array(Issue).max(3),
  /** 確かめた声調の間違いの原因（確かめていなければ null）。 */
  cause: z.enum(PRON_CAUSES).nullable(),
});

const SkillWeek = z.object({ skill: z.enum(PRON_SKILLS), now: Score.nullable(), before: Score.nullable() });

export const PronWeekInput = z.object({
  kind: z.literal("week"),
  /** 練習した日（直近7日）。 */
  days: z.number().int().min(0).max(7),
  /** 言った回数（直近7日）。 */
  tries: z.number().int().min(0).max(100_000),
  skills: z.array(SkillWeek).max(6),
  /** 別の声調に聞こえた音節: 言うべき声調 → 聞こえた声調、回数。多い順。 */
  slips: z.array(z.object({ wanted: FullTone, heard: FullTone, count: z.number().int().min(1) })).max(5),
  /** 直す所の種類の回数。多い順。 */
  issues: z.array(z.object({ kind: z.enum(PRON_ISSUE_KINDS), count: z.number().int().min(1) })).max(5),
  /** 聞き分けで取り違えた2つの声調と、その割合（0〜1）。 */
  listening: z
    .array(z.object({ a: FullTone, b: FullTone, wrong: z.number().min(0).max(1) }))
    .max(3),
  /** 文を読む: 平均の速さ（音節/秒）と1文の間の回数。 */
  sentence: z.object({ rate: z.number().min(0).max(20), pauses: z.number().min(0).max(50) }).nullable(),
  /** 通じた回数 / 認識の結果があった回数。 */
  understood: z.object({ yes: z.number().int().min(0), of: z.number().int().min(0) }).nullable(),
});

export const PronExplainInput = z.discriminatedUnion("kind", [PronTryInput, PronWeekInput]);
export type PronTryFacts = z.infer<typeof PronTryInput>;
export type PronWeekFacts = z.infer<typeof PronWeekInput>;
export type PronExplainFacts = z.infer<typeof PronExplainInput>;

export type PronTryExplanation = { kind: "try"; advice: string; why: string };
export type PronWeekExplanation = {
  kind: "week";
  good: string;
  focus: string;
  why: string;
  plan: string;
  practice: PronPractice | null;
};
export type PronExplanation = PronTryExplanation | PronWeekExplanation;

// MARK: - Facts in words (the prompt reads them as a list, not as raw JSON)

const TONE_NAME: Record<number, string> = { 0: "軽声", 1: "第1声", 2: "第2声", 3: "第3声", 4: "第4声", 5: "軽声" };

const SKILL_NAME: Record<PronSkill, string> = {
  tone: "声調",
  sandhi: "変調・軽声",
  consonant: "子音",
  vowel: "母音",
  stress: "強弱",
  rhythm: "リズム",
};

/** 種類ごとの意味と数の単位（iOS の `SpeakIssue.unit`）。 */
const ISSUE_TEXT: Record<PronIssueKind, { what: string; unit: string }> = {
  pitchLow: { what: "高さが低すぎる", unit: "声の高さの段（1〜5）" },
  pitchHigh: { what: "高さが高すぎる", unit: "声の高さの段（1〜5）" },
  riseShort: { what: "上がりが足りない", unit: "上がった段" },
  riseWrongWay: { what: "上がるはずが下がっている", unit: "上がった段" },
  fallShort: { what: "下がりが足りない", unit: "下がった段" },
  startLow: { what: "第4声の始まりが低い", unit: "声の高さの段（1〜5）" },
  notLowEnough: { what: "第3声が低く下がりきらない", unit: "いちばん低い所の段" },
  tailRise: { what: "第3声の終わりが上がっている", unit: "上がった段" },
  notLevel: { what: "第1声が平らでない（動いている）", unit: "動いた段" },
  sandhi33: { what: "3声＋3声の前の字を第2声に変えていない", unit: "上がった段" },
  followShape: { what: "声の動き方が台湾の人と違う", unit: "動いた段" },
  neutralLong: { what: "軽声の音節が長すぎる", unit: "語の中の長さの割合" },
  syllableLong: { what: "音節が長すぎる", unit: "語の中の長さの割合" },
  syllableShort: { what: "音節が短すぎる", unit: "語の中の長さの割合" },
  tempoSlow: { what: "語全体がゆっくりすぎる", unit: "秒" },
  tempoFast: { what: "語全体が速すぎる", unit: "秒" },
  louder: { what: "その音節が強すぎる", unit: "dB" },
  softer: { what: "その音節が弱すぎる", unit: "dB" },
  breathShort: { what: "子音の息が短い（有気音の息が足りない）", unit: "ミリ秒" },
  breathLong: { what: "子音の息が長い（無気音に息が出ている）", unit: "ミリ秒" },
  consonantSound: { what: "子音が別の音に聞こえる", unit: "その音らしさ 0〜1" },
  vowelSound: { what: "母音が別の音に聞こえる", unit: "その音らしさ 0〜1" },
};

const CAUSE_TEXT: Record<(typeof PRON_CAUSES)[number], string> = {
  memory: "その語の声調を覚え違えている（辞書の声調を答えられなかった）",
  rule: "変調のルールを使っていない（辞書どおりに言った）",
  hearing: "その2つの声調がまだ聞き分けられていない",
  saying: "声調は分かって聞こえているが、声の動かし方がまだ",
};

const PRACTICE_TEXT: Record<PronPractice, string> = {
  tone_pair: "2つの声調の聞き分けの練習（取り違えている2つだけを10問）",
  tone_rule: "変調の練習（3声＋3声・一・不）",
  tone_say: "声の動かし方の練習（手本のすぐ後にまねて言う）",
  contrast: "言い分け（声調だけ違う2語を言い分ける）",
  trace: "指でなぞって言う（声調の線をなぞりながら言う）",
  sentence: "文を読む（例文を声に出して読み、速さと間を見る）",
  memory: "声調の記憶（語の声調を思い出す）",
  checkup: "発音の健康診断（約3分で声調ごとに 聞く・言う・覚えている を測る）",
};

function round(x: number, digits = 2): string {
  const f = 10 ** digits;
  return String(Math.round(x * f) / f);
}

/** 1回の発音の事実を、指示文に入れる箇条書きに。 */
export function tryFactLines(f: PronTryFacts): string[] {
  const lines: string[] = [];
  const reading = f.syllables.map((s) => s.pinyin).join(" ");
  lines.push(`語: ${f.word}（${reading}）`);
  lines.push("音節:");
  f.syllables.forEach((s, i) => {
    const parts = [`${i + 1}. ${s.char} ${s.pinyin} — 辞書の声調 ${TONE_NAME[s.written]}`];
    if (s.said !== s.written) parts.push(`この語の中では ${TONE_NAME[s.said]} で言う（変調）`);
    if (s.heard != null) parts.push(`聞こえた声調 ${TONE_NAME[s.heard]}`);
    if (s.chance != null) parts.push(`言うべき声調らしさ ${round(s.chance)}`);
    lines.push(parts.join("、"));
  });
  lines.push(`点数: ${f.score}（100 が台湾の人の範囲）`);
  lines.push(
    f.understood == null
      ? "端末の音声認識: 結果なし"
      : f.understood
        ? "端末の音声認識: その語と聞き取れた（通じた）"
        : "端末の音声認識: その語と聞き取れなかった",
  );
  if (f.issues.length === 0) {
    lines.push("直す所: なし（どの音節も台湾の人の範囲）");
  } else {
    lines.push("直す所（大事な順）:");
    for (const issue of f.issues) {
      const t = ISSUE_TEXT[issue.kind];
      const where = issue.syllable == null ? "語全体" : `${issue.syllable + 1}音節目`;
      lines.push(`- ${where}: ${t.what}（あなた ${round(issue.mine)}、台湾の人 ${round(issue.model)}。単位: ${t.unit}）`);
    }
  }
  if (f.cause) lines.push(`確かめた原因: ${CAUSE_TEXT[f.cause]}`);
  return lines;
}

/** 1週間の事実を箇条書きに。 */
export function weekFactLines(f: PronWeekFacts): string[] {
  const lines: string[] = [];
  lines.push(`練習した日: 直近7日のうち ${f.days} 日、言った回数 ${f.tries} 回`);
  const skills = f.skills.filter((s) => s.now != null || s.before != null);
  if (skills.length > 0) {
    lines.push("要素ごとの点（0〜100。100 が台湾の人の範囲。今週 / 先週）:");
    for (const s of skills) {
      lines.push(`- ${SKILL_NAME[s.skill]}: ${s.now ?? "なし"} / ${s.before ?? "なし"}`);
    }
  }
  if (f.slips.length > 0) {
    lines.push("別の声調に聞こえた音節（多い順）:");
    for (const s of f.slips) lines.push(`- ${TONE_NAME[s.wanted]} のはずが ${TONE_NAME[s.heard]} に: ${s.count} 回`);
  }
  if (f.issues.length > 0) {
    lines.push("直す所の種類（多い順）:");
    for (const i of f.issues) lines.push(`- ${ISSUE_TEXT[i.kind].what}: ${i.count} 回`);
  }
  if (f.listening.length > 0) {
    lines.push("聞き分けで取り違えた声調:");
    for (const l of f.listening) {
      lines.push(`- ${TONE_NAME[l.a]} と ${TONE_NAME[l.b]}: ${Math.round(l.wrong * 100)}% 取り違え`);
    }
  }
  if (f.sentence) {
    lines.push(
      `文を読む: 平均の速さ ${round(f.sentence.rate, 1)} 音節/秒（台湾の人はふつう 4.0〜5.3）、` +
        `1文の途中の間 平均 ${round(f.sentence.pauses, 1)} 回`,
    );
  }
  if (f.understood && f.understood.of > 0) {
    lines.push(`通じた回数: ${f.understood.yes} / ${f.understood.of}`);
  }
  return lines;
}

// MARK: - The prompt

/** 台湾華語の基準（どちらの指示にも入れる）。 */
const TAIWAN_RULES = [
  "- 基準は台湾華語。会話の第3声は「低く抑える」形が正しい。第3声の終わりを上げるよう勧めない。",
  "- zh と z、ch と c、sh と s、-n と -ng、-in と -ing の違いは台湾ではふつう区別しないので、直させない。",
  "- 3声＋3声 は前の字を第2声で言う。「一」「不」も後ろの声調で変わる。",
].join("\n");

const COMMON_RULES = [
  "- 下の数は、端末が声から測った物です。あなたは声を聞いていません。数から言える事だけを書く。",
  "- 新しい数・下に無い間違い・点数を作らない。点を付け直さない。下の数を書き写して並べない（言葉で言う）。",
  "- 専門用語（音素・ピッチ・フォルマント など）を使わない。声調は「第1声」「第2声」…と書く。",
  "- 励ましの決まり文句・絵文字・Markdown（** や #）を書かない。",
].join("\n");

export function buildPronExplainPrompt(
  facts: PronExplainFacts,
  ctx: { nl: string; langRule: string; maxChars: number },
): string {
  if (facts.kind === "try") {
    return [
      "あなたは台湾華語の発音の先生です。学習者が1つの語を言い、端末がその声を測りました。",
      `その結果から、学習者が次にどう言えばよいかを、${ctx.nl}で短く書いてください。`,
      "",
      "【測った結果】",
      ...tryFactLines(facts),
      "",
      "【決まり】",
      COMMON_RULES,
      TAIWAN_RULES,
      `- advice: 次にどう言うかの1文（${ctx.maxChars}字以内）。直す所がある時は一番大事な1つだけ。どの字を、`,
      "  どう動かすか（高く平らに・下げてから上げずに低く・短く・息を強く など）を具体的に。直す所が無い時は、",
      "  さらに自然にする1つの事か、そのままでよい事を言う。",
      `- why: なぜそうなるか・なぜ大事かの1文（${ctx.maxChars}字以内）。日本語を話す人がつまずく理由や、`,
      "  間違えると別の語に聞こえる事など。数から言えなければ空の文字列。",
      "- 字を指す時は「水（shuǐ）」のように字と読みを一緒に書く。",
      `- ${ctx.langRule}`,
      "",
      'JSON だけを返す: {"advice": "...", "why": "..."}',
    ].join("\n");
  }
  const practices = PRON_PRACTICES.map((p) => `- ${p}: ${PRACTICE_TEXT[p]}`).join("\n");
  return [
    "あなたは台湾華語の発音の先生です。学習者の1週間の発音練習を、端末が測った数でまとめました。",
    `その数から、今週の振り返りと次の1週間にやる事を、${ctx.nl}で短く書いてください。`,
    "",
    "【1週間の数】",
    ...weekFactLines(facts),
    "",
    "【選べる練習】",
    practices,
    "",
    "【決まり】",
    COMMON_RULES,
    TAIWAN_RULES,
    `- good: 良くなった所・できている所の1文（${ctx.maxChars}字以内）。先週より上がった要素があればそれ。`,
    "  無ければ続けた事を具体的に（日数・回数）。",
    `- focus: 今いちばん直す1つの事の1文（${ctx.maxChars}字以内）。回数の多い間違いから選ぶ。`,
    `- why: なぜそれが大事か・なぜ起きやすいかの1文（${ctx.maxChars}字以内）。`,
    `- plan: 次の1週間にやる事の1文（${ctx.maxChars}字以内）。いつ・何回 など。練習の名前は書かない（画面がボタンで出す）。`,
    "- practice: 上の【選べる練習】から一番効く1つの id。合う物が無ければ null。",
    "  聞き分けで取り違えが多い → tone_pair、変調の間違いが多い → tone_rule、声の動かし方 → tone_say か trace、",
    "  文の速さや間 → sentence。",
    "- 例の語を挙げない（語の字も読みも書かない）。声調は「第3声」のように言葉で言う。",
    `- ${ctx.langRule}`,
    "",
    'JSON だけを返す: {"good": "...", "focus": "...", "why": "...", "plan": "...", "practice": "..." | null}',
  ].join("\n");
}

/** 1文の長さの上限（字数）。日本語・中文は短く、ほかの言語は長め。 */
export function maxCharsFor(reader: ExplainLang | string): number {
  return reader === "ja" || reader === "zh-TW" ? 70 : 180;
}

// MARK: - Checking what the AI wrote

/**
 * 1文を整える: 前後の空白・Markdown の印を落とし、長すぎれば捨てる。読む人の言語でなければ捨てる。
 * `wordChars`（練習した語の字）は言語の確かめから外す — 英語で読む人への文にも「水 (shuǐ)」は出てよい。
 */
export function cleanLine(
  raw: unknown,
  reader: ExplainLang | string,
  max: number,
  opts: { allowEmpty?: boolean; wordChars?: string } = {},
): string | null {
  if (typeof raw !== "string") return opts.allowEmpty && raw == null ? "" : null;
  const s = raw
    .replace(/\*\*|__|`/g, "")
    .replace(/^#+\s*/, "")
    .replace(/\s+/g, " ")
    .trim();
  if (!s) return opts.allowEmpty ? "" : null;
  // 少しの超えは許す（AI は字数を数え違える）。2倍を超えたら使わない。
  if ([...s].length > max * 2) return null;
  const skip = new Set([...(opts.wordChars ?? "")]);
  const probe = [...s].filter((c) => !skip.has(c)).join("");
  if (!keepReaderLanguage(probe, reader)) return null;
  return s;
}

export function parsePronExplanation(
  raw: unknown,
  facts: PronExplainFacts,
  reader: ExplainLang | string,
): PronExplanation | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const max = maxCharsFor(reader);
  if (facts.kind === "try") {
    const wordChars = facts.word + facts.syllables.map((s) => s.char).join("");
    const advice = cleanLine(o.advice, reader, max, { wordChars });
    const why = cleanLine(o.why, reader, max, { wordChars, allowEmpty: true });
    if (!advice || why == null) return null;
    return { kind: "try", advice, why };
  }
  const good = cleanLine(o.good, reader, max);
  const focus = cleanLine(o.focus, reader, max);
  const why = cleanLine(o.why, reader, max, { allowEmpty: true });
  const plan = cleanLine(o.plan, reader, max);
  if (!good || !focus || why == null || !plan) return null;
  const practice = (PRON_PRACTICES as readonly string[]).includes(String(o.practice))
    ? (o.practice as PronPractice)
    : null;
  return { kind: "week", good, focus, why, plan, practice };
}
