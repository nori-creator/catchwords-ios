import { describe, expect, it } from "vitest";
import {
  DEFAULT_WORD_PICTURE_MODEL,
  buildPicturePlanPrompt,
  parsePicturePlan,
  pictureAspect,
  picturePath,
  picturePrompt,
  wordPictureConfig,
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
