import { createServerFn } from "@tanstack/react-start";
import { generateText } from "ai";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import {
  SpokenCheckInput,
  buildSpokenCheckPrompt,
  maxCharsFor,
  parseSpokenCheck,
  type SpokenCheck,
} from "./spoken-check";

/**
 * **声に出した文の添削**（`spoken-check.ts` の決まり。オーナー 2026-12-09）。入力は端末の音声認識が書いた文字と、
 * 学んでいる型・手本の文・質問（`SpokenCheckInput`）→ `{ ok: true, check | null, reason? }`。
 * **声は受け取らない・残さない。** 入力の文も AI の返事も保存しない（その場で返すだけ。記録に残すのは
 * かかった時間と、間違いの数だけ）。
 *
 * - AI の同意（`assertAiConsent`）と1日の上限（`spoken_check`。開発者は数えない）。
 * - AI は復習の機能の枠（`getAiFor("review", "spoken_check")`）。上の段のモデルで短い1回。
 * - 返事の形が違う・解説が読む人の言語でない・直す所を挙げたのに直した文が無い時は `unusable`
 *   （画面は発音の結果だけを出す）。
 */

// 生成した型に無い関数（`has_role`）を呼ぶので、緩く扱う。
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

export type SpokenCheckResult = {
  ok: true;
  check: SpokenCheck | null;
  reason?: "unusable";
};

/** 開発者（`has_role` admin）か。読めなければ違うとする（`pron-explain.functions.ts` と同じ）。 */
async function isDeveloper(admin: Loose, userId: string): Promise<boolean> {
  try {
    const { data } = await admin.rpc("has_role", { _user_id: userId, _role: "admin" });
    return Boolean(data);
  } catch {
    return false;
  }
}

export const checkSpokenSentence = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => SpokenCheckInput.parse(input))
  .handler(async ({ data, context }): Promise<SpokenCheckResult> => {
    const { userId } = context;
    const startedAt = Date.now();
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const provider = await import("./ai-provider.server");

    await (await import("./ai-consent.server")).assertAiConsent(userId);
    if (!(await isDeveloper(supabaseAdmin as Loose, userId))) {
      await provider.assertWithinDailyCap(userId, "spoken_check");
    }

    const reader = await provider.getExplanationLanguage(userId);
    const prompt = buildSpokenCheckPrompt(data, {
      nl: provider.explanationLanguageName(reader),
      langRule: await provider.explanationLanguageRule(userId),
      maxChars: maxCharsFor(reader),
    });
    const ai = await provider.getAiFor("review", "spoken_check");
    const result = await provider.withModelFallback(ai, ai.modelRich, (m) =>
      generateText({
        model: ai.gateway(m),
        prompt,
        abortSignal: AbortSignal.timeout(Math.max(8_000, 20_000 - (Date.now() - startedAt))),
      }),
    );
    let raw: unknown = null;
    try {
      raw = provider.parseJsonFromAiText(result.text);
    } catch {
      raw = null;
    }
    const check = parseSpokenCheck(raw, data, reader);
    console.info("checkSpokenSentence", {
      ms: Date.now() - startedAt,
      ok: check != null,
      issues: check?.issues.length ?? null,
      pattern: check?.pattern?.use ?? null,
      free: data.expected == null,
    });
    return check ? { ok: true, check } : { ok: true, check: null, reason: "unusable" };
  });
