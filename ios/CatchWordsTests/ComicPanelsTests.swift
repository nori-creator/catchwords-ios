import XCTest
@testable import CatchWords

/// 4コマ (2026-12-07): the four panels of a 2×2 comic are found by its white gutters and the panels' dark outlines, also
/// when the AI did not line the columns up; anything else is cut in plain quarters.
final class ComicPanelsTests: XCTestCase {
    /// A grey picture `side` px square, white paper with four panels: `split` is where each row's columns part.
    private func comic(side: Int = 200, margin: Int = 4, gap: Int = 10, rowSplit: Int? = nil, bottomSplit: Int? = nil) -> [UInt8] {
        var luma = [UInt8](repeating: 255, count: side * side)
        let mid = rowSplit ?? side / 2
        let rows = [(margin, mid - gap / 2), (mid + gap / 2, side - margin)]
        for (r, row) in rows.enumerated() {
            let split = r == 1 ? (bottomSplit ?? side / 2) : side / 2
            for cols in [(margin, split - gap / 2), (split + gap / 2, side - margin)] {
                for y in row.0..<row.1 {
                    for x in cols.0..<cols.1 {
                        let edge = y < row.0 + 2 || y >= row.1 - 2 || x < cols.0 + 2 || x >= cols.1 - 2
                        luma[y * side + x] = edge ? 30 : 150
                    }
                }
            }
        }
        return luma
    }

    private func assertNear(_ r: CGRect, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let tol: CGFloat = 0.02
        XCTAssertEqual(r.minX, x, accuracy: tol, "x", file: file, line: line)
        XCTAssertEqual(r.minY, y, accuracy: tol, "y", file: file, line: line)
        XCTAssertEqual(r.width, w, accuracy: tol, "width", file: file, line: line)
        XCTAssertEqual(r.height, h, accuracy: tol, "height", file: file, line: line)
    }

    func test_findsTheFourPanelsInReadingOrder() {
        let r = ComicPanels.rects(width: 200, height: 200, luma: comic())
        XCTAssertEqual(r.count, 4)
        // Each panel is 4…95 and 105…196 (91 px of 200), less the outline.
        assertNear(r[0], x: 0.027, y: 0.027, w: 0.441, h: 0.441)
        assertNear(r[1], x: 0.532, y: 0.027, w: 0.441, h: 0.441)
        assertNear(r[2], x: 0.027, y: 0.532, w: 0.441, h: 0.441)
        assertNear(r[3], x: 0.532, y: 0.532, w: 0.441, h: 0.441)
    }

    func test_followsARowWhoseColumnsAreNotLinedUp() {
        // The bottom row parts at 112 instead of 100, and the rows at 92 (the sample 不但…而且 had a shorter bottom row).
        let r = ComicPanels.rects(width: 200, height: 200, luma: comic(rowSplit: 92, bottomSplit: 112))
        XCTAssertEqual(r.count, 4)
        XCTAssertEqual(r[0].maxX, 0.468, accuracy: 0.02)
        XCTAssertEqual(r[2].maxX, 0.528, accuracy: 0.02)
        XCTAssertEqual(r[3].minX, 0.592, accuracy: 0.02)
        XCTAssertEqual(r[0].maxY, 0.428, accuracy: 0.02)
    }

    func test_withoutGuttersItIsCutAtTheMiddle() {
        // A picture without gutters (a grey field): its four halves of halves.
        let flat = [UInt8](repeating: 120, count: 200 * 200)
        let r = ComicPanels.rects(width: 200, height: 200, luma: flat)
        XCTAssertEqual(r.count, 4)
        assertNear(r[0], x: 0.007, y: 0.007, w: 0.486, h: 0.486)
        assertNear(r[3], x: 0.507, y: 0.507, w: 0.486, h: 0.486)
        // Too small to read: plain quarters.
        XCTAssertEqual(ComicPanels.rects(width: 4, height: 4, luma: [UInt8](repeating: 0, count: 16)), ComicPanels.quarters)
    }

    func test_cutsARealImageIntoFourPieces() throws {
        let side = 200
        let luma = comic(side: side)
        let image = luma.withUnsafeBufferPointer { buf -> CGImage? in
            guard let provider = CGDataProvider(data: Data(buffer: buf) as CFData) else { return nil }
            return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        let pieces = ComicPanels.cut(try XCTUnwrap(image))
        XCTAssertEqual(pieces.count, 4)
        for p in pieces {
            XCTAssertEqual(Double(p.width), 200 * 0.441, accuracy: 6)
            XCTAssertEqual(Double(p.height), 200 * 0.441, accuracy: 6)
        }
    }

    func test_theWordsPanel() {
        let captions = ["外面下大雨", "他穿上雨衣", "即使下雨，他也要跑步", "跑完了，很開心"]
        XCTAssertEqual(ComicStory.keyPanel(captions: captions, headword: "即使"), 2)
        XCTAssertEqual(ComicStory.keyPanel(captions: captions, headword: "終於"), 3)
        XCTAssertEqual(ComicStory.keyPanel(captions: ["a", "b", "不但便宜", "而且好吃"], headword: "不但…而且"), 3)
        XCTAssertEqual(ComicStory.headwordParts("不但...而且"), ["不但", "而且"])
        XCTAssertEqual(ComicStory.headwordParts("因此"), ["因此"])
    }
}
