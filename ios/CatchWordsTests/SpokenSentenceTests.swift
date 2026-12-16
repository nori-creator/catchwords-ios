import XCTest
@testable import CatchWords

/// A sentence said in the learning mode, scored (owner 2026-12-09): the stretches the tones are judged in, the scale
/// next to natives' sentences, what is pointed at, the one number (ネイティブ度), and what is kept for the hexagon.
final class SpokenSentenceTests: XCTestCase {
    private func word(_ text: String, _ pinyin: String) throws -> WordTones {
        try XCTUnwrap(WordTones.make(headword: text, zhuyin: nil, pinyin: pinyin, longest: 40))
    }

    private func sound(_ part: PhoneEar.Part, wanted: String, heard: String, logP: Double, line: Double? = -3,
                       heardP: Double = 0.9) -> PhoneEar.Verdict {
        PhoneEar.Verdict(part: part, wanted: wanted, logP: logP, line: line, heard: heard, heardP: heardP)
    }

    private func syllable(_ char: String, tone: Int = 1, chance: Double? = nil, heard: Int? = nil,
                          sounds: [PhoneEar.Verdict] = []) -> SentenceSyllable {
        SentenceSyllable(char: char, pinyin: "a", tone: tone, said: tone, start: 0, end: 0.2, toneChance: chance,
                         toneHeard: heard, sounds: sounds)
    }

    // MARK: - The stretches

    func testASentenceIsJudgedInStretchesOfThree() {
        XCTAssertEqual(SentenceEar.stretches(8).map { [$0.from, $0.to] }, [[0, 3], [3, 6], [6, 8]])
        XCTAssertEqual(SentenceEar.stretches(3).map { [$0.from, $0.to] }, [[0, 3]])
        XCTAssertEqual(SentenceEar.stretches(1).map { [$0.from, $0.to] }, [[0, 1]])
        XCTAssertTrue(SentenceEar.stretches(0).isEmpty)
    }

    func testAStopEndsARunAndAStretchIsNotCutAcrossIt() {
        // 7 syllables of 0.2 s; a stop of 0.3 s after the 2nd and one of 0.05 s (not a stop) after the 4th.
        var times: [(start: Double, end: Double)] = []
        var t = 0.1
        for k in 0..<7 {
            times.append((start: t, end: t + 0.2))
            t += 0.2 + (k == 1 ? 0.3 : k == 3 ? 0.05 : 0)
        }
        let runs = SentenceEar.runs(times)
        XCTAssertEqual(runs.map { [$0.from, $0.to] }, [[0, 2], [2, 7]])
        let stretches = SentenceEar.stretches(runs)
        XCTAssertEqual(stretches.map { [$0.from, $0.to] }, [[0, 2], [2, 5], [5, 7]])
        XCTAssertEqual(stretches.map(\.last), [true, false, true], "the tone after a stretch counts only inside its run")
        XCTAssertEqual(SentenceEar.runs([(start: 0, end: 0.2)]).map { [$0.from, $0.to] }, [[0, 1]])
        XCTAssertTrue(SentenceEar.runs([]).isEmpty)
        // A silence of exactly the line ends the run.
        XCTAssertEqual(SentenceEar.runs([(start: 0, end: 0.2), (start: 0.2 + SentenceEar.runGap, end: 0.5)]).count, 2)
    }

    func testAStretchIsCutAsAWordSaidAlone() {
        let samples = [Float](repeating: 1, count: 16_000)
        let cut = SentenceEar.cut(samples, from: 0.25, to: 0.5)
        let pad = Int(SentenceEar.pad * 16_000)
        XCTAssertEqual(cut.count, 4_000 + 2 * pad)
        XCTAssertEqual(cut[0], 0)
        XCTAssertEqual(cut[pad - 1], 0)
        XCTAssertEqual(cut[pad], 0, accuracy: 1e-6, "faded in")
        XCTAssertEqual(cut[pad + 2_000], 1, accuracy: 1e-6)
        XCTAssertEqual(cut[pad + 3_999], 0, accuracy: 1e-6, "faded out")
        XCTAssertEqual(cut[cut.count - 1], 0)
        XCTAssertTrue(SentenceEar.cut(samples, from: 0.5, to: 0.5).isEmpty)
        XCTAssertEqual(SentenceEar.cut(samples, from: 0.9, to: 3).count, 1_600 + 2 * pad, "kept inside the recording")
    }

    // MARK: - The scale

    func testTheScaleRunsFromTheLowestLearnersToNatives() {
        typealias Step = SentenceAccuracyNorms.Step
        let scale = [Step(value: -3, score: 0), Step(value: -2, score: 40), Step(value: -1, score: 80),
                     Step(value: -0.5, score: 100)]
        XCTAssertEqual(SentenceAccuracyNorms.score(-0.5, scale), 100)
        XCTAssertEqual(SentenceAccuracyNorms.score(-0.1, scale), 100)
        XCTAssertEqual(SentenceAccuracyNorms.score(-1, scale), 80)
        XCTAssertEqual(SentenceAccuracyNorms.score(-0.75, scale), 90)
        XCTAssertEqual(SentenceAccuracyNorms.score(-1.5, scale), 60)
        XCTAssertEqual(SentenceAccuracyNorms.score(-2.5, scale), 20)
        XCTAssertEqual(SentenceAccuracyNorms.score(-3, scale), 0)
        XCTAssertEqual(SentenceAccuracyNorms.score(-9, scale), 0)
        XCTAssertEqual(SentenceAccuracyNorms.score(-1, []), 0)
        for scale in [SentenceAccuracyNorms.tone, SentenceAccuracyNorms.initial, SentenceAccuracyNorms.final] {
            XCTAssertEqual(scale.first?.score, 0)
            XCTAssertEqual(scale.last?.score, 100, "the natives' own sentences")
            for k in 1..<scale.count {
                XCTAssertLessThan(scale[k - 1].value, scale[k].value)
                XCTAssertLessThan(scale[k - 1].score, scale[k].score)
            }
            var last = -1
            for step in 0...45 {
                let score = SentenceAccuracyNorms.score((scale.first?.value ?? 0) - 0.5 + Double(step) * 0.1, scale)
                XCTAssertGreaterThanOrEqual(score, last)
                last = score
            }
            XCTAssertEqual(last, 100)
        }
        // Where the teachers' ratings fall (the medians of real learners' sentences rated about 4 and about 3).
        XCTAssertEqual(SentenceAccuracyNorms.score(-1.46, SentenceAccuracyNorms.tone), 80)
        XCTAssertEqual(SentenceAccuracyNorms.score(-1.86, SentenceAccuracyNorms.tone), 60)
        XCTAssertEqual(SentenceAccuracyNorms.score(-0.49, SentenceAccuracyNorms.initial), 60)
        XCTAssertEqual(SentenceAccuracyNorms.score(-1.13, SentenceAccuracyNorms.final), 40)
    }

    // MARK: - What is pointed at

    func testASoundHeardAsAnotherComesBeforeAToneUnderTheLine() {
        let named = sound(.initial, wanted: "t", heard: "d", logP: -6)
        let fine = sound(.initial, wanted: "t", heard: "t", logP: -0.1)
        let taiwan = sound(.initial, wanted: "zh", heard: "z", logP: -6)
        XCTAssertTrue(named.named)
        XCTAssertFalse(taiwan.named, "zh said as z is not a mistake in Taiwan")
        let accuracy = SentenceAccuracy(syllables: [
            syllable("a", chance: 0.015, heard: 2),          // l10n-ignore
            syllable("b", chance: 0.9, heard: 1, sounds: [fine]),
            syllable("c", chance: 0.6, heard: 1, sounds: [named]),
            syllable("d", chance: 0.001, heard: 4, sounds: [taiwan]),
            syllable("e", chance: nil),
        ], toneMean: -1, initialMean: -1, finalMean: nil)
        XCTAssertEqual(accuracy.marked, [2, 3, 0])
        XCTAssertTrue(accuracy.syllables[0].toneOff)
        XCTAssertFalse(accuracy.syllables[1].toneOff)
        XCTAssertFalse(accuracy.syllables[4].toneOff, "a tone not judged is not marked")
        XCTAssertNotNil(accuracy.tone)
        XCTAssertNotNil(accuracy.consonant)
        XCTAssertNil(accuracy.vowel)
        XCTAssertEqual(accuracy.sound, accuracy.consonant)
    }

    func testWithoutTheJudgesTheSyllablesStillHaveTheirPlaces() throws {
        let w = try word("我想喝咖啡", "wǒ xiǎng hē kā fēi") // l10n-ignore
        let starts = [0.2, 0.4, 0.62, 0.9, 1.1], ends = [0.4, 0.62, 0.8, 1.1, 1.35]
        let times = zip(starts, ends).map { (start: $0, end: $1) }
        let got = try XCTUnwrap(SentenceEar.judge(samples: [Float](repeating: 0, count: 24_000), frames: [],
                                                  times: times, word: w, range: nil, phone: nil, toneJudge: nil))
        XCTAssertEqual(got.syllables.count, 5)
        XCTAssertEqual(got.syllables.map(\.start), starts)
        XCTAssertEqual(got.syllables.map(\.end), ends, "a stop inside the sentence belongs to no syllable")
        XCTAssertNil(got.tone)
        XCTAssertNil(got.sound)
        XCTAssertTrue(got.marked.isEmpty)
        // The places must be the sentence's.
        XCTAssertNil(SentenceEar.judge(samples: [], frames: [], times: [(start: 0, end: 1)], word: w, range: nil,
                                       phone: nil, toneJudge: nil))
    }

    // MARK: - The one number

    func testNativenessWeighsHowRightItSoundsOverHowFluent() {
        let all = SentenceResultPlan.Elements(understood: 100, pauses: 100, speed: 100, tone: 100, sound: 100)
        XCTAssertTrue(all.hasAccuracy)
        XCTAssertEqual(SentenceResultPlan.total(all), 100)
        // 0.20 × 80 + 0.25 × 50 + 0.25 × 70 + 0.15 × 40 + 0.15 × 60 = 61
        XCTAssertEqual(SentenceResultPlan.total(.init(understood: 80, pauses: 60, speed: 40, tone: 50, sound: 70)), 61)
        // What was not measured leaves the weights of the rest: (12.5 + 17.5 + 6 + 9) / 0.8 = 56.25
        XCTAssertEqual(SentenceResultPlan.total(.init(understood: nil, pauses: 60, speed: 40, tone: 50, sound: 70)), 56)
        // (16 + 12.5 + 6 + 9) / 0.75 = 58
        XCTAssertEqual(SentenceResultPlan.total(.init(understood: 80, pauses: 60, speed: 40, tone: 50, sound: nil)), 58)
        let w = SentenceResultPlan.weights
        XCTAssertEqual(w.understood + w.tone + w.sound + w.speed + w.pauses, 1, accuracy: 1e-9)
        // Without the tones and sounds: the plain mean, as before.
        let plain = SentenceResultPlan.Elements(understood: 82, pauses: 50, speed: 67)
        XCTAssertFalse(plain.hasAccuracy)
        XCTAssertEqual(SentenceResultPlan.total(plain), 66)
    }

    // MARK: - What is kept

    private func said(accuracy: SentenceAccuracy?) -> SpokenSentence {
        SpokenSentence(text: "我想喝咖啡", free: false, heard: "我想喝咖啡", share: 1, understood: .yes, // l10n-ignore
                       prosody: SentenceProsody(rate: 4, pauses: 0, syllables: 5, range: 8, start: 0.2, end: 1.4),
                       accuracy: accuracy)
    }

    func testOnlyNumbersAreKeptAndOnlyWithTheTonesAndSounds() throws {
        XCTAssertNil(said(accuracy: nil).entry(source: .preview))
        XCTAssertFalse(said(accuracy: nil).isNative)
        let right = sound(.final, wanted: "a", heard: "a", logP: -0.1)
        let close = sound(.final, wanted: "a", heard: "a", logP: -5)
        let other = sound(.initial, wanted: "t", heard: "d", logP: -6)
        let accuracy = SentenceAccuracy(syllables: [
            syllable("a", chance: 0.9, sounds: [right]),      // l10n-ignore
            syllable("b", chance: 0.1, sounds: [close]),
            syllable("c", chance: 0.01, sounds: [other]),
            syllable("d", chance: nil),
            // a 3rd before a 3rd, said as the 2nd natives say there: 変調, not 声調
            SentenceSyllable(char: "e", pinyin: "a", tone: 3, said: 2, start: 0, end: 0.2, toneChance: 0.3),
        ], toneMean: -1.2, initialMean: -1, finalMean: -0.4)
        let s = said(accuracy: accuracy)
        XCTAssertTrue(s.isNative)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let e = try XCTUnwrap(s.entry(source: .preview, at: at))
        XCTAssertEqual(e.at, at)
        XCTAssertEqual(e.source, "preview")
        XCTAssertEqual(e.total, s.total)
        XCTAssertEqual(e.parts.map(\.tone), [100, 70, 35, nil, nil])
        XCTAssertEqual(e.parts.map(\.vowel), [100, 70, nil, nil, nil])
        XCTAssertEqual(e.parts.map(\.consonant), [nil, nil, 35, nil, nil])
        XCTAssertEqual(e.parts.map(\.sandhi), [nil, nil, nil, nil, 70])
        // It reads back as it was written.
        let data = try JSONEncoder().encode([e])
        XCTAssertEqual(try JSONDecoder().decode([SentenceHistory.Entry].self, from: data), [e])
    }

    func testTheSentencesSaidFeedTheHexagon() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let parts = [SentenceHistory.Part(tone: 100, consonant: 70, vowel: 100),
                     SentenceHistory.Part(tone: nil, sandhi: 70, consonant: nil, vowel: 35)]
        let entry = SentenceHistory.Entry(at: now.addingTimeInterval(-3_600), source: "review", total: 80, speed: 90,
                                          pauses: 60, parts: parts)
        let old = SentenceHistory.Entry(at: now.addingTimeInterval(-30 * 86_400), source: "review", total: 10, speed: 0,
                                        pauses: 0, parts: parts)
        let got = PronunciationSkills.samples([:], sentences: [entry, old], from: now.addingTimeInterval(-7 * 86_400),
                                              to: now)
        XCTAssertEqual(got[.tone], [100])
        XCTAssertEqual(got[.sandhi], [70])
        XCTAssertEqual(got[.consonant], [70])
        XCTAssertEqual(got[.vowel], [100, 35])
        XCTAssertEqual(got[.rhythm], [75, 75], "the sentence's speed and pauses, once per syllable")
        XCTAssertNil(got[.stress])
    }
}
