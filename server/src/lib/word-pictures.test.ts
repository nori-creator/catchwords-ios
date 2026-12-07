import { describe, expect, it } from "vitest";
import {
  DEFAULT_WORD_PICTURE_MODEL,
  buildPicturePlanPrompt,
  captionGlossPrompt,
  comicCoversHeadword,
  headwordParts,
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
  type PicturePlan,
} from "./word-pictures";

describe("word pictures: the plan", () => {
  it("reads one picture and a row of panels, with code fences around", () => {
    const one = parsePicturePlan('```json\n{"kind":"one","panels":[{"caption":"狗","scene":"A golden retriever sitting."}]}\n```');
    expect(one).toEqual({ kind: "one", style: "photo", panels: [{ caption: "狗", scene: "A golden retriever sitting." }] });
    const three = parsePicturePlan(
      '{"kind":"panels","panels":[{"caption":"慢慢地跑","scene":"a"},{"caption":"正常地跑","scene":"b"},{"caption":"非常快地跑","scene":"c"},{"caption":"x","scene":"d"}]}',
    );
    expect(three?.kind).toBe("panels");
    expect(three?.panels.map((p) => p.caption)).toEqual(["慢慢地跑", "正常地跑", "非常快地跑"]);
  });

  it("turns a one-panel 'panels' into one picture, and refuses nonsense", () => {
    expect(parsePicturePlan('{"kind":"panels","panels":[{"caption":"一瓶水","scene":"A bottle of water."}]}')?.kind).toBe("one");
    expect(parsePicturePlan("no json here")).toBeNull();
    expect(parsePicturePlan('{"kind":"one","panels":[]}')).toBeNull();
  });

  it("asks for the clearest picture of the word, the parts of speech only a guide", () => {
    const p = buildPicturePlanPrompt({ headword: "減少", meaning: "減る", sentence: "我們要減少垃圾。" });
    // The owner's example (2026-11-29): 減少 is a falling bar chart with a downward arrow, not a scene of the sentence.
    expect(p).toContain("右下がりの矢印");
    expect(p).toContain("品詞で形を決めつけない");
    expect(p).toContain("絵は例文の場面でなく、語そのものを表す");
    for (const part of ["慢慢地", "在…上", "一瓶", "連詞"]) expect(p).toContain(part);
  });

  it("reads the style, a photo when it is missing", () => {
    expect(parsePicturePlan('{"kind":"one","style":"illustration","panels":[{"caption":"減少","scene":"Falling bars."}]}')?.style).toBe(
      "illustration",
    );
    expect(parsePicturePlan('{"kind":"one","panels":[{"caption":"狗","scene":"A dog."}]}')?.style).toBe("photo");
  });
});

describe("word pictures: what the image AI is asked", () => {
  it("never asks for text, and keeps panels the same but for the difference", () => {
    const one = picturePrompt({ kind: "one", style: "photo", panels: [{ caption: "狗", scene: "A dog." }] });
    expect(one).toMatch(/No text, no letters/);
    expect(one).toMatch(/photo-realistic/);
    const chart = picturePrompt({ kind: "one", style: "illustration", panels: [{ caption: "減少", scene: "Falling bars." }] });
    expect(chart).toMatch(/flat vector illustration/);
    expect(chart).not.toMatch(/photo-realistic/);
    const row = picturePrompt({
      kind: "panels",
      style: "photo",
      panels: [
        { caption: "在桌子上", scene: "A cat on a wooden table." },
        { caption: "在桌子下", scene: "The cat under the table." },
      ],
    });
    expect(row).toMatch(/2 equal side-by-side panels/);
    expect(row).toMatch(/same people, objects, setting/);
    expect(row).toMatch(/Panel 2 \(from the left\): The cat under the table\./);
  });

  it("is square for one picture and wide for a row", () => {
    expect(pictureAspect({ kind: "one", style: "photo", panels: [{ caption: "", scene: "x" }] })).toBe("1:1");
    expect(pictureAspect({ kind: "panels", style: "photo", panels: [{ caption: "", scene: "x" }, { caption: "", scene: "y" }] })).toBe("21:9");
    const three = { caption: "", scene: "x" };
    expect(pictureAspect({ kind: "panels", style: "photo", panels: [three, three, three] })).toBe("4:1");
  });
});

describe("word pictures: the developer's model setting", () => {
  it("uses Google's current image model by default, and takes OpenAI when chosen", () => {
    expect(wordPictureConfig(null)).toEqual({ provider: "google", model: DEFAULT_WORD_PICTURE_MODEL });
    expect(wordPictureConfig({ provider: "openai", model: "gpt-image-2.6-sunburst" })).toEqual({
      provider: "openai",
      model: "gpt-image-2.6-sunburst",
    });
    expect(wordPictureConfig({ provider: "someone" }).provider).toBe("google");
  });

  it("keeps the word out of the file name", () => {
    const p = picturePath("zh-TW", "垃圾", 1);
    expect(p.startsWith("shared/word-pictures/zh-TW/")).toBe(true);
    expect(p).not.toContain("垃圾");
  });
});

describe("word pictures: the 4-panel story (comic, 2026-12-07, the developer first)", () => {
  const comicJson = JSON.stringify({
    kind: "comic",
    style: "photo",
    panels: [
      { caption: "他昨天很晚才睡", gloss: "彼は昨日遅くに寝た", scene: "A young man on his phone in bed at night." },
      { caption: "早上沒聽到鬧鐘", gloss: "朝、目覚ましが聞こえなかった", scene: "He sleeps through the alarm." },
      { caption: "公車已經走了", gloss: "バスはもう行ってしまった", scene: "The bus drives away." },
      { caption: "因此他遲到了", gloss: "そのため遅刻した", scene: "He enters the classroom late." },
    ],
  });

  it("reads four panels with their translations, always as an illustration — only when allowed", () => {
    const plan = parsePicturePlan(comicJson, { allowComic: true });
    expect(plan?.kind).toBe("comic");
    expect(plan?.style).toBe("illustration");
    expect(plan?.panels).toHaveLength(4);
    expect(plan?.panels[3].gloss).toBe("そのため遅刻した");
    // Not the developer: never a comic (read as a row of panels, the translations dropped).
    const plain = parsePicturePlan(comicJson);
    expect(plain?.kind).toBe("panels");
    expect(plain?.panels).toHaveLength(3);
    expect(plain?.panels[0]).not.toHaveProperty("gloss");
    // Three panels are not a comic.
    const three = JSON.stringify({ ...JSON.parse(comicJson), panels: JSON.parse(comicJson).panels.slice(0, 3) });
    expect(parsePicturePlan(three, { allowComic: true })?.kind).toBe("panels");
  });

  it("offers the comic to the plan only when allowed, in the reader's language", () => {
    const base = { headword: "因此", meaning: "そのため" };
    expect(buildPicturePlanPrompt(base)).not.toContain("comic");
    const p = buildPicturePlanPrompt(base, { comic: true, glossLanguage: "英語" });
    expect(p).toContain('"kind":"comic"');
    expect(p).toContain("英語の訳");
    expect(p).toContain("ちょうど4つ");
    expect(p).not.toContain("連詞・助詞・感嘆詞など、1つの絵");
    expect(buildPicturePlanPrompt(base, { preferComic: true })).toContain("必ず4コマ");
  });

  it("checks that the captions carry every part of the headword", () => {
    const plan = parsePicturePlan(comicJson, { allowComic: true })!;
    expect(comicCoversHeadword(plan, "因此")).toBe(true);
    expect(comicCoversHeadword(plan, "終於")).toBe(false);
    expect(headwordParts("不但…而且")).toEqual(["不但", "而且"]);
    expect(headwordParts("不但...而且")).toEqual(["不但", "而且"]);
    const pair: PicturePlan = { ...plan, panels: plan.panels.map((p, i) => ({ ...p, caption: i === 3 ? "不但好吃而且便宜" : p.caption })) };
    expect(comicCoversHeadword(pair, "不但…而且")).toBe(true);
  });

  it("asks for a 2x2 grid with outlines and no writing, square and large", () => {
    const plan = parsePicturePlan(comicJson, { allowComic: true })!;
    const prompt = picturePrompt(plan);
    expect(prompt).toMatch(/2x2 grid of four equal square panels/);
    expect(prompt).toMatch(/thin dark outline/);
    expect(prompt).toMatch(/Absolutely no text anywhere/);
    expect(prompt).toMatch(/Panel 4: He enters the classroom late\./);
    expect(prompt).not.toMatch(/last attempt showed writing/);
    expect(picturePrompt(plan, true)).toMatch(/last attempt showed writing/);
    expect(pictureAspect(plan)).toBe("1:1");
    expect(pictureSize(plan)).toBe("2K");
    expect(pictureSize({ kind: "one", style: "photo", panels: [{ caption: "", scene: "x" }] })).toBe("1K");
  });

  it("keeps the translations apart from the panels, by language", () => {
    const plan = parsePicturePlan(comicJson, { allowComic: true })!;
    const stored = storedPlan(plan, "ja");
    expect(stored.panels.every((p) => !("gloss" in p))).toBe(true);
    expect(stored.glosses?.ja).toHaveLength(4);
    expect(storedGlosses(stored, "ja", 4)?.[0]).toBe("彼は昨日遅くに寝た");
    expect(storedGlosses(stored, "en", 4)).toBeNull();
    expect(storedGlosses(stored, "ja", 3)).toBeNull();
    expect(storedGlosses(null, "ja", 4)).toBeNull();
  });

  it("reads the text check and the translations", () => {
    expect(parseTextCheck('{"text": true}')).toBe(true);
    expect(parseTextCheck('```json\n{"text":false}\n```')).toBe(false);
    expect(parseTextCheck("maybe")).toBeNull();
    expect(captionGlossPrompt(["a", "b", "c", "d"], "英語")).toContain("英語に訳す");
    expect(parseCaptionGlosses('["one","two","three","four"]', 4)).toEqual(["one", "two", "three", "four"]);
    expect(parseCaptionGlosses('["one","two"]', 4)).toBeNull();
    expect(parseCaptionGlosses('["one","","three","four"]', 4)).toBeNull();
  });
});
