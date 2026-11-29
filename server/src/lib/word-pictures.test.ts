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
    expect(one).toEqual({ kind: "one", panels: [{ caption: "狗", scene: "A golden retriever sitting." }] });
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

  it("asks for every part of speech as in the owner's sheets", () => {
    const p = buildPicturePlanPrompt({ headword: "在", meaning: "〜に（ある）", sentence: "貓在箱子上。" });
    for (const part of ["名詞", "動詞", "形容詞", "副詞", "助動詞", "限定詞", "量詞", "介詞", "連詞", "助詞", "感嘆詞"]) {
      expect(p).toContain(part);
    }
    expect(p).toContain("貓在箱子上");
  });
});

describe("word pictures: what the image AI is asked", () => {
  it("never asks for text, and keeps panels the same but for the difference", () => {
    const one = picturePrompt({ kind: "one", panels: [{ caption: "狗", scene: "A dog." }] });
    expect(one).toMatch(/No text, no letters/);
    const row = picturePrompt({
      kind: "panels",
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
    expect(pictureAspect({ kind: "one", panels: [{ caption: "", scene: "x" }] })).toBe("1:1");
    expect(pictureAspect({ kind: "panels", panels: [{ caption: "", scene: "x" }, { caption: "", scene: "y" }] })).toBe("21:9");
    const three = { caption: "", scene: "x" };
    expect(pictureAspect({ kind: "panels", panels: [three, three, three] })).toBe("4:1");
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
