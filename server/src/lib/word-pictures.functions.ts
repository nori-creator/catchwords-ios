import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { DEFAULT_TARGET_LANGUAGE, normalizeTargetLanguage } from "./target-lang";
import {
  buildPicturePlanPrompt,
  parsePicturePlan,
  pictureAspect,
  picturePath,
  picturePrompt,
  wordPictureConfig,
  type PicturePlan,
} from "./word-pictures";

/**
 * **単語の絵（Pro）を読む・作る口**（決まりは `word-pictures.ts`）。絵は `word_pictures`（サーバーの鍵だけが読み書き
 * する共有の行）と、`stickers` の置き場所の `shared/word-pictures/` に置く。見せるのは Pro の人だけ — 無料の人には何も返さない
 * （オーナー 2026-11-29「みせない」）。
 */

/** `path` は共有の置き場所の名前（絵ごとに変わる）。アプリはこれを鍵に端末へ絵を残し、開くたびに読み直さない。 */
export type WordPicture = { headword: string; kind: "one" | "panels"; captions: string[]; url: string; path: string };

type Row = { headword: string; kind: string; captions: unknown; path: string };

const SIGN_SECONDS = 60 * 60 * 6;

async function admin() {
  return (await import("@/integrations/supabase/client.server")).supabaseAdmin as unknown as {
    from: (t: string) => any;
    storage: { from: (b: string) => any };
  };
}

async function requireAdmin(context: { supabase: unknown; userId: string }) {
  const { data, error } = await (context.supabase as { rpc: (f: string, a: unknown) => PromiseLike<{ data: unknown; error: { message: string } | null }> }).rpc(
    "has_role",
    { _user_id: context.userId, _role: "admin" },
  );
  if (error) throw new Error(error.message);
  if (!data) throw new Error("Forbidden: admin role required");
}

/** 開発者（admin）か。絵の1日の上限を掛けない（オーナー 2026-12-01「開発者の私はスキャンした単語は全て自動で画像生成して」）。 */
async function isDeveloper(context: { supabase: unknown; userId: string }): Promise<boolean> {
  const { data, error } = await (context.supabase as { rpc: (f: string, a: unknown) => PromiseLike<{ data: unknown; error: { message: string } | null }> }).rpc(
    "has_role",
    { _user_id: context.userId, _role: "admin" },
  );
  return !error && data === true;
}

async function isPro(userId: string): Promise<boolean> {
  return (await (await import("./ai-provider.server")).aiCallerTier(userId)) === "pro";
}

async function signRows(rows: Row[]): Promise<WordPicture[]> {
  if (rows.length === 0) return [];
  const db = await admin();
  const { data } = await db.storage.from("stickers").createSignedUrls(rows.map((r) => r.path), SIGN_SECONDS);
  const urls = new Map<string, string>((data ?? []).map((d: { path: string; signedUrl: string }) => [d.path, d.signedUrl]));
  return rows
    .filter((r) => urls.has(r.path))
    .map((r) => ({
      headword: r.headword,
      kind: r.kind === "panels" ? "panels" : "one",
      captions: Array.isArray(r.captions) ? (r.captions as unknown[]).map(String) : [],
      url: urls.get(r.path)!,
      path: r.path,
    }));
}

const ReadInput = z.object({
  headwords: z.array(z.string().trim().min(1).max(20)).max(300),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
});

/** 語の絵（もう在る物だけ）。無料の人には空。 */
export const getWordPictures = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => ReadInput.parse(input))
  .handler(async ({ data, context }): Promise<WordPicture[]> => {
    if (data.headwords.length === 0 || !(await isPro(context.userId))) return [];
    const db = await admin();
    const language = normalizeTargetLanguage(data.targetLanguage);
    const rows: Row[] = [];
    const words = [...new Set(data.headwords)];
    for (let i = 0; i < words.length; i += 100) {
      const res = await db
        .from("word_pictures")
        .select("headword, kind, captions, path")
        .eq("language", language)
        .in("headword", words.slice(i, i + 100));
      if (res.error) throw new Error(`絵を読めませんでした: ${res.error.message}`);
      rows.push(...((res.data ?? []) as Row[]));
    }
    return signRows(rows);
  });

const MakeInput = z.object({
  headword: z.string().trim().min(1).max(20),
  pinyin: z.string().max(200).default(""),
  meaning: z.string().trim().min(1).max(200),
  sentence: z.string().max(200).nullish(),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
  /** 作り直す（単語の頁の「絵を作り直す」）。共有の絵が新しくなる。 */
  force: z.boolean().default(false),
});

/** 絵を描く AI を呼ぶ。返すのは絵の中身（PNG / JPEG）。 */
async function renderPicture(prompt: string, aspect: string, config: { provider: "google" | "openai"; model: string }) {
  if (config.provider === "openai") {
    const key = process.env.OPENAI_API_KEY;
    if (!key) throw new Error("WORD_PICTURE_NO_KEY: OpenAI の鍵がありません");
    const res = await fetch("https://api.openai.com/v1/images/generations", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model: config.model, prompt, size: aspect === "1:1" ? "1024x1024" : "1536x1024", quality: "medium", n: 1 }),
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
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(config.model)}:generateContent`, {
    method: "POST",
    headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
    body: JSON.stringify({
      contents: [{ parts: [{ text: prompt }] }],
      generationConfig: { responseModalities: ["IMAGE"], imageConfig: { aspectRatio: aspect, imageSize: "1K" } },
    }),
    signal: AbortSignal.timeout(90_000),
  });
  if (!res.ok) throw new Error(`WORD_PICTURE_FAILED: google ${res.status}`);
  const json = (await res.json()) as {
    candidates?: Array<{ content?: { parts?: Array<{ inlineData?: { mimeType?: string; data?: string } }> } }>;
  };
  const part = json.candidates?.[0]?.content?.parts?.find((p) => p.inlineData?.data)?.inlineData;
  if (!part?.data) throw new Error("WORD_PICTURE_FAILED: google no image");
  return { bytes: Uint8Array.from(atob(part.data), (c) => c.charCodeAt(0)), type: part.mimeType || "image/png" };
}

/**
 * 語の絵を作る（単語帳に入れた時の自動 = B、単語の頁の「絵を作る／作り直す」= A）。Pro だけ。もう在れば作らずに返す
 * （`force` の時だけ作り直す）。1日の上限は `pro_image`（30枚）、開発者は上限なし（2026-12-01）。
 */
export const makeWordPicture = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => MakeInput.parse(input))
  .handler(async ({ data, context }): Promise<WordPicture | null> => {
    const userId = context.userId;
    if (!(await isPro(userId))) throw new Error("PRO_ONLY: 単語の絵は Pro の機能です");
    await (await import("./ai-consent.server")).assertAiConsent(userId);
    const language = normalizeTargetLanguage(data.targetLanguage);
    const db = await admin();
    const found = await db
      .from("word_pictures")
      .select("headword, kind, captions, path")
      .eq("language", language)
      .eq("headword", data.headword)
      .maybeSingle();
    if (found.data && !data.force) return (await signRows([found.data as Row]))[0] ?? null;

    const provider = await import("./ai-provider.server");
    // 開発者は1日の上限なし（単語帳の語を全部、自動で絵にする）。ほかの Pro の人は `pro_image`（30枚）。
    const reservation = (await isDeveloper(context)) ? { usageId: null } : await provider.reserveAiCallFor(userId, "pro_image");
    try {
      // 絵の計画（品詞に合う形・句・場面）は速い文の AI で。
      const ai = await provider.getAiFor("card", "card");
      const { generateText } = await import("ai");
      const { text } = await generateText({
        model: ai.gateway(ai.modelFast),
        prompt: buildPicturePlanPrompt({ headword: data.headword, pinyin: data.pinyin, meaning: data.meaning, sentence: data.sentence }),
      });
      const plan: PicturePlan = parsePicturePlan(text) ?? {
        kind: "one",
        style: "photo",
        panels: [{ caption: data.headword, scene: `${data.meaning} (the meaning of the Taiwanese Mandarin word ${data.headword})` }],
      };
      const cfgRow = await db.from("app_config").select("value").eq("key", "word_pictures").maybeSingle();
      const config = wordPictureConfig(cfgRow.data?.value);
      const image = await renderPicture(picturePrompt(plan), pictureAspect(plan), config);
      const path = picturePath(language, data.headword, Date.now());
      const up = await db.storage.from("stickers").upload(path, image.bytes, { contentType: image.type, upsert: true });
      if (up.error) throw new Error(`WORD_PICTURE_FAILED: upload ${up.error.message}`);
      const row = {
        language,
        headword: data.headword,
        kind: plan.kind,
        captions: plan.panels.map((p) => p.caption),
        plan,
        path,
        model: `${config.provider}:${config.model}`,
        created_by: userId,
        updated_at: new Date().toISOString(),
      };
      const saved = await db.from("word_pictures").upsert(row, { onConflict: "language,headword" });
      if (saved.error) throw new Error(`WORD_PICTURE_FAILED: save ${saved.error.message}`);
      // 作り直した時は前の絵を消す（共有の置き場所の物だけ）。
      const old = (found.data as Row | null)?.path;
      if (old && old !== path && old.startsWith("shared/word-pictures/")) await db.storage.from("stickers").remove([old]);
      return (await signRows([{ headword: data.headword, kind: plan.kind, captions: row.captions, path }]))[0] ?? null;
    } catch (e) {
      // 作れなかった回は数えない。
      await provider.releaseAiCall(reservation.usageId);
      throw e;
    }
  });

const ModelInput = z.object({ provider: z.enum(["google", "openai"]), model: z.string().trim().min(1).max(120) });

/** 開発者の画面: 単語の絵を作る AI（会社とモデル）を読む・替える（オーナー「あとから…別のAIやモデルを変更できるように」）。 */
export const adminGetWordPictureModel = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context);
    const db = await admin();
    const row = await db.from("app_config").select("value").eq("key", "word_pictures").maybeSingle();
    return wordPictureConfig(row.data?.value);
  });

export const adminSetWordPictureModel = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => ModelInput.parse(input))
  .handler(async ({ data, context }) => {
    await requireAdmin(context);
    const db = await admin();
    const res = await db.from("app_config").upsert({ key: "word_pictures", value: data }, { onConflict: "key" });
    if (res.error) throw new Error(`保存できませんでした: ${res.error.message}`);
    return wordPictureConfig(data);
  });
