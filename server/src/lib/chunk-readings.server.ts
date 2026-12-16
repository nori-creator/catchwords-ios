import type { ChunkPart, UsageChunk, WordExtrasDTO } from "./extras";
import { checkTaiwanReading } from "./tw-reading.server";
import { parsePinyin, syllablesToPinyin, syllablesToZhuyin } from "./pinyin-zhuyin";
import { normalizeTargetLanguage } from "./target-lang";

/**
 * **チャンクの札ごとの読み（拼音・注音）を検めて埋める**（2026-10-15 オーナー「チャンクに拼音と注音を」）。
 *
 * - AI には同じ呼び出しで札ごとの `pinyin` / `zhuyin` を書かせる（`ai.functions.ts`、AI の呼び出しは増やさない）。
 * - ここで札ごとに `checkTaiwanReading`（見出し語の読みと同じ検め方: 音節の数 = 字の数、字ごとのありうる読み、
 *   台湾の読み）を通す。外れていれば・無ければ**辞書の読み**（pinyin-pro + 台湾の表）に差し替える。
 * - 漢字でない札（T恤・3C・英字）は AI の書いた物をそのまま残す（検められない物は悪くしない）。
 * - 台湾華語以外の言語は触らない。
 *
 * 古いカードは読みを持っていない。読む所（単語の詳細・その人向けの解説）で同じ関数を通せば、作り直さなくても
 * 読みが付く（`withChunkReadingsInExtras`）。サーバー専用（辞書が大きい）。
 */

const HAN = /\p{Script=Han}/u;

function readingFor(
  text: string,
  pinyin: string,
  zhuyin: string,
): { pinyin: string; zhuyin: string } {
  const r = checkTaiwanReading(text, pinyin, zhuyin);
  return { pinyin: r.pinyin, zhuyin: r.zhuyin };
}

/** 札1つの読み。漢字を含む札だけ検める。 */
export function withPartReadings(part: ChunkPart, language: string | null | undefined): ChunkPart {
  if (!normalizeTargetLanguage(language).startsWith("zh")) return part;
  const text = (part.text ?? "").trim();
  const next: ChunkPart = { ...part };
  if (HAN.test(text)) {
    const r = readingFor(text, part.pinyin ?? "", part.zhuyin ?? "");
    if (r.pinyin) next.pinyin = r.pinyin;
    if (r.zhuyin) next.zhuyin = r.zhuyin;
  }
  if (next.alts?.length) {
    next.alts = next.alts.map((a) => {
      if (!HAN.test(a.text ?? "")) return a;
      const r = readingFor(a.text.trim(), a.pinyin ?? "", a.zhuyin ?? "");
      return {
        ...a,
        ...(r.pinyin ? { pinyin: r.pinyin } : {}),
        ...(r.zhuyin ? { zhuyin: r.zhuyin } : {}),
      };
    });
  }
  return next;
}

/** 型の全部の札（と入れ替えの候補）に読みを付ける。 */
export function withChunkReadings<T extends UsageChunk>(
  chunks: ReadonlyArray<T> | null | undefined,
  language: string | null | undefined,
): T[] {
  if (!normalizeTargetLanguage(language).startsWith("zh")) return [...(chunks ?? [])];
  return (chunks ?? []).map((c) => ({
    ...c,
    parts: (c.parts ?? []).map((p) => withPartReadings(p, language)),
  }));
}

/**
 * **漢字の札に読みがそろっているか**（札の数と読みの数が合う・空が無い）。生成の後の確かめと、
 * 読む所で「もう付いているなら触らない」の判定に使う。
 */
export function chunkReadingsComplete(
  chunk: { parts?: ReadonlyArray<ChunkPart> | null },
  language: string | null | undefined,
): boolean {
  if (!normalizeTargetLanguage(language).startsWith("zh")) return true;
  return (chunk.parts ?? []).every(
    (p) => !HAN.test(p.text ?? "") || (!!p.pinyin?.trim() && !!p.zhuyin?.trim()),
  );
}

/**
 * **量詞の読み**（「一張」）。見出し語と同じ検め方を通し、「一」「不」は変調しない辞書の形（yī・bù）にする
 * （2026-11-03 決定 10B、点検 T24・M36: 量詞の読みはどこでも検めておらず、指示の見本も「ㄧˋ / yí」と食い違っていた）。
 */
export function measureWordReading(
  word: string,
  pinyin: string,
  zhuyin: string,
): { pinyin: string; zhuyin: string } {
  const text = (word ?? "").trim();
  if (!HAN.test(text)) return { pinyin, zhuyin };
  const r = checkTaiwanReading(text, pinyin, zhuyin);
  const chars = [...text].filter((c) => HAN.test(c));
  const syls = parsePinyin(r.pinyin, chars.length);
  if (!syls || syls.length !== chars.length) return { pinyin: r.pinyin, zhuyin: r.zhuyin };
  let changed = false;
  const fixed = syls.map((s, i) => {
    if (chars[i] === "一" && s.base === "yi" && s.tone !== 1 && s.tone !== 5) {
      changed = true;
      return { ...s, tone: 1 as const };
    }
    if (chars[i] === "不" && s.base === "bu" && s.tone !== 4 && s.tone !== 5) {
      changed = true;
      return { ...s, tone: 4 as const };
    }
    return s;
  });
  if (!changed) return { pinyin: r.pinyin, zhuyin: r.zhuyin };
  return { pinyin: syllablesToPinyin(fixed), zhuyin: syllablesToZhuyin(fixed) ?? r.zhuyin };
}

/**
 * 読む所で使う: `usage_chunks` と `example_chunks` の札に読みを付けた extras を返す。
 * 読みがもうそろっている型は触らない。失敗しても元の物を返す（読みが無いだけで、カードは出る）。
 */
export function withChunkReadingsInExtras<T extends Partial<WordExtrasDTO> | null | undefined>(
  extras: T,
  language: string | null | undefined,
): T {
  if (!extras || !normalizeTargetLanguage(language).startsWith("zh")) return extras;
  try {
    // 読みがそろっている札も検める（2026-11-03 点検 S11: AI が「雨傘 yǔ sān」のように誤った読みを書くと、
    // そろっているので素通りしていた）。検めは辞書だけで AI は呼ばず、合っている読みはそのまま残る。
    const usage = (extras.usage_chunks ?? []).map((c) => ({
      ...c,
      parts: (c.parts ?? []).map((p) => withPartReadings(p, language)),
    }));
    const example = (extras.example_chunks ?? []).map((p) =>
      HAN.test(p.text ?? "") ? withPartReadings(p, language) : p,
    );
    const fill = (p: ChunkPart) => (HAN.test(p.text ?? "") ? withPartReadings(p, language) : p);
    const extra = (extras.examples_extra ?? []).map((e) => ({
      ...e,
      chunks: (e.chunks ?? []).map(fill),
    }));
    const measures = (extras.measure_words ?? []).map((m) => {
      if (!m || !HAN.test(m.word ?? "")) return m;
      const r = measureWordReading(m.word, m.pinyin ?? "", m.zhuyin ?? "");
      return r.pinyin === m.pinyin && r.zhuyin === m.zhuyin ? m : { ...m, pinyin: r.pinyin, zhuyin: r.zhuyin };
    });
    // 入っていた欄だけを返す（無い欄を空の配列で足さない — 作り直しの差分に混ざる）。
    return {
      ...extras,
      ...("measure_words" in extras ? { measure_words: measures } : {}),
      ...("usage_chunks" in extras ? { usage_chunks: usage } : {}),
      ...("example_chunks" in extras ? { example_chunks: example } : {}),
      ...("examples_extra" in extras ? { examples_extra: extra } : {}),
    };
  } catch (e) {
    console.warn("chunk-readings: 読みを付けられなかった", (e as Error)?.message);
    return extras;
  }
}

/**
 * 似た語との違い（単語帳の語、`book-deep.ts`）の語の読みを検めて直す。AI の読みが外れていれば辞書の読み。
 */
export function withContrastReadings<T extends { word: string; pinyin?: string; zhuyin?: string }>(
  list: T[],
  language: string | null | undefined,
): T[] {
  if (!normalizeTargetLanguage(language).startsWith("zh")) return list;
  return list.map((c) => {
    const text = (c.word ?? "").trim();
    if (!HAN.test(text)) return c;
    try {
      const r = readingFor(text, c.pinyin ?? "", c.zhuyin ?? "");
      return { ...c, pinyin: r.pinyin || c.pinyin || "", zhuyin: r.zhuyin || c.zhuyin || "" };
    } catch {
      return c;
    }
  });
}
