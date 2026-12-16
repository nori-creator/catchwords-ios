import XCTest
@testable import CatchWords

/// 発音の健康診断: the plan covers every tone each way, the cells are coloured by the lab's lines, and the weakest cell
/// picks the first practice.
final class PronunciationCheckupTests: XCTestCase {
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

    func word(_ text: String, _ pinyin: String) throws -> WordTones {
        try XCTUnwrap(WordTones.make(headword: text, zhuyin: nil, pinyin: pinyin))
    }

    func syllable(_ wanted: Double, heard: Int) -> ToneJudge.Syllable {
        ToneJudge.Syllable(wanted: wanted, heard: heard, heardChance: max(wanted, 0.5))
    }

    /// Each tone twice as the first syllable and twice as the second, as written (no change, no neutral tone).
    func testTheWordsToReadCoverEveryToneTwiceInEachPlace() {
        let words = PronunciationCheckup.sayWords
        XCTAssertEqual(words.count, 8)
        var count: [String: Int] = [:]
        for w in words {
            let s = ToneSandhi.surface(w)
            XCTAssertEqual(s.count, 2, w.headword)
            XCTAssertTrue(s.allSatisfy { $0.change == nil && (1...4).contains($0.said) }, w.headword)
            for (k, x) in s.enumerated() { count["\(x.said)@\(k)", default: 0] += 1 }
        }
        for t in 1...4 {
            XCTAssertEqual(count["\(t)@0"], 2, "tone \(t) first")
            XCTAssertEqual(count["\(t)@1"], 2, "tone \(t) second")
        }
        // the two changes: 水果's and 不是's first syllable is said as a 2nd
        for c in PronunciationCheckup.changeList {
            let w = try? word(c.text, c.pinyin)
            let s = ToneSandhi.surface(w!)
            XCTAssertNotNil(s[0].change, c.text)
            XCTAssertEqual(s[0].said, 2, c.text)
        }
    }

    func testThePlan() throws {
        let own = [try word("學校", "xué xiào"), try word("中文", "zhōng wén"), try word("學校", "xué xiào"),
                   try word("咖啡", "kā fēi"), try word("貓", "māo"), try word("朋友", "péng yǒu"),
                   try word("圖書館", "tú shū guǎn"), try word("手機", "shǒu jī"), try word("天氣", "tiān qì"),
                   try word("電影", "diàn yǐng")]
        for seed in 0..<20 as Range<UInt64> {
            var rng = Seeded(state: seed)
            let items = PronunciationCheckup.plan(ownWords: own, using: &rng)
            // 聞く first, then 言う, then 覚えている
            let facets = items.map(\.facet)
            XCTAssertEqual(facets, facets.sorted { $0.order < $1.order }, "the three parts in order")
            let listen = items.compactMap { item -> (String, ListeningDrill.Choice, [ListeningDrill.Choice])? in
                if case .listen(let id, let played, let choices) = item.kind { return (id, played, choices) }
                return nil
            }
            XCTAssertEqual(listen.count, 12)
            for t in 1...4 {
                XCTAssertEqual(listen.filter { $0.1.tones == [t] }.count, 3, "tone \(t) three times")
            }
            for (a, b) in zip(listen, listen.dropFirst()) { XCTAssertNotEqual(a.0, b.0, "never the same set twice in a row") }
            XCTAssertLessThanOrEqual(Dictionary(grouping: listen, by: \.0).values.map(\.count).max() ?? 0, 2)
            for q in listen {
                XCTAssertEqual(q.2.map(\.tones), [[1], [2], [3], [4]], "four choices, by tone")
                XCTAssertTrue(q.2.contains(q.1))
            }
            let say = items.filter { $0.facet == .say }
            XCTAssertEqual(say.count, 10)
            XCTAssertEqual(say.indices.filter { if case .change = say[$0].kind { return true } else { return false } }, [3, 7])
            let recall = items.compactMap { item -> WordTones? in
                if case .recall(let w) = item.kind { return w }
                return nil
            }
            XCTAssertEqual(recall.count, 5)
            XCTAssertEqual(Set(recall.map(\.headword)).count, recall.count, "each word once")
            XCTAssertFalse(recall.contains { $0.headword == "中文" }, "a word read aloud in the check is not asked") // l10n-ignore
            XCTAssertFalse(recall.contains { $0.syllables.count < 2 }, "one syllable: not asked")
        }
        var rng = Seeded(state: 1)
        let none = PronunciationCheckup.plan(ownWords: [], using: &rng)
        XCTAssertFalse(none.contains { $0.facet == .recall }, "no words of their own: no 覚えている")
    }

    /// Only the syllables natives say as written are judged, with their neighbour.
    func testReadingKeepsTheSyllablesSaidAsWritten() throws {
        var r = PronunciationCheckup.Result(at: Date())
        r.read(try word("水果", "shuǐ guǒ"), judged: [syllable(0.9, heard: 2), syllable(0.8, heard: 3)])
        XCTAssertEqual(r.said.count, 1, "水 is changed: not counted")
        XCTAssertEqual(r.said.first?.tone, 3)
        XCTAssertEqual(r.said.first?.neighbour, 2)
        XCTAssertEqual(r.said.first?.before, true)
        r.read(try word("音樂", "yīn yuè"), judged: [syllable(0.2, heard: 4), syllable(0.9, heard: 4)])
        XCTAssertEqual(r.said.count, 3)
        XCTAssertEqual(r.said[1].tone, 1)
        XCTAssertEqual(r.said[1].neighbour, 4)
        XCTAssertEqual(r.said[1].before, false)
        r.read(try word("音樂", "yīn yuè"), judged: [syllable(0.2, heard: 4)])
        XCTAssertEqual(r.said.count, 3, "a try that does not fit the word is not kept")
    }

    /// The lab's lines: a cell of four is good at a mean credit of 0.7, weak under 0.35.
    func testCellColours() throws {
        var r = PronunciationCheckup.Result(at: Date())
        let one = try word("中文", "zhōng wén")
        func add(_ tone: Int, _ wanted: [Double], heard: Int? = nil) {
            for w in wanted {
                r.said.append(.init(headword: one.headword, tone: tone, neighbour: 2, before: false, wanted: w,
                                    heard: heard ?? tone))
            }
        }
        add(1, [0.9, 0.9, 0.8, 0.6])
        add(2, [0.9, 0.6, 0.2, 0.01])         // 1 + 1 + ½ + 0 = 0.625
        add(3, [0.01, 0.02, 0.3, 0.04], heard: 2) // 0 + 0 + ½ + 0 = 0.125
        add(4, [0.9, 0.9])                     // too few
        XCTAssertEqual(r.grade(.say, 1), .good)
        XCTAssertEqual(r.grade(.say, 2), .almost)
        XCTAssertEqual(r.grade(.say, 3), .weak)
        XCTAssertNil(r.grade(.say, 4))
        for p in [1, 1, 1] { r.listened(played: 1, picked: p) }
        for p in [2, 3, 2] { r.listened(played: 2, picked: p) }
        for p in [2, 2, 3] { r.listened(played: 3, picked: p) }
        r.listened(played: 4, picked: 4)
        XCTAssertEqual(r.grade(.listen, 1), .good)
        XCTAssertEqual(r.grade(.listen, 2), .almost)
        XCTAssertEqual(r.grade(.listen, 3), .weak)
        XCTAssertNil(r.grade(.listen, 4), "one answer: not coloured")
        r.recalled(try word("學校", "xué xiào"), picked: [2, 4])
        r.recalled(try word("時間", "shí jiān"), picked: [3, 1])
        XCTAssertEqual(r.grade(.recall, 2), .almost)
        XCTAssertNil(r.grade(.recall, 4))
        r.changed(.third, .made)
        r.changed(.bu, .unclear)
        XCTAssertEqual(r.grade(.third), .good)
        XCTAssertNil(r.grade(.bu), "an unclear try says nothing")
        r.changed(.bu, .notMade)
        XCTAssertEqual(r.grade(.bu), .weak)
        // Saved and read back the same
        let back = try JSONDecoder().decode(PronunciationCheckup.Result.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }

    func testTheFirstPractice() throws {
        let base = PronunciationCheckup.Result(at: Date())
        func reading(_ tone: Int, _ wanted: [Double], heard: Int, neighbour: Int = 1, before: Bool = true) -> [PronunciationCheckup.Result.Spoken] {
            wanted.map { .init(headword: "x", tone: tone, neighbour: neighbour, before: before, wanted: $0, heard: heard) }
        }
        // A 3rd 苦手 to say and not heard either: the ear first, on the pair it is mixed with.
        var a = base
        a.said = reading(3, [0.01, 0.02, 0.01, 0.03], heard: 2) + reading(1, [0.9, 0.9, 0.9, 0.9], heard: 1)
        for p in [2, 2, 3] { a.listened(played: 3, picked: p) }
        XCTAssertEqual(PronunciationCheckup.firstStep(a), .listening(2, 3))
        // Heard well: its voice, on the worst syllable's place.
        var b = base
        b.said = reading(3, [0.3, 0.02, 0.01, 0.03], heard: 2) + reading(3, [0.001], heard: 2, neighbour: 4, before: false)
        for _ in 0..<3 { b.listened(played: 3, picked: 3) }
        XCTAssertEqual(PronunciationCheckup.firstStep(b), .saying(ToneSayDrill.Target(tone: 3, neighbour: 4, before: false)))
        // Nothing 苦手 to say, 不 not changed: the rule.
        var c = base
        c.said = reading(1, [0.9, 0.9, 0.9, 0.9], heard: 1)
        c.changed(.third, .made)
        c.changed(.bu, .notMade)
        XCTAssertEqual(PronunciationCheckup.firstStep(c), .rule(.bu))
        // Only the tones of their words: the memory.
        var d = base
        d.said = reading(1, [0.9, 0.9, 0.9, 0.9], heard: 1)
        d.recalled(try word("學校", "xué xiào"), picked: [3, 4])
        d.recalled(try word("時間", "shí jiān"), picked: [2, 1])
        XCTAssertEqual(PronunciationCheckup.firstStep(d), .memory)
        // Everything good.
        var e = base
        e.said = reading(1, [0.9, 0.9, 0.9, 0.9], heard: 1)
        for _ in 0..<3 { e.listened(played: 2, picked: 2) }
        XCTAssertEqual(PronunciationCheckup.firstStep(e), .keepGoing)
        // A 2nd only もう少し: its voice.
        var f = e
        f.said += reading(2, [0.3, 0.3, 0.3, 0.9], heard: 2)
        XCTAssertEqual(PronunciationCheckup.firstStep(f), .saying(ToneSayDrill.Target(tone: 2, neighbour: 1, before: true)))
        // How the cells moved since last time.
        XCTAssertEqual(PronunciationCheckup.change(from: a, to: e), [:], "no cell measured both times changed")
        XCTAssertEqual(PronunciationCheckup.change(from: f, to: e)["say-2"], nil, "2nd not measured in e")
        var g = a
        g.said = reading(3, [0.9, 0.9, 0.9, 0.9], heard: 3)
        XCTAssertEqual(PronunciationCheckup.change(from: a, to: g)["say-3"], 1)
        XCTAssertEqual(PronunciationCheckup.change(from: g, to: a)["say-3"], -1)
    }
}

private extension PronunciationCheckup.Facet {
    var order: Int { [.listen: 0, .say: 1, .recall: 2][self] ?? 3 }
}
