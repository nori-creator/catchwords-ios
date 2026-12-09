import XCTest
@testable import CatchWords

/// 添削 of a spoken sentence (owner 2026-12-09): what the phone decides by itself (the model sentence is right as it is),
/// what it sends to the server (text only, within the server's limits), how the server's answer is read, and which
/// characters are marked between what was said and its corrected sentence.
final class SpokenCheckTests: XCTestCase {
    // MARK: - The pattern as one line

    func testTheFormulaIsOneLineWithWhatGoesInBetweenBrackets() {
        let parts = [GrammarPart(text: "比起", kind: .key), GrammarPart(text: "名詞A", kind: .slot),          // l10n-ignore
                     GrammarPart(text: "，", kind: .plain), GrammarPart(text: "更", kind: .key),              // l10n-ignore
                     GrammarPart(text: "喜歡", kind: .word), GrammarPart(text: "名詞B", kind: .slot)]        // l10n-ignore
        XCTAssertEqual(SpokenCheck.formulaText(parts), "比起 ＋ [名詞A]，更 ＋ 喜歡 ＋ [名詞B]")                   // l10n-ignore
        XCTAssertEqual(SpokenCheck.formulaText([GrammarPart(text: "我", kind: .word), GrammarPart(text: " ", kind: .plain), // l10n-ignore
                                                GrammarPart(text: "喜歡", kind: .key), GrammarPart(text: "名詞", kind: .slot)]), // l10n-ignore
                       "我 ＋ 喜歡 ＋ [名詞]")                                                                  // l10n-ignore
        XCTAssertEqual(SpokenCheck.formulaText([]), "")
    }

    // MARK: - What needs no AI

    func testTheModelSentenceInOtherCharactersOfTheSameSoundIsTheModel() {
        XCTAssertTrue(SpokenCheck.saidAsModel(heard: "我喜歡他", expected: "我喜歡她。"), "the recogniser's choice of character") // l10n-ignore
        XCTAssertTrue(SpokenCheck.saidAsModel(heard: "我喜歡貓", expected: "我喜歡貓"))   // l10n-ignore
        XCTAssertFalse(SpokenCheck.saidAsModel(heard: "我喜歡狗", expected: "我喜歡貓"))  // l10n-ignore
        XCTAssertFalse(SpokenCheck.saidAsModel(heard: "我喜歡", expected: "我喜歡貓"))    // l10n-ignore
        XCTAssertFalse(SpokenCheck.saidAsModel(heard: "", expected: "我喜歡貓"))          // l10n-ignore
        XCTAssertFalse(SpokenCheck.saidAsModel(heard: "我喜歡貓", expected: ""), "a free answer has no model") // l10n-ignore
    }

    func testOneSyllableIsNotCorrected() {
        XCTAssertFalse(SpokenCheck.worthChecking("好"))      // l10n-ignore
        XCTAssertFalse(SpokenCheck.worthChecking("…"))
        XCTAssertTrue(SpokenCheck.worthChecking("你好"))     // l10n-ignore
    }

    func testAModelSentenceIsCleanWithFullMarks() {
        let r = SpokenCheck.Result.asModel("我喜歡貓") // l10n-ignore
        XCTAssertTrue(r.isClean)
        XCTAssertEqual(r.grammar, 100)
        XCTAssertEqual(r.vocabulary, 100)
        XCTAssertEqual(r.best, "我喜歡貓") // l10n-ignore
        XCTAssertNil(r.corrected)
        XCTAssertNil(r.natural)
    }

    // MARK: - What is sent

    func testOnlyTextGoesToTheServerWithinItsLimits() throws {
        let context = SpokenCheck.Context(formula: "我 ＋ 喜歡 ＋ [名詞]", keys: ["喜歡"] + (0..<12).map { "k\($0)" }, // l10n-ignore
                                          question: "你喜歡什麼？", headword: "喜歡")                             // l10n-ignore
        let long = String(repeating: "好", count: 120) // l10n-ignore
        let body = try XCTUnwrap(SpokenCheck.body(heard: "  我喜歡了貓 ", alternatives: ["我喜歡了貓", "我喜歡了毛", "", long, "a", "b", "c"], // l10n-ignore
                                                 expected: nil, context: context))
        XCTAssertEqual(body["heard"] as? String, "我喜歡了貓") // l10n-ignore
        let others = try XCTUnwrap(body["alternatives"] as? [String])
        XCTAssertEqual(others.count, 4, "four other candidates at most, without the first and without blanks")
        XCTAssertEqual(others.first, "我喜歡了毛") // l10n-ignore
        XCTAssertEqual(others[1].count, 80)
        XCTAssertNil(body["expected"], "a free answer has no model sentence")
        XCTAssertEqual(body["formula"] as? String, "我 ＋ 喜歡 ＋ [名詞]") // l10n-ignore
        XCTAssertEqual((body["keys"] as? [String])?.count, 8)
        XCTAssertEqual(body["question"] as? String, "你喜歡什麼？") // l10n-ignore
        XCTAssertEqual(body["headword"] as? String, "喜歡") // l10n-ignore
        XCTAssertEqual(Set(body.keys), ["heard", "alternatives", "formula", "keys", "question", "headword"],
                       "nothing else leaves the phone — no voice, no numbers of it")

        let plain = try XCTUnwrap(SpokenCheck.body(heard: "我喜歡貓", alternatives: [], expected: " 我喜歡貓。 ", // l10n-ignore
                                                  context: SpokenCheck.Context()))
        XCTAssertEqual(Set(plain.keys), ["heard", "expected"])
        XCTAssertEqual(plain["expected"] as? String, "我喜歡貓。") // l10n-ignore
        XCTAssertNil(SpokenCheck.body(heard: "   ", alternatives: [], expected: nil, context: context))
        XCTAssertTrue(SpokenCheck.Context().isEmpty)
        XCTAssertFalse(context.isEmpty)
    }

    // MARK: - The server's answer

    func testTheServersCorrectionIsRead() throws {
        let json = """
        {"said": "我喜歡了貓", "intent": "猫が好きです。", "grammar": 70, "vocabulary": 100,
         "issues": [{"kind": "grammar", "level": "major", "wrong": "喜歡了", "right": "喜歡",
                     "why": "「了」は変化を表すので、好みを言う文には付けません。"}],
         "pattern": {"use": "wrong", "note": "「喜歡」のすぐ後に好きな物を置きます。"},
         "answered": null, "corrected": "我喜歡貓", "natural": null, "naturalWhy": ""}
        """ // l10n-ignore
        let r = try JSONDecoder().decode(SpokenCheck.Result.self, from: Data(json.utf8))
        XCTAssertFalse(r.isClean)
        XCTAssertEqual(r.grammar, 70)
        XCTAssertEqual(r.issues.count, 1)
        XCTAssertEqual(r.issues.first?.kind, .grammar)
        XCTAssertEqual(r.issues.first?.level, .major)
        XCTAssertEqual(r.pattern?.use, .wrong)
        XCTAssertNil(r.answered)
        XCTAssertEqual(r.best, "我喜歡貓") // l10n-ignore

        let clean = """
        {"said": "我喜歡貓", "intent": "猫が好きです。", "grammar": 100, "vocabulary": 100, "issues": [],
         "pattern": {"use": "right", "note": ""}, "answered": true, "corrected": null,
         "natural": "我很喜歡貓", "naturalWhy": "好みを言う時は「很」を添えると自然です。"}
        """ // l10n-ignore
        let c = try JSONDecoder().decode(SpokenCheck.Result.self, from: Data(clean.utf8))
        XCTAssertTrue(c.isClean)
        XCTAssertEqual(c.answered, true)
        XCTAssertEqual(c.best, "我喜歡貓") // l10n-ignore
        XCTAssertEqual(c.natural, "我很喜歡貓") // l10n-ignore
        // The pattern not used is not clean, even with no mistake listed.
        var missing = c
        missing.pattern = SpokenCheck.Pattern(use: .missing, note: "…")
        XCTAssertFalse(missing.isClean)
        // No pattern given: clean when no mistake is listed.
        missing.pattern = nil
        XCTAssertTrue(missing.isClean)
        // A reply from before the two versions has no such key.
        XCTAssertNil(r.naturalUsesPattern)
        XCTAssertNil(c.naturalUsesPattern)
    }

    /// Owner 2026-12-10: 「その人の文を使った添削と、最も自然な文の添削、2つ乗っけてほしい」.
    func testTheTwoVersionsAreRead() throws {
        let json = """
        {"said": "我更喜歡茶比起咖啡", "intent": "コーヒーよりお茶が好きです。", "grammar": 60, "vocabulary": 100,
         "issues": [], "pattern": {"use": "wrong", "note": "「比起」を文の最初に置きます。"}, "answered": null,
         "corrected": "比起咖啡，我更喜歡茶", "natural": "我比較喜歡喝茶",
         "naturalWhy": "会話では「比較」で言うのがふつうです。", "naturalUsesPattern": false}
        """ // l10n-ignore
        let r = try JSONDecoder().decode(SpokenCheck.Result.self, from: Data(json.utf8))
        XCTAssertEqual(r.corrected, "比起咖啡，我更喜歡茶") // l10n-ignore
        XCTAssertEqual(r.natural, "我比較喜歡喝茶")          // l10n-ignore
        XCTAssertEqual(r.naturalUsesPattern, false, "the native's own sentence is free of the pattern, and says so")
        XCTAssertEqual(r.best, "比起咖啡，我更喜歡茶", "what is said again is the learner's own sentence, fixed") // l10n-ignore
    }

    func testAWrittenSentenceGoesAsItWasWritten() throws {
        let long = String(repeating: "好", count: 150) // l10n-ignore
        let body = try XCTUnwrap(SpokenCheck.body(heard: long, alternatives: ["我在圖書館看書"], expected: nil, // l10n-ignore
                                                 context: SpokenCheck.Context(keys: ["在"]), written: true))    // l10n-ignore
        XCTAssertEqual(body["mode"] as? String, "written")
        XCTAssertEqual((body["heard"] as? String)?.count, SpokenCheck.writtenMax)
        XCTAssertNil(body["alternatives"], "what was written has no other candidates")
        // A spoken sentence says nothing of its mode (the server's default) and keeps its own limit.
        let spoken = try XCTUnwrap(SpokenCheck.body(heard: long, alternatives: [], expected: nil, context: SpokenCheck.Context()))
        XCTAssertNil(spoken["mode"])
        XCTAssertEqual((spoken["heard"] as? String)?.count, 80)
    }

    // MARK: - What is marked

    private func flags(_ said: String, _ corrected: String) -> (said: [Int], corrected: [Int]) {
        let c = SpokenCheck.changes(said: said, corrected: corrected)
        return (c.said.map { $0 ? 1 : 0 }, c.corrected.map { $0 ? 1 : 0 })
    }

    func testOnlyWhatDiffersIsMarked() {
        // A word too many: marked in what was said, nothing in the fix.
        var f = flags("我喜歡了貓", "我喜歡貓") // l10n-ignore
        XCTAssertEqual(f.said, [0, 0, 0, 1, 0])
        XCTAssertEqual(f.corrected, [0, 0, 0, 0])
        // The order: what moved is marked on both sides.
        f = flags("我去學校在明天", "我明天去學校") // l10n-ignore
        XCTAssertEqual(f.said, [0, 0, 0, 0, 1, 1, 1])
        XCTAssertEqual(f.corrected, [0, 1, 1, 0, 0, 0])
        // A word missing: marked in the fix; the comma and the full stop never are.
        f = flags("比起狗我喜歡貓", "比起狗，我更喜歡貓") // l10n-ignore
        XCTAssertEqual(f.said, [0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(f.corrected, [0, 0, 0, 0, 0, 1, 0, 0, 0])
        f = flags("我喜歡貓", "我喜歡貓。") // l10n-ignore
        XCTAssertEqual(f.said, [0, 0, 0, 0])
        XCTAssertEqual(f.corrected, [0, 0, 0, 0, 0])
        // Nothing on one side.
        f = flags("", "我") // l10n-ignore
        XCTAssertEqual(f.said, [])
        XCTAssertEqual(f.corrected, [1])
        f = flags("我", "") // l10n-ignore
        XCTAssertEqual(f.said, [1])
        XCTAssertEqual(f.corrected, [])
    }
}
