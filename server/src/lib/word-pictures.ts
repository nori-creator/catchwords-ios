/**
 * **単語の絵（Pro）— すべての品詞に絵を付ける**（オーナー決定 2026-11-29、`docs/evolution/word-pictures.md`）。
 *
 * - 絵は語ごとに1回だけ作り、**全員で共有**する（絵に字を入れない — 字・読み・意味はアプリが重ねる）。見せるのは Pro の人だけ
 *   （オーナー「みせない」）。
 * - **その語をいちばん分かりやすく表す絵**（オーナー 2026-11-29「その単語を表す最適な画像を作って。減少だったら…グラフの下降が
 *   最適でしょ」）。物・人・動作は写真のような絵、形のない意味（増減・変化・比較）は図・矢印・グラフのイラスト。品詞ごとの形
 *   （オーナーの手本の表: 違いで分かる語は2〜3枚並べる…）は迷った時の目安で、規則にしない。
 * - 並べる絵も**横長の1枚**に描かせる（費用は1語1枚、同じ人・物で違いだけが変わる）。アプリが枚数で等分して句を下に出す。
 *
 * ここは AI と DB に触らない部分（指示・読み分け・絵の指示文・縦横の比）。呼ぶ口は `word-pictures.functions.ts`。
 */

export type PicturePanel = { caption: string; scene: string };
/**
 * `style`: 写真のような絵（物・人・場所・動作）か、図・アイコン風のすっきりした絵（減少の下がる棒グラフと矢印のような、
 * 形のない意味を表す絵）か。どちらがその語に合うかは計画の AI が決める（オーナー 2026-11-29）。
 */
export type PictureStyle = "photo" | "illustration";
export type PicturePlan = { kind: "one" | "panels"; style: PictureStyle; panels: PicturePanel[] };

/**
 * 絵を作る AI の既定（オーナー 2026-11-29「とりあえず google の今の api で」）。開発者の画面で替えられる（`word_pictures`）。
 * Nano Banana 2.1（2026-10-06 に正式版、1K で1枚 約 0.034 ドル）。前の `gemini-3.1-flash-image-preview` は 2026-06-25 に
 * 提供が終わり、`gemini-3.1-flash-image` も 10-06 に非推奨（後継がこれ）。21:9・4:1 の比も受ける。
 */
export const DEFAULT_WORD_PICTURE_PROVIDER = "google";
export const DEFAULT_WORD_PICTURE_MODEL = "gemini-nano-banana-2.1";

/**
 * 絵の計画を AI に頼む指示。**いちばん大事なのは「その語をいちばん分かりやすく表す絵」**（オーナー 2026-11-29「前に言った
 * ことを完全に言われた通りするのではなく、その単語を表す最適な画像を作って。減少だったら…グラフの下降が最適でしょ」）。
 * 品詞ごとの形（オーナーの手本の表）は迷った時の目安で、規則ではない。
 */
export function buildPicturePlanPrompt(w: { headword: string; pinyin?: string; meaning: string; sentence?: string | null }): string {
  return `あなたは台湾華語の単語帳の絵を考える係です。次の語を、字が読めない人でも絵を見た瞬間に意味が分かるようにします。
語: ${w.headword}${w.pinyin ? `（${w.pinyin}）` : ""}
意味: ${w.meaning}
${w.sentence ? `例文（参考。絵は例文の場面でなく、語そのものを表す）: ${w.sentence}\n` : ""}
いちばん大事なこと: この語で画像検索した時に、台湾の人もほかの国の人も「これはこの語だ」とすぐ分かる、いちばん典型的で
分かりやすい表し方を選ぶ。品詞で形を決めつけない。
- 形のない意味（増減・変化・比較・程度・抽象的な考え）は、人や場面の写真より、図・記号・グラフで表す方が伝わる。
  例: 減少 → 右下がりの矢印と、だんだん低くなる棒グラフ（イラスト）。增加 → 右上がりの矢印と高くなる棒グラフ。
  上升・下降・改善・平均・比較 なども同じ考え方。
- 物・人・場所・食べ物・動物は、その物そのものの写真。動作は、その動作をしている人の写真（跑步・喝水・寫字）。
- 違いで分かる語（程度の副詞 慢慢地/很快地、位置の介詞 在…上/下、指示の 這/那/每、量詞 一瓶/一本/一雙）は、同じ物で違いだけを
  変えた絵を 2〜3枚並べる（panels）。1枚で分かる語は並べない。
- 連詞・助詞・感嘆詞など、1つの絵で表しにくい語は、その語が要る典型的な場面か表情を1枚（因為下雨所以… → 雨で家にいる人）。

JSON だけを返す:
{"kind":"one","style":"photo"|"illustration","panels":[{"caption":"…","scene":"…"}]}
または {"kind":"panels","style":"photo"|"illustration","panels":[{"caption":"…","scene":"…"},…]}（2〜3枚）

style: 物・人・動作・場所は "photo"（写真のような絵）。図・記号・グラフ・アイコンで表す方が分かる語は "illustration"
（白い背景のすっきりした平面のイラスト）。
caption: アプリが絵の下に出す句（繁体字、その語を含む、12字以内。one は語そのもの）。
scene: 絵を描く AI への指示（英語、1〜3文、具体的に: 何が・どこに・どんな形・どんな色か）。字・文字・数字・看板・ロゴは描かせない
（矢印・棒・線・記号は描いてよい）。人を描く時は台湾の日常の人。並べる時は、すべての枚で同じ人・物・場所にし、違いだけを書く。`;
}

function clean(s: unknown, max: number): string {
  return typeof s === "string" ? s.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

/** AI の返事から絵の計画を読む（前後の文や ``` を許す）。形が違えば null。style が無ければ写真。 */
export function parsePicturePlan(text: string): PicturePlan | null {
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) return null;
  let raw: unknown;
  try {
    raw = JSON.parse(m[0]);
  } catch {
    return null;
  }
  const o = raw as { kind?: unknown; style?: unknown; panels?: unknown };
  const panels = (Array.isArray(o.panels) ? o.panels : [])
    .map((p) => ({ caption: clean((p as PicturePanel)?.caption, 24), scene: clean((p as PicturePanel)?.scene, 500) }))
    .filter((p) => p.scene.length > 0)
    .slice(0, 3);
  if (panels.length === 0) return null;
  const kind = o.kind === "panels" && panels.length >= 2 ? "panels" : "one";
  const style: PictureStyle = o.style === "illustration" ? "illustration" : "photo";
  return { kind, style, panels: kind === "one" ? panels.slice(0, 1) : panels };
}

/** 絵を描く AI への指示。字を描かせない。並べる絵は横長の1枚に等しい幅で。 */
export function picturePrompt(plan: PicturePlan): string {
  const look =
    plan.style === "illustration"
      ? "A clean, modern flat vector illustration in the style of a clear infographic icon: bold simple shapes, a few harmonious colors, plain white background, generous margins."
      : "A photo-realistic image with natural light and a simple uncluttered background.";
  const tail = "No text, no letters, no words, no numbers, no signs, no logos, no watermark.";
  if (plan.kind === "one") {
    return `${look} ${plan.panels[0].scene} The subject is centered and fills most of the frame. ${tail}`;
  }
  const n = plan.panels.length;
  const parts = plan.panels.map((p, i) => `Panel ${i + 1} (from the left): ${p.scene}`).join(" ");
  return `${look} One image made of ${n} equal side-by-side panels separated by thin white gaps. Every panel uses the same people, objects, setting, camera angle and style; only the described difference changes. ${parts} No panel labels. ${tail}`;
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
