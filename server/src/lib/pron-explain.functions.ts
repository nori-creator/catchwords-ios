import { createServerFn } from "@tanstack/react-start";
import { generateText } from "ai";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import {
  PronExplainInput,
  buildPronExplainPrompt,
  maxCharsFor,
  parsePronExplanation,
  type PronExplanation,
} from "./pron-explain";

/**
 * **発音の「説明する AI」**（`pron-explain.ts` の決まり）。入力は端末が測った数だけ（`PronExplainInput` — 1回の発音
 * `try` か1週間 `week`）→ `{ ok: true, explanation | null, reason? }`。**声は受け取らない・残さない。** 入力も
 * AI の返事も保存しない（その場で返すだけ。記録に残すのは種類・数の個数・かかった時間）。
 *
 * - AI の同意（`assertAiConsent`）と1日の上限（`pron_explain`。開発者は数えない）。
 * - AI は復習の機能の枠（`getAiFor("review", "pron_explain")`）。上の段のモデルで短い1回。
 * - 返事が読む人の言語でない・長すぎる・形が違う時は `unusable`（画面は今の決まった文のまま）。
 */

// 生成した型に無い関数（`has_role`）を呼ぶので、緩く扱う。
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

export type PronExplainResult = {
  ok: true;
  explanation: PronExplanation | null;
  reason?: "unusable";
};

/** 開発者（`has_role` admin）か。読めなければ違うとする（`study-pack.functions.ts` と同じ）。 */
async function isDeveloper(admin: Loose, userId: string): Promise<boolean> {
  try {
    const { data } = await admin.rpc("has_role", { _user_id: userId, _role: "admin" });
    return Boolean(data);
  } catch {
    return false;
  }
}

export const explainPronunciation = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => PronExplainInput.parse(input))
  .handler(async ({ data, context }): Promise<PronExplainResult> => {
    const { userId } = context;
    const startedAt = Date.now();
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const provider = await import("./ai-provider.server");

    await (await import("./ai-consent.server")).assertAiConsent(userId);
    if (!(await isDeveloper(supabaseAdmin as Loose, userId))) {
      await provider.assertWithinDailyCap(userId, "pron_explain");
    }

    const reader = await provider.getExplanationLanguage(userId);
    const prompt = buildPronExplainPrompt(data, {
      nl: provider.explanationLanguageName(reader),
      langRule: await provider.explanationLanguageRule(userId),
      maxChars: maxCharsFor(reader),
    });
    const ai = await provider.getAiFor("review", "pron_explain");
    const result = await provider.withModelFallback(ai, ai.modelRich, (m) =>
      generateText({
        model: ai.gateway(m),
        prompt,
        abortSignal: AbortSignal.timeout(Math.max(8_000, 25_000 - (Date.now() - startedAt))),
      }),
    );
    let raw: unknown = null;
    try {
      raw = provider.parseJsonFromAiText(result.text);
    } catch {
      raw = null;
    }
    const explanation = parsePronExplanation(raw, data, reader);
    console.info("explainPronunciation", {
      kind: data.kind,
      ms: Date.now() - startedAt,
      ok: explanation != null,
      issues: data.issues.length,
    });
    return explanation ? { ok: true, explanation } : { ok: true, explanation: null, reason: "unusable" };
  });
