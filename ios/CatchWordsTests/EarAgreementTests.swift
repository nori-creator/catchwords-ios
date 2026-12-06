import XCTest
@testable import CatchWords

/// 発音ラボの「耳」: a learner's recording marked by native ears, syllable by syllable.
final class EarAgreementTests: XCTestCase {
    private func take(_ tones: [Int]) -> LearnerTake {
        LearnerTake(id: UUID(), at: Date(), learner: "L1", headword: "地圖", zhuyin: "ㄉㄧˋ ㄊㄨˊ", tones: tones, // l10n-ignore
                    range: SpeakerRange(low: 0, high: 10),
                    take: ProsodyTake(syllables: [], pitchPercentiles: [0, 0, 0]))
    }

    private func rating(_ t: LearnerTake, _ rater: String, _ marks: [EarMark]) -> EarRating {
        EarRating(id: UUID(), takeID: t.id, rater: rater, at: Date(), marks: marks)
    }

    /// A syllable counts only when every ear that could tell says the same; 「分からない」 is left out, a split is nil.
    func testAgreedMarks() {
        let t = take([4, 2, 1])
        let a = rating(t, "A", [.right, .wrong(3), .unsure])
        let b = rating(t, "B", [.right, .right, .unsure])
        XCTAssertEqual(EarAgreement.agreed([a, b], syllables: 3), [.right, nil, nil])
        XCTAssertEqual(EarAgreement.agreed([a], syllables: 3), [.right, .wrong, nil])
    }

    /// Kappa is 1 when two raters always agree on a mix of marks, 0 when they agree only as often as chance, and
    /// nil with too few pairs.
    func testKappa() {
        let same = (0..<20).map { [$0 % 3 == 0, $0 % 3 == 0] }
        XCTAssertEqual(EarAgreement.kappa(same) ?? -1, 1, accuracy: 1e-9)
        let chance = (0..<20).map { [$0 % 2 == 0, ($0 / 2) % 2 == 0] }
        XCTAssertEqual(EarAgreement.kappa(chance) ?? -1, 0, accuracy: 1e-9)
        XCTAssertNil(EarAgreement.kappa(Array(same.prefix(5))))
    }

    /// With no band (no native has read the word, no AI voice measured) the recording is counted as unjudged, but the
    /// two ears are still compared and what they heard is counted.
    func testUnjudgedStillComparesEars() {
        let t = take([4, 2])
        let a = rating(t, "A", [.right, .wrong(3)])
        let b = rating(t, "B", [.right, .wrong(nil)])
        let r = EarAgreement.evaluate(takes: [t], ratings: [a, b], natives: [], aiBands: [:])
        XCTAssertEqual(r.unjudged, 1)
        XCTAssertEqual(r.pairs, 2)
        XCTAssertEqual(r.pairsAgreed, 2)
        XCTAssertEqual(r.heard, ["2→3": 1])
        XCTAssertEqual(r.earWrong, 0)
    }
}
