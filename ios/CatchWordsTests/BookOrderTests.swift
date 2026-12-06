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

    /// ほかの単語帳にまとめる (owner 2026-12-05: 第四課 read on its own should have gone into 5-1): the words come after the
    /// book's own, in their textbook order; a number its part already has, or no part, takes the part that fits.
    func testWordsMovedIntoAnotherBook() {
        var target: [Book.Entry] = []
        for n in 9...12 { target.append(entry("i\(n)", n - 9, n, "引言")) }
        for n in 1...14 { target.append(entry("k\(n)", 3 + n, n, "課文一")) }
        let book = Book(id: "5-1", title: "5-1", entries: target)
        let moving = [
            entry("free", 0, nil, nil),
            entry("b16", 1, 16, "課文一"),
            entry("k3", 2, 3, "課文一"),
            entry("c15", 3, 15, nil),
            entry("a2", 4, 2, "課文一"),
        ]
        let moved = BookOrder.moved(moving, into: book)
        // k3 is in the book already.
        XCTAssertEqual(moved.map(\.stickerId), ["a2", "c15", "b16", "free"])
        XCTAssertEqual(moved.map(\.position), [18, 19, 20, 21])
        // 課文一 has its 02: the word's 02 is 引言's (09–12 so far). No part: 15 runs on from 課文一's 01–14.
        XCTAssertEqual(moved.map(\.section), ["引言", "課文一", "課文一", nil])
        XCTAssertEqual(moved.map(\.number), [2, 15, 16, nil])
        let all = BookOrder.ordered(target + moved).map(\.stickerId)
        XCTAssertEqual(Array(all.prefix(5)), ["a2", "i9", "i10", "i11", "i12"])
        XCTAssertEqual(Array(all.suffix(3)), ["c15", "b16", "free"])
    }

    func testNothingMovesIntoABookThatHasEveryWord() {
        let book = Book(id: "b", title: "b", entries: [entry("x", 0, 1, "課文一")])
        XCTAssertTrue(BookOrder.moved([entry("x", 0, 1, "課文一")], into: book).isEmpty)
        XCTAssertEqual(BookOrder.moved([entry("y", 5, nil, nil)], into: Book(id: "e", title: "e")).first?.position, 0)
    }

    // MARK: Lessons (owner 2026-12-06: 5-1 holds 第四課 and 第五課, each counting from 引言 01)

    func testSectionsKeepTheirLesson() {
        XCTAssertEqual(BookOrder.split("第五課 課文一").lesson, "第五課")
        XCTAssertEqual(BookOrder.split("第五課 課文一").part, "課文一")
        XCTAssertNil(BookOrder.split("引言").lesson)
        XCTAssertEqual(BookOrder.split("第 5 课").lesson, "第五課")
        XCTAssertNil(BookOrder.split("第五課").part)
        XCTAssertEqual(BookOrder.joined(lesson: "第五課", part: "引言"), "第五課 引言")
        XCTAssertEqual(BookOrder.rank("第五課 引言"), 0)
        XCTAssertEqual(BookOrder.rank("第五課 課文二"), 2)
        XCTAssertEqual(BookOrder.lesson(in: "代理孕母，帶來幸福？ 第五課"), "第五課")
        XCTAssertEqual(BookOrder.nextLesson("第九課"), "第十課")
    }

    func testLessonsComeOneAfterAnother() {
        let list = [
            entry("a1", 0, 1, "第四課 引言"),
            entry("b1", 1, 1, "第五課 引言"),
            entry("a2", 2, 2, "第四課 引言"),
            entry("b2", 3, 2, "第五課 引言"),
            entry("ak1", 4, 1, "第四課 課文一"),
        ]
        XCTAssertEqual(BookOrder.ordered(list).map(\.stickerId), ["a1", "a2", "ak1", "b1", "b2"])
    }

    func testTheOwnersBookIsSplitWhereItsPartsStartAgain() {
        // 5-1 as kept on the server: 第四課 (引言 1–12, 課文一, 課文二), then 第五課 from 引言 01, no lesson on any word.
        var list: [Book.Entry] = []
        var pos = 0
        for n in 1...12 { list.append(entry("4i\(n)", pos, n, "引言")); pos += 1 }
        for n in 1...44 { list.append(entry("4k\(n)", pos, n, "課文一")); pos += 1 }
        for n in 1...37 { list.append(entry("4l\(n)", pos, n, "課文二")); pos += 1 }
        for n in 1...22 { list.append(entry("5i\(n)", pos, n, "引言")); pos += 1 }
        for n in 1...28 { list.append(entry("5k\(n)", pos, n, "課文一")); pos += 1 }
        // Only one page of 第五課 told its lesson (its running head); none of 第四課's did.
        let out = BookOrder.lessons(of: list, known: ["5i21": "第五課", "5k1": "第五課"])
        XCTAssertEqual(out["4i1"], "第四課 引言")
        XCTAssertEqual(out["4l37"], "第四課 課文二")
        XCTAssertEqual(out["5i1"], "第五課 引言")
        XCTAssertEqual(out["5k28"], "第五課 課文一")
        var fixed = list
        for i in fixed.indices { if let s = out[fixed[i].stickerId] { fixed[i].section = s } }
        let order = BookOrder.ordered(fixed).map(\.stickerId)
        XCTAssertEqual(Array(order.prefix(2)), ["4i1", "4i2"])
        XCTAssertEqual(order.firstIndex(of: "5i1"), 93)
        // Nothing known: nothing changed.
        XCTAssertTrue(BookOrder.lessons(of: list, known: [:]).isEmpty)
        // One lesson only, never split: a later number read twice is not a new lesson.
        let one = [entry("x", 0, 1, "引言"), entry("y", 1, 9, "引言"), entry("z", 2, 9, "引言")]
        XCTAssertEqual(Set(BookOrder.lessons(of: one, known: ["x": "第三課"]).values), ["第三課 引言"])
    }
}
