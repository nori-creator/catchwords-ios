import { createServerFn } from "@tanstack/react-start";
import { generateText } from "ai";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { readerStyleRule } from "@/lib/reader-style";
import { readerViewOfWord } from "@/lib/report-locate";
import { normalizeExtras } from "./extras";
import { bandLevels, withoutLevelExtras } from "./level-content";
import { exampleLevelRule } from "./level-instruction";
import { mayWriteSharedReaderText } from "./shared-word-guard";
import {
  STUDY_PACK_KEY,
  buildStudyPackPrompt,
  cachedStudyPack,
  parseStudyPack,
  studyChunks,
  studyContrastWords,
  type StudyPack,
} from "./study-pack";
import { ZH_TW_PROFILE, targetProfile } from "./target-profile";
import { explanationKey } from "./word-explanation";
import { readReaderExplanation } from "./word-explanation.functions";

/**
 * **単語帳の語1つの、予習・復習の練習の材料**（`study-pack.ts` の決まり）。入力 `{ sticker_id }` →
 * `{ ok: true, pack, reason?, cached }`。
 *
 * 1. 札は本人の物だけ。台湾華語の語で、**単語帳の語**（文字で撮った札 `capture_type: 'scan'` か、本人の単語帳に
 *    入っている札）だけ。違えば `pack: null`（`not_zh` / `not_book`）。
 * 2. 材料は**帯の行**（`word_level_content` の `extras.study_pack` — 例文・チャンクと同じ、表示言語 × レベルの帯で共有。
 *    `docs/sharing-rules.md`）。置いてあり、型が今のカードの型と合えば AI を呼ばずに返す（`cached: true`）。
 * 3. 無ければ、学習者の画面に出ているカード（共有の行 ＋ その人の言語の行 ＋ 帯の行 — `readerViewOfWord`）の型と似た語
 *    から AI に1回で書かせ、確かめて帯の行に置く。公式のある型が無ければ AI を呼ばない（`no_formula`）。
 *    書けた物が使えなければ `unusable`（置かない）。
 * 4. AI を呼ぶ回だけ、同意（`assertAiConsent`）と1日の上限（`card` — 項目の作り直しと同じ枠。開発者は数えない）。
 * 5. 帯の仕組みが無い環境（移行の前）・帯の無い古い語は、作って返すだけで置かない。
 */

const Input = z.object({ sticker_id: z.string().uuid() });

export type StudyPackReason = "not_book" | "not_zh" | "no_formula" | "unusable";
export type StudyPackResult = {
  ok: true;
  pack: StudyPack | null;
  /** `pack` が null の時の理由。 */
  reason?: StudyPackReason;
  /** 帯の行に置いてあった物（AI を呼ばなかった）。 */
  cached: boolean;
};

// 生成した型に無い表・列（`book_entries`・`stickers.capture_type` の 'scan`・`word_level_content`）を読むので、緩く扱う。
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

function badRequest(message: string): Error {
  const e = new Error(message);
  e.name = "BadRequestError";
  return e;
}

/** 本人の単語帳に入っている札か（表が無い・読めない時は違うとする）。 */
async function inBook(admin: Loose, userId: string, stickerId: string): Promise<boolean> {
  try {
    const { data, error } = await admin
      .from("book_entries")
      .select("id")
      .eq("user_id", userId)
      .eq("sticker_id", stickerId)
      .limit(1);
    return !error && Array.isArray(data) && data.length > 0;
  } catch {
    return false;
  }
}

/** 開発者（`has_role` admin）か。読めなければ違うとする（`page-words.functions.ts` と同じ）。 */
async function isDeveloper(admin: Loose, userId: string): Promise<boolean> {
  try {
    const { data } = await admin.rpc("has_role", { _user_id: userId, _role: "admin" });
    return Boolean(data);
  } catch {
    return false;
  }
}

export const getStudyPack = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => Input.parse(input))
  .handler(async ({ data, context }): Promise<StudyPackResult> => {
    const { userId } = context;
    const startedAt = Date.now();
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as Loose;

    // 1. 札と語（本人の札だけ）。
    const { data: sticker } = await admin
      .from("stickers")
      .select("id, word_id, capture_type")
      .eq("id", data.sticker_id)
      .eq("user_id", userId)
      .maybeSingle();
    if (!sticker?.word_id) throw badRequest("単語が見つかりません");
    const { data: word } = await admin.from("words").select("*").eq("id", sticker.word_id).maybeSingle();
    if (!word) throw badRequest("単語が見つかりません");
    const profile = targetProfile(word.language as string | null);
    if (profile.code !== ZH_TW_PROFILE.code) return { ok: true, pack: null, reason: "not_zh", cached: false };
    if (sticker.capture_type !== "scan" && !(await inBook(admin, userId, sticker.id))) {
      return { ok: true, pack: null, reason: "not_book", cached: false };
    }
    const headword = String(word.headword ?? "").trim();

    // 2. この人の言語と帯の行（画面と同じ: ぴったりの行、無ければ同じ言語・同じ帯の行）。
    const provider = await import("./ai-provider.server");
    const [explainLang, l1] = await Promise.all([
      provider.getExplanationLanguage(userId),
      provider.getLearnerL1(userId),
    ]);
    const key = explanationKey(explainLang, l1.code);
    const levelMod = await import("./level-content.server");
    const band = (await levelMod.levelContentAvailable(admin))
      ? await levelMod.callerLevelBand(admin, userId, word.id)
      : null;
    const bandRow = band
      ? ((await levelMod.readLevelContent(admin, word.id, key, band, { exact: true })) ??
        (await levelMod.readLevelContent(admin, word.id, key, band)))
      : null;
    const reader = await readReaderExplanation(admin, word.id, key);

    // 3. 学習者の画面に出ているカード。帯の付いた語の例文・チャンクは帯の行だけ（S6 — 共有・言語の行の物は見ない）。
    const view = readerViewOfWord(
      band
        ? { ...word, example_sentence: null, extras: withoutLevelExtras((word.extras ?? {}) as Record<string, unknown>) }
        : (word as Record<string, unknown>),
      reader
        ? {
            meaning: reader.meaning,
            example_translation: reader.example_translation,
            extras: (band ? withoutLevelExtras(reader.extras ?? {}) : reader.extras) as Record<string, unknown> | null,
          }
        : null,
      bandRow,
    );
    const extras = normalizeExtras(view.extras);
    const chunks = studyChunks(extras?.usage_chunks);
    if (chunks.length === 0) return { ok: true, pack: null, reason: "no_formula", cached: false };

    // 4. 置いてある材料（型が今のカードの型と合う時だけ）。
    const cached = bandRow ? cachedStudyPack(bandRow.extras[STUDY_PACK_KEY], chunks) : null;
    if (cached) return { ok: true, pack: cached, cached: true };

    // 5. AI に書かせる（同意・上限はこの回だけ）。
    await (await import("./ai-consent.server")).assertAiConsent(userId);
    if (!(await isDeveloper(admin, userId))) await provider.assertWithinDailyCap(userId, "card");

    const nl = provider.explanationLanguageName(explainLang);
    const levels = band ? bandLevels(band, profile.levels) : await provider.getUserLevels(userId);
    // 意味: その人の言語の行、無ければ共有の行（共有の行がその人の言語で書かれている時だけ）。
    const meaning =
      (reader?.meaning ?? "").trim() ||
      (mayWriteSharedReaderText(word as Parameters<typeof mayWriteSharedReaderText>[0], explainLang)
        ? String(word.meaning_ja ?? "").trim()
        : "");
    const contrasts = studyContrastWords(extras?.word_contrasts, headword, explainLang);
    const prompt = buildStudyPackPrompt({
      headword,
      meaning: meaning || null,
      nl,
      targetName: profile.promptName,
      langRule: await provider.explanationLanguageRule(userId, profile.code),
      styleRule: readerStyleRule({ explainLang, targetCode: profile.code, targetName: profile.promptName, nl }),
      levelRule: exampleLevelRule(profile.levels, levels.current, levels.goal, headword),
      chunks,
      contrasts,
    });
    const ai = await provider.getAiFor("card", "section_regen");
    const model = (await provider.isProUser(userId)) ? ai.modelRichPremium : ai.modelRich;
    const result = await provider.withModelFallback(ai, model, (m) =>
      generateText({
        model: ai.gateway(m),
        prompt,
        // iOS の 60 秒に間に合う所まで。
        abortSignal: AbortSignal.timeout(Math.max(10_000, 55_000 - (Date.now() - startedAt))),
      }),
    );
    let raw: unknown = null;
    try {
      raw = provider.parseJsonFromAiText(result.text);
    } catch {
      raw = null;
    }
    const pack = parseStudyPack(raw, {
      headword,
      chunks,
      contrastWords: contrasts.map((c) => c.word),
      readerLang: explainLang,
    });
    console.info("getStudyPack: 練習の材料", {
      headword,
      ms: Date.now() - startedAt,
      band: band ?? "none",
      drill: pack?.drill.length ?? 0,
      choices: pack?.choices.length ?? 0,
      contrast: pack?.contrast ? pack.contrast.quiz.length : null,
      questions: pack?.questions.length ?? 0,
    });
    if (!pack) return { ok: true, pack: null, reason: "unusable", cached: false };

    // 6. 帯の行に置く（読んだ行に。同じ帯・同じ言語の次の人は AI を呼ばない）。帯の無い古い語・移行の前は置かない。
    if (band && bandRow) {
      const ok = await levelMod.mergeIntoLevelContent(
        admin,
        word.id,
        { explainLang: key.explainLang, l1: bandRow.l1 || key.l1 },
        band,
        { extras: { [STUDY_PACK_KEY]: pack } },
      );
      if (!ok) console.warn("getStudyPack: 帯の行に置けなかった", { headword, band });
    }
    return { ok: true, pack, cached: false };
  });
