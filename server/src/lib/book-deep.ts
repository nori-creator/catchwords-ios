import { z } from "zod";
import {
  CharOriginSchema,
  CoreNuanceSchema,
  WordContrastSchema,
  WordRegisterSchema,
  type CharOrigin,
  type CoreNuance,
  type WordContrast,
} from "./extras";

/**
 * **単語帳の語の詳しい解説**（オーナー 2026-11-30）:
 *
 * > 「添付したモードはチャンク、私がいつも使っている MTC の時に勉強する時にこのようにチャンクを使ってる…意味は一言で
 * > 表すだけで、もっとコアニュアンスとか、どういう時に使うとか…チャンクは、多いのだと4個…後ろに名詞が来るとか…
 * > 接続詞とかだったらさ、ここの後ろに原因が来て結果みたいな、そういう公式みたいにしたい。また似た単語との違いっていう
 * > のも重要視して…それぞれの漢字の、元々の意味で、これを組み合わせた時になぜこういった意味になるのか、語源は何なのか
 * > っていう由来の項目を作りたい」
 *
 * 手本はオーナーが毎日使っている Gemini の解説（コアとなる意味・ニュアンス → よく使う基本の形 → 台湾人が最も使う状況と
 * 感情 → 知っておきたい似た単語との違い）。教科書の語（動詞・副詞・接続詞・抽象名詞）は写真の物の名前より、使い方と
 * 違いの説明が要る。
 *
 * - 2026-12-01（オーナー）: ニュアンスは**意味だけでは伝わらない所だけ**、使う場面は**別の項目**（一般化した短い行）、
 *   似た語は**見出し語を最初に**・違いを詳しく（「少し書き言葉」「ほぼ同じ」）、由来の「なぜ」は台湾メモと同じ書き方（印つき）。
 *   書き言葉か話し言葉か（`register`）はカード本体が全部の語に書く。
 * - ニュアンス・場面・違い・由来の4つの欄は、**カード本体と並べて別の1回で書かせる**（`generateCard` の `book`）。本体の返事を
 *   長くしない（カードの待ち時間は本番で中央値 12.7 秒）— 2つは同時に走るので、待ち時間は長い方だけ。
 * - 型の公式（`usage_chunks[].formula`）は型と対なので本体の返事で書かせる（`bookFormulaRule`）。
 * - 写真で撮った語には作らない（費用と、物の名前には要らない説明のため）。↻ と古い単語帳の語の穴埋めは
 *   `regenerateCardSection` の同じ指示（`bookDeepSectionPrompt`）。
 */

export type BookDeepInput = {
  headword: string;
  /** 意味（一言）。分かっていれば渡す（コアの説明が意味とずれない）。 */
  meaning?: string | null;
  /** 品詞（教科書の V / N / Vs / Conj …）。 */
  partOfSpeech?: string | null;
  /** 読む人の言語の名前（「日本語」など）。 */
  nl: string;
  /** 学ぶ言語の名前（「台湾華語(繁体字)」）。 */
  targetName: string;
};

export type BookDeep = {
  core_nuance: CoreNuance | null;
  /** 使う場面（一般化した短い行、2〜3）。 */
  usage_scenes: string[];
  word_contrasts: WordContrast[];
  char_origin: CharOrigin | null;
};

const lead = (d: BookDeepInput) =>
  `${d.targetName}の単語「${d.headword}」` +
  (d.meaning ? `（意味: ${d.meaning}）` : "") +
  (d.partOfSpeech ? `（品詞: ${d.partOfSpeech}）` : "");

/**
 * **ニュアンス**（オーナー 2026-12-01「ニュアンスは意味だけでは伝わらない細かいニュアンス」）: 訳の言い換えは書かない
 * （11-30 の版は「「削る、削減する」。…」と意味から始めていた）。場面は別の項目（`usageScenesRule`）、硬さは見出しの札
 * （`register`）に出すので、ここで繰り返さない。
 */
export function coreNuanceRule(d: BookDeepInput): string {
  return (
    `- core_nuance: {core}。core は**意味（訳）だけでは伝わらない細かいニュアンス**を${d.nl}で**1つの答え・短く**:` +
    ` 1〜2文、日本語なら合わせて60字ほどまで（ほかの言語も同じくらいの短さ）。**同じことを言い直さない**` +
    `（「〜ではなく」を2回書かない・2文目で1文目をまとめ直さない。オーナー 2026-12-02「ニュアンスが長い…1つにして」）。\n` +
    `  **訳・意味の言い換えを書かない**（「〜する、〜」「〜という意味」で始めない — 意味は別の欄に出ている）。書くのは、` +
    `訳を知っただけでは分からない所: 語感（良い/悪い・強い/やわらかい・大げさ/控えめ・冷たい/温かい）、何に・誰に使うか` +
    `（対象の範囲）、言外の含み（意図して・不満を込めて・相手を立てて など）、同じ訳の${d.nl}の語との色合いの差。` +
    `書き言葉か話し言葉かは別の欄に出るので書かない。使う場面も別の項目なので書かない。\n` +
    `  例（刪減）: 全体から要らない所を選んで削り取る感じがあり、自然に減るのではなく、誰かが意図して減らす時に使う。`
  );
}

/**
 * **使う場面**（オーナー 2026-12-01「ニュアンスの下にある使う場面を分離して新たな項目として、この単語をネイティブが
 * 日常生活でこの単語を最も使う場面、状況、感情を一般化して学びたい。今の解説具体的で長すぎる。もっと分かりやすく」）。
 */
export function usageScenesRule(d: BookDeepInput): string {
  return (
    `- usage_scenes: **ネイティブ（台湾の人）が日常生活で「${d.headword}」を一番よく使う場面**を、よく使う順に2〜3個` +
    `（${d.nl}）。\n` +
    `  各1行・**短く**（日本語なら25字前後まで、ほかの言語も同じくらいの短さ）。**一般化して書く**: 「〜する時」` +
    `「〜したい時」の形で、どんな状況で・どんな気持ちで言うかが一目で分かるように。気持ちが特徴的な語なら気持ちを入れる` +
    `（例: 「相手の意見に反対して、自分の考えを通したい時」）。\n` +
    `  **具体的な人・店・ニュースの出来事・物語は書かない**（✗「政府が来年度の予算を減らすと発表したニュースを、家族が` +
    `不満そうに話す場面」→ ○「予算や人を減らす話をする時」）。どの語にも言える行（「日常会話で」「いろいろな場面で」）は書かない。`
  );
}

/** 書き言葉か話し言葉か（`extras.register`、カード本体・ニュアンスの作り直しで書く）。 */
export function registerRule(headword: string): string {
  return (
    `register: 「${headword}」が主に**書き言葉**か**話し言葉**か。` +
    `"written"（書き言葉: ニュース・公的な文書・掲示・論文・改まった場で使い、友達との会話ではふつう言わない硬い語）/ ` +
    `"spoken"（話し言葉: 会話・くだけた場で使い、改まった文章ではあまり書かない語）/ ` +
    `"none"（どちらでも普通に使う — 物の名前や日常の語の多くはこれ）。**はっきりしない時は "none"**。`
  );
}

/**
 * 似た語との違い（オーナー 2026-12-01「この単語と似ているもの どこが違うのか詳しいニュアンスが書いて、少し書き言葉とか、
 * また同じ場合はほぼ同じって書いてくれていい。関連語の項目の一番上に該当の単語を配置して」）: 見出し語の行を最初に。
 */
export function wordContrastRule(d: BookDeepInput): string {
  return (
    `- word_contrasts: **最初に「${d.headword}」自身の1行（self: true）**、続けて**学習者が取り違えやすい似た語** 2〜3。` +
    `各 {word, pinyin, zhuyin, gloss, note, self?}。\n` +
    `  word は${d.targetName}の語、pinyin は声調記号つき・音節を空白で区切る、zhuyin は注音（音節を空白で区切る）。` +
    `gloss はその語の短い訳（${d.nl}、1語〜数語）。\n` +
    `  似た語の行の note は、**「${d.headword}」と比べてどこが違うか**を${d.nl}で詳しく1〜2文: ニュアンス（語感・強さ）、` +
    `使う場面と対象、硬さ（「少し書き言葉」「より口語的」）、一緒に使う語。` +
    `**意味も使い方もほとんど同じで言い換えられる時は「ほぼ同じ」と書き**、小さな違い（硬さ・地域・頻度）があれば続けて添える。\n` +
    `  「${d.headword}」の行の note は、ほかの語と比べた時の「${d.headword}」の位置（一番普通か・硬いか・どんな時にこれを選ぶか）。\n` +
    `  似た語は**本当に取り違えやすい語だけ**（同じ字を含む・訳が同じ・教科書で並んで出る）。反義語は違いが分かりやすい時だけ1つまで。` +
    `語を並べるだけ・「似ている」だけの note は書かない。`
  );
}

/** 由来。「なぜこの意味になるか」は台湾メモと同じ書き方（1文1行・要の語句に印）— オーナー 2026-12-01。 */
export function charOriginRule(d: BookDeepInput): string {
  return (
    `- char_origin: {chars, why}。**由来**。\n` +
    `  chars: 「${d.headword}」の**字ごと**に {char, meaning, story}。meaning はその字の**もとの意味**（${d.nl}、短く）。` +
    `story はその字の成り立ち（象形・指事・会意・形声のどれか、部品が何を表すか）を${d.nl}で1〜2文。` +
    `形声文字は意味を表す部品と音を表す部品を分けて書く（例: 減 = 氵（水）+ 咸（音）→ 水が減ること）。\n` +
    `  why: **字のもとの意味を組み合わせると、なぜ今の意味になるのか**を${d.nl}で2〜3文（語の成り立ち・比喩の筋道・` +
    `古典や外来語の由来が確かなら一言）。1文ずつ短く。` +
    `**学習者がいちばん覚えておくべき語句を1〜2か所だけ ** で囲む**（例: 削り取ることと減ることが合わさって**削って量を減らす**になった）。` +
    `文全体・3か所以上は囲まない。\n` +
    `  **確かな説だけを書く**（『説文解字』や辞書に載っている通説）。説が分かれる・はっきりしない時は「一説には」と断るか、` +
    `その部分を書かない。作り話の語源を書かない。音訳の外来語（沙發・咖啡）は「音を当てた字で、字の意味は関係しない」と書く。`
  );
}

/** カード本体と並べて書かせる1回の指示（4つの欄）。 */
export function buildBookDeepPrompt(d: BookDeepInput & { langRule: string; styleRule: string }): string {
  return (
    `${lead(d)}について、教科書で学ぶ学習者のための詳しい解説を書いてください。${d.langRule}\n${d.styleRule}\n\n` +
    `${coreNuanceRule(d)}\n${usageScenesRule(d)}\n${wordContrastRule(d)}\n${charOriginRule(d)}\n\n` +
    `**出力は JSON オブジェクト1つだけ**（前置き・コードフェンス不要）: ` +
    `{"core_nuance":{"core":""},"usage_scenes":[""],"word_contrasts":[{"word":"","pinyin":"","zhuyin":"","gloss":"","note":"","self":true}],` +
    `"char_origin":{"chars":[{"char":"","meaning":"","story":""}],"why":""}}` +
    ` — 例の空の値は形を示すだけ。全部を内容で埋める。`
  );
}

export type BookDeepSection = "core_nuance" | "usage_scenes" | "word_contrast" | "char_origin";

/** 単語帳の語の詳しい解説の節（`card-sections.ts` の名前）。 */
export const BOOK_DEEP_SECTIONS: readonly BookDeepSection[] = ["core_nuance", "usage_scenes", "word_contrast", "char_origin"];

/** 項目1つの作り直し（↻・古い単語帳の語の穴埋め）の指示と、受ける形。 */
export function bookDeepSectionPrompt(
  section: BookDeepSection,
  d: BookDeepInput,
): { rule: string; shape: string; schema: z.ZodTypeAny } {
  switch (section) {
    case "core_nuance":
      // 書き言葉か話し言葉かも一緒に（古い単語帳の語は ↻ で付く。新しい語はカード本体が書く）。
      return {
        rule: `${coreNuanceRule(d)}\n- ${registerRule(d.headword)}`,
        shape: `{"core_nuance":{"core":""},"register":"written|spoken|none"}`,
        schema: z.object({
          core_nuance: CoreNuanceSchema.refine((c) => c.core.trim().length > 0),
          register: WordRegisterSchema.optional().catch(undefined),
        }),
      };
    case "usage_scenes":
      return {
        rule: usageScenesRule(d),
        shape: `{"usage_scenes":[""]}`,
        schema: z.object({ usage_scenes: z.array(z.string()).min(1).max(4) }),
      };
    case "word_contrast":
      return {
        rule: wordContrastRule(d),
        shape: `{"word_contrasts":[{"word":"","pinyin":"","zhuyin":"","gloss":"","note":"","self":true}]}`,
        schema: z.object({ word_contrasts: z.array(WordContrastSchema).min(1).max(5) }),
      };
    case "char_origin":
      return {
        rule: charOriginRule(d),
        shape: `{"char_origin":{"chars":[{"char":"","meaning":"","story":""}],"why":""}}`,
        schema: z.object({
          char_origin: CharOriginSchema.refine((c) => c.chars.length > 0 || c.why.trim().length > 0),
        }),
      };
  }
}

const HAN = /\p{Script=Han}/u;

/** 返事を読む（崩れた欄は空にする — ほかの欄は残す）。 */
export function parseBookDeep(raw: unknown, headword: string): BookDeep {
  const o = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const core = CoreNuanceSchema.safeParse(o.core_nuance);
  const contrasts = z.array(WordContrastSchema).safeParse(o.word_contrasts);
  const origin = CharOriginSchema.safeParse(o.char_origin);
  const scenes = z.array(z.string()).safeParse(o.usage_scenes);
  return {
    core_nuance: core.success && core.data.core.trim() ? { core: core.data.core.trim(), scenes: [] } : null,
    usage_scenes: scenes.success ? tidyScenes(scenes.data) : [],
    word_contrasts: contrasts.success ? tidyContrasts(contrasts.data, headword) : [],
    char_origin: origin.success ? tidyOrigin(origin.data, headword) : null,
  };
}

/** 使う場面: 空と同じ行を落とし、よく使う順の3つまで。 */
export function tidyScenes(list: string[]): string[] {
  const out: string[] = [];
  for (const raw of list) {
    const s = (raw ?? "").trim();
    if (s && !out.includes(s)) out.push(s);
  }
  return out.slice(0, 3);
}

/**
 * 似た語の並びを整える: 空の行・note の無い行・同じ語の2行目を落とし、見出し語の行は1つだけ**最初に**置く
 * （オーナー 2026-12-01「一番上に該当の単語を配置して」。AI が self を付け忘れても、語が見出し語なら見出し語の行）。
 * 似た語が1つも無ければ空（見出し語だけでは比べられない）。
 */
export function tidyContrasts(list: WordContrast[], headword: string): WordContrast[] {
  const seen = new Set<string>();
  const others: WordContrast[] = [];
  let self: WordContrast | null = null;
  for (const c of list) {
    const word = (c.word ?? "").trim();
    const note = (c.note ?? "").trim();
    if (!word || !note || !HAN.test(word)) continue;
    if (word === headword || c.self) {
      if (word === headword && !self) self = { ...c, word, note, self: true };
      continue;
    }
    if (seen.has(word)) continue;
    seen.add(word);
    others.push({ ...c, word, note, self: undefined });
  }
  if (others.length === 0) return [];
  return [...(self ? [self] : []), ...others.slice(0, 3)];
}

/** 由来の字は見出し語の字だけ、見出し語の順に（同じ字は1回）。 */
export function tidyOrigin(o: CharOrigin, headword: string): CharOrigin | null {
  const chars = [...headword].filter((c) => HAN.test(c));
  const byChar = new Map<string, CharOrigin["chars"][number]>();
  for (const c of o.chars) {
    const ch = (c.char ?? "").trim();
    if (ch.length !== 1 || !chars.includes(ch) || byChar.has(ch)) continue;
    if (!(c.meaning ?? "").trim() && !(c.story ?? "").trim()) continue;
    byChar.set(ch, { char: ch, meaning: (c.meaning ?? "").trim(), story: (c.story ?? "").trim() });
  }
  const ordered = [...new Set(chars)].map((ch) => byChar.get(ch)).filter((c): c is NonNullable<typeof c> => !!c);
  const why = (o.why ?? "").trim();
  if (ordered.length === 0 && !why) return null;
  return { chars: ordered, why };
}

/**
 * 型の公式（単語帳の語だけ、本体の返事の `usage_chunks` に足す指示）。写真の語の型の規則（具体語で埋める・
 * 程度の語は固定）はそのまま — 公式は具体的な型の**上に**出す、もう1つの見方。
 */
export function bookFormulaRule(headword: string, nl: string): string {
  return (
    `  **この語は教科書の単語帳の語。型は多くて4つまで**（よく使う順。無理に4つにしない）。` +
    `動詞・副詞・接続詞・抽象名詞なら、後ろに何が来るか・何と組むかの型を優先する（名詞の後に来る結果、良くない結果、` +
    `接続詞なら 原因→結果 など）。\n` +
    `  各型に **formula** も付ける: その型の**公式**を、決まった語（${"学ぶ言語"}）と、入る物の役割（slot: true、` +
    `${nl}の短い名前: 名詞・動詞・人・原因・結果・良くない結果・条件・数量・場所 など）を順に並べた配列 [{text, slot?}]。` +
    `「${headword}」は必ず決まった語として入れる。例: [{"text":"非"},{"text":"名詞","slot":true}] / ` +
    `[{"text":"除非"},{"text":"条件","slot":true},{"text":"，否則"},{"text":"結果","slot":true}] / ` +
    `[{"text":"因為"},{"text":"原因","slot":true},{"text":"，所以"},{"text":"結果","slot":true}]。` +
    `parts（具体的な型）は、その公式に一番よく入る語で埋めた1つ（長さの決まりは上のまま。接続詞の型など長くなる時は、` +
    `公式の前半だけを具体語で埋めてよい — 例: 公式 因為 [原因]，所以 [結果] の parts は 因為＋下雨）。`
  );
}
