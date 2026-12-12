import { describe, expect, it } from "vitest";
import { checkTaiwanReading } from "./tw-reading.server";
import { readSentence } from "./sentence-readings.server";

// 点検 S4（2026-11-03）: 台湾の読みを辞書が大陸の読みに書き換えていた語。AI が台湾の読みを書いたら、そのまま残す。
const KEEP: Array<[string, string]> = [
  ["阿嬤", "ā mà"],
  ["夕陽", "xì yáng"],
  ["研究", "yán jiù"],
  ["廣播", "guǎng bò"],
  ["叔叔", "shú shu"],
  ["成績", "chéng jī"],
  ["突然", "tú rán"],
  ["可惜", "kě xí"],
  ["傍晚", "bāng wǎn"],
  ["和", "hàn"],
  ["咖哩", "gā lǐ"],
  ["乾麵", "gān miàn"],
  ["消息", "xiāo xí"],
  ["古蹟", "gǔ jī"],
];

describe("台湾の読みを大陸の読みに書き換えない", () => {
  for (const [word, py] of KEEP) {
    it(`${word} ${py}`, () => {
      const r = checkTaiwanReading(word, py, "");
      expect(r.pinyin).toBe(py);
      expect(r.fixed).not.toContain("pinyin");
    });
  }
});

describe("AI が大陸の読みを書いたら台湾の読みに直す", () => {
  const CASES: Array<[string, string, string]> = [
    ["夕陽", "xī yáng", "xì yáng"],
    ["研究", "yán jiū", "yán jiù"],
    ["廣播", "guǎng bō", "guǎng bò"],
    ["成績", "chéng jì", "chéng jī"],
    ["突然", "tū rán", "tú rán"],
    ["可惜", "kě xī", "kě xí"],
    ["阿嬤", "ā mó", "ā mà"],
    ["傍晚", "bàng wǎn", "bāng wǎn"],
    ["乾麵", "gàn miàn", "gān miàn"],
  ];
  for (const [word, ai, want] of CASES) {
    it(`${word}: ${ai} → ${want}`, () => {
      expect(checkTaiwanReading(word, ai, "").pinyin).toBe(want);
    });
  }
});

describe("例文の読みも台湾の読み", () => {
  const read = (s: string) => readSentence(s).map((u) => u.pinyin ?? "").join(" ").trim();
  it("研究・廣播・成績・夕陽", () => {
    expect(read("我在研究")).toContain("jiù");
    expect(read("廣播說")).toContain("bò");
    expect(read("成績很好")).toContain("jī");
    expect(read("夕陽很美")).toContain("xì");
  });
  it("乾麵 は gān", () => {
    expect(readSentence("我要乾麵")[2].pinyin).toBe("gān");
  });
});

describe("軽声は残す", () => {
  it("叔叔 の2字目", () => {
    expect(readSentence("我叔叔")[2].pinyin).toBe("shu");
  });
});

describe("例文の読みの直し（点検 S10・S5・M35、決定 10B）", () => {
  const p = (s: string, known?: Array<{ text: string; pinyin: string }>) =>
    readSentence(s, known).map((u) => u.pinyin ?? "·").join(" ");
  const CASES: Array<[string, string]> = [
    ["他長得很高", "tā zhǎng de hěn gāo"],
    ["我要包子", "wǒ yào bāo zi"],
    ["這雙鞋子", "zhè shuāng xié zi"],
    ["我睡不著", "wǒ shuì bù zháo"],
    ["慢慢地走", "màn màn de zǒu"],
    ["我買洗髮精", "wǒ mǎi xǐ fǎ jīng"],
    ["你幹嘛", "nǐ gàn má"],
    ["好啦", "hǎo la"],
    ["我得去上班", "wǒ děi qù shàng bān"],
    ["他得到獎", "tā dé dào jiǎng"],
    ["還書", "huán shū"],
    ["我還沒吃", "wǒ hái méi chī"],
    ["一個人", "yī gè rén"],
    ["不要", "bù yào"],
    ["頭髮", "tóu fǎ"],
    ["了解", "liǎo jiě"],
  ];
  for (const [s, want] of CASES) it(s, () => expect(p(s)).toBe(want));

  // 2026-12-08: 動詞・形容詞の後の「得」、副詞の後の「地」は de（教育部 ˙ㄉㄜ）。辞書は dé・dì と読んでいた。
  const LIGHT_DE: Array<[string, string]> = [
    ["他跑得很快", "tā pǎo de hěn kuài"],
    ["你說得對", "nǐ shuō de duì"],
    ["看得見", "kàn de jiàn"],
    ["我看得到", "wǒ kàn de dào"],
    ["你看得出來嗎", "nǐ kàn de chū lái ma"],
    ["他寫得很好", "tā xiě de hěn hǎo"],
    ["她高興地笑了", "tā gāo xìng de xiào le"],
    ["他很認真地聽", "tā hěn rèn zhēn de tīng"],
  ];
  for (const [s, want] of LIGHT_DE) it(s, () => expect(p(s)).toBe(want));
  it("語の「得」「地」は dé・dì のまま", () => {
    expect(p("他得到獎")).toBe("tā dé dào jiǎng");
    expect(p("你會得到")).toBe("nǐ huì dé dào");
    expect(p("大家得到")).toContain("dé dào");
    expect(p("取得資格")).toContain("dé");
    expect(p("很值得")).toBe("hěn zhí dé");
    expect(p("不得不說")).toContain("bù dé bù");
    expect(p("恭喜得獎")).toContain("dé jiǎng");
    expect(p("不可多得")).toContain("duō dé");
    expect(p("那得要多少錢")).toContain("děi");
    expect(p("在草地上")).toContain("dì");
    expect(p("一般地鐵")).toContain("dì");
    expect(p("安全地帶")).toContain("dì");
    expect(p("自由地區")).toContain("dì");
  });
  it("1字の見出しの読みを、読みが複数ある字には当てない", () => {
    expect(p("我還沒吃", [{ text: "還", pinyin: "huán" }])).toBe("wǒ hái méi chī");
    expect(p("了解", [{ text: "了", pinyin: "le" }])).toBe("liǎo jiě");
  });
});

describe("注音は台湾の書き方で（第1声に印を付けない）", () => {
  it("環保杯: ㄅㄟˉ → ㄅㄟ（読みは同じなので直した数には入れない）", () => {
    const r = checkTaiwanReading("環保杯", "huán bǎo bēi", "ㄏㄨㄢˊ ㄅㄠˇ ㄅㄟˉ");
    expect(r.zhuyin).toBe("ㄏㄨㄢˊ ㄅㄠˇ ㄅㄟ");
    expect(r.fixed).toEqual([]);
  });
  it("烏龍麵・甜菜根も", () => {
    expect(checkTaiwanReading("烏龍麵", "wū lóng miàn", "ㄨˉ ㄌㄨㄥˊ ㄇㄧㄢˋ").zhuyin).toBe("ㄨ ㄌㄨㄥˊ ㄇㄧㄢˋ");
    expect(checkTaiwanReading("甜菜根", "tián cài gēn", "ㄊㄧㄢˊ ㄘㄞˋ ㄍㄣˉ").zhuyin).toBe("ㄊㄧㄢˊ ㄘㄞˋ ㄍㄣ");
  });
  it("全角の空白も半角の1つに", () => {
    expect(checkTaiwanReading("面膜", "miàn mó", "ㄇㄧㄢˋ　ㄇㄛˊ").zhuyin).toBe("ㄇㄧㄢˋ ㄇㄛˊ");
  });
});

describe("台湾の人の声で見つけた読み（2026-12-08、教育部《重編國語辭典修訂本》で確かめた）", () => {
  const p = (s: string, known?: Array<{ text: string; pinyin: string }>) =>
    readSentence(s, known).map((u) => u.pinyin ?? "·").join(" ");
  it("建築 zhú・木柵 zhà", () => {
    expect(p("這棟建築")).toContain("jiàn zhú");
    expect(p("我住木柵")).toContain("mù zhà");
  });
  it("識 は shì（大陸の shí は無い）、標識 は zhì のまま", () => {
    expect(p("我們有共識")).toContain("gòng shì");
    expect(p("這是常識")).toContain("cháng shì");
    expect(p("路上的標識")).toContain("biāo zhì");
  });
  it("質 は zhí、人質・質押 は zhì", () => {
    expect(p("物質生活")).toContain("wù zhí");
    expect(p("她很有氣質")).toContain("qì zhí");
    expect(p("救出人質")).toContain("rén zhì");
  });
  it("只 は zhǐ（隻 は zhī）", () => {
    expect(p("他只接受現金")).toContain("tā zhǐ");
    expect(p("只剩下一個")).toContain("zhǐ shèng");
    expect(p("一隻貓")).toContain("zhī");
  });
  it("價差 は chā", () => {
    expect(p("價差很大")).toContain("jià chā");
  });
  it("カードの古い読み（共識 gòng shí）も台湾の読みに", () => {
    expect(p("我們有共識", [{ text: "共識", pinyin: "gòng shí" }])).toContain("gòng shì");
    expect(p("救出人質", [{ text: "人質", pinyin: "rén zhì" }])).toContain("rén zhì");
  });
  it("カードの読みの検めも台湾の読みに直す", () => {
    expect(checkTaiwanReading("共識", "gòng shí", "ㄍㄨㄥˋ ㄕˊ").pinyin).toBe("gòng shì");
    expect(checkTaiwanReading("建築", "jiàn zhù", "ㄐㄧㄢˋ ㄓㄨˋ").pinyin).toBe("jiàn zhú");
    expect(checkTaiwanReading("物質", "wù zhì", "ㄨˋ ㄓˋ").zhuyin).toBe("ㄨˋ ㄓˊ");
  });
});
