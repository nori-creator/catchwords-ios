import XCTest
@testable import CatchWords

/// Where a photographed page goes (owner 2026-12-06): the book its running head names (read with mistakes), a new book
/// for another number of the same series, else the book used last time.
final class BookMatchTests: XCTestCase {
    private let shelf = [
        BookMatch.Shelf(id: "b51", title: "當代中文課程 5-1"),
        BookMatch.Shelf(id: "b52", title: "當代中文課程 5-2 第七課"),
        BookMatch.Shelf(id: "day", title: "単語帳 12月5日"),
    ]

    func test_misreadRunningHeadFindsItsBook() {
        // 「| 當代中文課程 5-1 |」 as the phone read it on the owner's iPad (the bars as 1, 當 as 雷).
        XCTAssertEqual(BookMatch.choose(title: "1雷代中文課程 5-11", books: shelf, last: "day"), .matched("b51"))
        XCTAssertEqual(BookMatch.choose(title: "| 當代中文課程 5-1 |", books: shelf, last: nil), .matched("b51"))
        XCTAssertEqual(BookMatch.choose(title: "當代中文課程５－２", books: shelf, last: "b51"), .matched("b52"))
    }

    func test_anotherNumberOfTheSeriesIsANewBook() {
        XCTAssertEqual(BookMatch.choose(title: "當代中文課程 5-3", books: shelf, last: "b51"), .series("當代中文課程 5-3"))
    }

    func test_nothingToldGoesToTheLastBook() {
        // A lesson's own title on the right-hand page, no title, a title of one character.
        XCTAssertEqual(BookMatch.choose(title: "傳統與現代", books: shelf, last: "b52"), .last("b52"))
        XCTAssertEqual(BookMatch.choose(title: nil, books: shelf, last: "b51"), .last("b51"))
        XCTAssertEqual(BookMatch.choose(title: "課", books: shelf, last: "b51"), .last("b51"))
        // The last book was deleted: nothing to go back to.
        XCTAssertNil(BookMatch.choose(title: nil, books: shelf, last: "gone"))
    }

    func test_firstBookIsNamedAfterThePage() {
        XCTAssertEqual(BookMatch.choose(title: "1實用視聽華語 3", books: [], last: nil), .new("實用視聽華語 3"))
    }

    func test_strongerOfTwoTitlesWins() {
        // The AI's lesson title tells nothing; the running head names 5-1.
        XCTAssertEqual(BookMatch.choose(titles: ["傳統與現代 第四課", "1雷代中文課程 5-11"], books: shelf, last: "b52"),
                       .matched("b51"))
        XCTAssertEqual(BookMatch.choose(titles: [], books: shelf, last: "b52"), .last("b52"))
    }

    func test_lessonInCharactersIsANumber() {
        let books = [BookMatch.Shelf(id: "l7", title: "第七課 環保")]
        XCTAssertEqual(BookMatch.choose(title: "第七課 環保", books: books, last: nil), .matched("l7"))
        XCTAssertEqual(BookMatch.choose(title: "第八課 環保", books: books, last: "l7"), .series("第八課 環保"))
    }
}
