import fs from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  GRAMMAR_SENTENCE_MAX,
  grammarPointId,
  grammarPointPrompt,
  parseGrammarPoint,
  type GrammarPoint,
} from "./grammar-points";

/** The bundled sample the app ships (`GrammarBook`): it is the contract. */
const SAMPLE = JSON.parse(
  fs.readFileSync(path.join(__dirname, "../../../ios/CatchWords/Resources/Study/grammar-ja.json"), "utf8"),
) as { language: string; points: GrammarPoint[] };

const point = (id: string): GrammarPoint => structuredClone(SAMPLE.points.find((p) => p.id === id)!);

describe("文法の頁（grammar-points）", () => {
  it("同梱の5つの型は、そのまま読める（数も中身も変わらない）", () => {
    expect(SAMPLE.points).toHaveLength(5);
    for (const p of SAMPLE.points) {
      const out = parseGrammarPoint(structuredClone(p), p.pattern);
      expect(out, p.pattern).not.toBeNull();
      expect(out!.examples).toHaveLength(p.examples.length);
      expect(out!.drill.items).toHaveLength(p.drill.items.length);
      expect(out!.drill.rephrase).toHaveLength(p.drill.rephrase.length);
      expect(out!.drill.questions).toHaveLength(p.drill.questions.length);
      expect(out!.forms).toHaveLength(p.forms.length);
      expect(out!.contrasts).toHaveLength(p.contrasts.length);
      expect(out!.mistakes).toHaveLength(p.mistakes.length);
      expect(out).toEqual(p);
    }
  });

  it("marks が順に見つからない例文は落とす", () => {
    const p = point("zijin");
    p.examples[0]!.marks = ["至今", "自"];
    const out = parseGrammarPoint(p, p.pattern)!;
    expect(out.examples.map((e) => e.zh)).toEqual([p.examples[1]!.zh, p.examples[2]!.zh]);
  });

  it("marks が無い例文は formula の key で印を付ける（順に入っている時だけ）", () => {
    const p = point("zijin");
    p.examples[0]!.marks = [];
    expect(parseGrammarPoint(p, p.pattern)!.examples[0]!.marks).toEqual(["自", "至今"]);
  });

  it("型の語が順に入っていないドリルの文は落とす（keys が無ければ formula の key）", () => {
    const p = point("zijin");
    p.drill.items[0]!.zh = "這家店自1985年開業，一直在同一條街上。"; // 至今 が無い
    p.drill.items[1]!.zh = "他至今每天都去跑步，自上大學。"; // 順が逆
    const out = parseGrammarPoint(p, p.pattern)!;
    expect(out.drill.items).toHaveLength(5);
    expect(out.drill.items.map((i) => i.zh)).not.toContain(p.drill.items[0]!.zh);

    // keys のある文は、その keys で確かめる（被…列為 は 將 を言わない）
    const l = point("liewei");
    expect(parseGrammarPoint(l, l.pattern)!.drill.items[2]).toEqual({
      zh: "這座山被列為國家公園。",
      cue: "這座山 · 國家公園",
      keys: ["列為"],
    });
  });

  it("from がもう型を言っている言い直しは落とす", () => {
    const p = point("zijin");
    p.drill.rephrase[0]!.from = "自2010年至今，我在學中文。";
    const out = parseGrammarPoint(p, p.pattern)!;
    expect(out.drill.rephrase).toEqual([p.drill.rephrase[1]]);
  });

  it("その種類に要る欄が無い図は null（ほかの欄は残す）", () => {
    const t = point("zijin");
    delete (t.diagram as { span?: string }).span;
    const out = parseGrammarPoint(t, t.pattern)!;
    expect(out.diagram).toBeNull();
    expect(out.examples).toHaveLength(3);

    const l = point("yimian");
    (l.diagram as { rows: unknown[] }).rows = [{ tag: "一面", zh: "工作" }];
    expect(parseGrammarPoint(l, l.pattern)!.diagram).toBeNull();

    const s = point("biyao");
    (s.diagram as { kind: string }).kind = "pie";
    expect(parseGrammarPoint(s, s.pattern)!.diagram).toBeNull();

    // その種類に無い欄は出さない
    const b = point("liewei");
    (b.diagram as unknown as Record<string, unknown>).span = "要らない";
    expect(parseGrammarPoint(b, b.pattern)!.diagram).not.toHaveProperty("span");
  });

  it("例文が2つ未満・ドリルが4文未満・formula に key が無い時は null", () => {
    const e = point("zijin");
    e.examples[1]!.marks = ["沒有"];
    e.examples[2]!.marks = ["至今", "自"];
    expect(parseGrammarPoint(e, e.pattern)).toBeNull();

    const d = point("zijin");
    d.drill.items = d.drill.items.slice(0, 3);
    expect(parseGrammarPoint(d, d.pattern)).toBeNull();

    const f = point("zijin");
    f.formula = f.formula.map((part) => ({ ...part, kind: "plain" as const }));
    expect(parseGrammarPoint(f, f.pattern)).toBeNull();

    expect(parseGrammarPoint(null, "自…至今")).toBeNull();
    expect(parseGrammarPoint("not json", "自…至今")).toBeNull();
  });

  it("id が無い・ASCII でない時は型から安定した id を作る", () => {
    const p = point("yimian") as Partial<GrammarPoint>;
    delete p.id;
    const out = parseGrammarPoint(p, "一面A一面B")!;
    expect(out.id).toMatch(/^g-[0-9a-z]{14}$/);
    expect(out.id).toBe(grammarPointId("一面A一面B"));
    expect(grammarPointId("自...至今")).toBe(grammarPointId("自…至今"));
    expect(grammarPointId("自…至今")).not.toBe(grammarPointId("一面A一面B"));

    const q = point("yimian");
    q.id = "一面";
    expect(parseGrammarPoint(q, q.pattern)!.id).toBe(grammarPointId(q.pattern));
  });

  it("level は 1〜6 に収め、崩れた値・長すぎる列を直す", () => {
    const p = point("biyao");
    p.level = 9;
    (p as { register: unknown }).register = "formal";
    p.points = [...p.points, "4つ目", "5つ目", "**片方だけ"];
    p.gist = "**一つ目**と**二つ目**";
    p.contrasts = [
      { pattern: "必須", main: false, note: "義務。", example: "必須說明" },
      { pattern: "有…的必要", main: true, note: "判断。", example: "有說明的必要" },
    ];
    p.drill.items[0]!.cue = "這件事・再討論";
    const out = parseGrammarPoint(p, p.pattern)!;
    expect(out.level).toBe(6);
    expect(out.register).toBe("none");
    expect(out.points).toHaveLength(4);
    expect(out.gist).toBe("**一つ目**と二つ目");
    expect(out.contrasts.map((c) => [c.pattern, c.main])).toEqual([
      ["有…的必要", true],
      ["必須", false],
    ]);
    expect(out.drill.items[0]!.cue).toBe("這件事 · 再討論");

    const low = point("biyao");
    (low as { level: unknown }).level = "Level 0";
    expect(parseGrammarPoint(low, low.pattern)!.level).toBe(1);
  });
});

describe("文法の頁の指示（grammarPointPrompt）", () => {
  const base = { pattern: "自…至今", nl: "日本語", targetName: "台湾華語(繁体字)" };

  it("型・読む人の言語・字数の上限・決まりが入る", () => {
    const p = grammarPointPrompt({ ...base, level: 5 });
    expect(p).toContain("「自…至今」");
    expect(p).toContain("日本語だけ");
    expect(p).toContain(`${GRAMMAR_SENTENCE_MAX}字以内`);
    expect(p).toContain("28字以内");
    expect(p).toContain("TOCFL 5 級");
    expect(p).toContain("教科書・辞書・文法書・授業の本文");
    expect(p).toContain("繁体字（台湾の字形）");
    expect(p).toContain("型の決まった語を入れない");
    expect(p).toContain('"timeline"');
    expect(p).toContain('"becomes"');
    expect(p).toContain('"diagramNote"');
    expect(p).toContain("JSON オブジェクト1つだけ");
  });

  it("知っている語は、渡された時だけ書く（上塗り）", () => {
    const withWords = grammarPointPrompt({ ...base, knownWords: ["開業", " 跑步 ", "開業", ""] });
    expect(withWords).toContain("上塗り");
    expect(withWords).toContain("学習者が知っている語: 開業、跑步");

    const without = grammarPointPrompt(base);
    expect(without).not.toContain("知っている語");
    expect(without).not.toContain("上塗り");
    expect(grammarPointPrompt({ ...base, knownWords: [] })).not.toContain("知っている語");
  });

  it("読む人の言語の書き方と、呼ぶ側の言語の指示を足す", () => {
    const p = grammarPointPrompt({ ...base, explainLang: "ja", langRule: "LANG-RULE" });
    expect(p).toContain("です・ます");
    expect(p).toContain("LANG-RULE");
    expect(grammarPointPrompt({ ...base, nl: "繁體中文", explainLang: "zh-TW" })).toContain("meaning は空文字");
  });
});
