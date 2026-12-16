import XCTest
@testable import CatchWords

/// 「つなげても崩れない？」: a word is checked inside one of its chunks that gives a compared syllable a new neighbour,
/// a syllable changed by 3 + 3 is not compared, the riskiest chunk is picked, the two tries tell a break in the chunk
/// from a break already alone, and the review's own tries give the same observations.
@MainActor
final class ToneCarryTests: XCTestCase {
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

    private func word(_ text: String, _ pinyin: String) throws -> WordTones {
        try XCTUnwrap(WordTones.make(headword: text, zhuyin: nil, pinyin: pinyin))
    }

    private func phrase(_ text: String, _ pinyin: String) -> ReviewSpeak.Phrase {
        ReviewSpeak.Phrase(text: text, zhuyin: "", pinyin: pinyin, meaning: "")
    }

    private func source(_ text: String, _ pinyin: String, chunks: [ReviewSpeak.Phrase]) -> ReviewSpeak.Source {
        ReviewSpeak.Source(stickerId: text, headword: text, zhuyin: nil, pinyin: pinyin, meaning: "", chunks: chunks,
                           dueAt: nil)
    }

    private func s(_ heard: Int, _ wanted: Double) -> ToneJudge.Syllable {
        ToneJudge.Syllable(wanted: wanted, heard: heard, heardChance: max(wanted, 0.6))
    }

    func testTheWordIsFoundInItsChunkWithItsNewNeighbours() throws {
        let coffee = try word("咖啡", "kā fēi") // l10n-ignore
        let drink = try word("喝咖啡", "hē kā fēi") // l10n-ignore
        XCTAssertEqual(ToneCarry.place(of: coffee, in: drink), 1)
        XCTAssertEqual(ToneCarry.compared(coffee, in: drink, at: 1), [0, 1])
        let item = try XCTUnwrap(ToneCarry.items([source("咖啡", "kā fēi", chunks: [phrase("喝咖啡", "hē kā fēi")])]).first) // l10n-ignore
        XCTAssertEqual(ToneCarry.neighbours(item, k: 0).before, 1, "喝 is said right before 咖")
        XCTAssertEqual(ToneCarry.neighbours(item, k: 0).after, 0, "inside the word nothing changes")
        XCTAssertEqual(ToneCarry.neighbours(item, k: 1).after, 0, "the chunk ends with the word")
        XCTAssertEqual(item.risk, 1)
        XCTAssertNil(ToneCarry.place(of: coffee, in: try word("喝茶", "hē chá")), "not in the chunk") // l10n-ignore
    }

    func testASyllableChangedByThreePlusThreeIsNotCompared() throws {
        // 水果 alone is said 2-3; in 買水果 (2-2-3) only 果 is the same, and it gets no new neighbour.
        let fruit = source("水果", "shuǐ guǒ", chunks: [phrase("買水果", "mǎi shuǐ guǒ")]) // l10n-ignore
        XCTAssertEqual(ToneCarry.compared(try word("水果", "shuǐ guǒ"), in: try word("買水果", "mǎi shuǐ guǒ"), at: 1), [1]) // l10n-ignore
        XCTAssertTrue(ToneCarry.items([fruit]).isEmpty)
        // 好 after 很: 很 changes to a 2nd, 好 stays a 3rd and gets a new neighbour before it.
        let good = try XCTUnwrap(ToneCarry.items([source("好", "hǎo", chunks: [phrase("很好", "hěn hǎo")])]).first) // l10n-ignore
        XCTAssertEqual(good.compared, [0])
        XCTAssertEqual(ToneCarry.neighbours(good, k: 0).before, 2)
    }

    func testTheRiskiestChunkIsPicked() throws {
        // 同學 (2-2): in 同學說 its 2nd tone 學 meets a high 1st right after it (Tu et al. 2014), in 我的同學 it does not.
        let classmate = source("同學", "tóng xué", chunks: [ // l10n-ignore
            phrase("我的同學", "wǒ de tóng xué"), phrase("同學說", "tóng xué shuō"), // l10n-ignore
        ])
        let item = try XCTUnwrap(ToneCarry.items([classmate]).first)
        XCTAssertEqual(item.chunk.headword, "同學說") // l10n-ignore
        XCTAssertEqual(item.risk, 2)
        let coffee = source("咖啡", "kā fēi", chunks: [phrase("喝咖啡", "hē kā fēi")]) // l10n-ignore
        var rng = Seeded(state: 7)
        let session = ToneCarry.session([coffee, classmate], count: 2, using: &rng)
        XCTAssertEqual(session.map(\.word.headword), ["同學", "咖啡"], "the riskier word first") // l10n-ignore
    }

    func testTheTwoTriesTellABreakInTheChunkFromOneAlone() throws {
        let classmate = source("同學", "tóng xué", chunks: [phrase("同學說", "tóng xué shuō")]) // l10n-ignore
        let item = try XCTUnwrap(ToneCarry.items([classmate]).first)
        let at = Date(timeIntervalSince1970: 2_000_000_000)

        let held = try XCTUnwrap(ToneCarry.judge(item, alone: [s(2, 0.9), s(2, 0.9)],
                                                 inChunk: [s(2, 0.9), s(3, 0.3), s(1, 0.9)], at: at))
        XCTAssertEqual(held.verdict, .holds, "a pass leaning to the 3rd is still a pass")

        let broke = try XCTUnwrap(ToneCarry.judge(item, alone: [s(2, 0.9), s(2, 0.9)],
                                                  inChunk: [s(2, 0.9), s(3, 0.01), s(1, 0.9)], at: at))
        XCTAssertEqual(broke.verdict, .breaksInChunk(syllable: 1, heard: 3))
        let o = try XCTUnwrap(broke.observations.first { $0.syllable == 1 })
        XCTAssertEqual(o.alone, true)
        XCTAssertFalse(o.inChunk)
        XCTAssertEqual(o.heard, 3)
        XCTAssertEqual(o.after, 1)
        XCTAssertEqual(o.chunkSyllable, 1)
        XCTAssertEqual(ToneCarry.target(o), ToneSayDrill.Target(tone: 2, neighbour: 1, before: false))

        let alone = try XCTUnwrap(ToneCarry.judge(item, alone: [s(2, 0.9), s(4, 0.01)],
                                                  inChunk: [s(2, 0.9), s(3, 0.01), s(1, 0.9)], at: at))
        XCTAssertEqual(alone.verdict, .breaksAlone(syllable: 1, heard: 4), "the word itself is what to practise")

        XCTAssertNil(ToneCarry.judge(item, alone: [s(2, 0.9)], inChunk: [], at: at), "a try that did not match its text")
    }

    func testAPairOfTonesIsWeakAfterThreeTriesHalfBroken() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func o(_ minutes: Double, inChunk: Bool, alone: Bool? = true) -> ToneCarry.Observation {
            ToneCarry.Observation(at: now.addingTimeInterval(-minutes * 60), headword: "同學", chunk: "同學說", // l10n-ignore
                                  syllable: 1, tone: 2, before: 0, after: 1, alone: alone, inChunk: inChunk,
                                  heard: inChunk ? nil : 3, chunkSyllable: 1)
        }
        let two = ToneCarry.contexts([o(3, inChunk: false), o(2, inChunk: true)], now: now)
        XCTAssertEqual(two.first?.weak, false, "two tries are not enough")
        let three = ToneCarry.contexts([o(3, inChunk: false), o(2, inChunk: true), o(1, inChunk: false)], now: now)
        let c = try XCTUnwrap(three.first)
        XCTAssertTrue(c.weak)
        XCTAssertEqual(c.tries, 3)
        XCTAssertEqual(c.breaks, 2)
        XCTAssertEqual(c.target.key, "<2-1")
        XCTAssertFalse(c.example.inChunk, "the practice starts from a broken try")
        let unknownAlone = ToneCarry.contexts([o(3, inChunk: false, alone: nil), o(2, inChunk: false, alone: false)], now: now)
        XCTAssertTrue(unknownAlone.isEmpty, "only words said right alone count")
        let old = ToneCarry.contexts([o(61 * 24 * 60, inChunk: false)], now: now)
        XCTAssertTrue(old.isEmpty, "older than the window")
    }

    func testTheReviewsOwnTriesGiveTheSameObservations() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let day: TimeInterval = 86_400
        let classmate = source("同學", "tóng xué", chunks: [phrase("同學說", "tóng xué shuō")]) // l10n-ignore
        let stopped = PronunciationHistory.Mark(kind: PronunciationHistory.Mark.heardTone, syllable: 1, tone: 2, heard: "3")
        let other = PronunciationHistory.Mark(kind: PronunciationHistory.Mark.heardOther)
        let history: [String: [PronunciationHistory.Attempt]] = [
            "同學": [ // l10n-ignore
                PronunciationHistory.Attempt(at: now - 3 * day, score: 80, source: .review, passed: true, marks: []),
                PronunciationHistory.Attempt(at: now - 2 * day, score: 82, source: .review, passed: true, marks: []),
            ],
            "同學說": [ // l10n-ignore
                PronunciationHistory.Attempt(at: now - day, score: 60, source: .review, passed: false, marks: [stopped]),
                PronunciationHistory.Attempt(at: now - day / 2, score: 85, source: .review, passed: true, marks: []),
                PronunciationHistory.Attempt(at: now - day / 3, score: 40, source: .review, passed: false, marks: [other]),
                PronunciationHistory.Attempt(at: now - day / 4, score: 70, marks: []), // not through the gate
            ],
        ]
        let obs = ToneCarry.observations(history: history, sources: [classmate], now: now)
        XCTAssertEqual(obs.count, 2, "学 only (同 gets no new neighbour); the other-word try and the ungated one say nothing")
        XCTAssertTrue(obs.allSatisfy { $0.syllable == 1 && $0.after == 1 && $0.alone == true && $0.fromReview })
        XCTAssertEqual(obs.filter { !$0.inChunk }.map(\.heard), [3])
        XCTAssertTrue(ToneCarry.observations(history: ["同學說": history["同學說"]!], sources: [classmate], now: now).isEmpty, // l10n-ignore
                      "no tries of the word alone: nothing to compare with")
    }

    func testAPitchStopKeepsTheSyllableItBrokeOn() throws {
        let word = try word("同學", "tóng xué") // l10n-ignore
        let slip = try XCTUnwrap(ToneSlip.make(word: word, syllable: 1, heard: 3))
        let gate = SpeakGate.Check(reason: .pitch(syllable: 1), score: 60, slip: slip)
        let v = SpeakVerdict(score: nil, heard: .unavailable, take: [], trace: [])
        let marks = PronunciationHistory.marks(word, verdict: v, gate: gate)
        XCTAssertTrue(marks.contains { $0.kind == PronunciationHistory.Mark.heardTone && $0.syllable == 1 && $0.heard == "3" })
    }

    func testObservationsAreKeptNewestOnly() {
        let at = Date(timeIntervalSince1970: 2_000_000_000)
        let many = (0..<(ToneCarry.kept + 5)).map { i in
            ToneCarry.Observation(at: at.addingTimeInterval(Double(i)), headword: "a", chunk: "b", syllable: 0, tone: 1,
                                  before: 1, after: 0, alone: true, inChunk: true, heard: nil, chunkSyllable: 1)
        }
        let kept = ToneCarry.adding(Array(many.suffix(10)), to: Array(many.prefix(many.count - 10)))
        XCTAssertEqual(kept.count, ToneCarry.kept)
        XCTAssertEqual(kept.last?.at, many.last?.at)
    }
}
