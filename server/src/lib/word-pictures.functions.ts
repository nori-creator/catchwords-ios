import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { CHINESE_EXPLANATION_LANGUAGE, DEFAULT_TARGET_LANGUAGE, normalizeTargetLanguage } from "./target-lang";
import {
  PICTURE_TEXT_CHECK_PROMPT,
  buildPicturePlanPrompt,
  captionGlossPrompt,
  comicCoversHeadword,
  parseCaptionGlosses,
  parsePicturePlan,
  parseTextCheck,
  pictureAspect,
  picturePath,
  picturePrompt,
  pictureSize,
  storedGlosses,
  storedPlan,
  wordPictureConfig,
  type PictureKind,
  type PicturePlan,
} from "./word-pictures";

/**
 * **単語の絵（Pro）を読む・作る口**（決まりは `word-pictures.ts`）。絵は `word_pictures`（サーバーの鍵だけが読み書き
 * する共有の行）と、`stickers` の置き場所の `shared/word-pictures/` に置く。見せるのは Pro の人だけ — 無料の人には何も返さない
 * （オーナー 2026-11-29「みせない」）。
 */

/**
 * `path` は共有の置き場所の名前（絵ごとに変わる）。アプリはこれを鍵に端末へ絵を残し、開くたびに読み直さない。
 * `glosses`: 4コマの字幕の訳（読む人の表示言語。まだ無ければ無い — アプリが `getWordStoryGlosses` で頼む）。
 */
export type WordPicture = { headword: string; kind: PictureKind; captions: string[]; url: string; path: string; glosses?: string[] };

type Row = { headword: string; kind: string; captions: unknown; path: string; plan?: unknown };

function rowKind(kind: string): PictureKind {
  return kind === "panels" || kind === "comic" ? kind : "one";
}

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

/** `language`: 読む人の表示言語（4コマの訳を付ける）。 */
async function signRows(rows: Row[], language?: string): Promise<WordPicture[]> {
  if (rows.length === 0) return [];
  const db = await admin();
  const { data } = await db.storage.from("stickers").createSignedUrls(rows.map((r) => r.path), SIGN_SECONDS);
  const urls = new Map<string, string>((data ?? []).map((d: { path: string; signedUrl: string }) => [d.path, d.signedUrl]));
  return rows
    .filter((r) => urls.has(r.path))
    .map((r) => {
      const captions = Array.isArray(r.captions) ? (r.captions as unknown[]).map(String) : [];
      const picture: WordPicture = { headword: r.headword, kind: rowKind(r.kind), captions, url: urls.get(r.path)!, path: r.path };
      if (picture.kind === "comic" && language) {
        const glosses = storedGlosses(r.plan, language, captions.length);
        if (glosses) picture.glosses = glosses;
      }
      return picture;
    });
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
        .select("headword, kind, captions, path, plan")
        .eq("language", language)
        .in("headword", words.slice(i, i + 100));
      if (res.error) throw new Error(`絵を読めませんでした: ${res.error.message}`);
      rows.push(...((res.data ?? []) as Row[]));
    }
    const reader = rows.some((r) => r.kind === "comic")
      ? await (await import("./ai-provider.server")).getExplanationLanguage(context.userId)
      : undefined;
    return signRows(rows, reader);
  });

const MakeInput = z.object({
  headword: z.string().trim().min(1).max(20),
  pinyin: z.string().max(200).default(""),
  meaning: z.string().trim().min(1).max(200),
  sentence: z.string().max(200).nullish(),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
  /** 作り直す（単語の頁の「絵を作り直す」）。共有の絵が新しくなる。 */
  force: z.boolean().default(false),
  /** 4コマで作る（単語の頁の「4コマで作り直す」、開発者だけ）。 */
  prefer: z.enum(["comic"]).optional(),
});

/**
 * 絵を描く AI を呼ぶ。返すのは絵の中身（PNG / JPEG）。`size` 2K を受けないモデル（400）は 1K で描き直す。
 */
async function renderPicture(
  prompt: string,
  aspect: string,
  config: { provider: "google" | "openai"; model: string },
  size: "1K" | "2K" = "1K",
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
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(config.model)}:generateContent`, {
    method: "POST",
    headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
    body: JSON.stringify({
      contents: [{ parts: [{ text: prompt }] }],
      generationConfig: { responseModalities: ["IMAGE"], imageConfig: { aspectRatio: aspect, imageSize: size } },
    }),
    signal: AbortSignal.timeout(90_000),
  });
  if (res.status === 400 && size !== "1K") return renderPicture(prompt, aspect, config, "1K");
  if (!res.ok) throw new Error(`WORD_PICTURE_FAILED: google ${res.status}`);
  const json = (await res.json()) as {
    candidates?: Array<{ content?: { parts?: Array<{ inlineData?: { mimeType?: string; data?: string } }> } }>;
  };
  const part = json.candidates?.[0]?.content?.parts?.find((p) => p.inlineData?.data)?.inlineData;
  if (!part?.data) throw new Error("WORD_PICTURE_FAILED: google no image");
  return { bytes: Uint8Array.from(atob(part.data), (c) => c.charCodeAt(0)), type: part.mimeType || "image/png" };
}

/**
 * 描いた絵に字が出ていないか（4コマ）。速い文の AI に絵を見せて聞く。分からなければ null（描き直さない）。
 */
async function pictureHasText(image: { bytes: Uint8Array; type: string }): Promise<boolean | null> {
  try {
    const ai = await (await import("./ai-provider.server")).getAiFor("card", "card");
    const { generateText } = await import("ai");
    const { text } = await generateText({
      model: ai.gateway(ai.modelFast),
      messages: [
        {
          role: "user",
          content: [
            { type: "text", text: PICTURE_TEXT_CHECK_PROMPT },
            { type: "image", image: image.bytes, mediaType: image.type },
          ],
        },
      ],
    });
    return parseTextCheck(text);
  } catch {
    return null;
  }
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
    const provider = await import("./ai-provider.server");
    const reader = await provider.getExplanationLanguage(userId);
    const found = await db
      .from("word_pictures")
      .select("headword, kind, captions, path, plan")
      .eq("language", language)
      .eq("headword", data.headword)
      .maybeSingle();
    if (found.data && !data.force) return (await signRows([found.data as Row], reader))[0] ?? null;

    const developer = await isDeveloper(context);
    // 開発者は1日の上限なし（単語帳の語を全部、自動で絵にする）。ほかの Pro の人は `pro_image`（30枚）。
    const reservation = developer ? { usageId: null } : await provider.reserveAiCallFor(userId, "pro_image");
    try {
      // 絵の計画（品詞に合う形・句・場面）は速い文の AI で。4コマは先に開発者だけ（2026-12-07）。
      const ai = await provider.getAiFor("card", "card");
      const { generateText } = await import("ai");
      const askPlan = async () => {
        const { text } = await generateText({
          model: ai.gateway(ai.modelFast),
          prompt: buildPicturePlanPrompt(
            { headword: data.headword, pinyin: data.pinyin, meaning: data.meaning, sentence: data.sentence },
            { comic: developer, preferComic: developer && data.prefer === "comic", glossLanguage: provider.explanationLanguageName(reader) },
          ),
        });
        return parsePicturePlan(text, { allowComic: developer });
      };
      let plan: PicturePlan = (await askPlan()) ?? {
        kind: "one",
        style: "photo",
        panels: [{ caption: data.headword, scene: `${data.meaning} (the meaning of the Taiwanese Mandarin word ${data.headword})` }],
      };
      // 4コマの字幕に見出し語が無い（どのコマで効くのか分からない）時は、計画をもう1回だけ頼む（文の AI なので安い）。
      if (plan.kind === "comic" && !comicCoversHeadword(plan, data.headword)) {
        const again = await askPlan();
        if (again && comicCoversHeadword(again, data.headword)) plan = again;
      }
      const cfgRow = await db.from("app_config").select("value").eq("key", "word_pictures").maybeSingle();
      const config = wordPictureConfig(cfgRow.data?.value);
      let image = await renderPicture(picturePrompt(plan), pictureAspect(plan), config, pictureSize(plan));
      // 4コマは字が出やすい（2026-12-07 の見本の 因此 の黒板）。出ていたら1回だけ、字の出やすい物を白紙にさせて描き直す。
      let textCheck: "clean" | "redrawn" | "unknown" = "unknown";
      if (plan.kind === "comic") {
        const hasText = await pictureHasText(image);
        if (hasText === true) {
          image = await renderPicture(picturePrompt(plan, true), pictureAspect(plan), config, pictureSize(plan));
          textCheck = "redrawn";
        } else if (hasText === false) {
          textCheck = "clean";
        }
      }
      const path = picturePath(language, data.headword, Date.now());
      const up = await db.storage.from("stickers").upload(path, image.bytes, { contentType: image.type, upsert: true });
      if (up.error) throw new Error(`WORD_PICTURE_FAILED: upload ${up.error.message}`);
      const row = {
        language,
        headword: data.headword,
        kind: plan.kind,
        captions: plan.panels.map((p) => p.caption),
        plan: plan.kind === "comic" ? { ...storedPlan(plan, reader), text_check: textCheck } : plan,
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
      return (await signRows([{ headword: data.headword, kind: plan.kind, captions: row.captions, path, plan: row.plan }], reader))[0] ?? null;
    } catch (e) {
      // 作れなかった回は数えない。
      await provider.releaseAiCall(reservation.usageId);
      throw e;
    }
  });

const StoryInput = z.object({
  headword: z.string().trim().min(1).max(20),
  targetLanguage: z.string().default(DEFAULT_TARGET_LANGUAGE),
});

/**
 * 4コマの字幕の訳（読む人の表示言語）。作った人の言語の訳は作る時に書いてある。ほかの言語の人が初めて開いた時だけ、文の AI で
 * 1回訳して共有の行に足す（その言語の人は次から読むだけ）。Pro・開発者だけ。
 */
export const getWordStoryGlosses = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => StoryInput.parse(input))
  .handler(async ({ data, context }): Promise<{ glosses: string[] }> => {
    if (!(await isPro(context.userId))) return { glosses: [] };
    const db = await admin();
    const language = normalizeTargetLanguage(data.targetLanguage);
    const found = await db
      .from("word_pictures")
      .select("id, kind, captions, plan")
      .eq("language", language)
      .eq("headword", data.headword)
      .maybeSingle();
    const row = found.data as { id: string; kind: string; captions: unknown; plan: unknown } | null;
    if (!row || row.kind !== "comic") return { glosses: [] };
    const captions = Array.isArray(row.captions) ? (row.captions as unknown[]).map(String) : [];
    if (captions.length === 0) return { glosses: [] };
    const provider = await import("./ai-provider.server");
    const reader = await provider.getExplanationLanguage(context.userId);
    // 繁體中文で読む人には訳は要らない（字幕そのものが読める）。
    if (reader === CHINESE_EXPLANATION_LANGUAGE) return { glosses: [] };
    const kept = storedGlosses(row.plan, reader, captions.length);
    if (kept) return { glosses: kept };

    await (await import("./ai-consent.server")).assertAiConsent(context.userId);
    const ai = await provider.getAiFor("card", "card");
    const { generateText } = await import("ai");
    const { text } = await generateText({
      model: ai.gateway(ai.modelFast),
      prompt: captionGlossPrompt(captions, provider.explanationLanguageName(reader)),
    });
    const glosses = parseCaptionGlosses(text, captions.length);
    if (!glosses) return { glosses: [] };
    const plan = (row.plan ?? {}) as { glosses?: Record<string, string[]> };
    const saved = await db
      .from("word_pictures")
      .update({ plan: { ...plan, glosses: { ...(plan.glosses ?? {}), [reader]: glosses } } })
      .eq("id", row.id);
    if (saved.error) console.warn("getWordStoryGlosses: 訳を保存できませんでした", saved.error.message);
    return { glosses };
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
