import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { readAllPages } from "./pagination";
import {
  BOOK_COLOR_RE,
  BOOK_DATE_RE,
  BOOK_TITLE_MAX,
  planEntryCleanup,
  type BookEntryRef,
  type BookStickerRef,
} from "./books";

/**
 * 単語帳の変更（本棚・冊の頁）。読むのは端末が直接（`books` / `book_entries` を本人の権限で）、変えるのはここ。
 * 冊を消す・語を外す時の語と写真の後始末は `books.ts` の `planEntryCleanup`。
 */

type Err = { message: string } | null;
type Rows<T> = PromiseLike<{ data: T[] | null; error: Err }>;
/** `books` / `book_entries` は生成した型に無いので、使う形だけを書く。 */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

/**
 * id の列を 100 ずつに分ける。`.in("id", …)` は URL に全部の id を書くので、何百もの id（1冊 50 語の冊を何冊も）を
 * 1回で送ると URL が長すぎて失敗する。
 */
function inChunks<T>(xs: T[], size = 100): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < xs.length; i += size) out.push(xs.slice(i, i + size));
  return out;
}

/** 1000 行で切れないように全部読む（`readAllPages`）。並びは `sticker_id` で決める。 */
async function allEntries(query: (from: number, to: number) => Rows<BookEntryRef>): Promise<BookEntryRef[]> {
  const { rows } = await readAllPages<BookEntryRef>((from, to) => query(from, to));
  return rows;
}

const UpdateInput = z.object({
  id: z.string().uuid(),
  title: z.string().trim().min(1).max(BOOK_TITLE_MAX).optional(),
  /** 本人のフォルダに上げた表紙の写真。null で写真をやめる（色か、決まった表紙に戻る）。 */
  cover_path: z.string().max(512).nullable().optional(),
  cover_color: z.string().regex(BOOK_COLOR_RE).nullable().optional(),
  /** 本人のフォルダに上げた背表紙の写真（端末で傾き・曲がりを直した物）。null で布の背表紙に戻る。 */
  spine_path: z.string().max(512).nullable().optional(),
  /** 聽寫の日。null で無し。 */
  exam_date: z.string().regex(BOOK_DATE_RE).nullable().optional(),
});

export type BookRow = {
  id: string;
  title: string;
  cover_path: string | null;
  cover_color: string | null;
  spine_path: string | null;
  exam_date: string | null;
  updated_at: string;
};

async function removeFiles(paths: string[]): Promise<void> {
  if (paths.length === 0) return;
  try {
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { error } = await supabaseAdmin.storage.from("stickers").remove(paths);
    if (error) console.error("[books] storage cleanup failed", { message: error.message });
  } catch (e) {
    console.error("[books] storage cleanup failed", { message: e instanceof Error ? e.message : String(e) });
  }
}

export const updateBook = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => UpdateInput.parse(input))
  .handler(async ({ data, context }): Promise<BookRow> => {
    const { userId } = context;
    const db = context.supabase as Loose;
    const before = await (db.from("books").select("id, cover_path, spine_path").eq("id", data.id).maybeSingle() as PromiseLike<{
      data: { id: string; cover_path: string | null; spine_path: string | null } | null;
      error: Err;
    }>);
    if (before.error) throw new Error(`単語帳を読めませんでした: ${before.error.message}`);
    if (!before.data) throw new Error("この単語帳は変えられません");
    if (data.cover_path && !data.cover_path.startsWith(`${userId}/`)) throw new Error("この表紙は使えません");
    if (data.spine_path && !data.spine_path.startsWith(`${userId}/`)) throw new Error("この背表紙は使えません");
    const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };
    if (data.title !== undefined) patch.title = data.title;
    if (data.cover_path !== undefined) patch.cover_path = data.cover_path;
    if (data.cover_color !== undefined) patch.cover_color = data.cover_color;
    if (data.spine_path !== undefined) patch.spine_path = data.spine_path;
    if (data.exam_date !== undefined) patch.exam_date = data.exam_date;
    const saved = await (db
      .from("books")
      .update(patch)
      .eq("id", data.id)
      .select("id, title, cover_path, cover_color, spine_path, exam_date, updated_at")
      .single() as PromiseLike<{ data: BookRow | null; error: Err }>);
    if (saved.error || !saved.data) throw new Error(`単語帳を変えられませんでした: ${saved.error?.message ?? "no row"}`);
    // 前の表紙の写真は、新しい写真か色に替えた後に消す（本人のフォルダの物だけ）。
    const old = before.data.cover_path;
    if (data.cover_path !== undefined && old && old !== data.cover_path && old.startsWith(`${userId}/`)) {
      await removeFiles([old, `${old}.thumb.webp`]);
    }
    // 背表紙も同じ（新しい写真か、布の背表紙に戻した後）。
    const oldSpine = before.data.spine_path;
    if (data.spine_path !== undefined && oldSpine && oldSpine !== data.spine_path && oldSpine.startsWith(`${userId}/`)) {
      await removeFiles([oldSpine, `${oldSpine}.thumb.webp`]);
    }
    return saved.data;
  });

/** 外す語の後始末（語の行と写真）。冊の語（`book_entries`）はもう消してある。 */
async function cleanUp(db: Loose, userId: string, removed: BookEntryRef[]): Promise<number> {
  if (removed.length === 0) return 0;
  const ids = [...new Set(removed.map((e) => e.sticker_id))];
  const stickers: BookStickerRef[] = [];
  const remaining: BookEntryRef[] = [];
  try {
    for (const part of inChunks(ids)) {
      const s = await (db
        .from("stickers")
        .select("id, capture_type, object_image_url, cutout_image_url, selfie_image_url")
        .in("id", part) as Rows<BookStickerRef>);
      if (s.error) throw new Error(s.error.message);
      stickers.push(...(s.data ?? []));
      remaining.push(
        ...(await allEntries((from, to) =>
          db.from("book_entries").select("sticker_id, crop_path").in("sticker_id", part).order("sticker_id").order("book_id").range(from, to),
        )),
      );
    }
  } catch (e) {
    console.error("[books] cleanup read failed", { message: (e as Error)?.message });
    return 0;
  }
  const plan = planEntryCleanup({ removed, stickers, remaining, userId });
  for (const part of inChunks(plan.deleteStickers)) {
    const gone = await (db.from("stickers").delete().in("id", part).eq("user_id", userId) as PromiseLike<{ error: Err }>);
    if (gone.error) {
      console.error("[books] sticker delete failed", { message: gone.error.message });
      return 0;
    }
  }
  await removeFiles(plan.removePaths);
  return plan.deleteStickers.length;
}

const DeleteInput = z.object({ id: z.string().uuid() });

/** 冊を消す。文字で撮っただけの語で、ほかの冊に無い物は語ごと消える（図鑑の語は残る）。 */
export const deleteBook = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => DeleteInput.parse(input))
  .handler(async ({ data, context }) => {
    const { userId } = context;
    const db = context.supabase as Loose;
    const book = await (db.from("books").select("id, cover_path, spine_path").eq("id", data.id).maybeSingle() as PromiseLike<{
      data: { id: string; cover_path: string | null; spine_path: string | null } | null;
      error: Err;
    }>);
    if (book.error) throw new Error(`単語帳を読めませんでした: ${book.error.message}`);
    if (!book.data) throw new Error("この単語帳は消せません");
    let entries: BookEntryRef[];
    try {
      entries = await allEntries((from, to) =>
        db.from("book_entries").select("sticker_id, crop_path").eq("book_id", data.id).order("sticker_id").range(from, to),
      );
    } catch (e) {
      throw new Error(`単語帳を読めませんでした: ${(e as Error)?.message}`);
    }
    const gone = await (db.from("books").delete().eq("id", data.id) as PromiseLike<{ error: Err }>);
    if (gone.error) throw new Error(`単語帳を消せませんでした: ${gone.error.message}`);
    const removedWords = await cleanUp(db, userId, entries);
    const cover = book.data.cover_path;
    if (cover && cover.startsWith(`${userId}/`)) await removeFiles([cover, `${cover}.thumb.webp`]);
    const spine = book.data.spine_path;
    if (spine && spine.startsWith(`${userId}/`)) await removeFiles([spine, `${spine}.thumb.webp`]);
    return { ok: true, removed_words: removedWords };
  });

const RemoveInput = z.object({
  book_id: z.string().uuid(),
  sticker_ids: z.array(z.string().uuid()).min(1).max(500),
});

/** 冊から語を外す（同じ後始末）。 */
export const removeBookWords = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => RemoveInput.parse(input))
  .handler(async ({ data, context }) => {
    const { userId } = context;
    const db = context.supabase as Loose;
    const list: BookEntryRef[] = [];
    for (const part of inChunks(data.sticker_ids)) {
      const entries = await (db
        .from("book_entries")
        .select("sticker_id, crop_path")
        .eq("book_id", data.book_id)
        .in("sticker_id", part) as Rows<BookEntryRef>);
      if (entries.error) throw new Error(`単語帳を読めませんでした: ${entries.error.message}`);
      list.push(...(entries.data ?? []));
    }
    if (list.length === 0) return { ok: true, removed: 0, removed_words: 0 };
    for (const part of inChunks(list.map((e) => e.sticker_id))) {
      const gone = await (db.from("book_entries").delete().eq("book_id", data.book_id).in("sticker_id", part) as PromiseLike<{ error: Err }>);
      if (gone.error) throw new Error(`単語帳から外せませんでした: ${gone.error.message}`);
    }
    await (db.from("books").update({ updated_at: new Date().toISOString() }).eq("id", data.book_id) as PromiseLike<unknown>);
    const removedWords = await cleanUp(db, userId, list);
    return { ok: true, removed: list.length, removed_words: removedWords };
  });
