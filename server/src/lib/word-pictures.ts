/**
 * **単語の絵（Pro）— すべての品詞に絵を付ける**（オーナー決定 2026-11-29、`docs/evolution/word-pictures.md`）。
 *
 * - 絵は語ごとに1回だけ作り、**全員で共有**する（絵に字を入れない — 字・読み・意味はアプリが重ねる）。見せるのは Pro の人だけ
 *   （オーナー「みせない」）。
 * - 品詞で絵の形を変える（オーナーの手本の表）: 名詞は物・動詞は動作・形容詞は様子の場面を1枚。副詞・限定詞・介詞・量詞・助動詞は
 *   違いを並べて2〜3枚。連詞・助詞・感嘆詞は例文の場面を1枚。
 * - 並べる絵も**横長の1枚**に描かせる（費用は1語1枚、同じ人・物で違いだけが変わる）。アプリが枚数で等分して句を下に出す。
 *
 * ここは AI と DB に触らない部分（指示・読み分け・絵の指示文・縦横の比）。呼ぶ口は `word-pictures.functions.ts`。
 */

export type PicturePanel = { caption: string; scene: string };
export type PicturePlan = { kind: "one" | "panels"; panels: PicturePanel[] };

/**
 * 絵を作る AI の既定（オーナー 2026-11-29「とりあえず google の今の api で」）。開発者の画面で替えられる（`word_pictures`）。
 * Nano Banana 2.1（2026-10-06 に正式版、1K で1枚 約 0.034 ドル）。前の `gemini-3.1-flash-image-preview` は 2026-06-25 に
 * 提供が終わり、`gemini-3.1-flash-image` も 10-06 に非推奨（後継がこれ）。21:9・4:1 の比も受ける。
 */
export const DEFAULT_WORD_PICTURE_PROVIDER = "google";
export const DEFAULT_WORD_PICTURE_MODEL = "gemini-nano-banana-2.1";

/** 絵の計画を AI に頼む指示（語・読み・意味・例文から、品詞に合う形を選ばせる）。 */
export function buildPicturePlanPrompt(w: { headword: string; pinyin?: string; meaning: string; sentence?: string | null }): string {
  return `あなたは台湾華語の単語帳の絵を考える係です。次の語を、字が読めない人でも絵を見て意味が分かるようにします。
語: ${w.headword}${w.pinyin ? `（${w.pinyin}）` : ""}
意味: ${w.meaning}
${w.sentence ? `例文: ${w.sentence}\n` : ""}
品詞に合わせて、次のどちらかの形を選び、JSON だけを返してください。
{"kind":"one","panels":[{"caption":"…","scene":"…"}]} または {"kind":"panels","panels":[{"caption":"…","scene":"…"},…]}（2〜3枚）

- 名詞: one。物・人・場所そのもの（台湾でよく見る形）。
- 動詞: one。人がその動作をしている瞬間。
- 形容詞: one。その様子が一目で分かる場面（比べた方が分かる語 — 大/小・快/慢 — は panels 2枚）。
- 副詞・程度: panels 3枚。同じ動作の程度の違い（例: 慢慢地跑 / 正常地跑 / 非常快地跑）。
- 助動詞: panels 2〜3枚で意味の違う語と並べる（能 / 可以 / 一定）か、例文の場面を one。
- 限定詞・指示詞・数量: panels 2〜3枚。同じ物で範囲の違い（這隻狗 / 那隻狗 / 每隻狗、一個 / 一些 / 所有的蘋果）。
- 量詞: panels 1〜3枚。その量詞で数える代表の物（一瓶水・一本書・一雙鞋）。1枚なら one。
- 介詞・方位: panels 2〜3枚。同じ物で位置の違い（在桌子上 / 在桌子下 / 在箱子之間）。
- 連詞: one。例文の2つの部分が1枚で分かる場面（因為下雨，所以沒去公園）。
- 助詞・感嘆詞: one。例文・表情の場面。

caption: アプリが絵の下に出す句（繁体字、その語を含む、12字以内。one の名詞・動詞は語そのもの）。
scene: 絵を描く AI への指示（英語、1〜2文、具体的に: 何が・どこに・どんな様子か）。写真のような絵。字・看板・ロゴ・数字は描かせない。
人を描く時は台湾の日常の人。並べる時は、すべての枚で同じ人・物・場所にし、違いだけを書く。`;
}

function clean(s: unknown, max: number): string {
  return typeof s === "string" ? s.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

/** AI の返事から絵の計画を読む（前後の文や ``` を許す）。形が違えば null。 */
export function parsePicturePlan(text: string): PicturePlan | null {
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) return null;
  let raw: unknown;
  try {
    raw = JSON.parse(m[0]);
  } catch {
    return null;
  }
  const o = raw as { kind?: unknown; panels?: unknown };
  const panels = (Array.isArray(o.panels) ? o.panels : [])
    .map((p) => ({ caption: clean((p as PicturePanel)?.caption, 24), scene: clean((p as PicturePanel)?.scene, 400) }))
    .filter((p) => p.scene.length > 0)
    .slice(0, 3);
  if (panels.length === 0) return null;
  const kind = o.kind === "panels" && panels.length >= 2 ? "panels" : "one";
  return { kind, panels: kind === "one" ? panels.slice(0, 1) : panels };
}

/** 絵を描く AI への指示。字を描かせない。並べる絵は横長の1枚に等しい幅で。 */
export function picturePrompt(plan: PicturePlan): string {
  const tail = "Natural light, simple uncluttered background. No text, no letters, no numbers, no signs, no logos, no watermark.";
  if (plan.kind === "one") {
    return `A photo-realistic image: ${plan.panels[0].scene} Centered subject. ${tail}`;
  }
  const n = plan.panels.length;
  const parts = plan.panels.map((p, i) => `Panel ${i + 1} (from the left): ${p.scene}`).join(" ");
  return `One photo-realistic image made of ${n} equal side-by-side panels separated by thin white gaps. Every panel uses the same people, objects, setting, camera angle and lighting; only the described difference changes. ${parts} No panel labels. ${tail}`;
}

/** 縦横の比: 1枚は正方形、2枚は 21:9、3枚は 4:1（Nano Banana 2.1 が受ける比）。 */
export function pictureAspect(plan: PicturePlan): "1:1" | "21:9" | "4:1" {
  if (plan.kind === "one") return "1:1";
  return plan.panels.length >= 3 ? "4:1" : "21:9";
}

/** 開発者の設定（`app_config.word_pictures`）を読む。知らない会社は既定に戻す。 */
export function wordPictureConfig(raw: unknown): { provider: "google" | "openai"; model: string } {
  const o = (raw ?? {}) as { provider?: unknown; model?: unknown };
  const provider = o.provider === "openai" ? "openai" : "google";
  const model = typeof o.model === "string" && o.model.trim() ? o.model.trim() : provider === "google" ? DEFAULT_WORD_PICTURE_MODEL : "gpt-image-2";
  return { provider, model };
}

/** 共有の置き場所の名前（`stickers` の `shared/word-pictures/` の下。語の字は URL に入れない）。 */
export function picturePath(language: string, headword: string, at: number): string {
  let h = 0;
  for (const ch of headword) h = (Math.imul(h, 31) + (ch.codePointAt(0) ?? 0)) >>> 0;
  return `shared/word-pictures/${language}/${h.toString(36)}-${at.toString(36)}.png`;
}
