import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { DEFAULT_TARGET_LANGUAGE, normalizeTargetLanguage } from "./target-lang";
import { targetProfile, ZH_TW_PROFILE } from "./target-profile";
import { startOfAppDay } from "./taipei-day";
import { readAllPages } from "./pagination";
import {
  FREE_PAGE_WORDS_PER_DAY,
  PAGE_READ_MAX,
  PAGE_TEXT_MAX,
  PAGE_WORDS_LIMIT_CODE,
  PAGE_DEV_MAX,
  buildPageWordsPrompt,
  buildTapWordPrompt,
  isPageWord,
  pageWindow,
  pageWordEvents,
  wordsReadToday,
  type PageWordEvent,
} from "./page-words";

/**
 * **頁の文字 → 覚える語を1語ずつ流す口**（`page-words.ts` の決まり）。流す口なので `NATIVE_STREAM_FNS` に載せ、
 * 返事は1行1つの JSON（`application/x-ndjson`）。本人確認・同意・上限は流し始める前に確かめ、失敗はふつうの
 * 返事（401 / 403 / 429）で返す。
 *
 * 入力 `{ text, from, max, targetLanguage }` — `text` は端末が読んだ頁の文字（行をつないだ物）、`from` は
 * 続きを読む時の位置（前の `done.next`）。
 */
const ReadInput = z.object({
  text: z.string().max(PAGE_TEXT_MAX),
  from: z.number().int().min(0).default(0),
  /** 1回で読む数。30 まで（開発者だけ `PAGE_DEV_MAX` まで — オーナー 2026-11-30「開発者の私だけ制限なくして」）。 */
  max: z.number().int().min(1).max(PAGE_DEV_MAX).default(PAGE_READ_MAX),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
  /** この頁でもう一覧にある語（前の回に出した・図鑑の判断とは別）。出さず、数えない。 */
  skip: z.array(z.string().max(20)).max(300).default([]),
  /** 生詞の表の見出し語を先に（`auto`）、例文の語を後から（`examples`）。`page-words.ts` の `PagePass`。 */
  pass: z.enum(["auto", "examples"]).default("auto"),
  /** 学習者が写真の上で押した字: その位置（`at`）と、その字の行（`start`〜`end`）。 */
  tap: z
    .object({ at: z.number().int().min(0), start: z.number().int().min(0), end: z.number().int().min(1) })
    .optional(),
});

/** 開発者（`has_role` admin）か。読めなければ違うとする。 */
async function isDeveloper(userId: string): Promise<boolean> {
  try {
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data } = await supabaseAdmin.rpc("has_role", { _user_id: userId, _role: "admin" });
    return Boolean(data);
  } catch {
    return false;
  }
}

/** 無料の人の今日の残り（Pro は `null` = 無制限）。 */
async function wordsLeftToday(userId: string, isPro: boolean): Promise<number | null> {
  if (isPro) return null;
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  const { data, error } = await supabaseAdmin
    .from("usage_events")
    .select("meta")
    .eq("user_id", userId)
    .eq("kind", "page_words")
    .gte("created_at", startOfAppDay());
  // 数えられない時は閉じる側に倒す（`ai-cap.ts` と同じ）。
  if (error) throw new Error("AI_USAGE_CHECK_FAILED: 今日の読んだ語の数を数えられませんでした。");
  const used = wordsReadToday((data ?? []) as Array<{ meta?: unknown }>);
  return Math.max(0, FREE_PAGE_WORDS_PER_DAY - used);
}

/**
 * 読む前に、この回で読めるだけの数（`max`）を今日の数に**先に**入れておく（同時に2回読んで上限を超えないように）。
 * 読み終わったら実際に出した数へ直す（`settleWordsRead`、0語なら行を消す）。投げない — 残せなくても、その人が
 * 少し多く読めるだけ。返すのは行の id（残せなければ null）。
 */
async function reserveWordsRead(userId: string, words: number): Promise<number | null> {
  if (words <= 0) return null;
  try {
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const res = (await supabaseAdmin
      .from("usage_events")
      .insert({ user_id: userId, kind: "page_words", meta: { words, pending: true } } as never)
      .select("id")
      .single()) as { data: { id: number } | null; error: { message: string } | null };
    if (res.error) console.warn("[page-words] usage not reserved", res.error.message);
    return res.data?.id ?? null;
  } catch (e) {
    console.warn("[page-words] usage not reserved", (e as Error)?.message ?? e);
    return null;
  }
}

async function settleWordsRead(userId: string, id: number | null, words: number): Promise<void> {
  try {
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    if (!id) {
      if (words > 0) await supabaseAdmin.from("usage_events").insert({ user_id: userId, kind: "page_words", meta: { words } } as never);
      return;
    }
    const res =
      words > 0
        ? await supabaseAdmin.from("usage_events").update({ meta: { words } } as never).eq("id", id).eq("user_id", userId)
        : await supabaseAdmin.from("usage_events").delete().eq("id", id).eq("user_id", userId);
    if (res.error) console.warn("[page-words] usage not settled", res.error.message);
  } catch (e) {
    console.warn("[page-words] usage not settled", (e as Error)?.message ?? e);
  }
}

/**
 * AI の流れの文字だけを渡す。`textStream` は失敗を黙って捨てる（流れが途中で終わるだけ）ので、`fullStream` を
 * 読み、`error` が来たら投げる — 呼ぶ側が `error` の行にし、アプリは「もう一度」を出す。
 */
async function* textOrThrow(
  parts: AsyncIterable<{ type: string; text?: string; error?: unknown }>,
  aborted: () => boolean,
): AsyncGenerator<string> {
  for await (const part of parts) {
    if (part.type === "text-delta" && typeof part.text === "string") yield part.text;
    else if (part.type === "error") {
      if (aborted()) return;
      const e = part.error;
      throw e instanceof Error ? e : new Error(typeof e === "string" ? e : "AI_STREAM_FAILED");
    }
  }
}

export const readPageWords = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => ReadInput.parse(input))
  .handler(async ({ data, context }): Promise<{ events: AsyncIterable<PageWordEvent> }> => {
    await (await import("./ai-consent.server")).assertAiConsent(context.userId);
    const targetLanguage = normalizeTargetLanguage(data.targetLanguage);
    // 今は台湾華語だけ（学習言語の決まり）。
    if (targetProfile(targetLanguage).code !== ZH_TW_PROFILE.code) {
      const e = new Error("文字で撮る単語帳は台湾華語だけに対応しています。");
      e.name = "BadRequestError";
      throw e;
    }
    const provider = await import("./ai-provider.server");
    const tier = await provider.aiCallerTier(context.userId);
    const left = await wordsLeftToday(context.userId, tier === "pro");
    if (left !== null && left <= 0) {
      throw new Error(`${PAGE_WORDS_LIMIT_CODE}: 今日読める${FREE_PAGE_WORDS_PER_DAY}語を読みました。`);
    }
    // 開発者は1回の数も窓も頁全体（オーナー 2026-11-30。1日の数は Pro と同じく数えない — 上の `left`）。
    const developer = await isDeveloper(context.userId);
    const tap = data.tap && data.tap.start < data.tap.end && data.tap.end <= data.text.length && data.tap.at < data.tap.end
      ? data.tap
      : undefined;
    const window = tap
      ? data.text.slice(tap.start, tap.end)
      : pageWindow(data.text, data.from, developer ? data.text.length : undefined);
    const skip = data.skip.filter(isPageWord);
    if (!/\p{Script=Han}/u.test(window)) {
      // 読む字が無い（白紙・写真モードの物を撮った）— AI を呼ばずに終わる。
      return { events: (async function* () { yield { t: "done", next: null, n: 0, left } as PageWordEvent; })() };
    }
    const ai = await provider.getAiFor("scan", "wordbook");
    await provider.assertWithinDailyCap(context.userId, "page_scan");
    const [languageRule, reader] = await Promise.all([
      provider.explanationLanguageRule(context.userId, targetLanguage),
      provider.getExplanationLanguage(context.userId),
    ]);
    const perRead = tap ? 1 : developer ? data.max : Math.min(data.max, PAGE_READ_MAX);
    const max = left === null ? perRead : Math.min(perRead, left);
    const readerName = provider.explanationLanguageName(reader);
    const prompt = tap
      ? buildTapWordPrompt({ line: window, index: tap.at - tap.start, readerName, languageRule })
      : buildPageWordsPrompt({ window, max, readerName, languageRule, skip, pass: data.pass });
    const { streamText } = await import("ai");
    const fix = (await import("./tw-reading.server")).correctTaiwanReading;
    const abort = new AbortController();
    // 呼び出しの記録（`ai-call-log`）が今の要求を見られるよう、流し始めはここで（返事を返す前）。
    const result = streamText({ model: ai.gateway(ai.modelFast), prompt, abortSignal: abort.signal });
    const userId = context.userId;
    const reservation = left === null ? null : await reserveWordsRead(userId, max);
    async function* events(): AsyncGenerator<PageWordEvent> {
      let n = 0;
      try {
        for await (const ev of pageWordEvents({
          chunks: textOrThrow(result.fullStream as AsyncIterable<{ type: string; text?: string; error?: unknown }>, () => abort.signal.aborted),
          text: data.text,
          from: data.from,
          max,
          skip,
          left,
          stop: () => abort.abort(),
          fixReading: (headword, item) => fix(targetLanguage, headword, item),
          ...(tap ? { tap: { at: tap.at, range: { start: tap.start, end: tap.end } } } : {}),
          ...(developer && !tap ? { windowEnd: data.text.length } : {}),
        })) {
          if (ev.t === "word") n++;
          yield ev;
        }
      } catch (e) {
        // 止めた（30語）後の中断は失敗ではない。
        if (!abort.signal.aborted) yield { t: "error", message: (e as Error)?.message?.slice(0, 200) ?? "failed" };
      } finally {
        if (left === null) await settleWordsRead(userId, null, n);
        else await settleWordsRead(userId, reservation, n);
      }
    }
    return { events: events() };
  });

/**
 * **読んだ語を単語帳に入れる**（「n語を単語帳に追加」）。1回に 30語まで — それより多い時はアプリが 30語ずつ、同じ
 * 冊の id で続けて送る。**何度送っても同じ結果**: 冊の id はアプリが先に決め（無ければその id で作る）、語は
 * もう在ればその行を指し、冊の中の語は重ねない — 時間切れの後にもう一度送っても、冊が2冊にならない。
 * 冊が無ければ作り（名前は頁の見出しから — アプリが決める）、
 * 語は1つずつ今の保存（`saveSticker`、`capture_type: scan`）で入れる — 図鑑にもうある語はその行を指すだけ。
 * 切り抜き（`crop_path`）は語の絵になる（まだ絵の無い語）と同時に、冊の中のその語の絵として残す。
 * 詳しい解説はこの後にアプリが順に作る（今のカメラと同じ）。
 */
const AddWord = z.object({
  headword: z.string().trim().min(1).max(20),
  pinyin: z.string().max(200).default(""),
  reading_zhuyin: z.string().max(200).default(""),
  meaning: z.string().trim().min(1).max(200),
  crop_path: z.string().max(512).nullable().optional(),
});
const AddInput = z.object({
  book: z.object({
    id: z.string().uuid().optional(),
    title: z.string().trim().min(1).max(80).optional(),
  }),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
  words: z.array(AddWord).min(1).max(PAGE_READ_MAX),
});

export type AddedBookWord = { sticker_id: string; word_id: string | null; headword: string };
export type AddBookWordsResult = { book: { id: string; title: string }; entries: AddedBookWord[] };

export const addBookWords = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => AddInput.parse(input))
  .handler(async ({ data, context }): Promise<AddBookWordsResult> => {
    const { supabase, userId } = context;
    const db = supabase as unknown as {
      from: (t: string) => {
        select: (c: string) => {
          eq: (k: string, v: string) => {
            maybeSingle: () => PromiseLike<{ data: { id: string; title: string } | null; error: { message: string } | null }>;
            order: (k: string, o: { ascending: boolean }) => {
              limit: (n: number) => PromiseLike<{ data: Array<{ position: number }> | null }>;
            };
          };
        };
        insert: (row: unknown) => {
          select: (c: string) => { single: () => PromiseLike<{ data: { id: string; title: string } | null; error: { message: string } | null }> };
        };
        upsert: (rows: unknown, o: { onConflict: string; ignoreDuplicates: boolean }) => PromiseLike<{ error: { message: string } | null }>;
        update: (row: unknown) => { eq: (k: string, v: string) => PromiseLike<{ error: { message: string } | null }> };
      };
    };
    let book: { id: string; title: string } | null = null;
    if (data.book.id) {
      const found = await db.from("books").select("id, title").eq("id", data.book.id).maybeSingle();
      book = found.data;
    }
    if (!book) {
      const title = data.book.title?.trim() || "単語帳";
      const row = data.book.id ? { id: data.book.id, user_id: userId, title } : { user_id: userId, title };
      const made = await db.from("books").insert(row).select("id, title").single();
      if (made.error || !made.data) {
        // 同じ id で同時に送った2回目: もう作られている冊を使う。
        const again = data.book.id ? await db.from("books").select("id, title").eq("id", data.book.id).maybeSingle() : null;
        if (!again?.data) throw new Error(`単語帳を作れませんでした: ${made.error?.message ?? "no row"}`);
        book = again.data;
      } else {
        book = made.data;
      }
    }
    const reader = await (await import("./ai-provider.server")).getExplanationLanguage(userId);
    const { saveSticker } = await import("./stickers.functions");
    const language = normalizeTargetLanguage(data.targetLanguage);
    const entries: AddedBookWord[] = [];
    const crops = new Map<string, string | null>();
    for (const w of data.words) {
      const saved = (await saveSticker({
        data: {
          word: {
            headword: w.headword,
            reading_zhuyin: w.reading_zhuyin,
            pinyin: w.pinyin,
            meaning_ja: w.meaning,
            category_key: "other",
            level: "",
            extras: { explain_lang: reader },
          },
          language,
          cutout_path: w.crop_path ?? null,
          capture_type: "scan",
        },
      })) as { id: string; word_id?: string | null };
      entries.push({ sticker_id: saved.id, word_id: saved.word_id ?? null, headword: w.headword });
      crops.set(saved.id, w.crop_path ?? null);
    }
    const last = await db
      .from("book_entries")
      .select("position")
      .eq("book_id", book.id)
      .order("position", { ascending: false })
      .limit(1);
    const start = (last.data?.[0]?.position ?? -1) + 1;
    const rows = entries.map((e, i) => ({
      book_id: book!.id,
      user_id: userId,
      sticker_id: e.sticker_id,
      crop_path: crops.get(e.sticker_id) ?? null,
      position: start + i,
    }));
    const put = await db.from("book_entries").upsert(rows, { onConflict: "book_id,sticker_id", ignoreDuplicates: true });
    if (put.error) throw new Error(`単語帳に入れられませんでした: ${put.error.message}`);
    await db.from("books").update({ updated_at: new Date().toISOString() }).eq("id", book.id);
    return { book, entries };
  });

/** 本人の単語帳（新しく触った順）と語の数。保存先を選ぶ一覧・本棚が読む。 */
export type BookSummary = { id: string; title: string; count: number; cover_path: string | null; cover_color: string | null; updated_at: string };

export const listBooks = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<BookSummary[]> => {
    const db = context.supabase as unknown as {
      from: (t: string) => {
        select: (c: string) => {
          order: (k: string, o: { ascending: boolean }) => {
            limit: (n: number) => PromiseLike<{ data: Array<Omit<BookSummary, "count">> | null; error: { message: string } | null }>;
          };
          in: (k: string, v: string[]) => PromiseLike<{ data: Array<{ book_id: string }> | null }>;
        };
      };
    };
    const books = await db.from("books").select("id, title, cover_path, cover_color, updated_at").order("updated_at", { ascending: false }).limit(200);
    if (books.error) throw new Error(`単語帳を読めませんでした: ${books.error.message}`);
    const list = books.data ?? [];
    if (list.length === 0) return [];
    // 語の数は全部の行から（PostgREST は1回に1000行で切る。冊の id も 100 ずつ）。
    const counts = new Map<string, number>();
    const ids = list.map((b) => b.id);
    for (let i = 0; i < ids.length; i += 100) {
      const part = ids.slice(i, i + 100);
      const { rows } = await readAllPages<{ book_id: string }>((from, to) =>
        (context.supabase as unknown as { from: (t: string) => any })
          .from("book_entries")
          .select("book_id")
          .in("book_id", part)
          .order("book_id")
          .order("sticker_id")
          .range(from, to),
      );
      for (const e of rows) counts.set(e.book_id, (counts.get(e.book_id) ?? 0) + 1);
    }
    return list.map((b) => ({ ...b, count: counts.get(b.id) ?? 0 }));
  });
