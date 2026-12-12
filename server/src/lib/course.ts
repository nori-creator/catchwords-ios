import { candidates, checkKnown, letters, type KnownSets } from "./known-check";
import {
  GRAMMAR_LIMITS,
  GRAMMAR_MIN_EXAMPLES,
  GRAMMAR_MIN_ITEMS,
  type GrammarPoint,
} from "./grammar-points";

/**
 * **学習のコース**（オーナー 2026-12-09〜10。計画は `docs/evolution/mtc-course.md`）の決まり。外の世界に触れない。
 *
 * Level（1〜6）→ 冊（1-1・1-2・1-3。レベル 1〜4 は 3 冊、5・6 は 2 冊）→ 課。学習者が習った語の「帳面」は、
 * その課までの語（`learner_words` の位置つきの行）。例文・問題は帳面の語だけで作り、コードで確かめる
 * （`known-check.ts`）。教科書の中身は本人だけの行にしか置かない。
 */

/** レベルごとの冊の数（オーナー 2026-12-10「レベル4までは計三冊、レベル5.6は計2冊」）。 */
export function partsOfLevel(level: number): number {
  return level >= 5 ? 2 : 3;
}

/** コースの中の場所。課 0 は冊そのもの（索引など）。 */
export type CoursePlace = { level: number; part: number; lesson: number };

/** 場所の前後: 負 = a が前。 */
export function comparePlace(a: CoursePlace, b: CoursePlace): number {
  return a.level - b.level || a.part - b.part || a.lesson - b.lesson;
}

/** 帳面の1行（`learner_words`）。位置の無い行は、どの課からでも知っている語。 */
export type LedgerRow = {
  headword: string;
  status: "known" | "unknown";
  level: number | null;
  part: number | null;
  lesson: number | null;
};

export type Ledger = {
  /** この課まで（この課を含む）に習った語。 */
  allowed: Set<string>;
  /** この課より後で習う語（点検で「級の付いた語」と同じに扱う: 先の課の語を、割って隠させない）。 */
  later: Set<string>;
  /** 帳面の語のうち、この課で新しく習う語。 */
  lesson: string[];
};

/**
 * 帳面: `at` の課までの語。「知らない」と答えた語は入れない。同じ語が2つの課にあれば、早い方で習ったとする。
 */
export function ledgerAt(rows: readonly LedgerRow[], at: CoursePlace): Ledger {
  const allowed = new Set<string>();
  const later = new Set<string>();
  const lesson: string[] = [];
  const unknown = new Set(rows.filter((r) => r.status === "unknown").map((r) => r.headword));
  for (const r of rows) {
    const w = r.headword.trim();
    if (!w || unknown.has(w)) continue;
    if (r.level == null || r.part == null || r.lesson == null) {
      allowed.add(w);
      continue;
    }
    const c = comparePlace({ level: r.level, part: r.part, lesson: r.lesson }, at);
    if (c <= 0) allowed.add(w);
    else later.add(w);
    if (c === 0 && !lesson.includes(w)) lesson.push(w);
  }
  for (const w of allowed) later.delete(w);
  for (const w of unknown) later.add(w);
  return { allowed, later, lesson };
}

/** プロンプトに書く帳面の語: この課の語を先に、残りは前の課の語（新しい課の語ほど前）。 */
export function ledgerWordsForPrompt(rows: readonly LedgerRow[], at: CoursePlace, max = 2000): string[] {
  const { allowed, lesson } = ledgerAt(rows, at);
  const placed = rows
    .filter((r) => allowed.has(r.headword) && r.level != null && r.part != null && r.lesson != null)
    .sort((a, b) => comparePlace(b as CoursePlace, a as CoursePlace));
  const out: string[] = [];
  const seen = new Set<string>();
  const push = (w: string) => {
    if (seen.has(w) || out.length >= max) return;
    seen.add(w);
    out.push(w);
  };
  for (const w of lesson) push(w);
  for (const r of placed) push(r.headword);
  for (const w of allowed) push(w);
  return out;
}

// MARK: - 文法の頁を、習った語だけに

/** 文法の頁の中の、中国語の文と句（確かめる物）。 */
function lines(point: GrammarPoint): string[] {
  const out: string[] = [];
  for (const e of point.examples) out.push(e.zh);
  for (const f of point.forms) if (f.example) out.push(f.example);
  for (const c of point.contrasts) {
    out.push(c.pattern);
    if (c.example) out.push(c.example);
  }
  for (const m of point.mistakes) out.push(m.wrong, m.right);
  for (const z of diagramLines(point.diagram)) out.push(z);
  for (const it of point.drill.items) out.push(it.zh, ...cueWords(it.cue));
  for (const r of point.drill.rephrase) out.push(r.from, r.to);
  for (const q of point.drill.questions) out.push(q.ask, q.answer);
  return out.filter((t) => letters(t).length > 0);
}

/** ドリルの手がかり（「1985年 · 開業 · 同一條街」）の語。 */
function cueWords(cue: string): string[] {
  return cue
    .split(/[·・,，、]/)
    .map((s) => s.trim())
    .filter(Boolean);
}

function diagramLines(d: GrammarPoint["diagram"]): string[] {
  if (!d) return [];
  const raw = d as unknown as Record<string, unknown>;
  const out: string[] = [];
  const zh = (v: unknown) => {
    if (v && typeof v === "object" && typeof (v as { zh?: unknown }).zh === "string") out.push((v as { zh: string }).zh);
  };
  for (const key of ["start", "end", "expected", "actual"]) zh(raw[key]);
  if (typeof raw.span === "string") out.push(raw.span);
  if (typeof raw.who === "string") out.push(raw.who);
  for (const key of ["rows", "steps"]) {
    const list = raw[key];
    if (Array.isArray(list)) for (const r of list) zh(r);
  }
  return out;
}

/** 文の区切り: AI の `segs` の中で、その文と字が同じ物。 */
export function segFor(text: string, segs: readonly string[][]): string[] | null {
  const want = letters(text);
  for (const s of segs) if (letters(s.join("")) === want) return s;
  return null;
}

/** 頁のすべての文について、辞書で引く文字列（まとめて1回で引く）。 */
export function grammarCandidates(point: GrammarPoint, segs: readonly string[][], sets: Pick<KnownSets, "allowed" | "assumed">): string[] {
  const out = new Set<string>();
  for (const t of lines(point)) for (const c of candidates(t, segFor(t, segs), sets)) out.add(c);
  return [...out];
}

export type KeptGrammar = {
  /** 習った語だけの頁（作れなかった時は null: 例文か、ドリルの文が足りない）。 */
  point: GrammarPoint | null;
  /** 落とした文の数と、確かめた文の数。 */
  dropped: number;
  checked: number;
  /** 落とした文に出てきた、帳面に無い語（多い順）。作り直しのお願いに書く。 */
  unknown: string[];
  /** 仮に通した語（印を付けて出す）。 */
  assumed: string[];
};

/**
 * 頁の中国語を全部確かめ、帳面に無い語のある文を落とす。例文・ドリルは多めに頼んであるので、通った物から
 * いつもの数まで取る。形の例・似た型の例は文だけ空にする（形・型は残す）。似た型そのものに知らない語があれば、
 * その行を落とす（習っていない型と比べない）。図は1つでも知らない語があれば出さない。
 */
export function keepLearned(point: GrammarPoint, segs: readonly string[][], sets: KnownSets): KeptGrammar {
  let checked = 0;
  let dropped = 0;
  const unknownCount = new Map<string, number>();
  const assumed: string[] = [];
  const ok = (text: string): boolean => {
    if (!letters(text)) return true;
    checked++;
    const r = checkKnown(text, segFor(text, segs), sets);
    for (const a of r.assumed) if (!assumed.includes(a)) assumed.push(a);
    if (r.ok) return true;
    dropped++;
    for (const u of r.unknown) unknownCount.set(u, (unknownCount.get(u) ?? 0) + 1);
    return false;
  };

  const examples = point.examples.filter((e) => ok(e.zh)).slice(0, GRAMMAR_LIMITS.examples);
  const forms = point.forms.map((f) => (f.example && !ok(f.example) ? { ...f, example: "" } : f));
  let contrasts = point.contrasts
    .filter((c, i) => i === 0 || ok(c.pattern))
    .map((c) => (c.example && !ok(c.example) ? { ...c, example: "" } : c));
  if (contrasts.length < 2) contrasts = [];
  const mistakes = point.mistakes.filter((m) => ok(m.wrong) && ok(m.right));
  const diagram = point.diagram && diagramLines(point.diagram).every((z) => ok(z)) ? point.diagram : null;
  const items = point.drill.items
    .filter((it) => ok(it.zh) && cueWords(it.cue).every((w) => ok(w)))
    .slice(0, GRAMMAR_LIMITS.items);
  const rephrase = point.drill.rephrase.filter((r) => ok(r.from) && ok(r.to)).slice(0, GRAMMAR_LIMITS.rephrase);
  const questions = point.drill.questions.filter((q) => ok(q.ask) && ok(q.answer)).slice(0, GRAMMAR_LIMITS.questions);

  const unknown = [...unknownCount.entries()].sort((a, b) => b[1] - a[1]).map(([w]) => w);
  if (examples.length < GRAMMAR_MIN_EXAMPLES || items.length < GRAMMAR_MIN_ITEMS) {
    return { point: null, dropped, checked, unknown, assumed };
  }
  return {
    point: {
      ...point,
      examples,
      forms,
      contrasts,
      mistakes,
      diagram,
      diagramNote: diagram ? point.diagramNote : "",
      drill: { items, rephrase, questions },
    },
    dropped,
    checked,
    unknown,
    assumed,
  };
}

/** 2回作った時、通った文の多い方。 */
/**
 * 書いた文法の頁を置く行の名前: アプリが送った行（頁を受け取った時に入れた `L1-1` など）があればそれ、
 * 無ければ頁の名前。送られた行に書くので、入れておいた「作成待ち」の行がそのまま「できた」になり、行は増えない。
 */
export function grammarRowKey(given: string | null | undefined, pointId: string): string {
  const k = (given ?? "").trim();
  return k.length > 0 ? k : pointId;
}

export function betterKept(a: KeptGrammar, b: KeptGrammar): KeptGrammar {
  const size = (k: KeptGrammar) =>
    k.point ? 100 + k.point.examples.length + k.point.drill.items.length + k.point.drill.questions.length : 0;
  return size(b) > size(a) ? b : a;
}
