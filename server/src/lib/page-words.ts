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
/** 開発者の1回の上限（オーナー 2026-11-30「開発者だから、1回や一日のスキャンの量制限なくして。ただし開発者の私だけ」）。頁全体。 */
export const PAGE_DEV_MAX = 300;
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

/**
 * アプリへ流す1行。`at` は送られた文字（行をつないだ物）の中の位置。`no` は教科書の生詞の表の番号（「01」— 頁に
 * 書いてある通り）。`title` は頁の課の名前（単語帳の名前。文字認識の読み違いを AI が直した物）。`list` はこの頁が
 * 生詞の表だった（例文の語は「例文の言葉も読む」で後から — オーナー 2026-11-30）。
 */
export type PageWordEvent =
  | { t: "word"; w: string; p: string; z: string; m: string; k: PageWordKind; at: number; no?: string }
  | { t: "title"; title: string }
  | { t: "done"; next: number | null; n: number; left: number | null; list?: boolean }
  | { t: "error"; message: string };

/**
 * 何を読むか（オーナー 2026-11-30「単語帳とかみたいのをスキャンしたら…単語帳の見出しをスキャンして、単語帳の単語を優先して
 * スキャンして、また例文を後回しで後から例文もスキャンする」）:
 * - `auto`: 頁が生詞の表なら番号の付いた見出し語だけを番号の順に、そうでなければ頁の語を出てくる順に。
 * - `examples`: 生詞の表の例文・説明の中の語（見出し語はもう読んだ）。
 */
export type PagePass = "auto" | "examples";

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

/** AI の1行 `#<TAB>見出し`（頁の課の名前）を読む。違う行は `null`。 */
export function parsePageTitleLine(line: string): string | null {
  const raw = line.replace(/\r/g, "").trim();
  const m = raw.match(/^#\s*(?:\t|\s{1,}|[:：|])\s*(.+)$/u);
  if (!m) return null;
  const title = m[1].replace(/\s+/g, " ").trim().slice(0, 40);
  return /\p{Script=Han}/u.test(title) ? title : null;
}

/** 生詞の表の番号（「01」「1」「12.」）。番号でなければ空。 */
function entryNumber(raw: string | undefined): string {
  const m = (raw ?? "").trim().match(/^(\d{1,3})[.、．]?$/u);
  return m ? m[1] : "";
}

/** AI の1行 `語<TAB>ピンイン<TAB>意味<TAB>種類<TAB>番号` を読む（番号は無くてよい）。形が違う行は `null`。 */
export function parsePageWordLine(
  line: string,
): { w: string; pinyin: string; meaning: string; kind: PageWordKind; no: string } | null {
  const raw = line.replace(/\r/g, "").trim();
  if (!raw || raw.startsWith("#")) return null;
  // タブが空白に化けた返事（「減少  jiǎn shǎo  減らす  語」）も読む: 2つ以上の空白か「|」で区切る。
  const parts = (raw.includes("\t") ? raw.split("\t") : raw.split(/\s{2,}|\s*\|\s*/)).map((s) => s.trim());
  if (parts.length < 3) return null;
  const w = parts[0].replace(/^[-*・\d.、\s]+/u, "").trim();
  const pinyin = parts[1] ?? "";
  const meaning = (parts[2] ?? "").trim();
  const kindRaw = (parts[3] ?? "").trim();
  if (!w || !meaning) return null;
  const kind: PageWordKind = /^(名|固有|name|proper)/i.test(kindRaw) ? "name" : "word";
  return { w, pinyin, meaning: meaning.slice(0, 60), kind, no: entryNumber(parts[4]) };
}

/**
 * 送られた文字の中で、語が出てくる位置。**AI に見せた窓（`start`〜`end`）の中だけ**を探す — 窓の外の同じ語
 * （教科書は練習問題で同じ語がまた出る）に飛ぶと、「続きを読む」の位置がそこまで進み、間を読み飛ばす。
 * 読む順を守るため、まず今の位置（`cursor`）から先を、無ければ窓の頭から探す。無い語（AI が作った・言い換えた
 * 語）は `-1`。
 */
export function locatePageWord(
  text: string,
  w: string,
  cursor: number,
  start = 0,
  end = text.length,
  /** この位置を含む出方を先に（学習者が押した字 — `tap`）。 */
  cover?: number,
): number {
  const lo = Math.max(0, start);
  const hi = Math.min(text.length, end);
  const fits = (at: number) => at >= lo && at + w.length <= hi;
  if (cover !== undefined) {
    for (let at = text.indexOf(w, lo); at >= 0 && at < hi; at = text.indexOf(w, at + 1)) {
      if (fits(at) && at <= cover && cover < at + w.length) return at;
    }
  }
  const ahead = text.indexOf(w, Math.max(lo, cursor));
  if (ahead >= 0 && fits(ahead)) return ahead;
  const first = text.indexOf(w, lo);
  return first >= 0 && fits(first) ? first : -1;
}

const HAN_CHAR = /\p{Script=Han}/u;

/**
 * **番号の付いた見出し語の場所**（オーナー 2026-12-06「単語の数字が書いてあるのに毎回正しく読み込めない。また例文に線が
 * 引いてあることがよくあります」）: 生詞の表の見出し語は、行の頭（か、見開きで同じ高さの行の続き）に印刷された番号の
 * すぐ後ろにある（「13 渴望 kěwàng」）。見出し語は太い字体で、端末の文字認識がよく読み違える（渴望 → 渦望、惡夢 → 悪夢）
 * ので、字が全部は合わなくても、番号の後ろの漢字の並びが見出し語と同じ長さなら、そこが見出し語の場所。字の合う数が
 * 多い方を選ぶ。窓（`start`〜`end`）の中だけ。無ければ `-1`。
 */
export function locateNumberedWord(text: string, w: string, no: string, start = 0, end = text.length): number {
  const want = Number.parseInt(no, 10);
  if (!Number.isFinite(want) || !w) return -1;
  const lo = Math.max(0, start);
  const hi = Math.min(text.length, end);
  const chars = Array.from(w);
  let best = -1;
  let bestScore = -1;
  const re = /(?<=^|[\n ])(\d{1,3})[.、．]?[ ]{0,2}(?=\p{Script=Han})/gu;
  re.lastIndex = lo;
  for (let m = re.exec(text); m && m.index < hi; m = re.exec(text)) {
    const at = m.index + m[0].length;
    if (Number.parseInt(m[1], 10) !== want) continue;
    // 番号の後ろの漢字の並び（字形の違う字も漢字なので数える）。
    let runEnd = at;
    while (runEnd < hi && HAN_CHAR.test(text[runEnd])) runEnd++;
    const run = Array.from(text.slice(at, runEnd));
    if (run.length !== chars.length) {
      // 文字認識が見出し語の後ろに字を続けて読んだ（「惡夢e」は漢字でないので切れる）時だけ、頭から同じ長さを見る。
      if (run.length < chars.length) continue;
      if (run.slice(0, chars.length).join("") !== w) continue;
    }
    if (at + w.length > hi) continue;
    const score = chars.reduce((n, c, i) => n + (run[i] === c ? 1 : 0), 0);
    // 2字以上の語は1字は合うこと（同じ番号の別の見出し語 — 次の欄の 01 — に付けない）。
    if (score < 1 && chars.length > 1) continue;
    if (score > bestScore) {
      best = at;
      bestScore = score;
    }
  }
  return best;
}

/**
 * 字の多くが合う所（文字認識が1字を読み違えた語）。3字以上の語で、違うのは1字まで。読む順を守るため今の位置
 * （`cursor`）から先を先に。無ければ `-1`。
 */
export function locateNearWord(text: string, w: string, cursor: number, start = 0, end = text.length): number {
  const chars = Array.from(w);
  if (chars.length < 3 || chars.length !== w.length) return -1;
  const lo = Math.max(0, start);
  const hi = Math.min(text.length, end);
  const near = (at: number) => {
    let miss = 0;
    for (let i = 0; i < chars.length; i++) {
      const c = text[at + i];
      if (!HAN_CHAR.test(c)) return false;
      if (c !== chars[i] && ++miss > 1) return false;
    }
    return true;
  };
  const from = Math.max(lo, Math.min(cursor, hi));
  for (let at = from; at + w.length <= hi; at++) if (near(at)) return at;
  for (let at = lo; at < from && at + w.length <= hi; at++) if (near(at)) return at;
  return -1;
}

/**
 * AI に見せる窓: `from` から `PAGE_WINDOW` 字。頁の途中で切る時は、行の途中で語を割らないよう、窓の後ろの方に
 * ある最後の改行で切る（`cut` = 行の切れ目で切れた）。
 */
export function pageWindowRange(text: string, from: number, size = PAGE_WINDOW): { start: number; end: number; cut: boolean } {
  const start = Math.min(Math.max(0, from), text.length);
  const end = Math.min(text.length, start + size);
  if (end >= text.length) return { start, end, cut: false };
  const nl = text.lastIndexOf("\n", end - 1);
  if (nl > start + size * 0.6) return { start, end: nl + 1, cut: true };
  return { start, end, cut: false };
}

/** AI に見せる文字。`size` は窓の長さ（開発者は頁全体）。 */
export function pageWindow(text: string, from: number, size?: number): string {
  const r = pageWindowRange(text, from, size);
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
  pass?: PagePass;
}): string {
  const skip = (opts.skip ?? []).filter((w) => opts.window.includes(w)).slice(0, 120);
  const skipLine = skip.length ? `\n- 次の語はもう出したので書かない: ${skip.join("、")}` : "";
  const pass = opts.pass ?? "auto";
  const what =
    pass === "examples"
      ? `この頁は教科書の生詞の表で、番号の付いた見出し語はもう読みました。今度は**例文・説明の文の中から**、学習者が覚えるとよい語を、出てくる順に、1行に1語ずつ書いてください。番号の列は空にする。`
      : `この文字から、学習者が覚える語を、1行に1語ずつ書いてください。
**まず、この頁が教科書の生詞の表かどうかを見る**（行の頭に番号が付いた見出し語が並び、それぞれに読み・品詞・英語の訳・例文が続く形。例: 「01 刪減 shānjiǎn V to cut…」の次の行に例文）。
- 生詞の表なら: **番号の付いた見出し語だけ**を、番号の順に書く。5列目にその番号（頁に書いてある通り、例: 01）。例文・説明の文の中の語は書かない（後で別に読む）。
  - **番号の付いた見出し語は1つも飛ばさない**（番号が続いていれば、間の番号も必ず書く）。見開きの頁では、左の頁の行と右の頁の行が1行につながっていることがある（「13 渴望 kěwàng … 23 夫妻 fūqī …」）— どちらの見出し語も書く。
  - 見出し語は太い字体で、文字認識がよく読み違える（渴望 → 渦望、惡夢 → 悪夢・恶梦）。**読み違えた見出し語は、番号の後ろの読み・英語の訳から正しい繁体字に直して書く**（字数は変えない）。
- 生詞の表でなければ: 学習者が覚える語を出てくる順に書く。番号の列は空にする。
- 頁の課の名前・題（柱や見出し。例: 「第四課 傳統與現代」）が読み取れれば、**最初の1行に** \`#<TAB>題\` を1行だけ書く（文字認識の読み違い・欠けは、正しい字に直す。番号の「第○課」と題をつなげる）。読み取れなければ書かない。`;
  return `あなたは台湾華語を学ぶ人のための単語帳を作る係です。学習者が教科書などの頁を撮り、端末の文字認識で読んだ文字が下にあります（頁の上から下・左から右の順、1行ずつ）。
${what}

1行の形: 語<TAB>ピンイン<TAB>意味<TAB>種類<TAB>番号
- 語: 頁に書いてある通りの字（繁体字）。辞書の見出しになる単位で区切る（句・文にしない。2語の熟語は分けない）。
- ピンイン: 台湾の読み、声調記号つき、音節の間に空白（例: jiǎn shǎo）。
- 意味: ${opts.readerName}で、短く（1〜4語）。
- 種類: 一般の語は「語」、人名・地名・店名・団体名・作品名などの固有名詞は「名」。
- 書かない物: 的・了・嗎・呢・吧・著 などの文法の語、我・你・他 などの代名詞、数（一・三十・2025 など）、ピンイン・注音・英字、記号、文字認識の読み違いで意味の通らない字（番号の付いた見出し語は除く — 上のとおり直して書く）。
- 同じ語は1回だけ。
- 最大 ${opts.max} 行。それより多くは書かない。${skipLine}
- 前置き・説明・後書きは書かない。
${opts.languageRule}

頁の文字:
${opts.window}`;
}

/**
 * **学習者が写真の上で押した字の語**（オーナー 2026-11-30「文字は認識しといてユーザーがタップしたらそれをスキャンする」）:
 * 押した字を【】で囲んだ行を見せ、その字を含む辞書の見出しの単位の語を1つだけ書かせる。
 */
export function buildTapWordPrompt(opts: { line: string; index: number; readerName: string; languageRule: string }): string {
  const chars = Array.from(opts.line);
  let units = 0;
  let marked = "";
  let done = false;
  for (const ch of chars) {
    if (!done && units <= opts.index && opts.index < units + ch.length) {
      marked += `【${ch}】`;
      done = true;
    } else marked += ch;
    units += ch.length;
  }
  return `あなたは台湾華語を学ぶ人のための単語帳を作る係です。学習者が教科書などの頁の写真で、下の行の【】の字を押しました。
その字を含む、辞書の見出しになる単位の語（句・文にしない）を1つだけ、次の形の1行で書いてください。
語<TAB>ピンイン<TAB>意味<TAB>種類
- 語: 行に書いてある通りの字（繁体字）。【】の字を必ず含む。1字の語ならその1字。
- ピンイン: 台湾の読み、声調記号つき、音節の間に空白。
- 意味: ${opts.readerName}で、短く（1〜4語）。
- 種類: 一般の語は「語」、固有名詞は「名」。
- 1行だけ。前置き・説明は書かない。
${opts.languageRule}

行: ${marked}`;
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
  /** 学習者が押した字（`tap`）: その行（`range`）の中で、その位置を含む語だけ。続きは無い。 */
  tap?: { at: number; range: { start: number; end: number } };
  /** 窓の長さ（開発者は頁全体）。 */
  windowEnd?: number;
}): AsyncGenerator<PageWordEvent> {
  const seen = new Set<string>(opts.skip ?? []);
  const win = opts.tap
    ? { ...opts.tap.range, cut: true }
    : pageWindowRange(opts.text, opts.from, opts.windowEnd ?? PAGE_WINDOW);
  let buffer = "";
  let cursor = win.start;
  let lastEnd = cursor;
  let n = 0;
  let stopped = false;
  let numbered = 0;
  let titled = false;

  const take = (line: string): PageWordEvent | null => {
    if (!titled && !opts.tap) {
      const title = parsePageTitleLine(line);
      if (title) {
        titled = true;
        return { t: "title", title };
      }
    }
    const parsed = parsePageWordLine(line);
    if (!parsed || !isPageWord(parsed.w) || seen.has(parsed.w)) return null;
    // 番号の付いた見出し語は、印刷された番号の後ろ（字を読み違えていても）。例文の中の同じ語には付けない。
    let at = parsed.no && !opts.tap ? locateNumberedWord(opts.text, parsed.w, parsed.no, win.start, win.end) : -1;
    if (at < 0) at = locatePageWord(opts.text, parsed.w, cursor, win.start, win.end, opts.tap?.at);
    if (at < 0 && !opts.tap) at = locateNearWord(opts.text, parsed.w, cursor, win.start, win.end);
    if (at < 0) return null;
    seen.add(parsed.w);
    if (at >= cursor) cursor = at + parsed.w.length;
    lastEnd = Math.max(lastEnd, at + parsed.w.length);
    const base = readingsOf(parsed.pinyin);
    const fixed = opts.fixReading(parsed.w, { pinyin: base.pinyin, reading_zhuyin: base.zhuyin });
    n++;
    if (parsed.no) numbered++;
    return {
      t: "word",
      w: parsed.w,
      p: fixed.pinyin ?? "",
      z: fixed.reading_zhuyin ?? "",
      m: parsed.meaning,
      k: parsed.kind,
      at,
      ...(parsed.no ? { no: parsed.no } : {}),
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
        if (ev.t === "word" && n >= opts.max) {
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
  if (opts.tap) {
    next = null;
  } else if (stopped) {
    next = han(lastEnd) ? lastEnd : null;
  } else if (win.end < opts.text.length) {
    const after = win.cut ? win.end : Math.max(lastEnd, win.end - 8);
    next = han(after) ? after : null;
  }
  const left = opts.left === null ? null : Math.max(0, opts.left - n);
  // 生詞の表: 番号の付いた語が3つ以上（見出し語を先に読んだ — 例文の語は後から）。
  const list = numbered >= 3;
  yield { t: "done", next, n, left, ...(list ? { list: true } : {}) };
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
