import XCTest
@testable import CatchWords

/// The wordbook review's rules (Models/BookQuiz.swift, owner 2026-11-29): the stage from the interval, one easier when
/// half forgotten; due words first then new ones in the book's order; at most three spoken questions and never two
/// heavy ones in a row; the new words a day from the study time, brought forward for a 聽寫 day.
/// Run on its own by .github/workflows/ios-check.yml.
final class BookQuizPlanTests: XCTestCase {
    private func word(_ id: String, interval: Int = 0, reviewed: Bool = false, memory: Int? = nil, due: Date? = nil,
                      order: Int = 0, sentence: String? = nil, zhuyin: String = "ㄌㄜˋ ㄙㄜˋ") -> BookQuizWord {
        BookQuizWord(stickerId: id, headword: "垃圾", zhuyin: zhuyin, meaning: "ごみ", sentence: sentence, intervalDays: interval,
                     reviewed: reviewed, memory: memory, dueAt: due, order: order)
    }

    func testStageFollowsTheInterval() {
        XCTAssertEqual(BookStage.of(intervalDays: 0, reviewed: false, memory: nil), .see)
        XCTAssertEqual(BookStage.of(intervalDays: 0, reviewed: true, memory: 100), .see)
        XCTAssertEqual(BookStage.of(intervalDays: 1, reviewed: true, memory: 90), .hear)
        XCTAssertEqual(BookStage.of(intervalDays: 3, reviewed: true, memory: 90), .say)
        XCTAssertEqual(BookStage.of(intervalDays: 7, reviewed: true, memory: 90), .write)
        XCTAssertEqual(BookStage.of(intervalDays: 21, reviewed: true, memory: 90), .use)
    }

    func testHalfForgottenIsOneStageEasier() {
        XCTAssertEqual(BookStage.of(intervalDays: 7, reviewed: true, memory: 69), .say)
        XCTAssertEqual(BookStage.of(intervalDays: 7, reviewed: true, memory: 70), .write)
        XCTAssertEqual(BookStage.of(intervalDays: 1, reviewed: true, memory: 10), .see)
    }

    func testDueFirstThenNewInBookOrder() {
        let now = Date()
        let words = [
            word("new2", order: 2), word("new1", order: 1),
            word("late", interval: 3, reviewed: true, due: now.addingTimeInterval(-60)),
            word("later", interval: 3, reviewed: true, due: now.addingTimeInterval(-3600)),
            word("notyet", interval: 3, reviewed: true, due: now.addingTimeInterval(3600)),
        ]
        let picked = BookQuizPlan.pick(words, newLeft: 1, now: now).map(\.stickerId)
        XCTAssertEqual(picked, ["later", "late", "new1"])
    }

    func testRoundIsTenAtMost() {
        let now = Date()
        let words = (0..<25).map { word("w\($0)", interval: 1, reviewed: true, due: now.addingTimeInterval(-Double($0))) }
        XCTAssertEqual(BookQuizPlan.pick(words, newLeft: 5, now: now).count, 10)
    }

    func testAtMostThreeSpokenAndNoTwoHeavyInARow() {
        let words = (0..<10).map { word("w\($0)", interval: 4, reviewed: true, memory: 90) }
        let items = BookQuizPlan.items(words, canSpeak: true, seed: 1)
        XCTAssertLessThanOrEqual(items.filter { $0.kind.isSpoken }.count, 3)
        for (a, b) in zip(items, items.dropFirst()) {
            XCTAssertFalse(a.kind.isHeavy && b.kind.isHeavy, "\(a.kind) then \(b.kind)")
        }
    }

    func testNoSpeakingWhenOff() {
        let words = (0..<6).map { word("w\($0)", interval: 4, reviewed: true, memory: 90) }
        let items = BookQuizPlan.items(words, canSpeak: false, seed: 0)
        XCTAssertTrue(items.allSatisfy { $0.kind != .say })
        XCTAssertTrue(items.allSatisfy { $0.kind == .sayInHead })
    }

    func testFirstStageIsMeaningToWord() {
        let items = BookQuizPlan.items([word("a")], canSpeak: true, seed: 0)
        XCTAssertEqual(items.first?.kind, .meaningToWord)
        XCTAssertEqual(items.first?.stage, .see)
    }

    func testClozeNeedsTheWordInItsSentence() {
        let with = word("a", interval: 4, reviewed: true, memory: 90, sentence: "我們要減少垃圾。")
        let without = word("b", interval: 4, reviewed: true, memory: 90, sentence: "今天很熱。")
        XCTAssertEqual(BookQuizPlan.kindFor(with, stage: .say, canSpeak: false, heavyOK: true, flip: true), .cloze)
        XCTAssertEqual(BookQuizPlan.kindFor(without, stage: .say, canSpeak: false, heavyOK: true, flip: true), .sayInHead)
    }

    func testWrongAnswerComesBackOneStageEasier() {
        let item = BookQuizPlan.items([word("a", interval: 4, reviewed: true, memory: 90)], canSpeak: false, seed: 0)[0]
        let again = BookQuizPlan.again(item, canSpeak: false, at: 3)
        XCTAssertEqual(again.stage, .hear)
        XCTAssertTrue(again.again)
        XCTAssertNotEqual(again.id, item.id)
    }

    func testNewWordsFromStudyTime() {
        XCTAssertEqual(BookQuizPlan.newPerDay(minutes: 5), 3)
        XCTAssertEqual(BookQuizPlan.newPerDay(minutes: 10), 6)
        XCTAssertEqual(BookQuizPlan.newPerDay(minutes: 30), 18)
        // A 聽寫 in 7 days with 38 words unseen: 38 / 5 days → 8, within twice the usual 6.
        XCTAssertEqual(BookQuizPlan.newToday(minutes: 10, unseen: 38, daysToExam: 7), 8)
        // Never more than twice the usual.
        XCTAssertEqual(BookQuizPlan.newToday(minutes: 10, unseen: 60, daysToExam: 3), 12)
        // Never fewer than the usual.
        XCTAssertEqual(BookQuizPlan.newToday(minutes: 10, unseen: 4, daysToExam: 20), 6)
    }

    func testTonesFromZhuyin() {
        XCTAssertEqual(Tones.of(zhuyin: "ㄌㄜˋ ㄙㄜˋ"), [4, 4])
        XCTAssertEqual(Tones.of(zhuyin: "ㄕㄥ ㄏㄨㄛˊ"), [1, 2])
        XCTAssertEqual(Tones.of(zhuyin: "ㄐㄧㄢˇ ㄕㄠˇ"), [3, 3])
        XCTAssertEqual(Tones.of(zhuyin: "ㄇㄚ ˙ㄇㄚ"), [1, 0])
    }

    func testOrderPiecesKeepTheWordWhole() {
        let pieces = OrderPieces.split("我們要減少垃圾。", keeping: "垃圾")
        XCTAssertTrue(pieces.contains("垃圾"))
        XCTAssertEqual(pieces.joined(), "我們要減少垃圾")
        XCTAssertLessThanOrEqual(pieces.count, 6)
    }

    func testOrderIgnoresEveryPunctuationMark() {
        // 《》 and the full stop are not pieces; the answer is compared on letters only, so the right order is right.
        let sentence = "我在看《紅樓夢》。"
        let pieces = OrderPieces.split(sentence, keeping: "紅樓夢")
        XCTAssertTrue(pieces.contains("紅樓夢"))
        XCTAssertEqual(OrderPieces.bare(pieces.joined()), OrderPieces.bare(sentence))
        XCTAssertEqual(OrderPieces.bare("百分之50%…——‧"), "百分之50")
    }

    func testDistractorsNeverTheAnswer() {
        let d = BookQuizPlan.distractors(answer: "垃圾", pool: ["垃圾", "音樂", "生活", "城市", "減少", "車"], seed: 3)
        XCTAssertEqual(d.count, 3)
        XCTAssertFalse(d.contains("垃圾"))
        XCTAssertTrue(d.allSatisfy { $0.count == 2 }, "same length first: \(d)")
    }

    func testProducedAnswersAreGradedAsRecall() {
        XCTAssertTrue(BookQuizKind.say.isRecall)
        XCTAssertTrue(BookQuizKind.write.isRecall)
        XCTAssertTrue(BookQuizKind.order.isRecall)
        XCTAssertFalse(BookQuizKind.meaningToWord.isRecall)
        XCTAssertFalse(BookQuizKind.listenMeaning.isRecall)
        XCTAssertFalse(BookQuizKind.cloze.isRecall)
    }
}
