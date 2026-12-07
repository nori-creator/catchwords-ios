import { describe, expect, it } from "vitest";
import { gradeScore, parseGradeInput } from "./reviews.functions";

const id = "00000000-0000-4000-8000-000000000001";

describe("parseGradeInput evidence (wordbook review ③)", () => {
  it("defaults to a choice answer, as the dex review sends", () => {
    expect(parseGradeInput({ review_id: id, correct: true }).evidence).toBe("choice");
  });

  it("takes a recall answer (said, written, put in order)", () => {
    expect(parseGradeInput({ review_id: id, correct: true, evidence: "recall" }).evidence).toBe("recall");
  });

  it("refuses anything else", () => {
    expect(() => parseGradeInput({ review_id: id, correct: true, evidence: "guess" })).toThrow();
  });
});

describe("parseGradeInput source (each review counts its own day)", () => {
  it("is the dex's unless the wordbook review says so", () => {
    expect(parseGradeInput({ review_id: id, correct: true }).source).toBe("dex");
    expect(parseGradeInput({ review_id: id, correct: true, source: "book" }).source).toBe("book");
    expect(() => parseGradeInput({ review_id: id, correct: true, source: "web" })).toThrow();
  });
});

describe("the learning review's strength and the phone's 'hard' (2026-12-06)", () => {
  it("takes a gain from 0.2 to 1, and refuses others", () => {
    expect(parseGradeInput({ review_id: id, correct: true, gain: 0.35 }).gain).toBe(0.35);
    expect(parseGradeInput({ review_id: id, correct: true }).gain).toBeUndefined();
    expect(() => parseGradeInput({ review_id: id, correct: true, gain: 0.1 })).toThrow();
    expect(() => parseGradeInput({ review_id: id, correct: true, gain: 1.5 })).toThrow();
  });

  it("scores as before when the phone sends no 'hard'", () => {
    const base = { correct: true, blur_seen: false, response_ms: 3000 };
    expect(gradeScore(base)).toBe(5);
    expect(gradeScore({ ...base, response_ms: 9000 })).toBe(4);
    expect(gradeScore({ ...base, blur_seen: true, response_ms: 9000 })).toBe(3);
    expect(gradeScore({ ...base, correct: false })).toBe(1);
  });

  it("lets the phone's judgement replace the 8 seconds (a sentence said in 12 s is not slow)", () => {
    const said = { correct: true, blur_seen: false, response_ms: 12000 };
    expect(gradeScore({ ...said, hard: false })).toBe(5);
    expect(gradeScore({ ...said, response_ms: 1000, hard: true })).toBe(4);
    expect(gradeScore({ ...said, correct: false, hard: false })).toBe(1);
  });
});
