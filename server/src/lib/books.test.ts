import { describe, expect, it } from "vitest";
import { countsAsCollected, planEntryCleanup, type BookStickerRef } from "./books";

const U = "user-1";
const scan = (id: string, cut: string | null): BookStickerRef => ({
  id,
  capture_type: "scan",
  object_image_url: null,
  cutout_image_url: cut,
  selfie_image_url: null,
});
const photo = (id: string): BookStickerRef => ({
  id,
  capture_type: "photo",
  object_image_url: `${U}/p-${id}.jpg`,
  cutout_image_url: `${U}/c-${id}.png`,
  selfie_image_url: null,
});

describe("countsAsCollected", () => {
  it("counts photo, lookup and voice words as collected, not words read from a page", () => {
    expect(countsAsCollected("photo")).toBe(true);
    expect(countsAsCollected("text")).toBe(true);
    expect(countsAsCollected("voice")).toBe(true);
    expect(countsAsCollected(null)).toBe(true);
    expect(countsAsCollected("scan")).toBe(false);
  });
});

describe("planEntryCleanup", () => {
  it("deletes a scanned word that is in no other book, with its crop", () => {
    const plan = planEntryCleanup({
      removed: [{ sticker_id: "a", crop_path: `${U}/crop-a.jpg` }],
      stickers: [scan("a", `${U}/crop-a.jpg`)],
      remaining: [],
      userId: U,
    });
    expect(plan.deleteStickers).toEqual(["a"]);
    expect(plan.removePaths).toEqual([`${U}/crop-a.jpg`, `${U}/crop-a.jpg.thumb.webp`]);
  });

  it("keeps a photographed word (the dex's) and removes only the book's crop", () => {
    const plan = planEntryCleanup({
      removed: [{ sticker_id: "b", crop_path: `${U}/crop-b.jpg` }],
      stickers: [photo("b")],
      remaining: [],
      userId: U,
    });
    expect(plan.deleteStickers).toEqual([]);
    expect(plan.removePaths).toEqual([`${U}/crop-b.jpg`, `${U}/crop-b.jpg.thumb.webp`]);
  });

  it("keeps a scanned word still in another book, and the crop that is its picture", () => {
    // First added to this book (its crop became the word's picture), later to another book too.
    const plan = planEntryCleanup({
      removed: [{ sticker_id: "c", crop_path: `${U}/crop-c1.jpg` }],
      stickers: [scan("c", `${U}/crop-c1.jpg`)],
      remaining: [{ sticker_id: "c", crop_path: `${U}/crop-c2.jpg` }],
      userId: U,
    });
    expect(plan.deleteStickers).toEqual([]);
    expect(plan.removePaths).toEqual([]);
  });

  it("never removes another user's files", () => {
    const plan = planEntryCleanup({
      removed: [{ sticker_id: "d", crop_path: "someone/crop.jpg" }],
      stickers: [scan("d", "someone/crop.jpg")],
      remaining: [],
      userId: U,
    });
    expect(plan.deleteStickers).toEqual(["d"]);
    expect(plan.removePaths).toEqual([]);
  });

  it("ignores words it was not given rows for", () => {
    const plan = planEntryCleanup({
      removed: [{ sticker_id: "x", crop_path: null }],
      stickers: [],
      remaining: [],
      userId: U,
    });
    expect(plan.deleteStickers).toEqual([]);
    expect(plan.removePaths).toEqual([]);
  });
});
