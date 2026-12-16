import XCTest
@testable import CatchWords

/// 発音ラボの「音を変える」: one consonant or vowel of a word said on purpose as another, the tones kept.
final class SoundChangePlanTests: XCTestCase {
    /// Pinyin syllables → (initial, final): y/w folded into the final, ü after j/q/x, the buzzed i apart.
    func testSplit() {
        XCTAssertEqual(SoundChangePlan.split("zhi").initial, "zh")
        XCTAssertEqual(SoundChangePlan.split("zhi").final, "-i")
        XCTAssertEqual(SoundChangePlan.split("ju").final, "ü")
        XCTAssertEqual(SoundChangePlan.split("yuan").final, "üan")
        XCTAssertNil(SoundChangePlan.split("yuan").initial)
        XCTAssertEqual(SoundChangePlan.split("wen").final, "un")
        XCTAssertEqual(SoundChangePlan.split("ping").initial, "p")
        XCTAssertEqual(SoundChangePlan.split("ping").final, "ing")
    }

    /// Only spellings Mandarin writes: zh + -i → zhi, j + u → nil (ju is jü), no initial + ü → yu.
    func testCompose() {
        XCTAssertEqual(SoundChangePlan.compose("z", "-i"), "zi")
        XCTAssertNil(SoundChangePlan.compose("b", "-i"))
        XCTAssertNil(SoundChangePlan.compose("j", "u"))
        XCTAssertEqual(SoundChangePlan.compose("j", "ü"), "ju")
        XCTAssertEqual(SoundChangePlan.compose(nil, "ü"), "yu")
        XCTAssertEqual(SoundChangePlan.compose(nil, "u"), "wu")
        XCTAssertEqual(SoundChangePlan.compose("p", "in"), "pin")
    }

    /// 知道: zh → z / ch and d → t; the buzzed i never becomes another vowel.
    func testVariantsOfZhidao() {
        let all = SoundChangePlan.variants(zhuyin: "ㄓ ㄉㄠˋ", count: 2)
        XCTAssertFalse(all.isEmpty)
        XCTAssertTrue(all.contains(SoundChange(syllable: 0, part: .initial, from: "zh", to: "z")))
        XCTAssertTrue(all.contains(SoundChange(syllable: 1, part: .initial, from: "d", to: "t")))
        XCTAssertFalse(all.contains { $0.syllable == 0 && $0.part == .final })
        XCTAssertTrue(all.allSatisfy { SoundChangePlan.zhuyin("ㄓ ㄉㄠˋ", count: 2, change: $0) != nil })
    }

    /// The change keeps the tones: 知道 + zh → z = 「ㄗ ㄉㄠˋ」, 蘋果 + ing → in = 「ㄆㄧㄣˊ ㄍㄨㄛˇ」.
    func testChangedZhuyinKeepsTones() {
        XCTAssertEqual(SoundChangePlan.zhuyin("ㄓ ㄉㄠˋ", count: 2,
                                             change: SoundChange(syllable: 0, part: .initial, from: "zh", to: "z")),
                       "ㄗ ㄉㄠˋ")
        XCTAssertEqual(SoundChangePlan.zhuyin("ㄆㄧㄥˊ ㄍㄨㄛˇ", count: 2,
                                             change: SoundChange(syllable: 0, part: .final, from: "ing", to: "in")),
                       "ㄆㄧㄣˊ ㄍㄨㄛˇ")
        // A change that does not fit the syllable (the word has no zh there) gives nothing.
        XCTAssertNil(SoundChangePlan.zhuyin("ㄆㄧㄥˊ ㄍㄨㄛˇ", count: 2,
                                           change: SoundChange(syllable: 0, part: .initial, from: "zh", to: "z")))
    }

    /// ü said as u or i: 綠 lǜ → lù / lì; 去 qù → qì only (qu is already qü).
    func testUmlaut() {
        let lv = SoundChangePlan.variants(zhuyin: "ㄌㄩˋ", count: 1).filter { $0.part == .final }
        XCTAssertEqual(Set(lv.map(\.to)), ["u", "i"])
        let qu = SoundChangePlan.variants(zhuyin: "ㄑㄩˋ", count: 1).filter { $0.part == .final }
        XCTAssertEqual(qu.map(\.to), ["i"])
        XCTAssertEqual(SoundChangePlan.zhuyin("ㄑㄩˋ", count: 1, change: qu[0]), "ㄑㄧˋ")
    }

    /// The next change: one not yet recorded by this speaker, then round-robin; 「別の変え方」 skips the shown one.
    func testNextRoundRobin() {
        let all = SoundChangePlan.variants(zhuyin: "ㄓ ㄉㄠˋ", count: 2)
        XCTAssertEqual(SoundChangePlan.next(zhuyin: "ㄓ ㄉㄠˋ", count: 2, recorded: []), all.first)
        XCTAssertEqual(SoundChangePlan.next(zhuyin: "ㄓ ㄉㄠˋ", count: 2, recorded: [], skipping: all[0]), all[1])
        XCTAssertNotNil(SoundChangePlan.next(zhuyin: "ㄓ ㄉㄠˋ", count: 2, recorded: all))
        XCTAssertNil(SoundChangePlan.next(zhuyin: nil, count: 2, recorded: []))
    }

    /// A sound change is never a right reading and stays out of the tone table.
    func testSoundTakeIsNotCorrect() {
        let change = SoundChange(syllable: 0, part: .initial, from: "zh", to: "z")
        let take = LabTake(id: UUID(), at: Date(), speaker: "A", gender: "female", headword: "知道", zhuyin: "ㄓ ㄉㄠˋ", // l10n-ignore
                           correctTones: [1, 4], saidTones: [1, 4], range: SpeakerRange(low: 0, high: 10),
                           take: ProsodyTake(syllables: [], pitchPercentiles: [0, 0, 0]), heard: nil, heardBy: nil,
                           sound: change)
        XCTAssertFalse(take.isCorrect)
        XCTAssertTrue(take.isSoundChange)
        XCTAssertEqual(take.saidZhuyin, "ㄗ ㄉㄠˋ")
        XCTAssertTrue(LabEvaluation.evaluate([take], aiBands: [:]).results.isEmpty)
    }

    /// A take without a sound change writes no `sound` key, so takes saved before the field existed still read.
    func testCodable() throws {
        let plain = LabTake(id: UUID(), at: Date(), speaker: "A", gender: "male", headword: "知道", zhuyin: "ㄓ ㄉㄠˋ", // l10n-ignore
                            correctTones: [1, 4], saidTones: [1, 4], range: SpeakerRange(low: 0, high: 10),
                            take: ProsodyTake(syllables: [], pitchPercentiles: [0, 0, 0]), heard: nil, heardBy: nil)
        let data = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"sound\""))
        XCTAssertNil(try JSONDecoder().decode(LabTake.self, from: data).sound)
        var changed = plain
        changed.sound = SoundChange(syllable: 1, part: .initial, from: "d", to: "t")
        let back = try JSONDecoder().decode(LabTake.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(back.sound, changed.sound)
    }
}
