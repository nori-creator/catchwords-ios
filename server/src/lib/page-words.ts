/**
 * **文字で撮る単語帳: 頁の文字から覚える語を1語ずつ出す**（オーナー決定 2026-11-28〜29）。
 *
 * 端末が写真の文字を読み（Vision の文字認識。頁の写真はサーバーに送らない）、読んだ文字だけをここへ送る。
 * AI に「1行に1語」で書かせ、1行書き終わるたびに確かめて1語ずつアプリへ流す（`readPageWords`）。
 * アプリは届いた順に写真の下の一覧に1行ずつ足す — 1語ずつ出る動きは演出ではなく、本当に届いた順。
 *
 * 決まり（CLAUDE.md「文字で撮る単語帳に絞る」）:
 * - 1回で読むのは **30語**まで。続きは「続きを読む」で、同じ頁の続き（`next` の位置）から。
 * - 読む順は頁の上から下・左から右（端末が並べた順）。
 * - 文法の語（的・了・嗎…）・代名詞（我・你…）・数・ピンイン・英語は出さない。同じ語は1回。
 * - 固有名詞は「名」（アプリは最初から外しておく）。
 * - 無料の人は1日 **60語**まで（写真の撮影とは別に数える。Pro は無制限）。
 *
 * ここは AI と DB に触らない部分（組み立て・読み分け・位置探し）。呼ぶ口は `page-words.functions.ts`。
 */
import { pinyinToZhuyin } from "./pinyin-zhuyin";

/** 1回で読む語の数（オーナー決定 2026-11-29「1回30」）。 */
export const PAGE_READ_MAX = 30;
/** 無料の人が1日に読める語の数（オーナー決定 2026-11-29「1日60」）。台湾の日付で数える。 */
export const FREE_PAGE_WORDS_PER_DAY = 60;
/**
 * 送ってよい頁の文字の長さ。教科書の1頁は字だけなら多くても 1,500 字ほどだが、端末はピンインと英語も読む
 * （生詞の表は1語 40〜80 字）ので見開きでも入る長さ。AI に見せるのは `PAGE_WINDOW` ずつ。
 */
export const PAGE_TEXT_MAX = 20000;
/** 1回の AI に見せる長さ。30語は 200〜500 字に収まるので、その先は読ませない（費用と速さ）。 */
export const PAGE_WINDOW = 1200;
/** 無料の人の上限に届いた時の印（`native-fn.ts` で 429、iOS は上限の文を出す）。 */
export const PAGE_WORDS_LIMIT_CODE = "PAGE_WORDS_DAILY";

export type PageWordKind = "word" | "name";

/** アプリへ流す1行。`at` は送られた文字（行をつないだ物）の中の位置。 */
export type PageWordEvent =
  | { t: "word"; w: string; p: string; z: string; m: string; k: PageWordKind; at: number }
  | { t: "done"; next: number | null; n: number; left: number | null }
  | { t: "error"; message: string };

/** 1語として出さない語: 文法の語と代名詞（オーナー「的・了・嗎・我・你」）。 */
const NOT_A_WORD = new Set([
  "的", "了", "嗎", "呢", "吧", "啊", "呀", "嘛", "喔", "哦", "著", "得", "地", "之",
  "我", "你", "妳", "您", "他", "她", "它", "牠", "我們", "你們", "妳們", "他們", "她們", "它們", "咱們",
]);

const HAN = /^[\p{Script=Han}]+$/u;
/** 数だけの語（「三十」「兩百」「二〇二五」）。 */
const NUMERAL = /^[〇零一二兩三四五六七八九十百千萬億幾]+$/u;

/** 出してよい語か（漢字だけ・数でない・文法の語でない・長すぎない）。 */
export function isPageWord(w: string): boolean {
  if (!w || w.length > 8) return false;
  if (!HAN.test(w)) return false;
  if (NUMERAL.test(w)) return false;
  return !NOT_A_WORD.has(w);
}

/** AI の1行 `語<TAB>ピンイン<TAB>意味<TAB>種類` を読む。形が違う行は `null`。 */
export function parsePageWordLine(
  line: string,
): { w: string; pinyin: string; meaning: string; kind: PageWordKind } | null {
  const raw = line.replace(/\r/g, "").trim();
  if (!raw) return null;
  // タブが空白に化けた返事（「減少  jiǎn shǎo  減らす  語」）も読む: 2つ以上の空白か「|」で区切る。
  const parts = (raw.includes("\t") ? raw.split("\t") : raw.split(/\s{2,}|\s*\|\s*/)).map((s) => s.trim());
  if (parts.length < 3) return null;
  const w = parts[0].replace(/^[-*・\d.、\s]+/u, "").trim();
  const pinyin = parts[1] ?? "";
  const meaning = (parts[2] ?? "").trim();
  const kindRaw = (parts[3] ?? "").trim();
  if (!w || !meaning) return null;
  const kind: PageWordKind = /^(名|固有|name|proper)/i.test(kindRaw) ? "name" : "word";
  return { w, pinyin, meaning: meaning.slice(0, 60), kind };
}

/**
 * 送られた文字の中で、語が出てくる位置。**AI に見せた窓（`start`〜`end`）の中だけ**を探す — 窓の外の同じ語
 * （教科書は練習問題で同じ語がまた出る）に飛ぶと、「続きを読む」の位置がそこまで進み、間を読み飛ばす。
 * 読む順を守るため、まず今の位置（`cursor`）から先を、無ければ窓の頭から探す。無い語（AI が作った・言い換えた
 * 語）は `-1`。
 */
export function locatePageWord(text: string, w: string, cursor: number, start = 0, end = text.length): number {
  const lo = Math.max(0, start);
  const hi = Math.min(text.length, end);
  const fits = (at: number) => at >= lo && at + w.length <= hi;
  const ahead = text.indexOf(w, Math.max(lo, cursor));
  if (ahead >= 0 && fits(ahead)) return ahead;
  const first = text.indexOf(w, lo);
  return first >= 0 && fits(first) ? first : -1;
}

/**
 * AI に見せる窓: `from` から `PAGE_WINDOW` 字。頁の途中で切る時は、行の途中で語を割らないよう、窓の後ろの方に
 * ある最後の改行で切る（`cut` = 行の切れ目で切れた）。
 */
export function pageWindowRange(text: string, from: number): { start: number; end: number; cut: boolean } {
  const start = Math.min(Math.max(0, from), text.length);
  const end = Math.min(text.length, start + PAGE_WINDOW);
  if (end >= text.length) return { start, end, cut: false };
  const nl = text.lastIndexOf("\n", end - 1);
  if (nl > start + PAGE_WINDOW * 0.6) return { start, end: nl + 1, cut: true };
  return { start, end, cut: false };
}

export function pageWindow(text: string, from: number): string {
  const r = pageWindowRange(text, from);
  return text.slice(r.start, r.end);
}

/** AI への指示。読む人の言語の名前と、言語を混ぜない決まり（`explanationLanguageRule`）を入れる。 */
export function buildPageWordsPrompt(opts: {
  window: string;
  max: number;
  readerName: string;
  languageRule: string;
  /** もう一覧にある語（同じ頁の前の回に出した）。窓に出てくる物だけ書く。 */
  skip?: ReadonlyArray<string>;
}): string {
  const skip = (opts.skip ?? []).filter((w) => opts.window.includes(w)).slice(0, 120);
  const skipLine = skip.length ? `\n- 次の語はもう出したので書かない: ${skip.join("、")}` : "";
  return `あなたは台湾華語を学ぶ人のための単語帳を作る係です。学習者が教科書などの頁を撮り、端末の文字認識で読んだ文字が下にあります（頁の上から下・左から右の順）。
この文字から、学習者が覚える語を、出てくる順に、1行に1語ずつ書いてください。

1行の形: 語<TAB>ピンイン<TAB>意味<TAB>種類
- 語: 頁に書いてある通りの字（繁体字）。辞書の見出しになる単位で区切る（句・文にしない。2語の熟語は分けない）。
- ピンイン: 台湾の読み、声調記号つき、音節の間に空白（例: jiǎn shǎo）。
- 意味: ${opts.readerName}で、短く（1〜4語）。
- 種類: 一般の語は「語」、人名・地名・店名・団体名・作品名などの固有名詞は「名」。
- 書かない物: 的・了・嗎・呢・吧・著 などの文法の語、我・你・他 などの代名詞、数（一・三十・2025 など）、ピンイン・注音・英字、記号、文字認識の読み違いで意味の通らない字。
- 同じ語は1回だけ。
- 最大 ${opts.max} 行。それより多くは書かない。${skipLine}
- 番号・説明・前置き・後書きは書かない。
${opts.languageRule}

頁の文字:
${opts.window}`;
}

/** 読みを整える: ピンインは声調記号の形、注音はピンインから。読めなければ空。 */
export function readingsOf(pinyin: string): { pinyin: string; zhuyin: string } {
  const p = (pinyin ?? "").trim();
  const z = p ? pinyinToZhuyin(p) : null;
  return { pinyin: z ? p : "", zhuyin: z ?? "" };
}

/**
 * **AI の文字の流れ → アプリへ流す行。** 1行書き終わるたびに確かめ、通った語だけを出す。
 * `max` 語で止める（その先は AI に書かせない: `stop()`）。終わりに `done`（続きの位置・出した数）。
 *
 * - `fixReading(headword, {pinyin, reading_zhuyin})` は台湾の読みに直す（`correctTaiwanReading`）。
 * - `skip` はもう一覧にある語（同じ頁の前の回）。出さず、30語にも 1日の数にも数えない。
 * - AI の流れが失敗したら `chunks` が投げる（呼ぶ側が `error` の行にする）。
 */
export async function* pageWordEvents(opts: {
  chunks: AsyncIterable<string>;
  text: string;
  from: number;
  max: number;
  skip?: ReadonlyArray<string>;
  left: number | null;
  stop: () => void;
  fixReading: (headword: string, item: { pinyin: string; reading_zhuyin: string }) => {
    pinyin: string;
    reading_zhuyin: string;
  };
}): AsyncGenerator<PageWordEvent> {
  const seen = new Set<string>(opts.skip ?? []);
  const win = pageWindowRange(opts.text, opts.from);
  let buffer = "";
  let cursor = win.start;
  let lastEnd = cursor;
  let n = 0;
  let stopped = false;

  const take = (line: string): PageWordEvent | null => {
    const parsed = parsePageWordLine(line);
    if (!parsed || !isPageWord(parsed.w) || seen.has(parsed.w)) return null;
    const at = locatePageWord(opts.text, parsed.w, cursor, win.start, win.end);
    if (at < 0) return null;
    seen.add(parsed.w);
    if (at >= cursor) cursor = at + parsed.w.length;
    lastEnd = Math.max(lastEnd, at + parsed.w.length);
    const base = readingsOf(parsed.pinyin);
    const fixed = opts.fixReading(parsed.w, { pinyin: base.pinyin, reading_zhuyin: base.zhuyin });
    n++;
    return {
      t: "word",
      w: parsed.w,
      p: fixed.pinyin ?? "",
      z: fixed.reading_zhuyin ?? "",
      m: parsed.meaning,
      k: parsed.kind,
      at,
    };
  };

  for await (const chunk of opts.chunks) {
    buffer += chunk;
    let nl: number;
    while ((nl = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, nl);
      buffer = buffer.slice(nl + 1);
      const ev = take(line);
      if (ev) {
        yield ev;
        if (n >= opts.max) {
          stopped = true;
          opts.stop();
          break;
        }
      }
    }
    if (stopped) break;
  }
  if (!stopped && buffer.trim()) {
    const ev = take(buffer);
    if (ev) yield ev;
    if (n >= opts.max) stopped = true;
  }
  // 続きの位置: 30語で止めた時は最後の語の後から。AI が窓を書き終えた時は、窓の外に字が残っていれば窓の後から
  // （行の切れ目で切れていない窓は、境目の語を割らないよう少し戻す。重なった語は次の回の `skip` で落ちる）。
  const han = (from: number) => /\p{Script=Han}/u.test(opts.text.slice(from));
  let next: number | null = null;
  if (stopped) {
    next = han(lastEnd) ? lastEnd : null;
  } else if (win.end < opts.text.length) {
    const after = win.cut ? win.end : Math.max(lastEnd, win.end - 8);
    next = han(after) ? after : null;
  }
  const left = opts.left === null ? null : Math.max(0, opts.left - n);
  yield { t: "done", next, n, left };
}

/** その日に読んだ語の数（`usage_events` の `page_words` 行の `meta.words` の合計）。 */
export function wordsReadToday(rows: ReadonlyArray<{ meta?: unknown }>): number {
  let sum = 0;
  for (const r of rows) {
    const m = r.meta as { words?: unknown } | null | undefined;
    const v = typeof m?.words === "number" ? m.words : Number(m?.words);
    if (Number.isFinite(v) && v > 0) sum += Math.floor(v);
  }
  return sum;
}
