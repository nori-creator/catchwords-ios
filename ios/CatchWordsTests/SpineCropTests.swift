import UIKit
import XCTest
@testable import CatchWords

/// 背表紙を撮る (owner 2026-12-06: 「背表紙は曲がったりすることがあるから読み込んでちゃんと修正してほしい」): which end of a
/// spine is its head, the bend found in the photo, and a bowed spine coming out straight. Run on its own by ios-check.yml.
final class SpineCropTests: XCTestCase {
    /// A photo 800 × 400 with a red spine lying across it, its head to the right, bowed down by `bow` in the middle
    /// (40 px thick, from x 100 to 700).
    private func bowedSpine(bow: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 100, y: 200))
            for x in stride(from: 100, through: 700, by: 4) {
                path.addLine(to: CGPoint(x: CGFloat(x), y: 200 + bow * sin(.pi * (CGFloat(x) - 100) / 600)))
            }
            path.lineWidth = 40
            path.lineCapStyle = .butt
            UIColor.red.setStroke()
            path.stroke()
        }
    }

    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 800, y: y / 400) }

    /// The share of red in the middle of the straightened spine (its ends left out: a bowed band's ends are cut slanting).
    private func redShare(_ image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0 }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var red = 0, all = 0
        for y in Int(Double(h) * 0.12)..<Int(Double(h) * 0.88) {
            for x in 0..<w {
                let i = (y * w + x) * 4
                all += 1
                if px[i] > 180, px[i + 1] < 90, px[i + 2] < 90 { red += 1 }
            }
        }
        return all == 0 ? 0 : Double(red) / Double(all)
    }

    func testALyingSpineHasItsHeadToTheRight() {
        // Corners as Vision gives them (top left, round), a spine across the photo.
        let s = SpineCrop.shape(corners: [p(100, 180), p(700, 180), p(700, 220), p(100, 220)], aspect: 2)!
        XCTAssertEqual(s.tl, p(700, 180))
        XCTAssertEqual(s.tr, p(700, 220))
        XCTAssertEqual(s.br, p(100, 220))
        XCTAssertEqual(s.bl, p(100, 180))
        XCTAssertEqual(s.turned.turned, s)
        XCTAssertEqual(s.turned.tl, s.br)
    }

    func testAStandingSpineHasItsHeadUp() {
        // Given from its foot, round the other way: still headed up, its left on the left.
        let s = SpineCrop.shape(corners: [CGPoint(x: 0.45, y: 0.9), CGPoint(x: 0.55, y: 0.9),
                                          CGPoint(x: 0.55, y: 0.1), CGPoint(x: 0.45, y: 0.1)], aspect: 0.75)!
        XCTAssertEqual(s.tl, CGPoint(x: 0.45, y: 0.1))
        XCTAssertEqual(s.tr, CGPoint(x: 0.55, y: 0.1))
        XCTAssertEqual(s.bl, CGPoint(x: 0.45, y: 0.9))
        XCTAssertEqual(s.br, CGPoint(x: 0.55, y: 0.9))
        XCTAssertTrue(s.isUsable(aspect: 0.75))
    }

    func testTheBendIsFoundOnTheSpinesOwnEdges() throws {
        let photo = bowedSpine(bow: 60)
        let gray = try XCTUnwrap(SpineCrop.Gray(photo))
        // The corners where the band ends; the middles on the straight line between them.
        let straight = SpineCrop.Shape.straight(tl: p(700, 180), tr: p(700, 220), br: p(100, 220), bl: p(100, 180))
        let snapped = SpineCrop.snapMiddles(straight, in: gray)
        // The band's edges at its middle are 240 and 280 (not its far edge: 280 for the left, 240 for the right).
        XCTAssertEqual(snapped.ml.y * 400, 240, accuracy: 6)
        XCTAssertEqual(snapped.mr.y * 400, 280, accuracy: 6)
        XCTAssertEqual(snapped.tl, straight.tl)
        // A straight spine stays straight.
        let flat = SpineCrop.snapMiddles(straight, in: try XCTUnwrap(SpineCrop.Gray(bowedSpine(bow: 0))))
        XCTAssertEqual(flat.ml.y * 400, 180, accuracy: 3)
        XCTAssertEqual(flat.mr.y * 400, 220, accuracy: 3)
    }

    func testABowedSpineComesOutStraight() throws {
        let photo = bowedSpine(bow: 60)
        var shape = SpineCrop.Shape.straight(tl: p(700, 180), tr: p(700, 220), br: p(100, 220), bl: p(100, 180))
        // Taken straight, the middle of the bowed band falls outside.
        let unbent = try XCTUnwrap(SpineCrop.straighten(photo, shape: shape))
        shape.ml = p(400, 240)
        shape.mr = p(400, 280)
        let bent = try XCTUnwrap(SpineCrop.straighten(photo, shape: shape))
        XCTAssertGreaterThan(redShare(bent), 0.85)
        XCTAssertLessThan(redShare(unbent), 0.7)
        // Standing up: long and thin, about the band's proportions.
        XCTAssertGreaterThan(bent.size.height, bent.size.width * 10)
        XCTAssertEqual(bent.size.width, 40, accuracy: 4)
    }

    func testTheSpinesProportionsAreInItsName() {
        let name = SpineCrop.fileName(bookId: "0123456789abcdef", aspect: 0.0625, at: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(name, "spine-01234567-1000-w63.jpg")
        XCTAssertEqual(SpineCrop.aspect(ofPath: "uid/" + name) ?? 0, 0.063, accuracy: 0.0001)
        XCTAssertNil(SpineCrop.aspect(ofPath: "uid/book-01234567-1000.jpg"))
    }
}
