import XCTest
@testable import CatchWords

/// 聞き分け 2.0 (`ToneFading`): only the 2nd and 3rd tones are widened, the steps move with the answers, and a widened
/// melody keeps its start and its shape.
final class ToneFadingTests: XCTestCase {
    func testOnlyTheSecondAndThirdTonesAreWidened() {
        for step in 0...ToneFading.strongest {
            XCTAssertEqual(ToneFading.factor(step: step, tone: 1), 1)
            XCTAssertEqual(ToneFading.factor(step: step, tone: 4), 1)
            XCTAssertEqual(ToneFading.factor(step: step, tone: 2), ToneFading.factors[step])
            XCTAssertEqual(ToneFading.factor(step: step, tone: 3), ToneFading.factors[step])
        }
        XCTAssertEqual(ToneFading.factor(step: 0, tone: 2), 1, "step 0 is the natural voice")
        XCTAssertEqual(ToneFading.factors, ToneFading.factors.sorted(), "stronger with each step")
        XCTAssertTrue(ToneFading.applies(to: 2, 4))
        XCTAssertTrue(ToneFading.applies(to: 1, 3))
        XCTAssertFalse(ToneFading.applies(to: 1, 4))
        XCTAssertEqual(ToneFading.State.start(2, 3).step, ToneFading.strongest)
        XCTAssertEqual(ToneFading.State.start(1, 4).step, 0)
    }

    func testTwoRightInARowMoveTowardsNaturalAndTwoWrongBack() {
        var s = ToneFading.State.start(2, 3)
        let top = ToneFading.strongest
        s.answered(right: true)
        XCTAssertEqual(s.step, top, "one right is not enough")
        s.answered(right: true)
        XCTAssertEqual(s.step, top - 1)
        s.answered(right: true)
        s.answered(right: false)
        s.answered(right: true)
        XCTAssertEqual(s.step, top - 1, "a wrong answer breaks the run")
        s.answered(right: false)
        s.answered(right: false)
        XCTAssertEqual(s.step, top, "two wrong in a row: one step stronger")
        s.answered(right: false)
        s.answered(right: false)
        XCTAssertEqual(s.step, top, "never past the strongest")
        for _ in 0..<(2 * top + 4) { s.answered(right: true) }
        XCTAssertEqual(s.step, 0)
        XCTAssertTrue(s.isNatural)
        s.answered(right: false)
        s.answered(right: false)
        XCTAssertEqual(s.step, 1, "at the natural voice two wrong bring the widening back")
    }

    func testAWidenedMelodyKeepsItsStartAndShape() {
        let rise = [2.9, 2.8, 2.7, 3.0, 3.4, 3.8, 4.2, 4.6, 4.7, 4.8]
        let wide = ToneFading.widen(rise, by: 1.5)
        XCTAssertEqual(wide.count, rise.count)
        XCTAssertEqual(ToneFading.widen(rise, by: 1), rise)
        let anchor = (rise[0] + rise[1]) / 2       // the first 15 % of ten points, rounded: two
        for (w, r) in zip(wide, rise) {
            XCTAssertEqual(w - anchor, 1.5 * (r - anchor), accuracy: 1e-9)
        }
        XCTAssertGreaterThan(wide.last!, rise.last!, "the 2nd rises further")
        let fall = [2.3, 2.1, 1.8, 1.6, 1.4, 1.3, 1.2, 1.2]
        XCTAssertLessThan(ToneFading.widen(fall, by: 1.5).last!, fall.last!, "the 3rd falls lower")
        XCTAssertEqual(ToneFading.widen([], by: 1.5), [])
    }

    func testRecordsAreKeptPerPairInEitherOrder() {
        XCTAssertEqual(ToneFading.key(3, 2), "2-3")
        XCTAssertEqual(ToneFading.key(2, 3), "2-3")
    }
}
