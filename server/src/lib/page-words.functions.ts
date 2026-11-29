import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { DEFAULT_TARGET_LANGUAGE, normalizeTargetLanguage } from "./target-lang";
import { targetProfile, ZH_TW_PROFILE } from "./target-profile";
import { startOfAppDay } from "./taipei-day";
import {
  FREE_PAGE_WORDS_PER_DAY,
  PAGE_READ_MAX,
  PAGE_TEXT_MAX,
  PAGE_WORDS_LIMIT_CODE,
  buildPageWordsPrompt,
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
  max: z.number().int().min(1).max(PAGE_READ_MAX).default(PAGE_READ_MAX),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
});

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

/** 読んだ語の数を残す（0語の回は残さない）。投げない — 残せなくても、その人が少し多く読めるだけ。 */
async function recordWordsRead(userId: string, words: number): Promise<void> {
  if (words <= 0) return;
  try {
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const res = await supabaseAdmin
      .from("usage_events")
      .insert({ user_id: userId, kind: "page_words", meta: { words } } as never);
    if (res.error) console.warn("[page-words] usage not recorded", res.error.message);
  } catch (e) {
    console.warn("[page-words] usage not recorded", (e as Error)?.message ?? e);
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
    const window = pageWindow(data.text, data.from);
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
    const max = left === null ? data.max : Math.min(data.max, left);
    const prompt = buildPageWordsPrompt({
      window,
      max,
      readerName: provider.explanationLanguageName(reader),
      languageRule,
    });
    const { streamText } = await import("ai");
    const fix = (await import("./tw-reading.server")).correctTaiwanReading;
    const abort = new AbortController();
    // 呼び出しの記録（`ai-call-log`）が今の要求を見られるよう、流し始めはここで（返事を返す前）。
    const result = streamText({ model: ai.gateway(ai.modelFast), prompt, abortSignal: abort.signal });
    const userId = context.userId;
    async function* events(): AsyncGenerator<PageWordEvent> {
      let n = 0;
      try {
        for await (const ev of pageWordEvents({
          chunks: result.textStream,
          text: data.text,
          from: data.from,
          max,
          left,
          stop: () => abort.abort(),
          fixReading: (headword, item) => fix(targetLanguage, headword, item),
        })) {
          if (ev.t === "word") n++;
          yield ev;
        }
      } catch (e) {
        // 止めた（30語）後の中断は失敗ではない。
        if (!abort.signal.aborted) yield { t: "error", message: (e as Error)?.message?.slice(0, 200) ?? "failed" };
      } finally {
        await recordWordsRead(userId, n);
      }
    }
    return { events: events() };
  });

/**
 * **読んだ語を単語帳に入れる**（「n語を単語帳に追加」）。冊が無ければ作り（名前は頁の見出しから — アプリが決める）、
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
      const made = await db.from("books").insert({ user_id: userId, title }).select("id, title").single();
      if (made.error || !made.data) throw new Error(`単語帳を作れませんでした: ${made.error?.message ?? "no row"}`);
      book = made.data;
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
    const entries = await db.from("book_entries").select("book_id").in("book_id", list.map((b) => b.id));
    const counts = new Map<string, number>();
    for (const e of entries.data ?? []) counts.set(e.book_id, (counts.get(e.book_id) ?? 0) + 1);
    return list.map((b) => ({ ...b, count: counts.get(b.id) ?? 0 }));
  });
