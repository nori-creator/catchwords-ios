import XCTest
@testable import CatchWords

/// The text camera's reading order (owner 2026-11-28: 上から下・左から右、縦書きは右の列から). Boxes are Vision's: the
/// photo's unit square with y growing upward. Run on its own by ios-check.yml.
final class PageReaderOrderTests: XCTestCase {
    func testRowsFromTheTopEachFromTheLeft() {
        let boxes = [
            CGRect(x: 0.55, y: 0.80, width: 0.35, height: 0.05),  // top row, right
            CGRect(x: 0.10, y: 0.50, width: 0.80, height: 0.05),  // second row
            CGRect(x: 0.10, y: 0.80, width: 0.40, height: 0.05),  // top row, left
        ]
        XCTAssertFalse(PageReader.isVertical(boxes, aspect: 0.75))
        XCTAssertEqual(PageReader.readingOrder(boxes, aspect: 0.75), [2, 0, 1])
    }

    func testVerticalColumnsFromTheRightEachFromTheTop() {
        let boxes = [
            CGRect(x: 0.20, y: 0.10, width: 0.06, height: 0.80),  // left column
            CGRect(x: 0.80, y: 0.50, width: 0.06, height: 0.40),  // right column, upper part
            CGRect(x: 0.50, y: 0.10, width: 0.06, height: 0.80),  // middle column
            CGRect(x: 0.80, y: 0.05, width: 0.06, height: 0.40),  // right column, lower part
        ]
        XCTAssertTrue(PageReader.isVertical(boxes, aspect: 0.75))
        XCTAssertEqual(PageReader.readingOrder(boxes, aspect: 0.75), [1, 3, 2, 0])
    }

    func testASpreadIsReadPageByPage() {
        // Two pages side by side (owner 2026-12-06): rows of the same height on both pages. The left page first.
        var boxes: [CGRect] = []
        for row in 0..<5 {
            let y = 0.8 - CGFloat(row) * 0.15
            boxes.append(CGRect(x: 0.05, y: y, width: 0.40, height: 0.04))  // left page
            boxes.append(CGRect(x: 0.55, y: y - 0.01, width: 0.40, height: 0.04))  // right page
        }
        let order = PageReader.readingOrder(boxes, aspect: 1.4)
        XCTAssertEqual(order, [0, 2, 4, 6, 8, 1, 3, 5, 7, 9])
    }

    func testAVocabularyListIsNotASpread() {
        // One page: each entry's headword, pinyin and English in columns, its example line across them all.
        var boxes: [CGRect] = []
        var han: [Bool] = []
        for row in 0..<5 {
            let y = 0.8 - CGFloat(row) * 0.15
            boxes += [CGRect(x: 0.05, y: y, width: 0.15, height: 0.04), CGRect(x: 0.25, y: y, width: 0.15, height: 0.04),
                      CGRect(x: 0.6, y: y, width: 0.35, height: 0.04), CGRect(x: 0.05, y: y - 0.06, width: 0.9, height: 0.04)]
            han += [true, false, false, true]
        }
        XCTAssertNil(PageReader.spreadGutter(boxes, han: han))
    }

    func testOneTallBoxDoesNotMakeAPageVertical() {
        let boxes = [
            CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05),
            CGRect(x: 0.1, y: 0.7, width: 0.8, height: 0.05),
            CGRect(x: 0.9, y: 0.1, width: 0.04, height: 0.5),
        ]
        XCTAssertFalse(PageReader.isVertical(boxes, aspect: 0.75))
    }
}
