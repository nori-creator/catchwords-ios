import CoreGraphics
import XCTest
@testable import CatchWords

/// 指でなぞって言う: a stroke's shape is read as the tone it draws, a stroke is split per syllable on the pad's guide
/// lines, and only words the learner can trace are picked.
final class ToneTraceTests: XCTestCase {
    func testTheModelShapesReadAsTheirTones() {
        for (tone, levels) in ToneVariants.templates {
            XCTAssertEqual(ToneTrace.shape(levels), tone, "template \(tone)")
        }
    }

    func testShapes() {
        XCTAssertEqual(ToneTrace.shape([4.6, 4.5, 4.6, 4.4, 4.5]), 1, "high and level")
        XCTAssertNil(ToneTrace.shape([3.0, 3.1, 3.0, 3.0]), "level in the middle is no tone")
        XCTAssertEqual(ToneTrace.shape([2.0, 2.1, 1.9, 2.0]), 3, "low and level")
        XCTAssertEqual(ToneTrace.shape([2.6, 3.0, 3.6, 4.2, 4.6]), 2, "rising")
        XCTAssertEqual(ToneTrace.shape([4.8, 4.0, 3.0, 2.0, 1.4]), 4, "falling from the top")
        XCTAssertEqual(ToneTrace.shape([2.8, 2.2, 1.6, 1.3, 1.2]), 3, "falling low (Taiwan's 3rd)")
        XCTAssertEqual(ToneTrace.shape([2.8, 1.8, 1.2, 1.8, 2.8]), 3, "dipping (the textbook 3rd)")
        XCTAssertNil(ToneTrace.shape([3.0, 3.2, 3.4, 3.5]), "a rise too small, in the middle")
        XCTAssertNil(ToneTrace.shape([4.0, 4.1]), "too few points")
    }

    func testFits() {
        XCTAssertTrue(ToneTrace.fits([2.6, 3.0, 3.6, 4.2, 4.6], tone: 2))
        XCTAssertFalse(ToneTrace.fits([2.6, 3.0, 3.6, 4.2, 4.6], tone: 4))
        XCTAssertFalse(ToneTrace.fits(nil, tone: 1), "an untouched column is not drawn")
    }

    /// A stroke across two columns: a rise in the first, a fall in the second, read on the pad's guide lines (an inset
    /// at the top and the bottom), so a stroke on the top guide is level 5.
    func testColumnsSplitAStrokeOnTheGuideLines() throws {
        let size = CGSize(width: 200, height: 190), inset: CGFloat = 18
        func y(_ level: Double) -> CGFloat { inset + (size.height - 2 * inset) * CGFloat((5 - level) / 4) }
        let rise = (0...10).map { i in CGPoint(x: 10 + 80 * CGFloat(i) / 10, y: y(2.5 + 2.5 * Double(i) / 10)) }
        let fall = (0...10).map { i in CGPoint(x: 110 + 80 * CGFloat(i) / 10, y: y(5 - 4 * Double(i) / 10)) }
        let columns = ToneTrace.columns(rise + fall, size: size, count: 2, inset: inset)
        XCTAssertEqual(columns.count, 2)
        let first = try XCTUnwrap(columns[0]), second = try XCTUnwrap(columns[1])
        XCTAssertEqual(first.count, ToneTrace.points)
        XCTAssertEqual(first.first ?? 0, 2.5, accuracy: 0.01)
        XCTAssertEqual(first.last ?? 0, 5, accuracy: 0.01)
        XCTAssertEqual(second.first ?? 0, 5, accuracy: 0.01)
        XCTAssertEqual(second.last ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(ToneTrace.shape(first), 2)
        XCTAssertEqual(ToneTrace.shape(second), 4)
    }

    func testAColumnBarelyTouchedIsNotDrawn() {
        let size = CGSize(width: 200, height: 190)
        // the whole stroke in the first column, and a few points just over the line into the second
        let stroke = (0...10).map { i in CGPoint(x: 10 + 80 * CGFloat(i) / 10, y: 40) }
            + [CGPoint(x: 101, y: 40), CGPoint(x: 104, y: 40), CGPoint(x: 108, y: 40)]
        let columns = ToneTrace.columns(stroke, size: size, count: 2)
        XCTAssertNotNil(columns[0])
        XCTAssertNil(columns[1], "under a third of the column's width")
    }

    func testPickKeepsTraceableWordsOnce() throws {
        let words = try [("學校", "xué xiào"), ("學校", "xué xiào"), ("書", "shū"), ("桌子", "zhuō zi"),
                         ("圖書館", "tú shū guǎn"), ("電腦", "diàn nǎo"), ("電視節目", "diàn shì jié mù")]  // l10n-ignore
            .map { try XCTUnwrap(WordTones.make(headword: $0.0, zhuyin: nil, pinyin: $0.1), $0.0) }
        let picked = ToneTrace.pick(words).map(\.headword)
        XCTAssertEqual(picked, ["學校", "圖書館", "電腦"],  // l10n-ignore
                       "two or three syllables, no neutral tone, each once")
        XCTAssertEqual(ToneTrace.pick(words, count: 1).count, 1)
    }

    func testTheStrokeFollowsTheToneAsSaid() throws {
        let word = try XCTUnwrap(WordTones.make(headword: "水餃", zhuyin: nil, pinyin: "shuǐ jiǎo"))  // l10n-ignore
        XCTAssertEqual(ToneTrace.said(word), [2, 3], "3 + 3: the first is said as a 2nd")
    }

    func testOutcome() {
        XCTAssertTrue(ToneTrace.Outcome(drawn: [true, true], said: [true, true]).allSaid)
        XCTAssertFalse(ToneTrace.Outcome(drawn: [true, false], said: nil).allDrawn)
        XCTAssertFalse(ToneTrace.Outcome(drawn: [true, true], said: nil).allSaid, "no voice: not said")
    }
}
