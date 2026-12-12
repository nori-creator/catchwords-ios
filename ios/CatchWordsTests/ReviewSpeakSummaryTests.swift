import XCTest
@testable import CatchWords

/// The summary after 復習で発音: each element's average over the words said, and the thing to fix that came up most.
@MainActor
final class ReviewSpeakSummaryTests: XCTestCase {
    private let word = WordTones(headword: "地圖", syllables: [
        WordTones.Syllable(char: "地", pinyin: "dì", tone: 4),
        WordTones.Syllable(char: "圖", pinyin: "tú", tone: 2),
    ])

    func testAveragesAndTheCommonestFix() {
        let rise = SpeakIssue(kind: .riseShort, syllable: 1, mine: 0.4, model: 2, cost: 0.4, skill: .tone)
        let low = SpeakIssue(kind: .notLowEnough, syllable: 0, mine: 2.6, model: 1.2, cost: 0.3, skill: .tone)
        let results: [ReviewSpeakView.ItemResult] = [
            .init(ok: false, score: 60, elements: [.tone: 60, .rhythm: 80], issue: low, word: word),
            .init(ok: true, score: 80, elements: [.tone: 80], issue: rise, word: word),
            .init(ok: true, score: 90, elements: [.tone: 91, .rhythm: 90], issue: rise, word: word),
            .init(ok: true, score: 95, elements: [.tone: 96], issue: nil, word: word),
        ]
        XCTAssertEqual(ReviewSpeakSummary.averages(results), [.tone: 82, .rhythm: 85])
        let common = ReviewSpeakSummary.mostCommon(results)
        XCTAssertEqual(common?.result.issue?.kind, .riseShort)
        XCTAssertEqual(common?.count, 2)
    }

    /// A tie goes to the kind that came up first; no issue at all gives nothing.
    func testTiesAndNothingToFix() {
        let rise = SpeakIssue(kind: .riseShort, syllable: 1, mine: 0.4, model: 2, cost: 0.4, skill: .tone)
        let breath = SpeakIssue(kind: .breathShort, syllable: 1, mine: 18, model: 70, cost: 0.6, skill: .consonant)
        let tie: [ReviewSpeakView.ItemResult] = [
            .init(ok: false, score: 60, issue: breath, word: word),
            .init(ok: false, score: 62, issue: rise, word: word),
        ]
        XCTAssertEqual(ReviewSpeakSummary.mostCommon(tie)?.result.issue?.kind, .breathShort)
        XCTAssertNil(ReviewSpeakSummary.mostCommon([.init(ok: true, score: 95, word: word)]))
    }

    /// Every kind of issue has its words: a name, the numbers, a fix on its syllable and a reason.
    func testEveryIssueHasItsWords() {
        for kind in SpeakIssue.Kind.allCases {
            let issue = SpeakIssue(kind: kind, syllable: kind == .tempoSlow || kind == .tempoFast ? nil : 1,
                                   mine: 0.4, model: 0.6, cost: 0.5, skill: .tone)
            XCTAssertFalse(SpeakFeedbackText.topic(kind).isEmpty, "\(kind)")
            XCTAssertFalse(SpeakFeedbackText.measure(issue, breath: nil, syllables: 2).isEmpty, "\(kind)")
            let fix = SpeakFeedbackText.fix(issue, word: word, breath: nil)
            XCTAssertFalse(fix.isEmpty, "\(kind)")
            if issue.syllable != nil { XCTAssertTrue(fix.contains("圖"), "\(kind): \(fix)") }
            XCTAssertFalse(SpeakFeedbackText.why(kind).isEmpty, "\(kind)")
        }
    }
}
