import { createServerFn } from "@tanstack/react-start";
import { generateText } from "ai";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { betterKept, grammarCandidates, grammarRowKey, keepLearned, ledgerAt, ledgerWordsForPrompt, type KeptGrammar, type LedgerRow } from "./course";
import { grammarPointPrompt, grammarSegs, parseGrammarPoint, type GrammarPoint } from "./grammar-points";
import { ZH_TW_PROFILE } from "./target-profile";

/**
 * **学習のコース**の口（`course.ts` の決まり。オーナー 2026-12-09〜10、計画は `docs/evolution/mtc-course.md`）。
 *
 * コースの中身（課・語の一覧・型の名前・本文）と、学習者の結果は、本人だけが読める表（`course_items`・
 * `course_attempts`・`learner_words`）にあり、アプリが直に読み書きする。ここは **AI を使う所だけ**:
 *
 * - `makeGrammarPoint`: 課の文法の型1つの頁（解説・図・例文・ドリル）を、**その課までに習った語だけで** AI に書かせ、
 *   全部の中国語の文をコードで確かめ（`known-check.ts`）、通った文だけで頁にして `course_items` に置く。足りなければ、
 *   使えなかった語を伝えて1回だけ書き直させる。**確かめていない文は出さない。**
 *
 * どの口も、ログインした本人の行だけ・開発者（`has_role` admin）だけ（教科書の中身はオーナーだけ — 違えば
 * `enabled: false`）・AI の同意。記録に残すのは数だけ（教科書の文・型の名前をログに書かない）。
 */

// 生成した型に無い表（`course_items`・`learner_words`）と関数（`has_role`）を使うので、緩く扱う。
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

async function isDeveloper(admin: Loose, userId: string): Promise<boolean> {
  try {
    const { data } = await admin.rpc("has_role", { _user_id: userId, _role: "admin" });
    return Boolean(data);
  } catch {
    return false;
  }
}

/** 本人の帳面（`learner_words`）。表がまだ無ければ空。 */
async function readLedger(admin: Loose, userId: string): Promise<LedgerRow[]> {
  const out: LedgerRow[] = [];
  for (let from = 0; from < 20_000; from += 1000) {
    const { data, error } = await admin
      .from("learner_words")
      .select("headword, status, level, part, lesson")
      .eq("user_id", userId)
      .range(from, from + 999);
    if (error || !Array.isArray(data)) break;
    for (const r of data) {
      out.push({
        headword: String(r.headword ?? ""),
        status: r.status === "unknown" ? "unknown" : "known",
        level: typeof r.level === "number" ? r.level : null,
        part: typeof r.part === "number" ? r.part : null,
        lesson: typeof r.lesson === "number" ? r.lesson : null,
      });
    }
    if (data.length < 1000) break;
  }
  return out;
}

/** 級の付いた辞書の語のうち、`words` にある物（まとめて引く）。 */
async function gradedAmong(admin: Loose, words: readonly string[]): Promise<Set<string>> {
  const out = new Set<string>();
  const list = [...new Set(words)].filter((w) => w.length >= 1 && w.length <= 6);
  for (let i = 0; i < list.length; i += 400) {
    const chunk = list.slice(i, i + 400);
    const { data } = await admin
      .from("dictionary_entries")
      .select("headword")
      .in("headword", chunk)
      .or("tocfl_level.not.is.null,level_step.not.is.null");
    for (const r of Array.isArray(data) ? data : []) if (typeof r.headword === "string") out.add(r.headword);
  }
  return out;
}

const GrammarInput = z.object({
  level: z.number().int().min(1).max(6),
  part: z.number().int().min(1).max(3),
  lesson: z.number().int().min(1).max(40),
  /** 型の名前（教科書の見出しのまま）。 */
  pattern: z.string().trim().min(1).max(60),
  /** 教科書でのこの型の使い方（1〜2行。教科書の文そのものではなく、何を言う型か）。 */
  about: z.string().trim().max(400).optional(),
  /** 課の中での順番（頁の順）。 */
  position: z.number().int().min(0).max(1000).default(0),
  /** 書いた頁を置く行（頁を受け取った時に入れた行の名前、`L1-1` など）。無ければ頁の名前の行。 */
  key: z.string().trim().min(1).max(40).regex(/^[A-Za-z0-9_.-]+$/).optional(),
});

export type MakeGrammarResult = {
  ok: true;
  enabled: boolean;
  point: GrammarPoint | null;
  /** 確かめた文と落とした文（作り直しを含めた、置いた方の数）。 */
  checked: number;
  dropped: number;
  /** 2回目を頼んだか。 */
  retried: boolean;
  reason?: "unusable" | "no_ledger";
};

export const makeGrammarPoint = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => GrammarInput.parse(input))
  .handler(async ({ data, context }): Promise<MakeGrammarResult> => {
    const { userId } = context;
    const startedAt = Date.now();
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const admin = supabaseAdmin as Loose;
    const empty = { point: null, checked: 0, dropped: 0, retried: false };
    if (!(await isDeveloper(admin, userId))) return { ok: true, enabled: false, ...empty };
    await (await import("./ai-consent.server")).assertAiConsent(userId);

    const at = { level: data.level, part: data.part, lesson: data.lesson };
    const rows = await readLedger(admin, userId);
    const ledger = ledgerAt(rows, at);
    if (ledger.allowed.size === 0) return { ok: true, enabled: true, ...empty, reason: "no_ledger" };

    const provider = await import("./ai-provider.server");
    const explainLang = await provider.getExplanationLanguage(userId);
    const base = {
      pattern: data.pattern,
      level: data.level,
      nl: provider.explanationLanguageName(explainLang),
      targetName: ZH_TW_PROFILE.promptName,
      knownWords: ledgerWordsForPrompt(rows, at),
      lessonWords: ledger.lesson,
      onlyKnown: true,
      about: data.about,
      explainLang,
      langRule: await provider.explanationLanguageRule(userId, ZH_TW_PROFILE.code),
    };
    const ai = await provider.getAiFor("card", "course_grammar");

    const attempt = async (avoid: string[]): Promise<KeptGrammar | null> => {
      const prompt =
        grammarPointPrompt(base) +
        (avoid.length > 0
          ? `\n\n前に書いてもらった文には、学習者がまだ習っていない語が入っていた: ${avoid.slice(0, 30).join("、")}。` +
            `これらの語を使わずに、習った語だけで書き直す。`
          : "");
      const left = 55_000 - (Date.now() - startedAt);
      if (left < 12_000) return null;
      const result = await provider.withModelFallback(ai, ai.modelRich, (m) =>
        generateText({ model: ai.gateway(m), prompt, abortSignal: AbortSignal.timeout(left) }),
      );
      let raw: unknown = null;
      try {
        raw = provider.parseJsonFromAiText(result.text);
      } catch {
        raw = null;
      }
      const point = parseGrammarPoint(raw, data.pattern, { spare: true });
      if (!point) return null;
      const segs = grammarSegs(raw);
      const look = grammarCandidates(point, segs, { allowed: ledger.allowed });
      const graded = await gradedAmong(admin, look);
      for (const w of ledger.later) graded.add(w);
      return keepLearned(point, segs, { allowed: ledger.allowed, graded });
    };

    let kept = await attempt([]);
    let retried = false;
    if (!kept?.point || kept.dropped > 0) {
      const enough = kept?.point && kept.point.drill.items.length >= 8 && kept.point.examples.length >= 3;
      if (!enough && Date.now() - startedAt < 30_000) {
        retried = true;
        const again = await attempt(kept?.unknown ?? []);
        if (again) kept = kept ? betterKept(kept, again) : again;
      }
    }

    console.info("makeGrammarPoint", {
      ms: Date.now() - startedAt,
      level: data.level,
      part: data.part,
      lesson: data.lesson,
      ledger: ledger.allowed.size,
      ok: Boolean(kept?.point),
      checked: kept?.checked ?? 0,
      dropped: kept?.dropped ?? 0,
      retried,
    });
    if (!kept?.point) {
      return { ok: true, enabled: true, point: null, checked: kept?.checked ?? 0, dropped: kept?.dropped ?? 0, retried, reason: "unusable" };
    }

    const point = kept.point;
    await admin.from("course_items").upsert(
      {
        user_id: userId,
        level: data.level,
        part: data.part,
        lesson: data.lesson,
        kind: "grammar",
        key: grammarRowKey(data.key, point.id),
        position: data.position,
        source: { pattern: data.pattern, about: data.about ?? null },
        body: point,
        status: "ready",
        updated_at: new Date().toISOString(),
      },
      { onConflict: "user_id,level,part,lesson,kind,key" },
    );
    return { ok: true, enabled: true, point, checked: kept.checked, dropped: kept.dropped, retried };
  });
