import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { noImageReason, renderPicture } from "./word-picture-render";

const google = { provider: "google" as const, model: "test-image-model" };
const PNG = btoa("png-bytes");

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
const image = () => reply({ candidates: [{ finishReason: "STOP", content: { parts: [{ inlineData: { mimeType: "image/png", data: PNG } }] } }] });
const textOnly = () => reply({ candidates: [{ finishReason: "STOP", content: { parts: [{ text: "Here is your picture" }] } }] });
const safety = () => reply({ candidates: [{ finishReason: "IMAGE_SAFETY" }] });

function sizes(fetch: ReturnType<typeof vi.fn>): string[] {
  return fetch.mock.calls.map((c) => JSON.parse(String((c[1] as RequestInit).body)).generationConfig.imageConfig.imageSize);
}

describe("renderPicture (Google)", () => {
  beforeEach(() => {
    process.env.GEMINI_API_KEY = "test";
  });
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("returns the picture", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(image());
    vi.stubGlobal("fetch", fetch);
    const out = await renderPicture("a cat", "1:1", google);
    expect(new TextDecoder().decode(out.bytes)).toBe("png-bytes");
    expect(out.type).toBe("image/png");
    expect(sizes(fetch)).toEqual(["1K"]);
  });

  it("draws again once when a 1K answer has no picture", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(textOnly()).mockResolvedValueOnce(image());
    vi.stubGlobal("fetch", fetch);
    await renderPicture("a cat", "1:1", google);
    expect(sizes(fetch)).toEqual(["1K", "1K"]);
  });

  it("falls back to 1K when 2K has no picture, then draws again once", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(textOnly()).mockResolvedValueOnce(textOnly()).mockResolvedValueOnce(image());
    vi.stubGlobal("fetch", fetch);
    await renderPicture("four panels", "1:1", google, "2K");
    expect(sizes(fetch)).toEqual(["2K", "1K", "1K"]);
  });

  it("falls back to 1K when 2K is refused (400)", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(reply({ error: "bad size" }, 400)).mockResolvedValueOnce(image());
    vi.stubGlobal("fetch", fetch);
    await renderPicture("four panels", "1:1", google, "2K");
    expect(sizes(fetch)).toEqual(["2K", "1K"]);
  });

  it("gives up after the second try and says why", async () => {
    const fetch = vi.fn().mockImplementation(async () => safety());
    vi.stubGlobal("fetch", fetch);
    await expect(renderPicture("a cat", "1:1", google)).rejects.toThrow("WORD_PICTURE_FAILED: google no image (IMAGE_SAFETY)");
    expect(fetch).toHaveBeenCalledTimes(2);
  });

  it("does not retry other errors", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(reply({}, 500));
    vi.stubGlobal("fetch", fetch);
    await expect(renderPicture("a cat", "1:1", google)).rejects.toThrow("WORD_PICTURE_FAILED: google 500");
    expect(fetch).toHaveBeenCalledTimes(1);
  });
});

describe("noImageReason", () => {
  it("names the reason Google gave", () => {
    expect(noImageReason({ promptFeedback: { blockReason: "OTHER" } })).toBe("blocked OTHER");
    expect(noImageReason({})).toBe("no candidate");
    expect(noImageReason({ candidates: [{ finishReason: "IMAGE_SAFETY" }] })).toBe("IMAGE_SAFETY");
    expect(noImageReason({ candidates: [{ finishReason: "STOP", content: { parts: [{ text: "hi" }] } }] })).toBe("text only");
    expect(noImageReason({ candidates: [{ finishReason: "STOP" }] })).toBe("STOP");
  });
});
