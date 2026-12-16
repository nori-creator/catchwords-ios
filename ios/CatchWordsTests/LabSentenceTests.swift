import XCTest
@testable import CatchWords

/// 発音ラボの「文」: how a sentence splits for the marks, what a typed sentence keeps, and which learner sentences a
/// native still has to rate.
final class LabSentenceTests: XCTestCase {
    func testCharactersAndSpacesSkipPunctuation() {
        let text = "如果明天不下雨的話，我們就去爬山吧" // l10n-ignore
        XCTAssertEqual(LabSentenceText.characters(text).count, 16)
        XCTAssertEqual(LabSentenceText.gapCount(text), 15)
        XCTAssertEqual(LabSentenceText.gapCount("好"), 0) // l10n-ignore
        XCTAssertEqual(LabSentenceText.gapCount(""), 0)
    }

    func testPunctuationStaysWithTheCharacterBeforeIt() {
        let units = LabSentenceText.units("不好意思，請問") // l10n-ignore
        XCTAssertEqual(units.map(\.char), ["不", "好", "意", "思", "請", "問"]) // l10n-ignore
        XCTAssertEqual(units[3].trail, "，")
        XCTAssertEqual(units[4].trail, "")
        // Punctuation before the first character has nothing to stand with.
        XCTAssertEqual(LabSentenceText.units("，好").map(\.trail), [""]) // l10n-ignore
    }

    func testTypedSentenceKeepsCharactersAndChinesePunctuation() {
        XCTAssertEqual(LabSentenceText.cleaned("Hi 我今天, 很忙!!"), "我今天，很忙！") // l10n-ignore
        XCTAssertEqual(LabSentenceText.cleaned("，，好"), "好") // l10n-ignore
        XCTAssertEqual(LabSentenceText.cleaned("123"), "")
        let long = String(repeating: "好", count: 40) // l10n-ignore
        XCTAssertEqual(LabSentenceText.characters(LabSentenceText.cleaned(long)).count, LabSentenceText.longest)
    }

    func testBundledLongSentencesFitAndAreLong() {
        for s in LabSentenceText.long {
            let n = LabSentenceText.characters(s).count
            XCTAssertGreaterThanOrEqual(n, 14, s)
            XCTAssertLessThanOrEqual(n, LabSentenceText.longest, s)
            XCTAssertEqual(LabSentenceText.cleaned(s), s)
        }
    }

    func testOnlyFluentReadingsAskForBreakMarks() {
        XCTAssertTrue(LabReadStyle.natural.marksBreaks)
        XCTAssertTrue(LabReadStyle.careful.marksBreaks)
        XCTAssertFalse(LabReadStyle.oneByOne.marksBreaks)
        XCTAssertEqual(LabReadStyle.allCases.filter(\.isOnPurpose), [.verySlow, .oneByOne, .brokenWord])
    }

    private func take(_ role: LabSentenceTake.Role, _ speaker: String) -> LabSentenceTake {
        LabSentenceTake(id: UUID(), at: Date(), role: role, speaker: speaker, gender: nil,
                        text: "我今天很忙", style: .natural, gaps: nil, measure: nil) // l10n-ignore
    }

    private func rating(_ t: LabSentenceTake, _ rater: String) -> LabSentenceRating {
        // A whole second: the lab's files keep ISO 8601 dates without fractions.
        LabSentenceRating(id: UUID(), takeID: t.id, rater: rater, at: Date(timeIntervalSince1970: 1_765_500_000), understood: 4, natural: 3, speed: .fine,
                          spots: Array(repeating: .none, count: 5), gaps: Array(repeating: .none, count: 4))
    }

    func testOnlyLearnersSentencesNotYetRatedByThisNativeAreQueued() {
        let native = take(.native, "T1")
        let a = take(.learner, "L1"), b = take(.learner, "L1"), c = take(.learner, "L2")
        let ratings = [rating(a, "T1"), rating(b, "T2")]
        let left = LabSentenceStore.unrated(takes: [native, a, b, c], ratings: ratings, by: "T1")
        XCTAssertEqual(Set(left.map(\.id)), [b.id, c.id])
        // A skipped sentence comes last.
        let first = left[0]
        let again = LabSentenceStore.unrated(takes: [native, a, b, c], ratings: ratings, by: "T1", skipped: [first.id])
        XCTAssertEqual(again.last?.id, first.id)
    }

    func testTakeAndRatingRoundTrip() throws {
        var t = take(.native, "T1")
        t.gaps = [.none, .phrase, .none, .breath]
        t.heard = "我今天很忙。" // l10n-ignore
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(LabSentenceTake.self, from: encoder.encode(t))
        XCTAssertEqual(back.gaps, t.gaps)
        XCTAssertEqual(back.heard, t.heard)
        XCTAssertEqual(back.style, .natural)
        let r = rating(t, "T2")
        XCTAssertEqual(try decoder.decode(LabSentenceRating.self, from: encoder.encode(r)), r)
    }
}
