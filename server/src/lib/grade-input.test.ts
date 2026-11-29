import { describe, expect, it } from "vitest";
import { parseGradeInput } from "./reviews.functions";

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
