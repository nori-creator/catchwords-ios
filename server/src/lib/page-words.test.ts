import { describe, expect, it } from "vitest";
import {
  FREE_PAGE_WORDS_PER_DAY,
  PAGE_READ_MAX,
  buildPageWordsPrompt,
  isPageWord,
  PAGE_WINDOW,
  locatePageWord,
  locateNearWord,
  locateNumberedWord,
  pageWindow,
  pageWindowRange,
  pageWordEvents,
  parsePageWordLine,
  parsePageTitleLine,
  buildTapWordPrompt,
  readingsOf,
  wordsReadToday,
  type PageWordEvent,
} from "./page-words";
import { correctTaiwanReading } from "./tw-reading.server";

const PAGE = "減少垃圾，從生活開始台灣的垃圾車每天晚上都會播放音樂，大家聽到音樂就把垃圾拿出來。學生做資源回收，把紙類、寶特瓶和鐵鋁罐分開。";

async function* chunksOf(text: string, size: number): AsyncGenerator<string> {
  for (let i = 0; i < text.length; i += size) yield text.slice(i, i + size);
}

async function collect(opts: {
  ai: string;
  text?: string;
  from?: number;
  max?: number;
  left?: number | null;
  size?: number;
  skip?: string[];
}): Promise<{ events: PageWordEvent[]; stopped: boolean }> {
  let stopped = false;
  const events: PageWordEvent[] = [];
  for await (const ev of pageWordEvents({
    chunks: chunksOf(opts.ai, opts.size ?? 7),
    text: opts.text ?? PAGE,
    from: opts.from ?? 0,
    skip: opts.skip,
    max: opts.max ?? PAGE_READ_MAX,
    left: opts.left ?? null,
    stop: () => {
      stopped = true;
    },
    fixReading: (headword, item) => correctTaiwanReading("zh-TW", headword, item),
  })) {
    events.push(ev);
  }
  return { events, stopped };
}

describe("page words: the owner's numbers", () => {
  it("reads 30 words at a time and 60 a day for free users", () => {
    expect(PAGE_READ_MAX).toBe(30);
    expect(FREE_PAGE_WORDS_PER_DAY).toBe(60);
  });
});

describe("isPageWord", () => {
  it("keeps content words", () => {
    for (const w of ["減少", "垃圾", "寶特瓶", "資源回收"]) expect(isPageWord(w)).toBe(true);
  });
  it("drops grammar words, pronouns, numbers, latin and symbols", () => {
    for (const w of ["的", "了", "嗎", "我", "你", "他們", "三十", "二〇二五", "abc", "jiǎn", "2025", "，", ""]) {
      expect(isPageWord(w)).toBe(false);
    }
  });
});

describe("parsePageWordLine", () => {
  it("reads the tab-separated line", () => {
    expect(parsePageWordLine("減少\tjiǎn shǎo\t減らす\t語")).toEqual({
      w: "減少",
      pinyin: "jiǎn shǎo",
      meaning: "減らす",
      kind: "word",
      no: "",
    });
  });
  it("reads a textbook entry's number, and the page's title line apart", () => {
    expect(parsePageWordLine("刪減\tshān jiǎn\t削る\t語\t01")?.no).toBe("01");
    expect(parsePageWordLine("刪減\tshān jiǎn\t削る\t語\t第一")?.no).toBe("");
    expect(parsePageWordLine("#\t第四課 傳統與現代")).toBeNull();
    expect(parsePageTitleLine("#\t第四課 傳統與現代")).toBe("第四課 傳統與現代");
    expect(parsePageTitleLine("刪減\tshān jiǎn\t削る\t語")).toBeNull();
    expect(parsePageTitleLine("#\tLesson 4")).toBeNull();
  });
  it("marks proper nouns", () => {
    expect(parsePageWordLine("台灣\tTái wān\t台湾\t名")?.kind).toBe("name");
  });
  it("reads a line whose tabs became spaces, and drops list marks", () => {
    expect(parsePageWordLine("1. 垃圾  lè sè  ごみ  語")?.w).toBe("垃圾");
  });
  it("refuses lines without a meaning", () => {
    expect(parsePageWordLine("減少")).toBeNull();
    expect(parsePageWordLine("")).toBeNull();
  });
});

describe("locatePageWord", () => {
  it("finds the next place from the cursor, then from the top", () => {
    const first = PAGE.indexOf("垃圾");
    const second = PAGE.indexOf("垃圾", first + 1);
    expect(locatePageWord(PAGE, "垃圾", 0)).toBe(first);
    expect(locatePageWord(PAGE, "垃圾", first + 2)).toBe(second);
    expect(locatePageWord(PAGE, "減少", 30)).toBe(0);
    expect(locatePageWord(PAGE, "蘋果", 0)).toBe(-1);
  });

  it("looks only inside the window the AI saw (a later repeat must not move the cursor past unread text)", () => {
    const text = "學生" + "同學".padEnd(0) + "。".repeat(10) + "練習：同學";
    const repeat = text.lastIndexOf("同學");
    // From the cursor after 學生, inside a window that ends before the exercise: the first 同學, not the repeat.
    expect(locatePageWord(text, "同學", 2, 0, 12)).toBe(2);
    // A word only outside the window is not found.
    expect(locatePageWord(text, "練習", 0, 0, 12)).toBe(-1);
    expect(repeat).toBeGreaterThan(12);
  });
});

describe("a page longer than one window", () => {
  const line = "生詞：學校 xué xiào school\n";
  const LONG = line.repeat(Math.ceil((PAGE_WINDOW * 2) / line.length));

  it("cuts the window at a line break", () => {
    const r = pageWindowRange(LONG, 0);
    expect(r.cut).toBe(true);
    expect(LONG[r.end - 1]).toBe("\n");
    expect(r.end).toBeLessThanOrEqual(PAGE_WINDOW);
  });

  it("offers 続きを読む after the window when the AI finished the window by itself", async () => {
    const { events, stopped } = await collect({ ai: "學校\txué xiào\t学校\t語", text: LONG });
    expect(stopped).toBe(false);
    const done = events.at(-1) as Extract<PageWordEvent, { t: "done" }>;
    expect(done.next).toBe(pageWindowRange(LONG, 0).end);
  });
});

describe("words already in the list", () => {
  it("are not sent again nor counted", async () => {
    const ai = ["減少\tjiǎn shǎo\t減らす\t語", "垃圾\tlè sè\tごみ\t語", "生活\tshēng huó\t生活\t語"].join("\n");
    const { events } = await collect({ ai, skip: ["減少", "垃圾"] });
    const words = events.filter((e) => e.t === "word") as Extract<PageWordEvent, { t: "word" }>[];
    expect(words.map((w) => w.w)).toEqual(["生活"]);
    expect((events.at(-1) as Extract<PageWordEvent, { t: "done" }>).n).toBe(1);
  });

  it("are listed in the prompt only when the window has them", () => {
    const p = buildPageWordsPrompt({ window: "減少垃圾", max: 30, readerName: "日本語", languageRule: "", skip: ["減少", "蘋果"] });
    expect(p).toContain("もう出したので書かない: 減少");
    expect(p).not.toContain("蘋果");
  });
});

describe("a failing AI stream", () => {
  it("throws out of the events (the caller turns it into an error line)", async () => {
    async function* broken(): AsyncGenerator<string> {
      yield "減少\tjiǎn shǎo\t減らす\t語\n";
      throw new Error("AI_STREAM_FAILED");
    }
    const got: PageWordEvent[] = [];
    await expect(
      (async () => {
        for await (const ev of pageWordEvents({
          chunks: broken(),
          text: PAGE,
          from: 0,
          max: 30,
          left: null,
          stop: () => {},
          fixReading: (_h, item) => item,
        })) got.push(ev);
      })(),
    ).rejects.toThrow("AI_STREAM_FAILED");
    expect(got.filter((e) => e.t === "word")).toHaveLength(1);
  });
});

describe("readingsOf", () => {
  it("writes zhuyin from pinyin, and nothing for unreadable pinyin", () => {
    expect(readingsOf("jiǎn shǎo")).toEqual({ pinyin: "jiǎn shǎo", zhuyin: "ㄐㄧㄢˇ ㄕㄠˇ" });
    expect(readingsOf("???")).toEqual({ pinyin: "", zhuyin: "" });
  });
});

describe("pageWordEvents", () => {
  const AI = [
    "減少\tjiǎn shǎo\t減らす\t語",
    "垃圾\tlā jī\tごみ\t語",
    "生活\tshēng huó\t生活\t語",
    "台灣\tTái wān\t台湾\t名",
    "的\tde\t〜の\t語",
    "垃圾\tlè sè\tごみ\t語",
    "蘋果\tpíng guǒ\tりんご\t語",
    "音樂\tyīn yuè\t音楽\t語",
  ].join("\n");

  it("streams one word per finished line, in page order, once each", async () => {
    const { events } = await collect({ ai: AI });
    const words = events.filter((e) => e.t === "word") as Extract<PageWordEvent, { t: "word" }>[];
    expect(words.map((w) => w.w)).toEqual(["減少", "垃圾", "生活", "台灣", "音樂"]);
    expect(words.find((w) => w.w === "台灣")?.k).toBe("name");
    expect(words.find((w) => w.w === "減少")?.at).toBe(0);
    expect(words.find((w) => w.w === "音樂")?.at).toBe(PAGE.indexOf("音樂"));
  });

  it("gives Taiwan's reading of 垃圾 even when the AI writes the mainland one", async () => {
    const { events } = await collect({ ai: AI });
    const lese = events.find((e) => e.t === "word" && e.w === "垃圾") as Extract<PageWordEvent, { t: "word" }>;
    expect(lese.p).toBe("lè sè");
    expect(lese.z).toBe("ㄌㄜˋ ㄙㄜˋ");
  });

  it("ends with done: no continuation when the AI finished by itself", async () => {
    const { events, stopped } = await collect({ ai: AI });
    expect(stopped).toBe(false);
    expect(events.at(-1)).toEqual({ t: "done", next: null, n: 5, left: null });
  });

  it("stops at the limit and says where to continue", async () => {
    const { events, stopped } = await collect({ ai: AI, max: 2, left: 10 });
    expect(stopped).toBe(true);
    const done = events.at(-1) as Extract<PageWordEvent, { t: "done" }>;
    expect(done.n).toBe(2);
    expect(done.next).toBe(PAGE.indexOf("垃圾") + 2);
    expect(done.left).toBe(8);
  });

  it("reads the last line even without a final line break", async () => {
    const { events } = await collect({ ai: "減少\tjiǎn shǎo\t減らす\t語", size: 3 });
    expect(events.filter((e) => e.t === "word")).toHaveLength(1);
  });
});

describe("pageWindow and the prompt", () => {
  it("shows the AI the text from the cursor", () => {
    expect(pageWindow(PAGE, 4).startsWith("，從生活")).toBe(true);
  });
  it("asks for one word per line in the reader's language, with the limit", () => {
    const p = buildPageWordsPrompt({ window: "減少垃圾", max: 30, readerName: "日本語", languageRule: "RULE" });
    expect(p).toContain("1行に1語");
    expect(p).toContain("日本語");
    expect(p).toContain("最大 30 行");
    expect(p).toContain("RULE");
    expect(p.endsWith("減少垃圾")).toBe(true);
  });
});

describe("wordsReadToday", () => {
  it("adds up the words of today's rows and ignores broken ones", () => {
    expect(wordsReadToday([{ meta: { words: 30 } }, { meta: { words: "12" } }, { meta: null }, {}])).toBe(42);
  });
});

describe("a textbook vocabulary page (owner 2026-11-30: headwords first with their numbers, the examples later)", () => {
  const text = "傳統與現代第四課\n生詞\n01 刪減 shānjiǎn V to cut\n林同學的論文被要求刪減一千個字。\n02 鬥牛 dòuniú N bullfighting\n鬥雞鬥牛這類活動\n03 街頭 jiētóu N the streets\n冷清的街頭\n";
  const fix = (_: string, item: { pinyin: string; reading_zhuyin: string }) => item;
  async function* lines(...rows: string[]) {
    for (const r of rows) yield r + "\n";
  }
  async function collect(gen: AsyncIterable<PageWordEvent>) {
    const out: PageWordEvent[] = [];
    for await (const e of gen) out.push(e);
    return out;
  }

  it("asks for the numbered headwords only, the page's title first, and examples on their own pass", () => {
    const auto = buildPageWordsPrompt({ window: text, max: 30, readerName: "日本語", languageRule: "" });
    expect(auto).toContain("番号の付いた見出し語だけ");
    expect(auto).toContain("#<TAB>題");
    const examples = buildPageWordsPrompt({ window: text, max: 30, readerName: "日本語", languageRule: "", pass: "examples" });
    expect(examples).toContain("例文・説明の文の中から");
    expect(examples).not.toContain("#<TAB>題");
  });

  it("streams the title, the numbered words, and says the page was a list", async () => {
    const out = await collect(
      pageWordEvents({
        chunks: lines("#\t第四課 傳統與現代", "刪減\tshān jiǎn\t削る\t語\t01", "鬥牛\tdòu niú\t闘牛\t語\t02", "街頭\tjiē tóu\t街頭\t語\t03"),
        text,
        from: 0,
        max: 30,
        left: null,
        stop: () => {},
        fixReading: fix,
      }),
    );
    expect(out[0]).toEqual({ t: "title", title: "第四課 傳統與現代" });
    const words = out.filter((e) => e.t === "word") as Array<{ w: string; no?: string }>;
    expect(words.map((w) => `${w.no}:${w.w}`)).toEqual(["01:刪減", "02:鬥牛", "03:街頭"]);
    expect(out[out.length - 1]).toMatchObject({ t: "done", n: 3, list: true });
  });

  it("finds the tapped word where the learner pressed, in that line only", async () => {
    // 「刪減」 twice: the entry and the example. The tap is on the example's.
    const second = text.indexOf("刪減", text.indexOf("林同學"));
    const lineStart = text.indexOf("林同學");
    const lineEnd = text.indexOf("\n", lineStart);
    const prompt = buildTapWordPrompt({ line: text.slice(lineStart, lineEnd), index: second + 1 - lineStart, readerName: "日本語", languageRule: "" });
    expect(prompt).toContain("刪【減】");
    const out = await collect(
      pageWordEvents({
        chunks: lines("刪減\tshān jiǎn\t削る\t語"),
        text,
        from: lineStart,
        max: 1,
        left: null,
        stop: () => {},
        fixReading: fix,
        tap: { at: second + 1, range: { start: lineStart, end: lineEnd } },
      }),
    );
    expect(out[0]).toMatchObject({ t: "word", w: "刪減", at: second });
    expect(out[out.length - 1]).toMatchObject({ t: "done", next: null });
  });
});

describe("numbered headwords the phone misread or that come again in an example (owner 2026-12-06)", () => {
  // A spread as the phone reads it: the left page's row and the right page's row of the same height on one line, the
  // headwords in bold misread (渴望 → 渦望, 惡夢 → 悪夢), and 婚外情 written again in a later example.
  const text = [
    "09 婚外倩 hūnwàiqíng N extramarital affair",
    "婚外情不但對婚姻和家庭的和諧造成傷害",
    "12 雙方 shuāngfāng N both parties 22 悪夢 èmèng N nightmare",
    "男女雙方從結婚的那一天起",
    "13 渦望 kěwàng N/Vst longing 23 夫妻 fūqī N husband and wife",
    "在連續幾天的加班後，美真渴望有一個輕鬆的週末",
    "結婚七年的夫妻發生婚外情的可能性",
  ].join("\n");
  const fix = (_: string, item: { pinyin: string; reading_zhuyin: string }) => item;
  async function* lines(...rows: string[]) {
    for (const r of rows) yield r + "\n";
  }

  it("places a misread headword after its printed number", () => {
    expect(locateNumberedWord(text, "渴望", "13")).toBe(text.indexOf("渦望"));
    expect(locateNumberedWord(text, "惡夢", "22")).toBe(text.indexOf("悪夢"));
    expect(locateNumberedWord(text, "婚外情", "09")).toBe(text.indexOf("婚外倩"));
    // A number on the page, but the run after it is another length: not this word.
    expect(locateNumberedWord(text, "雙方面", "12")).toBe(-1);
    expect(locateNumberedWord(text, "渴望", "14")).toBe(-1);
  });

  it("finds a word with one character misread", () => {
    expect(locateNearWord(text, "婚外情", 0)).toBe(text.indexOf("婚外倩"));
    // Two characters: too short to guess.
    expect(locateNearWord(text, "渴望", 0)).toBe(-1);
  });

  it("streams every numbered headword at its own entry, never in an example", async () => {
    const out: PageWordEvent[] = [];
    for await (const e of pageWordEvents({
      chunks: lines("婚外情\thūn wài qíng\t不倫\t語\t09", "雙方\tshuāng fāng\t双方\t語\t12", "渴望\tkě wàng\t渇望する\t語\t13",
        "惡夢\tè mèng\t悪夢\t語\t22", "夫妻\tfū qī\t夫婦\t語\t23"),
      text,
      from: 0,
      max: 30,
      left: null,
      stop: () => {},
      fixReading: fix,
      windowEnd: text.length,
    })) out.push(e);
    const words = out.filter((e) => e.t === "word") as Array<{ w: string; at: number }>;
    expect(words.map((w) => w.w)).toEqual(["婚外情", "雙方", "渴望", "惡夢", "夫妻"]);
    const at = Object.fromEntries(words.map((w) => [w.w, w.at]));
    expect(at["婚外情"]).toBe(text.indexOf("09 ") + 3);
    expect(at["渴望"]).toBe(text.indexOf("13 ") + 3);
    expect(at["惡夢"]).toBe(text.indexOf("22 ") + 3);
    expect(at["雙方"]).toBe(text.indexOf("12 ") + 3);
  });

  it("tells the AI to keep every number and to write misread headwords right", () => {
    const prompt = buildPageWordsPrompt({ window: text, max: 30, readerName: "日本語", languageRule: "" });
    expect(prompt).toContain("1つも飛ばさない");
    expect(prompt).toContain("正しい繁体字に直して");
  });
});
