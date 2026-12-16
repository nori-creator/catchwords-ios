/**
 * 単語帳（`books` / `book_entries`）の決まり。外部に触らない部分だけ（`books.functions.ts` が使い、試験もここ）。
 *
 * - 冊を消す・語を冊から外すと、その冊の語（`book_entries`）は消える。**語そのもの（`stickers` の行）を消すのは、
 *   文字で撮っただけの語（`capture_type = 'scan'`）で、ほかのどの冊にも残っていない時だけ**。写真で撮った語
 *   （図鑑の語）は図鑑に残す。
 * - 写真の置き場所は、**本人のフォルダの物だけ**、**まだ誰かが指している物は消さない**: 残る語の切り抜き
 *   （1冊目に入れた時の切り抜きが語の絵になっている）と、ほかの冊の語の切り抜き。
 */

/**
 * 図鑑の語として数えるか。文字で撮って単語帳に入れただけの語（`scan`）は、図鑑・集めた数・順位・最初に集めた人・
 * 撮った回数・撮った場所に数えない（オーナー 2026-11-28〜29: 図鑑と単語帳は分ける。頁1回で最大30語入るので、
 * 数えると順位と分析が歪む）。使った日には数える（頁を撮るのもアプリを使った日）。
 */
export function countsAsCollected(captureType: string | null | undefined): boolean {
  return captureType !== "scan";
}

export type BookEntryRef = { sticker_id: string; crop_path: string | null };
export type BookStickerRef = {
  id: string;
  capture_type: string | null;
  object_image_url: string | null;
  cutout_image_url: string | null;
  selfie_image_url: string | null;
};

export type EntryCleanup = {
  /** 消す語（`stickers` の行。復習・履歴は外部キーで一緒に消える）。 */
  deleteStickers: string[];
  /** 置き場所から消す写真（縮小版 `.thumb.webp` も）。 */
  removePaths: string[];
};

/**
 * 外す語（`removed`）の後始末を決める。`stickers` は外す語の行、`remaining` は外した後もほかの冊に残る、
 * その語たちの `book_entries`（外す冊の分は含めない）。
 */
export function planEntryCleanup(input: {
  removed: BookEntryRef[];
  stickers: BookStickerRef[];
  remaining: BookEntryRef[];
  userId: string;
}): EntryCleanup {
  const { removed, stickers, remaining, userId } = input;
  const own = (p: string | null | undefined): p is string => !!p && p.startsWith(`${userId}/`);
  const stillIn = new Set(remaining.map((e) => e.sticker_id));
  const byId = new Map(stickers.map((s) => [s.id, s]));
  const removedIds = new Set(removed.map((e) => e.sticker_id));
  const deleteStickers = [...removedIds].filter((id) => {
    const s = byId.get(id);
    return !!s && s.capture_type === "scan" && !stillIn.has(id);
  });
  const gone = new Set(deleteStickers);
  // まだ指されている写真: 残る語の3枚と、ほかの冊の語の切り抜き。
  const kept = new Set<string>();
  for (const s of stickers) {
    if (gone.has(s.id)) continue;
    for (const p of [s.object_image_url, s.cutout_image_url, s.selfie_image_url]) if (p) kept.add(p);
  }
  for (const e of remaining) if (e.crop_path) kept.add(e.crop_path);
  const paths = new Set<string>();
  for (const id of deleteStickers) {
    const s = byId.get(id)!;
    for (const p of [s.object_image_url, s.cutout_image_url, s.selfie_image_url]) if (own(p) && !kept.has(p)) paths.add(p);
  }
  for (const e of removed) if (own(e.crop_path) && !kept.has(e.crop_path)) paths.add(e.crop_path);
  return { deleteStickers, removePaths: [...paths].flatMap((p) => [p, `${p}.thumb.webp`]) };
}

/** 表紙の色（`#RRGGBB`）。 */
export const BOOK_COLOR_RE = /^#[0-9A-Fa-f]{6}$/;
/** 聽寫の日（`YYYY-MM-DD`）。 */
export const BOOK_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
export const BOOK_TITLE_MAX = 80;
