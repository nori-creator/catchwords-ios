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

    func testOneTallBoxDoesNotMakeAPageVertical() {
        let boxes = [
            CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05),
            CGRect(x: 0.1, y: 0.7, width: 0.8, height: 0.05),
            CGRect(x: 0.9, y: 0.1, width: 0.04, height: 0.5),
        ]
        XCTAssertFalse(PageReader.isVertical(boxes, aspect: 0.75))
    }
}
