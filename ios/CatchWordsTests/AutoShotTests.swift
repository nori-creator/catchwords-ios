import XCTest
@testable import CatchWords

/// 連続スキャン (owner 2026-12-06, 案 X): when a page held under the camera is taken by itself, and that the same page is
/// never taken twice (`AutoShot`), and when two pages' characters are the same page (`PageSimilarity`). Run on its own by
/// ios-check.yml.
final class AutoShotTests: XCTestCase {
    private let page = CoverCrop.Quad.rect(CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7))
    private let lookA = AutoShotTests.look(0)
    private let lookB = AutoShotTests.look(7)

    /// A signature: one cell lit (two different cells are wholly unlike).
    private static func look(_ cell: Int) -> [Float] {
        var v = [Float](repeating: 0, count: 144)
        v[cell] = 1
        return v
    }

    /// Frames every 0.1 s from `start` for `seconds`; the decisions, and the time after the last frame.
    private func hold(_ shot: inout AutoShot, from start: Double, for seconds: Double, quad: CoverCrop.Quad?,
                      sharpness: Double = 10, look: [Float]? = nil) -> (outs: [AutoShot.Out], end: Double) {
        var outs: [AutoShot.Out] = []
        let n = Int((seconds / 0.1).rounded())
        for i in 0..<n {
            let t = start + Double(i) * 0.1
            outs.append(shot.feed(.init(time: t, quad: quad, sharpness: quad == nil ? 0 : sharpness,
                                        signature: quad == nil ? [] : (look ?? lookA))))
        }
        return (outs, start + Double(n) * 0.1)
    }

    private func shots(_ outs: [AutoShot.Out]) -> Int { outs.filter { $0 == .shoot }.count }

    func test_aPageHeldStillIsTakenOnce() {
        var shot = AutoShot()
        let r = hold(&shot, from: 0, for: 3, quad: page)
        XCTAssertEqual(shots(r.outs), 1)
        // Taken at 0.6 s (the seventh frame), not before.
        let first = r.outs.firstIndex(of: .shoot) ?? -1
        XCTAssertTrue((6...7).contains(first), "taken at frame \(first)")
        // Before: the ring fills; after: 「撮りました」 while the page stays.
        XCTAssertEqual(r.outs.first, .holding(0))
        XCTAssertEqual(r.outs.last, .taken)
    }

    func test_aMovingPageIsNotTaken() {
        var shot = AutoShot()
        var outs: [AutoShot.Out] = []
        for i in 0..<30 {
            let dx = Double(i) * 0.02
            let q = CoverCrop.Quad.rect(CGRect(x: 0.1 + dx * 0.5, y: 0.15, width: 0.6, height: 0.7))
            outs.append(shot.feed(.init(time: Double(i) * 0.1, quad: q, sharpness: 10, signature: lookA)))
        }
        XCTAssertEqual(shots(outs), 0)
    }

    func test_theNextPageIsTakenOnceThePageHasGone() {
        var shot = AutoShot()
        var r = hold(&shot, from: 0, for: 1.5, quad: page)
        XCTAssertEqual(shots(r.outs), 1)
        // Out of view for a moment (the page turned or the next one fetched)…
        r = hold(&shot, from: r.end, for: 0.5, quad: nil)
        XCTAssertTrue(r.outs.allSatisfy { $0 == .none })
        // …then a page held in the same place: taken again.
        r = hold(&shot, from: r.end, for: 1.2, quad: page, look: lookB)
        XCTAssertEqual(shots(r.outs), 1)
    }

    func test_aPageTurnedInPlaceIsTakenAgain() {
        var shot = AutoShot()
        var r = hold(&shot, from: 0, for: 1.5, quad: page)
        XCTAssertEqual(shots(r.outs), 1)
        // The camera never loses the page, but it now looks different (the next page of the book).
        r = hold(&shot, from: r.end, for: 1.5, quad: page, look: lookB)
        XCTAssertEqual(shots(r.outs), 1)
    }

    func test_aPageLaidBesideTheFirstIsTakenAgain() {
        var shot = AutoShot()
        var r = hold(&shot, from: 0, for: 1.5, quad: page)
        XCTAssertEqual(shots(r.outs), 1)
        // Moved somewhere else (little overlap with where it was taken), with the same look.
        let beside = CoverCrop.Quad.rect(CGRect(x: 0.05, y: 0.05, width: 0.35, height: 0.45))
        r = hold(&shot, from: r.end, for: 1.5, quad: beside)
        XCTAssertEqual(shots(r.outs), 1)
    }

    func test_aBlurredFrameWaits() {
        var shot = AutoShot()
        // Crisp while it comes, blurred while it is held (the camera still focusing): not taken…
        var r = hold(&shot, from: 0, for: 0.3, quad: page, sharpness: 20)
        r = hold(&shot, from: r.end, for: 1.0, quad: page, sharpness: 6)
        XCTAssertEqual(shots(r.outs), 0)
        // …until it is crisp again.
        r = hold(&shot, from: r.end, for: 1.0, quad: page, sharpness: 20)
        XCTAssertEqual(shots(r.outs), 1)
    }

    func test_aSmallPageOrTheWholeFrameIsNoPage() {
        var shot = AutoShot()
        let far = CoverCrop.Quad.rect(CGRect(x: 0.4, y: 0.4, width: 0.25, height: 0.3))
        XCTAssertTrue(hold(&shot, from: 0, for: 1.5, quad: far).outs.allSatisfy { $0 == .none })
        let whole = CoverCrop.Quad.rect(CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(hold(&shot, from: 2, for: 1.5, quad: whole).outs.allSatisfy { $0 == .none })
    }

    func test_pausedTakesNothing() {
        var shot = AutoShot()
        shot.paused = true
        XCTAssertEqual(shots(hold(&shot, from: 0, for: 2, quad: page).outs), 0)
        shot.paused = false
        XCTAssertEqual(shots(hold(&shot, from: 2, for: 1, quad: page).outs), 1)
    }

    func test_aPageTakenByTheShutterIsNotTakenAgain() {
        var shot = AutoShot()
        shot.tookByHand(.init(time: 0, quad: page, sharpness: 10, signature: lookA))
        XCTAssertEqual(shots(hold(&shot, from: 0.1, for: 3, quad: page).outs), 0)
    }

    func test_twoShotsAreASecondApart() {
        var shot = AutoShot()
        var r = hold(&shot, from: 0, for: 0.7, quad: page)
        XCTAssertEqual(shots(r.outs), 1)
        // Turned at once and held still for 0.6 s: still within the second after the first shot (taken at 0.6 s).
        r = hold(&shot, from: r.end, for: 0.8, quad: page, look: lookB)
        XCTAssertEqual(shots(r.outs), 0)
        // Once the second has passed, it is taken.
        r = hold(&shot, from: r.end, for: 0.5, quad: page, look: lookB)
        XCTAssertEqual(shots(r.outs), 1)
    }

    // MARK: PageSimilarity

    private let pageOne = "減少垃圾，從生活開始台灣的垃圾車每天晚上都會播放音樂，大家聽到音樂就把垃圾拿出來。"
    private let pageTwo = "搭捷運去上課我常常搭捷運去學校，從家裡到車站走路只要五分鐘。在台北車站下車以後"

    func test_theSamePageReadAgainIsTheSamePage() {
        XCTAssertTrue(PageSimilarity.same(pageOne, pageOne))
        // Read a second time with a few characters read wrong (垃 as 拉, 播 as 番).
        let again = "減少拉圾，從生活開始台灣的垃圾車每天晚上都會番放音樂，大家聽到音樂就把垃圾拿出來。"
        XCTAssertTrue(PageSimilarity.same(pageOne, again))
    }

    func test_anotherPageIsAnotherPage() {
        XCTAssertFalse(PageSimilarity.same(pageOne, pageTwo))
    }

    func test_tooFewCharactersAreNeverTheSame() {
        XCTAssertFalse(PageSimilarity.same("第五課", "第五課"))
    }
}
