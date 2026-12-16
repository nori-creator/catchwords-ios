import XCTest
@testable import CatchWords

/// The wordbook cover's corners (owner 2026-11-30: 表紙を切り抜く). Vision sometimes answers with the photo itself; that is
/// no cover found, and the learner should not have to pull all four corners in. Run on its own by ios-check.yml.
final class CoverCropTests: XCTestCase {
    func testThePhotoItselfIsNotACover() {
        let whole = CoverCrop.Quad.rect(CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(whole.isWholePhoto)
        let nearly = CoverCrop.Quad(tl: CGPoint(x: 0.01, y: 0.0), tr: CGPoint(x: 1, y: 0.02),
                                    br: CGPoint(x: 0.99, y: 1), bl: CGPoint(x: 0, y: 0.98))
        XCTAssertTrue(nearly.isWholePhoto)
    }

    func testACoverOnADeskIsACover() {
        // A notebook turned a little, filling most of the photo but not its corners.
        let book = CoverCrop.Quad(tl: CGPoint(x: 0.2, y: 0.28), tr: CGPoint(x: 0.75, y: 0.22),
                                  br: CGPoint(x: 0.82, y: 0.78), bl: CGPoint(x: 0.27, y: 0.84))
        XCTAssertFalse(book.isWholePhoto)
        XCTAssertTrue(book.isConvex)
        XCTAssertGreaterThan(book.area, 0.12)
        // A cover photographed edge to edge on three sides still counts (one corner is inside).
        let close = CoverCrop.Quad(tl: CGPoint(x: 0, y: 0), tr: CGPoint(x: 1, y: 0),
                                   br: CGPoint(x: 1, y: 1), bl: CGPoint(x: 0.1, y: 0.9))
        XCTAssertFalse(close.isWholePhoto)
    }

    func testTheMarginForANotFoundCoverIsInsideThePhoto() {
        XCTAssertFalse(CoverCrop.Quad.inset.isWholePhoto)
        XCTAssertTrue(CoverCrop.Quad.inset.isConvex)
    }
}
