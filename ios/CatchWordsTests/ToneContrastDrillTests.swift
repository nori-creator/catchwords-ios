import XCTest
@testable import CatchWords

/// 言い分け: the pairs differ only in tone, the 2nd–3rd contrast the judge cannot tell is left out, a session says both
/// words of a pair in a row, and a try is read as one word or the other.
@MainActor
final class ToneContrastDrillTests: XCTestCase {
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testEveryPairDiffersOnlyInTone() throws {
        for pair in ToneContrastDrill.pairs {
            let a = try XCTUnwrap(pair.a.tones, pair.a.text)
            let b = try XCTUnwrap(pair.b.tones, pair.b.text)
            XCTAssertEqual(a.syllables.count, b.syllables.count, pair.id)
            let bare = { (s: String) in s.folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: " ", with: "") }
            XCTAssertEqual(bare(pair.a.pinyin), bare(pair.b.pinyin), pair.id)
            XCTAssertFalse(ToneContrastDrill.differing(pair).isEmpty, pair.id)
            XCTAssertFalse(ToneContrastView.meaning(pair.a.meaning).isEmpty, pair.a.meaning)
            XCTAssertFalse(ToneContrastView.meaning(pair.b.meaning).isEmpty, pair.b.meaning)
        }
    }

    /// 水餃 is said 2 + 3 (3 + 3), so against 睡覺 (4 + 4) both syllables differ: 2–4 and 3–4.
    func testTheContrastsAreTheTonesSaid() throws {
        let pair = try XCTUnwrap(ToneContrastDrill.pairs.first { $0.id == "shuijiao" })
        XCTAssertEqual(ToneContrastDrill.contrasts(pair), ["2-4", "3-4"])
        let mai = try XCTUnwrap(ToneContrastDrill.pairs.first { $0.id == "mai" })
        XCTAssertEqual(ToneContrastDrill.contrasts(mai), ["3-4"])
    }

    func testNoSecondThirdContrastIsAsked() {
        XCTAssertFalse(ToneContrastDrill.usablePairs.isEmpty)
        for pair in ToneContrastDrill.usablePairs {
            XCTAssertFalse(ToneContrastDrill.contrasts(pair).contains("2-3"), pair.id)
        }
        let sangu = ToneContrastDrill.Pair(id: "x", a: ToneContrastDrill.w("麻", "ㄇㄚˊ", "má", "x"),
                                           b: ToneContrastDrill.w("馬", "ㄇㄚˇ", "mǎ", "x"))
        XCTAssertFalse(ToneContrastDrill.usable(sangu))
    }

    func testASessionSaysBothWordsOfAPairInARow() {
        var rng = Seeded(state: 7)
        let items = ToneContrastDrill.session(slipped: [], recent: [:], using: &rng)
        XCTAssertEqual(items.count, 2 * ToneContrastDrill.pairsPerSession)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        for k in stride(from: 0, to: items.count, by: 2) {
            XCTAssertEqual(items[k].pair.id, items[k + 1].pair.id)
            XCTAssertNotEqual(items[k].saysA, items[k + 1].saysA)
        }
        XCTAssertEqual(Set(items.map(\.pair.id)).count, ToneContrastDrill.pairsPerSession)
    }

    func testASlippedContrastComesFirst() {
        for seed in UInt64(1)...20 {
            var rng = Seeded(state: seed)
            let items = ToneContrastDrill.session(slipped: ["1-2"], recent: [:], using: &rng)
            XCTAssertTrue(ToneContrastDrill.contrasts(items[0].pair).contains("1-2"), "seed \(seed)")
        }
    }

    func testATryIsReadAsTheWordWhoseTonesItFits() throws {
        func s(_ wanted: Double) -> ToneJudge.Syllable { ToneJudge.Syllable(wanted: wanted, heard: 1, heardChance: 0.5) }
        let right = try XCTUnwrap(ToneContrastDrill.heard(asked: [s(0.8)], other: [s(0.05)], differing: [0]))
        XCTAssertTrue(right.right)
        XCTAssertTrue(right.clear)
        XCTAssertGreaterThan(right.share, 0.9)
        let wrong = try XCTUnwrap(ToneContrastDrill.heard(asked: [s(0.02)], other: [s(0.6)], differing: [0]))
        XCTAssertFalse(wrong.right)
        let between = try XCTUnwrap(ToneContrastDrill.heard(asked: [s(0.3)], other: [s(0.25)], differing: [0]))
        XCTAssertTrue(between.right)
        XCTAssertFalse(between.clear)
        // two differing syllables: both count
        let two = try XCTUnwrap(ToneContrastDrill.heard(asked: [s(0.9), s(0.01)], other: [s(0.05), s(0.9)],
                                                        differing: [0, 1]))
        XCTAssertFalse(two.right)
        XCTAssertNil(ToneContrastDrill.heard(asked: [s(0.9)], other: [s(0.1)], differing: []))
    }

    func testAContrastIsKnownFromItsLatestFirstTries() {
        XCTAssertNil(ToneContrastDrill.knows([true, true]))
        XCTAssertEqual(ToneContrastDrill.knows(Array(repeating: true, count: 6)), true)
        XCTAssertEqual(ToneContrastDrill.knows([true, false, true, false, true, true]), false)
        let kept = (0..<20).reduce([Bool]()) { ToneContrastDrill.adding($1 % 2 == 0, to: $0) }
        XCTAssertEqual(kept.count, ToneContrastDrill.recentKept)
    }
}
