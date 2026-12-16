/**
 * 絵を描く AI を呼ぶ（`word-pictures.functions.ts` の `makeWordPicture` から）。返すのは絵の中身（PNG / JPEG）。
 *
 * Google の絵の AI は、200 で返しても絵が入っていない時がある（Sentry「WORD_PICTURE_FAILED: google no image」）。安全のための
 * 止め・文だけの返事・2K を受けない時など。`size` 2K で絵が無い・400 の時は 1K で描き直し、1K でも絵が無い時は同じ指示で
 * 1回だけ描き直す（2026-12-16）。それでも無い時は、Google の返した理由（finishReason・blockReason）を付けて投げる。
 */
export async function renderPicture(
  prompt: string,
  aspect: string,
  config: { provider: "google" | "openai"; model: string },
  size: "1K" | "2K" = "1K",
  retried = false,
): Promise<{ bytes: Uint8Array; type: string }> {
  if (config.provider === "openai") {
    const key = process.env.OPENAI_API_KEY;
    if (!key) throw new Error("WORD_PICTURE_NO_KEY: OpenAI の鍵がありません");
    const res = await fetch("https://api.openai.com/v1/images/generations", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model: config.model,
        prompt,
        size: aspect === "1:1" ? (size === "2K" ? "2048x2048" : "1024x1024") : "1536x1024",
        quality: "medium",
        n: 1,
      }),
      signal: AbortSignal.timeout(90_000),
    });
    if (!res.ok) throw new Error(`WORD_PICTURE_FAILED: openai ${res.status}`);
    const json = (await res.json()) as { data?: Array<{ b64_json?: string }> };
    const b64 = json.data?.[0]?.b64_json;
    if (!b64) throw new Error("WORD_PICTURE_FAILED: openai no image");
    return { bytes: Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)), type: "image/png" };
  }
  const key = process.env.GEMINI_API_KEY;
  if (!key) throw new Error("WORD_PICTURE_NO_KEY: Gemini の鍵がありません");
  const res = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(config.model)}:generateContent`,
    {
      method: "POST",
      headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }] }],
        generationConfig: { responseModalities: ["IMAGE"], imageConfig: { aspectRatio: aspect, imageSize: size } },
      }),
      signal: AbortSignal.timeout(90_000),
    },
  );
  if (res.status === 400 && size !== "1K") return renderPicture(prompt, aspect, config, "1K", retried);
  if (!res.ok) throw new Error(`WORD_PICTURE_FAILED: google ${res.status}`);
  const json = (await res.json()) as GoogleImageResponse;
  const part = json.candidates?.[0]?.content?.parts?.find((p) => p.inlineData?.data)?.inlineData;
  if (!part?.data) {
    if (size !== "1K") return renderPicture(prompt, aspect, config, "1K", retried);
    if (!retried) return renderPicture(prompt, aspect, config, "1K", true);
    throw new Error(`WORD_PICTURE_FAILED: google no image (${noImageReason(json)})`);
  }
  return { bytes: Uint8Array.from(atob(part.data), (c) => c.charCodeAt(0)), type: part.mimeType || "image/png" };
}

export type GoogleImageResponse = {
  candidates?: Array<{
    finishReason?: string;
    content?: { parts?: Array<{ text?: string; inlineData?: { mimeType?: string; data?: string } }> };
  }>;
  promptFeedback?: { blockReason?: string };
};

/** Google が絵を返さなかった理由（記録用）。止めた理由 → 終わった理由 → 文だけの返事 → 分からない。 */
export function noImageReason(json: GoogleImageResponse): string {
  const blocked = json.promptFeedback?.blockReason;
  if (blocked) return `blocked ${blocked}`;
  const first = json.candidates?.[0];
  if (!first) return "no candidate";
  if (first.finishReason && first.finishReason !== "STOP") return first.finishReason;
  if (first.content?.parts?.some((p) => p.text)) return "text only";
  return first.finishReason ?? "empty";
}
