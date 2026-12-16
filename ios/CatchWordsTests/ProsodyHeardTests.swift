import XCTest
@testable import CatchWords

/// The score set by what a Taiwanese ear hears (`ProsodyScore.heard`): a tone the judge hears as the one wanted is
/// never a pitch fix, one it does not hear is always one (`tools/pronunciation-lab/native_bands.py`).
final class ProsodyHeardTests: XCTestCase {
    func row(height: Double, movement: Double) -> ProsodyScore.Syllable {
        ProsodyScore.Syllable(
            total: ProsodyScore.syllableTotal(height: height, movement: movement, length: 1, loudness: 1),
            height: height, movement: movement, length: 1, loudness: 1, heightDiff: height < 1 ? -0.8 : 0,
            slope: 0.2, refSlope: 1.2, lengthDiff: 0, loudnessDiff: 0)
    }

    func part(_ s: ProsodyScore.Syllable) -> Double {
        let w = ProsodyScore.weights
        return (w.height * s.height + w.movement * s.movement) / (w.height + w.movement)
    }

    func testAToneHeardRightIsNeverAFixAndOneHeardWrongAlwaysIs() {
        // 學校 (2-4): the band calls 學 off, the judge hears a 2nd; the band takes 校, the judge hears a 1st.
        let score = ProsodyScore.summed([row(height: 0.4, movement: 0.7), row(height: 1, movement: 0.95)], nativeSeconds: 0.6)
        let surface = ToneSandhi.surface(Array("學校"), tones: [2, 4]) // l10n-ignore
        let tones = [ToneJudge.Syllable(wanted: 0.6, heard: 2, heardChance: 0.6),
                     ToneJudge.Syllable(wanted: 0.03, heard: 1, heardChance: 0.9)]
        let heard = ProsodyScore.heard(score, tones: tones, surface: surface, nativeSeconds: 0.6)
        XCTAssertGreaterThanOrEqual(part(heard.syllables[0]), SpeakDiagnosis.pitchOK)
        XCTAssertEqual(heard.syllables[0].height, ProsodyScore.lift(0.4), accuracy: 1e-9)
        XCTAssertEqual(heard.syllables[0].movement, ProsodyScore.lift(0.7), accuracy: 1e-9)
        XCTAssertLessThan(heard.syllables[0].height, heard.syllables[0].movement, "the height is still the bigger loss")
        XCTAssertLessThan(part(heard.syllables[1]), SpeakDiagnosis.pitchOK)
        XCTAssertEqual(part(heard.syllables[1]), 0.5 + 0.28 * 0.03 / ProsodyScore.heardLine, accuracy: 1e-9)
        XCTAssertLessThan(heard.syllables[1].total, score.syllables[1].total)
        XCTAssertEqual(heard.total, Int((Double(heard.syllables[0].total + heard.syllables[1].total) / 2).rounded()))
    }

    /// What the result shows: only the syllable the judge did not hear gets a pitch fix.
    func testTheFixesFollowTheJudge() {
        let score = ProsodyScore.summed([row(height: 0.4, movement: 0.7), row(height: 1, movement: 0.95)], nativeSeconds: 0.6)
        let word = WordTones(headword: "學校", syllables: [ // l10n-ignore
            .init(char: "學", pinyin: "xué", tone: 2), .init(char: "校", pinyin: "xiào", tone: 4), // l10n-ignore
        ])
        let surface = ToneSandhi.surface(word)
        let tones = [ToneJudge.Syllable(wanted: 0.6, heard: 2, heardChance: 0.6),
                     ToneJudge.Syllable(wanted: 0.03, heard: 1, heardChance: 0.9)]
        let heard = ProsodyScore.heard(score, tones: tones, surface: surface, nativeSeconds: 0.6)
        let syl = NormalizedSyllable(levels: Array(repeating: 3, count: 10), loudness: Array(repeating: -6, count: 10),
                                     share: 0.5, duration: 0.25, meanLoudness: -6, start: 0, end: 0.25)
        let band = ProsodyBand([[syl, syl]])!
        let pitchFixes = SpeakDiagnosis.make(take: [syl, syl], band: band, score: heard, word: word).issues
            .filter { $0.skill == .tone || $0.skill == .sandhi }
        XCTAssertEqual(pitchFixes.compactMap(\.syllable), [1])
    }

    func testTheJudgeLeavesWhatItIsNotSureOf() {
        // 水果嗎 (3-3-5 → 2-3-5): the first syllable is a change natives make; 嗎 is light.
        let score = ProsodyScore.summed([row(height: 0.3, movement: 0.4), row(height: 0.4, movement: 0.4),
                                         row(height: 0.3, movement: 0.3)], nativeSeconds: 0.8)
        let surface = ToneSandhi.surface(Array("水果嗎"), tones: [3, 3, 5]) // l10n-ignore
        let tones = Array(repeating: ToneJudge.Syllable(wanted: 0.9, heard: 3, heardChance: 0.9), count: 3)
        let heard = ProsodyScore.heard(score, tones: tones, surface: surface, nativeSeconds: 0.8)
        XCTAssertEqual(heard.syllables[0], score.syllables[0])
        XCTAssertGreaterThanOrEqual(part(heard.syllables[1]), SpeakDiagnosis.pitchOK)
        XCTAssertEqual(heard.syllables[2], score.syllables[2])
        // Without the judge (no ToneJudge.json, or counts that do not match) the band's score stands.
        XCTAssertEqual(ProsodyScore.heard(score, tones: [], surface: surface, nativeSeconds: 0.8), score)
    }

    func testAToneHeardRightAndInTheBandStaysNearTheBand() {
        let score = ProsodyScore.summed([row(height: 0.95, movement: 0.9)], nativeSeconds: 0.4)
        let surface = ToneSandhi.surface(Array("書"), tones: [1]) // l10n-ignore
        let heard = ProsodyScore.heard(score, tones: [ToneJudge.Syllable(wanted: 0.97, heard: 1, heardChance: 0.97)],
                                       surface: surface, nativeSeconds: 0.4)
        XCTAssertEqual(heard.syllables[0].height, 0.9625, accuracy: 1e-9)
        XCTAssertEqual(heard.syllables[0].movement, 0.925, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(abs(heard.total - score.total), 3)
        XCTAssertEqual(ProsodyScore.lift(1), 1, accuracy: 1e-9)
    }

    /// Getting closer to the natives never shows less: the syllable's score only goes up as the band's height and
    /// movement go up, under the fix line, across it and over it, and as the judge's chance goes up across its line.
    func testTheScoreNeverFallsAsThePitchGetsCloser() {
        let surface = ToneSandhi.surface(Array("茶"), tones: [2]) // l10n-ignore
        func total(_ x: Double, chance: Double) -> Int {
            let score = ProsodyScore.summed([row(height: x, movement: x)], nativeSeconds: 0.4)
            return ProsodyScore.heard(score, tones: [ToneJudge.Syllable(wanted: chance, heard: 2, heardChance: chance)],
                                      surface: surface, nativeSeconds: 0.4).syllables[0].total
        }
        let steps = stride(from: 0.0, through: 1.0, by: 0.01).map { $0 }
        for chance in [0.0, 0.1, 0.19, 0.2, 0.6, 1.0] {
            let totals = steps.map { total($0, chance: chance) }
            XCTAssertEqual(totals, totals.sorted(), "chance \(chance)")
        }
        for x in steps {
            let byChance = [0.0, 0.05, 0.1, 0.19, 0.2, 0.5, 1.0].map { total(x, chance: $0) }
            XCTAssertEqual(byChance, byChance.sorted(), "pitch \(x)")
        }
        let under = ProsodyScore.summed([row(height: 0.79, movement: 0.79)], nativeSeconds: 0.4)
        let lifted = ProsodyScore.heard(under, tones: [ToneJudge.Syllable(wanted: 0.5, heard: 2, heardChance: 0.5)],
                                        surface: surface, nativeSeconds: 0.4).syllables[0]
        XCTAssertGreaterThanOrEqual(part(lifted), SpeakDiagnosis.pitchOK)
    }
}
