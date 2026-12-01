import XCTest
@testable import CatchWords

/// A wordbook in the textbook's order (owner 2026-12-01: 番号順に; 引言 01–04 then 課文一 01–44, two 01s).
/// Run on its own by ios-check.yml.
final class BookOrderTests: XCTestCase {
    private func entry(_ id: String, _ pos: Int, _ n: Int?, _ part: String?) -> Book.Entry {
        Book.Entry(stickerId: id, cropPath: nil, position: pos, number: n, section: part)
    }

    func testPartsThenNumbersThenTheRest() {
        let list = [
            entry("free", 0, nil, nil),
            entry("k2", 1, 2, "課文一"),
            entry("i2", 2, 2, "引言"),
            entry("k1", 3, 1, "課文一"),
            entry("i1", 4, 1, "引言"),
            entry("k21", 5, 1, "課文二"),
        ]
        XCTAssertEqual(BookOrder.ordered(list).map(\.stickerId), ["i1", "i2", "k1", "k2", "k21", "free"])
    }

    func testHeadingsOnThePage() {
        let text = "生詞引言01傷腦筋02受益課文一01清晨02同齡"
        let at = { (w: String) in (text as NSString).range(of: w).location }
        XCTAssertEqual(BookOrder.section(in: text, before: at("受益")), "引言")
        XCTAssertEqual(BookOrder.section(in: text, before: at("清晨")), "課文一")
        XCTAssertNil(BookOrder.section(in: "05沖走06大半", before: 2))
        XCTAssertEqual(BookOrder.tidy("課文 ㄧ"), "課文一")
    }

    /// 5-1 (owner 2026-12-01): the 引言 tab was not read, so its words came under no part and took turns with 課文一's.
    func testThePartBeforeAHeadingAndAFreeNumber() {
        XCTAssertEqual(BookOrder.partBefore("課文一"), "引言")
        XCTAssertEqual(BookOrder.partBefore("課文三"), "課文二")
        XCTAssertNil(BookOrder.partBefore("引言"))
        let parts: [String: Set<Int>] = ["引言": [9, 10, 11, 12], "課文一": Set(1...14)]
        XCTAssertEqual(BookOrder.likelyPart(for: 2, among: parts), "引言")
        XCTAssertEqual(BookOrder.likelyPart(for: 15, among: parts), "課文一")
    }

    func testNumbersAndRanks() {
        XCTAssertEqual(BookOrder.number("01"), 1)
        XCTAssertEqual(BookOrder.number("４２"), 42)
        XCTAssertNil(BookOrder.number("Id"))
        XCTAssertLessThan(BookOrder.rank("引言"), BookOrder.rank("課文一"))
        XCTAssertLessThan(BookOrder.rank("課文二"), BookOrder.rank("課文十一"))
        XCTAssertEqual(BookOrder.rank("課文十一"), 11)
    }
}
