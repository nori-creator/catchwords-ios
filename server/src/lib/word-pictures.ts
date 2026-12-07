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
 * - **4コマ（comic）**（オーナー 2026-12-07「はい　全てその通りですすめて」— 案の頁 https://claude.ai/artifact/8p6WCFmdmuvEc3EntuXSb6
 *   の C）: 話の流れで意味が決まる語（接続詞・副詞: 終於・反而・因此・即使・不但…而且）は、その語が要る短い話を 2×2 の4コマ
 *   1枚に描く。字幕（各コマの短い文）は絵に入れず、アプリが1コマずつ大きく出して下に置く。**先に開発者だけ**（`allowComic`）。
 *
 * ここは AI と DB に触らない部分（指示・読み分け・絵の指示文・縦横の比）。呼ぶ口は `word-pictures.functions.ts`。
 */

/** `gloss`: 4コマの字幕の訳（計画を作った人の表示言語）。保存の時は `glosses` に移す。 */
export type PicturePanel = { caption: string; scene: string; gloss?: string };
/**
 * `style`: 写真のような絵（物・人・場所・動作）か、図・アイコン風のすっきりした絵（減少の下がる棒グラフと矢印のような、
 * 形のない意味を表す絵）か。どちらがその語に合うかは計画の AI が決める（オーナー 2026-11-29）。
 */
export type PictureStyle = "photo" | "illustration";
export type PictureKind = "one" | "panels" | "comic";
export type PicturePlan = { kind: PictureKind; style: PictureStyle; panels: PicturePanel[] };

/** 4コマのコマの数（2×2）。 */
export const COMIC_PANELS = 4;

/** 見出し語の部分（不但…而且 → 不但・而且）。4コマの字幕に全部が入っているかを見る。 */
export function headwordParts(headword: string): string[] {
  return headword
    .split(/…+|\.{2,}|⋯+|～|~/)
    .map((p) => p.trim())
    .filter((p) => p.length > 0);
}

/** 4コマの字幕のどれかに、見出し語の部分がそれぞれ入っているか（入っていないと、どのコマでその語が効くのか分からない）。 */
export function comicCoversHeadword(plan: PicturePlan, headword: string): boolean {
  if (plan.kind !== "comic") return true;
  const all = plan.panels.map((p) => p.caption).join("");
  return headwordParts(headword).every((part) => all.includes(part));
}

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
export function buildPicturePlanPrompt(
  w: { headword: string; pinyin?: string; meaning: string; sentence?: string | null },
  opts: { comic?: boolean; preferComic?: boolean; glossLanguage?: string } = {},
): string {
  const comic = opts.comic || opts.preferComic;
  const gloss = opts.glossLanguage || "日本語";
  const comicRule = comic
    ? `
- 話の流れで意味が決まる語（接続詞・副詞・話の流れの語: 終於・反而・因此・即使・不但…而且・竟然・原來・難怪・結果・於是・本來 など）は、
  その語が要る短い話を4コマ漫画（comic）にする。panels はちょうど4つ（1→2→3→4 の順に話が進む）。4コマとも同じ人物。
  caption: 各コマの短い文（繁体字の台湾華語、TOCFL 1〜2級のやさしい語だけ、句読点を含めて14字以内、文末の「。」は付けない）。
  見出し語は、その語が効くコマ（多くは3か4コマ目）の caption に必ず入れる（不但…而且 のような組の語は両方を入れる）。
  gloss: その caption の${gloss}の訳（直訳でなく自然な短い言い方）。
  scene: そのコマの絵（英語、1〜2文: 人物の動き・表情・場所）。${opts.preferComic ? "\n  **この語は必ず4コマ（comic）にする。**" : ""}`
    : "";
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
- ${comic ? "助詞・感嘆詞など、4コマにしない語で" : "連詞・助詞・感嘆詞など、"}1つの絵で表しにくい語は、その語が要る典型的な場面か表情を1枚（${comic ? "了 → 食べ終わった空の皿" : "因為下雨所以… → 雨で家にいる人"}）。${comicRule}

JSON だけを返す:
{"kind":"one","style":"photo"|"illustration","panels":[{"caption":"…","scene":"…"}]}
または {"kind":"panels","style":"photo"|"illustration","panels":[{"caption":"…","scene":"…"},…]}（2〜3枚）${
    comic ? '\nまたは {"kind":"comic","style":"illustration","panels":[{"caption":"…","gloss":"…","scene":"…"},…]}（ちょうど4つ）' : ""
  }

style: 物・人・動作・場所は "photo"（写真のような絵）。図・記号・グラフ・アイコンで表す方が分かる語は "illustration"
（白い背景のすっきりした平面のイラスト）。
caption: アプリが絵の下に出す句（繁体字、その語を含む、12字以内。one は語そのもの${comic ? "。comic は上の決まり" : ""}）。
scene: 絵を描く AI への指示（英語、1〜3文、具体的に: 何が・どこに・どんな形・どんな色か）。字・文字・数字・看板・ロゴは描かせない
（矢印・棒・線・記号は描いてよい）。人を描く時は台湾の日常の人。並べる時は、すべての枚で同じ人・物・場所にし、違いだけを書く。`;
}

function clean(s: unknown, max: number): string {
  return typeof s === "string" ? s.replace(/\s+/g, " ").trim().slice(0, max) : "";
}

/**
 * AI の返事から絵の計画を読む（前後の文や ``` を許す）。形が違えば null。style が無ければ写真。4コマは `allowComic` の時だけ
 * （ちょうど4つのコマ、絵はいつもイラスト）。許されていない・コマが足りない4コマは、並べる絵か1枚の絵として読む。
 */
export function parsePicturePlan(text: string, opts: { allowComic?: boolean } = {}): PicturePlan | null {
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
    .map((p) => {
      const panel: PicturePanel = { caption: clean((p as PicturePanel)?.caption, 24), scene: clean((p as PicturePanel)?.scene, 500) };
      const gloss = clean((p as PicturePanel)?.gloss, 160);
      if (gloss) panel.gloss = gloss;
      return panel;
    })
    .filter((p) => p.scene.length > 0)
    .slice(0, COMIC_PANELS);
  if (panels.length === 0) return null;
  if (o.kind === "comic" && opts.allowComic && panels.length === COMIC_PANELS && panels.every((p) => p.caption.length > 0)) {
    return { kind: "comic", style: "illustration", panels };
  }
  const plain = panels.map(({ caption, scene }) => ({ caption, scene }));
  const kind = (o.kind === "panels" || o.kind === "comic") && plain.length >= 2 ? "panels" : "one";
  const style: PictureStyle = o.style === "illustration" ? "illustration" : "photo";
  return { kind, style, panels: kind === "one" ? plain.slice(0, 1) : plain.slice(0, 3) };
}

/**
 * 4コマの絵の指示（2026-12-07 に CI で作った5枚の見本 `scripts/picture-samples/requests.json` と同じ言い方）。コマの枠に細い
 * 線を引かせる（アプリがコマを切り分けやすい）。字の出やすい物（看板・黒板・画面・本・箱）は白紙にさせる — 見本の 因此 で、
 * 「字なし」と言っても黒板に字のような模様が出た。
 */
function comicPrompt(plan: PicturePlan, again: boolean): string {
  const parts = plan.panels.map((p, i) => `Panel ${i + 1}: ${p.scene}`).join(" ");
  const strict = again
    ? " The last attempt showed writing: this time draw every sign, board, screen, page, label and package completely blank, and leave walls plain."
    : "";
  return (
    "A four-panel comic laid out as a 2x2 grid of four equal square panels with thin white gutters, read left to right, top to bottom. " +
    "Each panel has a thin dark outline and the picture stays inside it. " +
    "Clean modern flat illustration with soft natural colors, gentle shading and warm daylight, an everyday setting in Taiwan. " +
    "The same characters, drawn the same way in every panel, with clear facial expressions so the feeling of each moment is easy to read. " +
    "Absolutely no text anywhere: no letters, no Chinese characters, no numbers, no speech bubbles, no captions, no signs or labels with writing, " +
    "no clocks; every sign, board, screen, book page and package is blank." +
    strict +
    ` ${parts}`
  );
}

/** 絵を描く AI への指示。字を描かせない。並べる絵は横長の1枚に等しい幅で。`again`: 字が出た絵の描き直し（4コマ）。 */
export function picturePrompt(plan: PicturePlan, again = false): string {
  if (plan.kind === "comic") return comicPrompt(plan, again);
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

/** 縦横の比: 1枚と4コマは正方形、2枚は 21:9、3枚は 4:1（Nano Banana 2.1 が受ける比）。 */
export function pictureAspect(plan: PicturePlan): "1:1" | "21:9" | "4:1" {
  if (plan.kind === "one" || plan.kind === "comic") return "1:1";
  return plan.panels.length >= 3 ? "4:1" : "21:9";
}

/**
 * 絵の大きさ。4コマは 2K（1コマが画面の幅いっぱいに出るので、1K だと約 2.3 倍に引き伸ばす — 2026-12-07 の案の頁）。2K の値段は
 * Google の公式の値段の表で確かめていない（第三者のまとめでは 1枚 約 0.05 ドル。1K は 約 0.034 ドル）。受けない時は 1K で描き直す。
 */
export function pictureSize(plan: PicturePlan): "1K" | "2K" {
  return plan.kind === "comic" ? "2K" : "1K";
}

/** 描いた絵に字が出ていないかを見る AI への指示（4コマ。字の出た絵は1回だけ描き直す）。 */
export const PICTURE_TEXT_CHECK_PROMPT =
  'Look at this picture. Is there any visible writing in it: letters, Chinese or Japanese characters, digits, or marks that look like ' +
  'writing (on signs, boards, screens, books, clothes, packages)? Lines, arrows and simple shapes are not writing. ' +
  'Answer with JSON only: {"text": true} or {"text": false}.';

/** 字の点検の返事を読む。読めなければ null（点検しなかったのと同じ）。 */
export function parseTextCheck(text: string): boolean | null {
  const m = text.match(/"text"\s*:\s*(true|false)/);
  return m ? m[1] === "true" : null;
}

/** 4コマの字幕の訳の頼み（読む人の表示言語に無い時だけ。訳は共有する）。 */
export function captionGlossPrompt(captions: string[], languageName: string): string {
  return `次の台湾華語の${captions.length}つの文（4コマ漫画の各コマの字幕）を${languageName}に訳す。直訳でなく、その言語で最も自然な短い言い方。
話は1→${captions.length}の順に続いている。JSON の文字列の配列だけを返す（${captions.length}つ、順番どおり）。
${captions.map((c, i) => `${i + 1}. ${c}`).join("\n")}`;
}

/** 訳の返事を読む（数が合わなければ null）。 */
export function parseCaptionGlosses(text: string, count: number): string[] | null {
  const m = text.match(/\[[\s\S]*\]/);
  if (!m) return null;
  try {
    const a = JSON.parse(m[0]) as unknown;
    if (!Array.isArray(a) || a.length !== count) return null;
    const out = a.map((x) => clean(x, 160));
    return out.every((x) => x.length > 0) ? out : null;
  } catch {
    return null;
  }
}

/** 保存の形: 4コマの訳はコマから外して `glosses`（表示言語 → コマごとの訳）に置く。ほかの絵はそのまま。 */
export function storedPlan(plan: PicturePlan, glossLanguage: string): PicturePlan & { glosses?: Record<string, string[]> } {
  if (plan.kind !== "comic") return plan;
  const glosses = plan.panels.map((p) => p.gloss ?? "");
  const panels = plan.panels.map(({ caption, scene }) => ({ caption, scene }));
  return glosses.every((g) => g.length > 0) ? { ...plan, panels, glosses: { [glossLanguage]: glosses } } : { ...plan, panels };
}

/** 保存した計画から、その表示言語の訳（無ければ null）。 */
export function storedGlosses(plan: unknown, language: string, count: number): string[] | null {
  const g = (plan as { glosses?: Record<string, unknown> } | null)?.glosses?.[language];
  return Array.isArray(g) && g.length === count && g.every((x) => typeof x === "string" && x.length > 0) ? (g as string[]) : null;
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
