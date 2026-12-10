import XCTest
@testable import CatchWords

/// The learning mode's grammar (2026-12-06): the bundled points, how a sentence stands under its formula, the
/// mistakes' differing part, the drill's turns, and whether what the phone heard says the sentence.
@MainActor
final class GrammarDrillTests: XCTestCase {
    private var points: [GrammarPoint] { GrammarBook.points(lang: "ja") }

    private func point(_ id: String) throws -> GrammarPoint {
        try XCTUnwrap(points.first { $0.id == id })
    }

    // MARK: the bundled points

    func test_bundledPointsDecodeInLevelOrder() {
        let all = points
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(all.map(\.level), all.map(\.level).sorted())
        for p in all {
            XCTAssertFalse(p.keys.isEmpty, p.id)
            XCTAssertGreaterThanOrEqual(p.examples.count, 3, p.id)
            XCTAssertGreaterThanOrEqual(p.drill.items.count, 7, p.id)
            // Every example and drill sentence says the pattern's words (or its own) in order.
            for ex in p.examples {
                XCTAssertTrue(Self.inOrder(ex.marks, in: ex.zh), "\(p.id): \(ex.zh)")
            }
            for it in p.drill.items {
                XCTAssertTrue(Self.inOrder(it.keys ?? p.keys, in: it.zh), "\(p.id): \(it.zh)")
            }
        }
    }

    func test_otherLanguagesHaveNoBundledPoints() {
        XCTAssertTrue(GrammarBook.points(lang: "xx").isEmpty)
    }

    private static func inOrder(_ words: [String], in s: String) -> Bool {
        var rest = Substring(s)
        for w in words {
            guard let r = rest.range(of: w) else { return false }
            rest = rest[r.upperBound...]
        }
        return true
    }

    // MARK: the formula over the sentence

    func test_sentenceStandsUnderTheFormula() throws {
        let p = try point("zijin")
        let ex = try XCTUnwrap(p.examples.first { $0.zh == "這家店自1985年開業至今，一直在同一條街上。" })
        let cut = GrammarAlign.cut(formula: p.formula, example: ex)
        XCTAssertEqual(cut.columns, [
            .init(range: 0..<3, kind: .bare),
            .init(range: 3..<4, kind: .key("自")),
            .init(range: 4..<11, kind: .slot("起点")),
            .init(range: 11..<14, kind: .key("至今")),  // the comma stays with 至今
        ])
        XCTAssertEqual(cut.tail, 14..<23)
    }

    func test_keyCapNamesTheWordsAsSaidAndTheLastSlotTakesTheRest() throws {
        let p = try point("faner")
        let ex = try XCTUnwrap(p.examples.first { $0.zh == "下了雨，天氣不但沒有變涼，反而更熱了。" })
        let cut = GrammarAlign.cut(formula: p.formula, example: ex)
        XCTAssertEqual(cut.columns, [
            .init(range: 0..<6, kind: .bare),
            .init(range: 6..<10, kind: .key("不但沒有")),
            .init(range: 10..<13, kind: .slot("予想A")),
            .init(range: 13..<15, kind: .key("反而")),
            .init(range: 15..<19, kind: .slot("反対B")),
        ])
        XCTAssertNil(cut.tail)
    }

    func test_mistakeDiffersOnlyWhereItIsWrong() {
        let wrong = "自2010年至今，我會學中文。"
        let right = "自2010年至今，我一直在學中文。"
        XCTAssertTrue(GrammarAlign.differing(wrong, right) == (10, 11))
        XCTAssertTrue(GrammarAlign.differing(right, wrong) == (10, 13))
        XCTAssertTrue(GrammarAlign.differing(right, right) == (17, 17))
    }

    // MARK: the drill's turns

    func test_drillTurnsFollowTheFiveStages() throws {
        let turns = DrillTurn.make(try point("zijin"))
        XCTAssertEqual(turns.map(\.stage), [DrillTurn.Stage.understand, .understand, .understand,
                                             .imitate, .imitate, .imitate, .imitate,
                                             .pattern, .pattern, .pattern,
                                             .rephrase, .rephrase, .question, .question])
        // 言う 11 times (わかる is heard only).
        XCTAssertEqual(turns.filter(\.speaks).count, 11)
        // まねる: the first two whole, the last two with the pattern's words hidden.
        XCTAssertEqual(turns.filter { $0.stage == .imitate }.map(\.hidesKeys), [false, false, true, true])
        // Readings in わかる and まねる only (owner 2026-12-06).
        XCTAssertEqual(Set(turns.filter(\.showsReading).map(\.stage)), [.understand, .imitate])
        // 型で言う gives a cue and plays nothing first; 言い直す and 質問だけ start from what is heard.
        for t in turns where t.stage == .pattern {
            XCTAssertNotNil(t.cue)
            XCTAssertNil(t.audio)
        }
        for t in turns where t.stage == .rephrase || t.stage == .question {
            XCTAssertNotNil(t.audio)
            XCTAssertNotEqual(t.audio, t.expected)
        }
        XCTAssertTrue(turns.filter { $0.stage == .question }.allSatisfy(\.freeAnswer))
    }

    // MARK: 言えた?

    func test_sameSentenceWithAHomophonePasses() {
        let keys = ["有", "的必要"]
        // 再 heard as 在 (the same syllable): the sound was right.
        XCTAssertTrue(DrillJudge.said("這件事有在討論的必要", expected: "這件事有再討論的必要。", keys: keys))
        XCTAssertTrue(DrillJudge.said("這件事有再討論的必要", expected: "這件事有再討論的必要。", keys: keys))
    }

    func test_missingThePatternOrAnotherSentenceFails() {
        let keys = ["有", "的必要"]
        XCTAssertFalse(DrillJudge.said("這件事要再討論", expected: "這件事有再討論的必要。", keys: keys))
        XCTAssertFalse(DrillJudge.said("我今天很忙", expected: "這件事有再討論的必要。", keys: keys))
        XCTAssertFalse(DrillJudge.said("", expected: "這件事有再討論的必要。", keys: keys))
    }

    func test_digitsAreReadAsChineseDigits() {
        XCTAssertEqual(DrillJudge.syllables("1985年").count, 5)
        XCTAssertTrue(DrillJudge.said("這家店自一九八五年開業至今一直在同一條街上",
                                      expected: "這家店自1985年開業至今，一直在同一條街上。", keys: ["自", "至今"]))
    }

    func test_freeAnswerNeedsThePatternAndMore() {
        XCTAssertTrue(DrillJudge.answered("明天很熱，沒有帶外套的必要", keys: ["的必要"]))
        XCTAssertFalse(DrillJudge.answered("的必要", keys: ["的必要"]))
        XCTAssertFalse(DrillJudge.answered("明天很熱，不用帶外套", keys: ["的必要"]))
        // The words in the wrong order do not count.
        XCTAssertFalse(DrillJudge.answered("反而更遠了，不但沒有比較快", keys: ["不但", "反而"]))
    }
}
