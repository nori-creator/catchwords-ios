import XCTest
@testable import CatchWords

/// `DexStore.sticker(id:)` / `current(_:)` answer from an id table instead of walking every sticker (Sentry 2026-12-19,
/// TestFlight: the word page held the main thread 12.9–13.7 s in `Sequence.first` ← `DexStore.sticker` ←
/// `DexStore.current`; a 単語帳 word's page walked the whole dex on every ask). The table must always give the same
/// answer the walk gave, whatever happened to `stickers` in between. Run on its own by ios-check.yml.
@MainActor
final class DexLookupTests: XCTestCase {
    private func sticker(_ id: String, caption: String? = nil) -> Sticker {
        Sticker(id: id, wordId: "w-\(id)", objectImageUrl: nil, cutoutImageUrl: nil, selfieImageUrl: nil, caption: caption,
                locationName: nil, takenAt: Date(timeIntervalSince1970: 1_700_000_000), captureType: "photo", word: nil)
    }

    /// What the old lookup answered.
    private func walk(_ dex: DexStore, _ id: String) -> Sticker? { dex.stickers.first { $0.id == id } }

    private func assertSameAsWalk(_ dex: DexStore, _ ids: [String], file: StaticString = #filePath, line: UInt = #line) {
        for id in ids {
            XCTAssertEqual(dex.sticker(id: id), walk(dex, id), "sticker(id: \(id))", file: file, line: line)
        }
    }

    func testFindsEveryStickerAndNothingElse() {
        let dex = DexStore()
        dex.stickers = (0..<50).map { sticker("s\($0)") }
        assertSameAsWalk(dex, (0..<50).map { "s\($0)" } + ["missing", "", "s50"])
        XCTAssertEqual(dex.sticker(id: "s7")?.wordId, "w-s7")
        XCTAssertNil(dex.sticker(id: "missing"))
    }

    func testFollowsEveryKindOfChange() {
        let dex = DexStore()
        dex.stickers = (0..<10).map { sticker("s\($0)") }
        let ids = (0..<14).map { "s\($0)" } + ["p1", "new"]
        assertSameAsWalk(dex, ids)

        // Changed in place: the lookup gives the changed sticker, never the one read before.
        dex.stickers[3].caption = "changed"
        XCTAssertEqual(dex.sticker(id: "s3")?.caption, "changed")
        assertSameAsWalk(dex, ids)

        // Added, inserted at the front (every place moves), removed.
        dex.stickers.append(sticker("s10"))
        assertSameAsWalk(dex, ids)
        dex.stickers.insert(sticker("s11"), at: 0)
        assertSameAsWalk(dex, ids)
        dex.stickers.remove(at: 5)
        assertSameAsWalk(dex, ids)

        // One sticker swapped for another with another id in the same place (a provisional catch saved): the count
        // stays the same, the old id is gone and the new one is found.
        // The new id is asked first: only the change itself (not a failed check on the old id) can make it found.
        let i = dex.stickers.firstIndex { $0.id == "s2" }!
        dex.stickers[i] = sticker("new")
        XCTAssertEqual(dex.sticker(id: "new")?.id, "new")
        XCTAssertNil(dex.sticker(id: "s2"))
        assertSameAsWalk(dex, ids)

        // Reordered and replaced whole.
        dex.stickers.reverse()
        assertSameAsWalk(dex, ids)
        dex.stickers = [sticker("p1"), sticker("s1")]
        assertSameAsWalk(dex, ids)
        dex.stickers = []
        assertSameAsWalk(dex, ids)
    }

    func testTheFirstOfTwoStickersWithOneIdWinsAsBefore() {
        let dex = DexStore()
        dex.stickers = [sticker("a"), sticker("dup", caption: "first"), sticker("dup", caption: "second")]
        XCTAssertEqual(dex.sticker(id: "dup")?.caption, "first")
    }

    /// A 単語帳 word is not in `stickers`: `current` finds it in `bookStickers`, and a dex word still comes first.
    func testCurrentFindsBookWordsAndDexWords() {
        let dex = DexStore()
        dex.stickers = (0..<20).map { sticker("s\($0)") }
        dex.previewBookWords([sticker("book1"), sticker("s3", caption: "book copy")])
        XCTAssertEqual(dex.current("book1")?.id, "book1")
        XCTAssertNil(dex.current("s3")?.caption, "a word in the dex is the dex's own")
        XCTAssertEqual(dex.current("s19")?.id, "s19")
        XCTAssertNil(dex.current("gone"))
    }

    /// The word page asks for its word hundreds of times a draw. A 単語帳 word with a large dex was the worst case: each
    /// ask walked every sticker and found nothing. Asking 20,000 times now takes a moment, not seconds.
    func testManyAsksForABookWordInALargeDexAreQuick() {
        let dex = DexStore()
        dex.stickers = (0..<800).map { sticker("s\($0)") }
        dex.previewBookWords([sticker("book1")])
        let start = Date()
        var found = 0
        for _ in 0..<20_000 where dex.current("book1") != nil { found += 1 }
        for n in 0..<20_000 where dex.sticker(id: "s\(n % 800)") != nil { found += 1 }
        let took = Date().timeIntervalSince(start)
        XCTAssertEqual(found, 40_000)
        XCTAssertLessThan(took, 3, "40,000 lookups in a dex of 800 took \(took) s")
    }
}
