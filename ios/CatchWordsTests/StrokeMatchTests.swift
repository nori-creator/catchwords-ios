import SwiftUI
import XCTest
@testable import CatchWords

/// The writing questions (④, owner 2026-11-29): a stroke is right when it follows the stroke asked, written the same
/// way; a later stroke is 「書き順が違う」; the levels move up after three stars and down after one; and the bundled data
/// writes the characters in Taiwan's order (必's 撇 last, 每's long bar last, 忄's 豎 second, 馬's 豎 first). Run on its own by ios-check.yml.
final class StrokeMatchTests: XCTestCase {
    private let bar: [CGPoint] = [CGPoint(x: 150, y: 500), CGPoint(x: 500, y: 505), CGPoint(x: 870, y: 500)]
    private let down: [CGPoint] = [CGPoint(x: 512, y: 120), CGPoint(x: 512, y: 500), CGPoint(x: 512, y: 900)]

    func testTheSameStrokeFits() {
        XCTAssertTrue(StrokeMatch.fits(bar, bar))
        let wobbly = bar.map { CGPoint(x: $0.x + 20, y: $0.y - 30) }
        XCTAssertTrue(StrokeMatch.fits(wobbly, bar))
    }

    func testBackwardsOrElsewhereDoesNotFit() {
        XCTAssertFalse(StrokeMatch.fits(Array(bar.reversed()), bar))
        XCTAssertFalse(StrokeMatch.fits(down, bar))
        let far = bar.map { CGPoint(x: $0.x, y: $0.y + 380) }
        XCTAssertFalse(StrokeMatch.fits(far, bar))
    }

    func testRoughlyRightIsRight() {
        // Owner 2026-12-06: 「大体合ってるのに場所が違ったり長さが足りないことに×されることが多い」.
        let short = [CGPoint(x: 190, y: 520), CGPoint(x: 420, y: 528), CGPoint(x: 560, y: 522)]  // half as long
        XCTAssertTrue(StrokeMatch.fits(short, bar))
        let aside = bar.map { CGPoint(x: $0.x + 170, y: $0.y + 150) }  // a good way off, the same stroke
        XCTAssertTrue(StrokeMatch.fits(aside, bar))
        // The learner's whole character to the right: found where the learner writes.
        let right = down.map { CGPoint(x: $0.x + 300, y: $0.y) }
        XCTAssertEqual(StrokeMatch.judge(right, expected: 1, medians: [bar, down], shift: CGPoint(x: 280, y: 0)), .right)
        // Still not: another stroke's place (三's next bar is 300 away), the other way, a different shape.
        XCTAssertFalse(StrokeMatch.fits(bar.map { CGPoint(x: $0.x, y: $0.y + 300) }, bar))
        let hook = [CGPoint(x: 150, y: 500), CGPoint(x: 500, y: 500), CGPoint(x: 500, y: 900)]
        XCTAssertFalse(StrokeMatch.fits(hook, bar))
    }

    func testALaterStrokeIsTheWrongOrder() {
        XCTAssertEqual(StrokeMatch.judge(down, expected: 0, medians: [bar, down]), .wrongOrder)
        XCTAssertEqual(StrokeMatch.judge(bar, expected: 0, medians: [bar, down]), .right)
        let scribble = [CGPoint(x: 900, y: 900), CGPoint(x: 880, y: 860)]
        XCTAssertEqual(StrokeMatch.judge(scribble, expected: 0, medians: [bar, down]), .wrong)
    }

    func testStars() {
        XCTAssertEqual(StrokeMatch.stars(mistakes: 0), 3)
        XCTAssertEqual(StrokeMatch.stars(mistakes: 2), 2)
        XCTAssertEqual(StrokeMatch.stars(mistakes: 3), 1)
    }

    func testLevelsMoveWithStars() {
        XCTAssertEqual(WritingLevel.trace.after(stars: 3), .startDots)
        XCTAssertEqual(WritingLevel.blank.after(stars: 3), .dictation)
        XCTAssertEqual(WritingLevel.dictation.after(stars: 3), .dictation)
        XCTAssertEqual(WritingLevel.blank.after(stars: 2), .blank)
        XCTAssertEqual(WritingLevel.startDots.after(stars: 1), .trace)
        XCTAssertEqual(WritingLevel.trace.after(stars: 1), .trace)
    }

    func testAtMostTwoWrittenInARound() {
        let words = (0..<10).map {
            BookQuizWord(stickerId: "w\($0)", headword: "垃圾", zhuyin: "ㄌㄜˋ ㄙㄜˋ", meaning: "ごみ", sentence: nil, intervalDays: 10,
                         reviewed: true, memory: 90, dueAt: nil, order: $0)
        }
        let items = BookQuizPlan.items(words, canSpeak: true, canWrite: true, seed: 0)
        XCTAssertEqual(items.filter { $0.kind == .write }.count, 2)
        XCTAssertTrue(BookQuizPlan.items(words, canSpeak: true, canWrite: false, seed: 0).allSatisfy { $0.kind != .write })
    }

    func testSVGPathParses() {
        let p = SVGPath.parse("M 316 448 Q 412 478 413 479 L 264 484 C 204 466 139 455 102 446 Z")
        XCTAssertFalse(p.isEmpty)
        // Turned upright: the data's y = 448 is 452 from the top.
        XCTAssertEqual(p.boundingRect.minY, 900 - 484, accuracy: 30)
    }

    /// The bundled data is in Taiwan's order (the MOE's): 必 ends with its 撇 (down to the left), 每 with its long bar.
    func testBundledDataFollowsTaiwansOrder() throws {
        let bi = try XCTUnwrap(StrokeData.strokesNow(for: "必"))
        XCTAssertEqual(bi.count, 5)
        let last = try XCTUnwrap(bi.medians.last)
        XCTAssertLessThan(last.last!.x, last.first!.x, "必: the 撇 goes to the left")
        XCTAssertGreaterThan(last.last!.y, last.first!.y, "必: the 撇 goes down")
        let mei = try XCTUnwrap(StrokeData.strokesNow(for: "每"))
        let bar = try XCTUnwrap(mei.medians.last)
        XCTAssertGreaterThan(abs(bar.last!.x - bar.first!.x), 500, "每: the long bar is last")
        XCTAssertNotNil(StrokeData.strokesNow(for: "一"))
        // 忄 is left dot, the long 豎, then the right dot (the MOE's pictures; the stroke kinds alone had it wrong).
        let xing = try XCTUnwrap(StrokeData.strokesNow(for: "性"))
        let shu = xing.medians[1]
        XCTAssertGreaterThan(abs(shu.last!.y - shu.first!.y), 600, "性: the second stroke is the long 豎")
        // 馬 starts with its left 豎.
        let ma = try XCTUnwrap(StrokeData.strokesNow(for: "馬"))
        let first = ma.medians[0]
        XCTAssertGreaterThan(abs(first.last!.y - first.first!.y), abs(first.last!.x - first.first!.x), "馬: 豎 first")
        XCTAssertNil(StrokeData.strokesNow(for: "及"), "及 differs in shape between the standards: written without guidance")
    }
}
