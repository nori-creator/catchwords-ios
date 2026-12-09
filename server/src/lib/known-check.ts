/**
 * **点検**: AI が作った中国語の文が「習った語だけ」でできているかを、コードで確かめる。外の世界に触れない。
 *
 * ## なぜ（オーナー 2026-12-09）
 * 「単語の説明とかの例文とか、文法の例文とか本文とかはすべて今までに習った単語や文法を使って…習ったことない単語は
 * 出てこない」「今まで…習ったことある文法語彙に絞って、例文とか問題を作ってほしい。これすごい重要」。
 * それまでは「レベルに合うやさしい語で」という AI へのお願いだけで、作った文を確かめる仕組みが無かった。
 *
 * ## どう確かめるか
 * AI には文と一緒に「語の区切り」を書かせる（中国語は語の間に空白が無いので、区切りを知らないと語を数えられない）。
 * 1. 区切りをつなぐと元の文になるか。ならない区切りは使わず、ここで帳面の語から区切り直す（`breakWords`）。
 * 2. どの語も帳面（`allowed`）にあるか。無い語は、仮に通す語（`assumed`）か、帳面の語だけでできた言い回し
 *    （級の付いた辞書の語そのものではない）か、習った数字の並びでなければ「知らない語」。
 * 3. 隣どうしの区切りをつなぐと、帳面に無い**級の付いた辞書の語**にならないか（馬｜上 → 馬上、開｜心 → 開心）。
 *    細かく割って知らない語を隠す区切りを通さない。級の無い言い回し（不｜是 → 不是）は数えない。
 *
 * 級の付いた語の集まり（`graded`）は呼ぶ側が辞書から引く: `candidates` が、その文で引くべき文字列を返す。
 *
 * **確かめていない文は出さない**（計画 4-D）。型の語が入っているかは `usesPatternKeys`、習っていない型が紛れて
 * いないかは `unlearnedPatterns`（決まった語のある型だけ。語の無い型 — 重ね型・補語 — はコードでは分からない）。
 */

export type KnownSets = {
  /** 帳面: この課までに習った語。 */
  allowed: ReadonlySet<string>;
  /** 級の付いた辞書の語のうち、この文に関わる物（`candidates` を辞書で引いた結果）。 */
  graded: ReadonlySet<string>;
  /** 仮に通す語（帳面が途中から始まる人のための「やさしい基本の語」）。通した語は `assumed` に返す。 */
  assumed?: ReadonlySet<string>;
};

export type KnownCheck = {
  ok: boolean;
  /** 確かめに使った区切り。 */
  tokens: string[];
  /** 帳面に無い語（出てきた順、1回ずつ）。 */
  unknown: string[];
  /** 仮に通した語（出てきた順、1回ずつ）。 */
  assumed: string[];
  /** AI の区切りが元の文と合わず、ここで区切り直した。 */
  resegmented: boolean;
};

/** 1語の長さの上限（字）。これより長い「語」は区切りとして使わない。 */
export const WORD_MAX = 6;

const HAN = /[㐀-䶿一-鿿々〇]/;
/** 文の中の、語ではない物（句読点・かっこ・空白・記号）。 */
const MARKS = /[\s，。、：；！？「」『』《》〈〉“”‘’（）()［］[\]｛｝{}…—─\-–~～·・,.!?:;'"／/＋+＝=％%＊*]/g;
/** 数字の字（習った数字を並べた数は、新しい語ではない）。 */
const NUMERALS = new Set([..."〇零一二兩三四五六七八九十百千萬億"]);

/** 文の字だけ（句読点・空白・記号を外す）。 */
export function letters(text: string): string {
  return (text ?? "").normalize("NFC").replace(MARKS, "");
}

/** 字の並びを、漢字の続きと、それ以外（ローマ字・数字）の続きに分ける。 */
function runs(s: string): Array<{ text: string; han: boolean }> {
  const out: Array<{ text: string; han: boolean }> = [];
  for (const ch of s) {
    const han = HAN.test(ch);
    const last = out[out.length - 1];
    if (last && last.han === han) last.text += ch;
    else out.push({ text: ch, han });
  }
  return out;
}

/**
 * 漢字の続きを、`vocabulary` の語でできるだけ少ない数に区切る（どの語にも入らない字は1字ずつ）。
 * 知らない字を一番少なく、その中で語の数を一番少なくする。
 */
export function breakWords(text: string, vocabulary: (word: string) => boolean): string[] {
  const chars = [...text];
  const n = chars.length;
  // cost[i]: chars[i...] を区切る一番安い値（知らない字 1つ = 1000、語 1つ = 1）。
  const cost = new Array<number>(n + 1).fill(0);
  const step = new Array<number>(n + 1).fill(1);
  for (let i = n - 1; i >= 0; i--) {
    let best = 1000 + 1 + cost[i + 1];
    let take = 1;
    if (vocabulary(chars[i])) best = 1 + cost[i + 1];
    for (let len = 2; len <= WORD_MAX && i + len <= n; len++) {
      if (!vocabulary(chars.slice(i, i + len).join(""))) continue;
      const c = 1 + cost[i + len];
      // 同じ値なら長い語を取る（我們 を 我｜們 にしない）。
      if (c <= best) {
        best = c;
        take = len;
      }
    }
    cost[i] = best;
    step[i] = take;
  }
  const out: string[] = [];
  for (let i = 0; i < n; i += step[i]) out.push(chars.slice(i, i + step[i]).join(""));
  return out;
}

/** AI の区切りを字だけにして、空を落とす。 */
function cleanSeg(seg: readonly unknown[] | null | undefined): string[] {
  if (!Array.isArray(seg)) return [];
  const out: string[] = [];
  for (const s of seg) {
    if (typeof s !== "string") continue;
    const t = letters(s);
    if (t) out.push(t);
  }
  return out;
}

/**
 * 確かめに使う区切り。AI の区切りは、つなぐと文の字になり、長すぎる語が無い時だけ使う。そうでなければ帳面の語
 * （と仮に通す語）から区切り直す。ローマ字・数字の続きは1つの語。
 */
export function tokensOf(
  sentence: string,
  seg: readonly unknown[] | null | undefined,
  sets: Pick<KnownSets, "allowed" | "assumed">,
): { tokens: string[]; resegmented: boolean } {
  const text = letters(sentence);
  const given = cleanSeg(seg);
  if (given.length > 0 && given.join("") === text && given.every((t) => [...t].length <= WORD_MAX || !HAN.test(t))) {
    return { tokens: given, resegmented: false };
  }
  const has = (w: string) => sets.allowed.has(w) || (sets.assumed?.has(w) ?? false);
  const tokens: string[] = [];
  for (const run of runs(text)) {
    if (run.han) tokens.push(...breakWords(run.text, has));
    else tokens.push(run.text);
  }
  return { tokens, resegmented: given.length > 0 || seg != null };
}

/** 隣どうしの区切りをつないだ文字列（2〜4 個、`WORD_MAX` 字まで、漢字だけ）。 */
function joins(tokens: readonly string[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < tokens.length; i++) {
    let joined = tokens[i];
    if (!HAN.test(joined)) continue;
    for (let n = 1; n < 4 && i + n < tokens.length; n++) {
      const next = tokens[i + n];
      if (![...next].every((c) => HAN.test(c))) break;
      joined += next;
      if ([...joined].length > WORD_MAX) break;
      out.push(joined);
    }
  }
  return out;
}

/**
 * その文を確かめるのに、辞書（級の付いた語）で引くべき文字列: 帳面に無い区切りと、隣どうしをつないだ物のうち
 * 帳面に無い物。呼ぶ側は、いくつもの文の分をまとめて1回で引く。
 */
export function candidates(
  sentence: string,
  seg: readonly unknown[] | null | undefined,
  sets: Pick<KnownSets, "allowed" | "assumed">,
): string[] {
  const { tokens } = tokensOf(sentence, seg, sets);
  const out = new Set<string>();
  for (const t of tokens) if (HAN.test(t) && !sets.allowed.has(t)) out.add(t);
  for (const j of joins(tokens)) if (!sets.allowed.has(j)) out.add(j);
  return [...out];
}

/** 帳面の語だけで、すき間なく区切れるか。 */
function madeOfAllowed(word: string, allowed: ReadonlySet<string>): boolean {
  const chars = [...word];
  const ok = new Array<boolean>(chars.length + 1).fill(false);
  ok[chars.length] = true;
  for (let i = chars.length - 1; i >= 0; i--) {
    for (let len = 1; len <= WORD_MAX && i + len <= chars.length; len++) {
      if (ok[i + len] && allowed.has(chars.slice(i, i + len).join(""))) {
        ok[i] = true;
        break;
      }
    }
  }
  return ok[0];
}

/** 習った数字を並べた数（二十五）か。 */
function learnedNumber(word: string, allowed: ReadonlySet<string>): boolean {
  const chars = [...word];
  return chars.length > 0 && chars.every((c) => NUMERALS.has(c) && allowed.has(c));
}

/**
 * 2字の語の「A不A」の前半（喜不喜歡・漂不漂亮・可不可以）: 語の頭の字だけが 不／沒 の前に出る。
 * その語を習っていれば、頭の字は新しい語ではない。
 */
function splitQuestion(tokens: readonly string[], i: number, allowed: ReadonlySet<string>): boolean {
  const head = tokens[i];
  const neg = tokens[i + 1];
  const word = tokens[i + 2];
  if (!head || !word || (neg !== "不" && neg !== "沒")) return false;
  return allowed.has(neg) && [...word].length >= 2 && word.startsWith(head) && allowed.has(word);
}

/** 文が帳面の語だけでできているか。 */
export function checkKnown(
  sentence: string,
  seg: readonly unknown[] | null | undefined,
  sets: KnownSets,
): KnownCheck {
  const { tokens, resegmented } = tokensOf(sentence, seg, sets);
  const unknown: string[] = [];
  const assumed: string[] = [];
  const note = (list: string[], w: string) => {
    if (!list.includes(w)) list.push(w);
  };
  for (const [i, t] of tokens.entries()) {
    if (sets.allowed.has(t)) continue;
    if (splitQuestion(tokens, i, sets.allowed)) continue;
    // 算用数字は語ではない。ローマ字の語（LINE・KTV）は帳面にあれば通る。
    if (/^[0-9０-９.]+$/.test(t)) continue;
    if (learnedNumber(t, sets.allowed)) continue;
    if (sets.assumed?.has(t)) {
      note(assumed, t);
      continue;
    }
    if (HAN.test(t) && !sets.graded.has(t) && madeOfAllowed(t, sets.allowed)) continue;
    note(unknown, t);
  }
  for (const j of joins(tokens)) {
    if (sets.allowed.has(j) || !sets.graded.has(j)) continue;
    if (sets.assumed?.has(j)) {
      note(assumed, j);
      continue;
    }
    if (learnedNumber(j, sets.allowed)) continue;
    note(unknown, j);
  }
  return { ok: unknown.length === 0, tokens, unknown, assumed, resegmented };
}

/** 型の決まった語が、この順に文に入っているか。 */
export function usesPatternKeys(sentence: string, keys: readonly string[]): boolean {
  const text = letters(sentence);
  let from = 0;
  for (const k of keys) {
    const key = letters(k);
    if (!key) continue;
    const at = text.indexOf(key, from);
    if (at < 0) return false;
    from = at + key.length;
  }
  return true;
}

export type PatternKeys = { id: string; keys: readonly string[] };

/**
 * まだ習っていない型のうち、この文に入っている物。分かるのは、決まった語が2つ以上ある型（雖然…但是）か、
 * 2字以上の語が1つある型だけ（1字の語 — 把・被・了 — は語として帳面で確かめる）。
 */
export function unlearnedPatterns(sentence: string, unlearned: readonly PatternKeys[]): string[] {
  const out: string[] = [];
  for (const p of unlearned) {
    const keys = p.keys.map(letters).filter(Boolean);
    if (keys.length === 0) continue;
    if (keys.length === 1 && [...keys[0]].length < 2) continue;
    if (usesPatternKeys(sentence, keys)) out.push(p.id);
  }
  return out;
}
