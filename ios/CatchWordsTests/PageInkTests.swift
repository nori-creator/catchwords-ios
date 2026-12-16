import UIKit
import XCTest
@testable import CatchWords

/// 単語帳の下線 (owner 2026-12-05: 「青い線が太くて、正確じゃないから…正確にもっときっちりとした下線」): Vision's box for a
/// printed character reaches well below it, so the boxes are fitted to the ink (`PageInk`, `PageText.fitted`). A page is
/// drawn here and the ink's real top and bottom read from the drawing. Run on its own by ios-check.yml.
final class PageInkTests: XCTestCase {
    private let size = CGSize(width: 800, height: 420)
    private let font = UIFont(name: "PingFangTC-Regular", size: 60) ?? .systemFont(ofSize: 60)

    /// Two lines close together (the next line's top reaches into a padded box of the first), drawn on grey paper.
    private func drawn(_ lines: [(String, CGFloat)]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(red: 0.9, green: 0.89, blue: 0.86, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for (text, y) in lines {
                (text as NSString).draw(at: CGPoint(x: 100, y: y), withAttributes: [.font: font, .foregroundColor: UIColor(white: 0.1, alpha: 1)])
            }
        }
    }

    private func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }

    /// The rows the characters' ink really covers: `text` drawn alone at `y`, its dark rows over `x0..<x1`.
    private func truth(_ text: String, at y: CGFloat, x0: Int, x1: Int) -> (top: Int, bottom: Int)? {
        let ink = PageInk.makeNow(drawn([(text, y)]))
        var top: Int?, bottom: Int?
        for row in 0..<ink.height {
            var dark = false
            for x in x0..<min(x1, ink.width) where ink.pixels[row * ink.width + x] < 120 { dark = true; break }
            if dark { if top == nil { top = row }; bottom = row }
        }
        guard let top, let bottom else { return nil }
        return (top, bottom + 1)
    }

    func testABoxReachingBelowItsCharactersIsFittedToThem() {
        let image = drawn([("過時不利", 40), ("對許多人", 118)])
        let ink = PageInk.makeNow(image)
        XCTAssertEqual(ink.width, Int(size.width))
        let w = width("過時")
        // The characters' real rows (drawn alone; on the page the next line comes close under them).
        guard let real = truth("過時不利", at: 40, x0: 100, x1: 100 + Int(w)) else { return XCTFail("no ink drawn") }
        let h = CGFloat(real.bottom - real.top)
        // As Vision gives it: from a little above the characters to well below them, into the next line.
        let box = CGRect(x: 100 / size.width, y: (CGFloat(real.top) - 3) / size.height,
                         width: w / size.width, height: (h * 1.75) / size.height)
        XCTAssertGreaterThan(box.maxY * size.height, CGFloat(real.bottom) + h * 0.6)
        let fit = ink.tighten(box, count: 2)
        XCTAssertEqual(fit.minX, box.minX)
        XCTAssertEqual(fit.width, box.width)
        XCTAssertEqual(fit.minY * size.height, CGFloat(real.top), accuracy: 3.5)
        XCTAssertEqual(fit.maxY * size.height, CGFloat(real.bottom), accuracy: 3.5)
    }

    func testOneCharacter() {
        let image = drawn([("刺", 60)])
        let ink = PageInk.makeNow(image)
        let w = width("刺")
        guard let real = truth("刺", at: 60, x0: 100, x1: 100 + Int(w)) else { return XCTFail("no ink drawn") }
        let h = CGFloat(real.bottom - real.top)
        let box = CGRect(x: 100 / size.width, y: CGFloat(real.top) / size.height, width: w / size.width, height: h * 1.6 / size.height)
        let fit = ink.tighten(box, count: 1)
        XCTAssertEqual(fit.maxY * size.height, CGFloat(real.bottom), accuracy: 3.5)
    }

    func testPaperWithoutCharactersKeepsItsBox() {
        let ink = PageInk.makeNow(drawn([]))
        let box = CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.15)
        XCTAssertEqual(ink.tighten(box, count: 2), box)
        XCTAssertEqual(PageInk.empty.tighten(box, count: 2), box)
    }

    func testAPageIsFittedRunByRun() {
        let image = drawn([("過時不利", 40), ("對許多人", 118)])
        let ink = PageInk.makeNow(image)
        let text = "過時不利"
        var boxes: [CGRect] = []
        var x: CGFloat = 100
        for ch in text {
            let w = width(String(ch))
            boxes.append(CGRect(x: x / size.width, y: 42 / size.height, width: w / size.width, height: 110 / size.height))
            x += w
        }
        let page = PageText(text: text, boxes: boxes, heading: "").fitted(to: ink)
        guard let real = truth(text, at: 40, x0: 100, x1: Int(x)) else { return XCTFail("no ink drawn") }
        let line = page.lineBoxes(at: 0, length: 4)
        XCTAssertEqual(line.count, 1)
        XCTAssertEqual(line[0].maxY * size.height, CGFloat(real.bottom), accuracy: 3.5)
        XCTAssertLessThan(line[0].height * size.height, 70)
    }

    func testOtsuSplitsTwoGreys() {
        var hist = [Int](repeating: 0, count: 256)
        hist[30] = 100
        hist[220] = 900
        guard let t = PageInk.otsu(hist, total: 1000) else { return XCTFail("no threshold") }
        XCTAssertGreaterThan(t, 30)
        XCTAssertLessThanOrEqual(t, 220)
        XCTAssertNil(PageInk.otsu([Int](repeating: 0, count: 256), total: 0))
    }
}

/// 囲んで調べる (owner 2026-12-05: 「ユーザーが自分で調べたい単語を囲った時にうまく囲めない」): which characters a finger
/// takes — a tap near one, a line under or along a word, a ring round it — and the numbered headword's place on its list.
final class PageTextPickTests: XCTestCase {
    /// Two lines of four characters, each 0.1 wide and high (the page's unit square), the second 0.2 lower.
    private let page: PageText = {
        let text = "過時不利\n對許多人"
        var boxes: [CGRect] = []
        for i in 0..<4 { boxes.append(CGRect(x: 0.1 + CGFloat(i) * 0.1, y: 0.1, width: 0.1, height: 0.1)) }
        boxes.append(boxes[3])
        for i in 0..<4 { boxes.append(CGRect(x: 0.1 + CGFloat(i) * 0.1, y: 0.3, width: 0.1, height: 0.1)) }
        return PageText(text: text, boxes: boxes, heading: "")
    }()

    func testATapFindsTheNearestCharacter() {
        XCTAssertEqual(page.index(near: CGPoint(x: 0.15, y: 0.15), radius: 0.02, aspect: 1), 0)
        // Just below 時, nearer it than the line under.
        XCTAssertEqual(page.index(near: CGPoint(x: 0.25, y: 0.215), radius: 0.03, aspect: 1), 1)
        XCTAssertNil(page.index(near: CGPoint(x: 0.9, y: 0.9), radius: 0.03, aspect: 1))
    }

    func testALineUnderAWordTakesIt() {
        let stroke = [CGPoint(x: 0.11, y: 0.22), CGPoint(x: 0.2, y: 0.225), CGPoint(x: 0.28, y: 0.22)]
        XCTAssertEqual(page.selection(along: stroke, aspect: 1), 0..<2)
    }

    func testARingRoundAWordTakesIt() {
        let ring = [CGPoint(x: 0.28, y: 0.08), CGPoint(x: 0.52, y: 0.08), CGPoint(x: 0.52, y: 0.22),
                    CGPoint(x: 0.28, y: 0.22), CGPoint(x: 0.27, y: 0.12), CGPoint(x: 0.29, y: 0.09)]
        XCTAssertTrue(PageText.isClosed(ring, aspect: 1, size: 0.1))
        XCTAssertEqual(page.selection(along: ring, aspect: 1), 2..<4)
    }

    func testAStrokeOverTwoLinesTakesTheOneItTouchesMost() {
        // Along the second line, dipping into the first at its start.
        let stroke = [CGPoint(x: 0.12, y: 0.19), CGPoint(x: 0.15, y: 0.35), CGPoint(x: 0.45, y: 0.35)]
        XCTAssertEqual(page.selection(along: stroke, aspect: 1), 5..<9)
    }

    func testAFlatLineIsNeverARing() {
        let flat = [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.3, y: 0.2),
                    CGPoint(x: 0.12, y: 0.2), CGPoint(x: 0.1, y: 0.2)]
        XCTAssertFalse(PageText.isClosed(flat, aspect: 1, size: 0.1))
    }

    func testANumberedHeadwordIsWhereItsNumberIs() {
        // 過時 is first written in the example of the word before it; its number is printed before its own place.
        let text = "01 刪減 shānjiǎn V\n對許多人過時了\n02 過時 guòshì Vs\n０３不利"
        let at = { (s: String) in text.utf16Range(of: s)!.lowerBound }
        XCTAssertEqual(page(text).numberedPlace(of: "過時", number: 2), at("過時 guòshì"))
        XCTAssertEqual(page(text).numberedPlace(of: "不利", number: 3), at("不利"))
        XCTAssertNil(page(text).numberedPlace(of: "過時", number: 5))
        XCTAssertNil(page(text).numberedPlace(of: "許多", number: 1))
    }

    func testAMisreadHeadwordIsStillAfterItsNumber() {
        // The owner's spread (2026-12-06): bold headwords misread, both pages' rows on one line, 渴望 again in an example.
        let text = "13 渦望 kěwàng N/Vst longing 23 夫妻 fūqī N\n美真渴望有一個輕鬆的週末\n22 悪夢 èmèng N nightmare"
        let at = { (s: String) in text.utf16Range(of: s)!.lowerBound }
        XCTAssertEqual(page(text).numberedPlace(of: "渴望", number: 13), at("渦望"))
        XCTAssertEqual(page(text).numberedPlace(of: "夫妻", number: 23), at("夫妻"))
        XCTAssertEqual(page(text).numberedPlace(of: "惡夢", number: 22), at("悪夢"))
        // Another length after the number: not this word.
        XCTAssertNil(page(text).numberedPlace(of: "渴望已久", number: 13))
    }

    private func page(_ text: String) -> PageText {
        PageText(text: text, boxes: Array(repeating: .zero, count: text.utf16.count), heading: "")
    }
}
