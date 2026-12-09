import XCTest
@testable import CatchWords

/// 発音チェック (docs/pronunciation-coach.md): the pitch tracker, the syllable cutting, the speaker's own scale and the
/// score, on synthetic voices — a buzz with harmonics whose pitch follows a tone, the way the algorithm was first tried.
final class PronunciationTests: XCTestCase {
    // MARK: - Synthetic voices

    /// One syllable: its pitch from level to level on a speaker's range, how long, how loud, and a voiceless consonant
    /// (noise) before it.
    struct Syl {
        var levels: [Double]
        var seconds: Double
        var gainDb: Double = 0
        var noiseBefore: Double = 0.06
        var gapAfter: Double = 0.03
    }

    static let tones: [Int: [Double]] = [
        1: [4.6, 4.6, 4.5], 2: [2.8, 3.0, 3.8, 4.5], 3: [2.0, 1.4, 1.1, 1.2], 4: [4.8, 4.0, 2.6, 1.4], 5: [2.5, 2.3],
    ]
    static let lengths: [Int: Double] = [1: 0.26, 2: 0.28, 3: 0.33, 4: 0.22, 5: 0.15]
    static let gains: [Int: Double] = [1: 0, 2: 0, 3: -4, 4: 2, 5: -6]

    func word(_ tones: [Int], low: Double, high: Double, slower: Double = 1, seed: UInt64 = 1) -> [Float] {
        synth(tones.map { Syl(levels: Self.tones[$0]!, seconds: Self.lengths[$0]! * slower, gainDb: Self.gains[$0]!) },
              low: low, high: high, seed: seed)
    }

    func synth(_ syllables: [Syl], low: Double, high: Double, seed: UInt64 = 1) -> [Float] {
        var rng = SplitMix(seed: seed)
        let sr = PitchTracker.sampleRate
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(low), high: ProsodyAnalyzer.semitones(high))
        var out = [Float](repeating: 0, count: Int(0.15 * sr))
        for s in syllables {
            for _ in 0..<Int(s.noiseBefore * sr) { out.append(Float(rng.gaussian() * 0.02)) }
            let n = Int(s.seconds * sr)
            var phase = 0.0
            for i in 0..<n {
                let t = Double(i) / Double(max(1, n - 1))
                let level = Self.interpolate(s.levels, at: t)
                let hz = ProsodyAnalyzer.hertz(range.semitones(atLevel: level))
                phase += 2 * Double.pi * hz / sr
                var v = 0.0
                for h in 1...7 { v += 0.6 / Double(h) * sin(Double(h) * phase) }
                let envelope = pow(sin(Double.pi * t), 0.5) * pow(10, s.gainDb / 20)
                out.append(Float(v * envelope * 0.3))
            }
            out.append(contentsOf: [Float](repeating: 0, count: Int(s.gapAfter * sr)))
        }
        out.append(contentsOf: [Float](repeating: 0, count: Int(0.2 * sr)))
        return out.map { $0 + Float(rng.gaussian() * 0.001) }
    }

    static func interpolate(_ v: [Double], at t: Double) -> Double {
        guard v.count > 1 else { return v[0] }
        let x = t * Double(v.count - 1)
        let i = min(v.count - 2, Int(x))
        return v[i] + (v[i + 1] - v[i]) * (x - Double(i))
    }

    /// A small deterministic generator (the tests must not change from run to run).
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func gaussian() -> Double {
            let u = max(uniform(), 1e-12), v = uniform()
            return (-2 * log(u)).squareRoot() * cos(2 * Double.pi * v)
        }
    }

    // MARK: - Pitch

    func testTracksASteadyVoice() {
        for hz in [90.0, 150.0, 300.0] {
            let sr = PitchTracker.sampleRate
            let samples: [Float] = (0..<Int(0.5 * sr)).map { i in
                let p = 2 * Double.pi * hz * Double(i) / sr
                return Float(0.3 * (sin(p) + 0.5 * sin(2 * p) + 0.3 * sin(3 * p)))
            }
            let found = PitchTracker.frames(samples).compactMap(\.f0).sorted()
            XCTAssertGreaterThan(found.count, 30)
            XCTAssertEqual(found[found.count / 2], hz, accuracy: hz * 0.02, "\(hz) Hz")
        }
    }

    func testSilenceHasNoPitch() {
        let quiet = [Float](repeating: 0, count: 8000)
        XCTAssertTrue(ProsodyAnalyzer.track(PitchTracker.frames(quiet)).allSatisfy { $0 == nil })
        XCTAssertNil(ProsodyAnalyzer.analyze(quiet, syllables: 1))
    }

    // MARK: - Syllables

    func testCutsARisingThenFallingWordIntoTwo() throws {
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(100), high: ProsodyAnalyzer.semitones(200))
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(word([2, 4], low: 100, high: 200), syllables: 2))
        let s = NormalizedSyllable.make(take, range: range)
        XCTAssertEqual(s.count, 2)
        XCTAssertGreaterThan(s[0].slope, 1, "the 2nd tone rises")
        XCTAssertLessThan(s[1].slope, -2, "the 4th tone falls")
        XCTAssertEqual(s[0].levels.first ?? 0, 2.9, accuracy: 0.4)
        XCTAssertEqual(s[1].levels.last ?? 0, 1.5, accuracy: 0.4)
    }

    func testAFourthToneAfterALowThirdIsNotFoldedAnOctave() throws {
        // The jump from a low 3rd to a high 4th is about an octave for a wide voice: across the gap it is real.
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(80), high: ProsodyAnalyzer.semitones(180))
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(word([3, 4], low: 85, high: 170), syllables: 2))
        let s = NormalizedSyllable.make(take, range: range)
        XCTAssertGreaterThan(s[1].levels[0], 3.8)
    }

    func testCutsAWordWithoutAGapAtTheLoudnessDip() throws {
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(
            synth([Syl(levels: [4.6, 4.6], seconds: 0.28, noiseBefore: 0, gapAfter: 0),
                   Syl(levels: [2.4, 2.0], seconds: 0.2, gainDb: -6, noiseBefore: 0)],
                  low: 180, high: 360),
            syllables: 2))
        XCTAssertEqual(take.syllables.count, 2)
        XCTAssertGreaterThan(take.syllables[0].duration, take.syllables[1].duration)
    }

    // MARK: - Speaker's own scale and the score

    func band(_ tones: [Int]) -> ProsodyBand? {
        let speakers: [(Double, Double, Double, Double)] = [(180, 360, 170, 380), (95, 190, 90, 200), (120, 250, 115, 260)]
        let takes = speakers.enumerated().compactMap { i, v -> [NormalizedSyllable]? in
            guard let take = ProsodyAnalyzer.analyze(word(tones, low: v.0, high: v.1, seed: UInt64(10 + i)),
                                                      syllables: tones.count) else { return nil }
            return NormalizedSyllable.make(take, range: SpeakerRange(low: ProsodyAnalyzer.semitones(v.2),
                                                                     high: ProsodyAnalyzer.semitones(v.3)))
        }
        return ProsodyBand(takes)
    }

    func learner(_ tones: [Int], slower: Double = 1) -> [NormalizedSyllable]? {
        // A low male voice, slower than the natives.
        ProsodyAnalyzer.analyze(word(tones, low: 85, high: 170, slower: slower, seed: 99), syllables: tones.count)
            .map { NormalizedSyllable.make($0, range: SpeakerRange(low: ProsodyAnalyzer.semitones(80),
                                                                   high: ProsodyAnalyzer.semitones(180))) }
    }

    func testTheRightTonesScoreInTheNativeRangeWhateverTheVoice() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let score = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([2, 4], slower: 1.3)), against: natives))
        XCTAssertGreaterThanOrEqual(score.total, ProsodyScore.good)
        XCTAssertEqual(score.advice, .great)
    }

    func testWrongTonesScoreLowAndSayWhatToFix() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let fourFour = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([4, 4])), against: natives))
        XCTAssertLessThan(fourFour.syllables[0].total, ProsodyScore.close)
        XCTAssertGreaterThanOrEqual(fourFour.syllables[1].total, ProsodyScore.good)
        XCTAssertEqual(fourFour.advice.syllable, 0)

        let threeFour = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([3, 4])), against: natives))
        XCTAssertLessThan(threeFour.syllables[0].total, ProsodyScore.close)
        XCTAssertEqual(threeFour.advice, .higher(0), "a low 3rd where a rising 2nd belongs: higher")

        let twoOne = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([2, 1])), against: natives))
        XCTAssertLessThan(twoOne.syllables[1].total, ProsodyScore.close)
    }

    /// The chart's real time: every take starts at its first voice, and the band knows how long natives take.
    func testTimesStartAtTheFirstVoice() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        XCTAssertEqual(natives.syllables[0].start, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(natives.syllables[1].start, natives.syllables[0].end, "a gap between the syllables")
        XCTAssertEqual(natives.wordDuration, natives.syllables[1].end, accuracy: 0.02)
        let slow = try XCTUnwrap(learner([2, 4], slower: 2.2))
        XCTAssertEqual(slow[0].start, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(NormalizedSyllable.wordDuration(slow), 1.7 * natives.wordDuration)
    }

    /// A word said with the right tones but twice as slowly: still in range, but the length says so and the advice
    /// is to say it faster (the chart shows it running past the natives' end).
    func testMuchSlowerWordsAreToldToSpeedUp() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let score = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([2, 4], slower: 2.2)), against: natives))
        XCTAssertLessThan(score.length, 80)
        guard case .faster(let seconds) = score.advice else { return XCTFail("advice was \(score.advice)") }
        XCTAssertEqual(seconds, natives.wordDuration, accuracy: 1e-9)
        let normal = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([2, 4], slower: 1.2)), against: natives))
        XCTAssertGreaterThanOrEqual(normal.length, 95, "a little slower than natives costs nothing")
    }

    func testTheChartLineIsTheScoredTake() throws {
        let samples = word([2, 4], low: 85, high: 170, seed: 7)
        let both = try XCTUnwrap(ProsodyAnalyzer.analyzeWithTrace(samples, syllables: 2))
        XCTAssertNotNil(both.pitch.first ?? nil, "the line starts at the first voice")
        let span = both.take.syllables[1].end - both.take.syllables[0].start
        XCTAssertEqual(Double(both.pitch.count - 1) * ProsodyAnalyzer.frameSeconds, span, accuracy: 0.011)
    }

    func testRangeNeedsARealGlide() {
        XCTAssertNil(SpeakerRange.fromGlide(Array(repeating: 5, count: 200)))
        let glide = (0..<200).map { Double($0) / 199 * 14 - 2 }
        let r = SpeakerRange.fromGlide(glide)
        XCTAssertNotNil(r)
        XCTAssertEqual(r?.level(r?.low ?? 0) ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(r?.level(r?.high ?? 0) ?? 0, 5, accuracy: 1e-9)
    }

    /// The range from the learner's words is measured like the natives the tone judge learned (5th…95th percentile of the
    /// voiced moments, widened around the middle — `range_sensitivity.py from_words`, ×1.18 for words).
    func testRangeFromSpokenWordsIsTheJudgesMeasure() throws {
        XCTAssertNil(SpeakerRange.fromWords([[1, 2, 3]]), "too few moments")
        // 101 moments evenly from 0 to 10 semitones: the 5th percentile is 0.5, the 95th 9.5.
        let words = [(0...50).map { Double($0) / 10 }, (51...100).map { Double($0) / 10 }]
        let r = try XCTUnwrap(SpeakerRange.fromWords(words))
        XCTAssertEqual((r.low + r.high) / 2, 5, accuracy: 1e-9)
        XCTAssertEqual(r.high - r.low, 9 * SpeakerRange.wordsWiden, accuracy: 1e-9)
        // A flat voice still gets the minimum span.
        let flat = try XCTUnwrap(SpeakerRange.fromWords([Array(repeating: 4, count: 30), Array(repeating: 4.5, count: 40)]))
        XCTAssertEqual(flat.high - flat.low, SpeakerRange.minimumSpan, accuracy: 1e-9)
    }

    func testAWordsMomentsAreThinnedAndRounded() throws {
        let syllable = { (p: [Double]) in
            SyllableProsody(pitch: p, loudness: p.map { _ in -10 }, duration: 0.2, meanLoudness: -10, start: 0, end: 0.2)
        }
        let short = ProsodyTake(syllables: [syllable([1, 2, 3])], pitchPercentiles: [1, 2, 3])
        XCTAssertNil(LearnerVoiceRange.moments(of: short), "almost no voice")
        let long = ProsodyTake(syllables: [syllable((0..<120).map { Double($0) * 0.0123 }),
                                           syllable((0..<120).map { 3 + Double($0) * 0.0123 })],
                               pitchPercentiles: [0, 1.5, 4.5])
        let m = try XCTUnwrap(LearnerVoiceRange.moments(of: long))
        XCTAssertLessThanOrEqual(m.count, LearnerVoiceRange.momentsPerWord)
        XCTAssertGreaterThan(m.count, LearnerVoiceRange.momentsPerWord / 2)
        XCTAssertEqual(m.first, 0)
        XCTAssertTrue(m.allSatisfy { ($0 * 100).rounded() / 100 == $0 })
    }

    // MARK: - Tones from the reading

    func testTonesFromZhuyinAndPinyin() throws {
        let school = try XCTUnwrap(WordTones.make(headword: "學校", zhuyin: "ㄒㄩㄝˊ ㄒㄧㄠˋ", pinyin: nil))
        XCTAssertEqual(school.syllables.map(\.tone), [2, 4])
        XCTAssertEqual(school.pattern, "2-4")
        XCTAssertEqual(school.syllables.map(\.pinyin), ["xué", "xiào"])

        let table = try XCTUnwrap(WordTones.make(headword: "桌子", zhuyin: "ㄓㄨㄛ ˙ㄗ", pinyin: nil))
        XCTAssertEqual(table.syllables.map(\.tone), [1, 5])

        let mango = try XCTUnwrap(WordTones.make(headword: "芒果", zhuyin: nil, pinyin: "mángguǒ"))
        XCTAssertEqual(mango.syllables.map(\.tone), [2, 3])

        XCTAssertNil(WordTones.make(headword: "T恤", zhuyin: nil, pinyin: "T xù"))
        XCTAssertNil(WordTones.make(headword: "一個", zhuyin: "ㄧ ˙ㄍㄜ", pinyin: nil)?.pattern, "一 changes with the next tone")
    }

    func testWaveFileHeader() {
        let wav = AudioSamples.wav([0, 0.5, -0.5, 1])
        XCTAssertEqual(wav.count, 44 + 8)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
    }

    // MARK: - 発音ラボ (段0)

    func testChangedTonesSkipWhatSoundsTheSame() {
        XCTAssertEqual(WrongTonePlan.surface([3, 3]), [2, 3], "雨傘 is said 2-3")
        XCTAssertEqual(WrongTonePlan.surface([3, 3, 3]), [2, 2, 3])
        let umbrella = WrongTonePlan.variants(of: [3, 3])
        XCTAssertFalse(umbrella.contains([2, 3]), "2-3 is how natives say 3-3 anyway")
        XCTAssertFalse(umbrella.isEmpty)
        let plane = WrongTonePlan.variants(of: [1, 1])
        XCTAssertEqual(plane.first, [4, 1], "1↔4 is asked first")
        XCTAssertFalse(WrongTonePlan.variants(of: [3, 1]).contains([3, 3]), "no new 3-3 pair")
        XCTAssertEqual(WrongTonePlan.next(for: [1, 1], recorded: [[4, 1]]), [2, 1])
        XCTAssertEqual(WrongTonePlan.zhuyin("ㄈㄟ ㄐㄧ", tones: [2, 1]), "ㄈㄟˊ ㄐㄧ")
        XCTAssertEqual(WrongTonePlan.zhuyin("ㄓㄨㄛ ˙ㄗ", tones: [1, 3]), "ㄓㄨㄛ ㄗˇ")
        XCTAssertNil(WrongTonePlan.zhuyin("ㄈㄟ", tones: [1, 1]))
    }

    /// Three synthetic natives (a high, a low and a middle voice) read 學校 right twice each, and with changed tones.
    func labTakes() -> [LabTake] {
        let voices: [(String, Double, Double, Double, Double)] = [
            ("A", 180, 360, 170, 380), ("B", 95, 190, 90, 200), ("C", 120, 250, 115, 260),
        ]
        var out: [LabTake] = []
        var seed: UInt64 = 200
        for v in voices {
            let range = SpeakerRange(low: ProsodyAnalyzer.semitones(v.3), high: ProsodyAnalyzer.semitones(v.4))
            for said in [[2, 4], [2, 4], [4, 4], [3, 4], [2, 1]] {
                seed += 1
                guard let take = ProsodyAnalyzer.analyze(word(said, low: v.1, high: v.2, seed: seed), syllables: 2) else {
                    continue
                }
                out.append(LabTake(id: UUID(), at: Date(), speaker: v.0, gender: "unknown", headword: "學校",
                                   zhuyin: "ㄒㄩㄝˊ ㄒㄧㄠˋ", correctTones: [2, 4], saidTones: said, range: range,
                                   take: take, heard: nil, heardBy: nil))
            }
        }
        return out
    }

    func testLabAccuracyTable() throws {
        let takes = labTakes()
        XCTAssertEqual(takes.count, 15)
        let (results, summaries) = LabEvaluation.evaluate(takes, aiBands: [:])
        let others = try XCTUnwrap(summaries[.otherSpeakers])
        XCTAssertEqual(others.correct, 6)
        XCTAssertEqual(others.correctInRange, 6, "right readings, judged by the other natives, are in range")
        XCTAssertEqual(others.wrong, 9)
        XCTAssertEqual(others.wrongDetected, 9, "every changed tone is caught")
        XCTAssertEqual(others.wrongLocated, 9, "and the advice is about the changed syllable")
        XCTAssertNil(others.passes, "too few recordings to say")
        let same = try XCTUnwrap(summaries[.sameSpeaker])
        XCTAssertEqual(same.correct, 6, "each right reading has the speaker's other one")
        XCTAssertEqual(summaries[.aiVoice]?.unjudged, 15, "no AI voice band given")
        let fourFour = try XCTUnwrap(results.first { $0.take.saidTones == [4, 4] })
        XCTAssertEqual(fourFour.take.changed, [0])
        XCTAssertFalse(fourFour.missed(.otherSpeakers))
    }

    func testLabTakeSurvivesTheFile() throws {
        let take = try XCTUnwrap(labTakes().first)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(LabTake.self, from: encoder.encode(take))
        XCTAssertEqual(back.headword, take.headword)
        XCTAssertEqual(back.take, take.take)
        XCTAssertTrue(back.isCorrect)
    }

    func testHeardWordMatches() {
        XCTAssertTrue(WordRecognizer.matches("學校。", headword: "學校"))
        XCTAssertTrue(WordRecognizer.matches("我的學校", headword: "學校"))
        XCTAssertFalse(WordRecognizer.matches("學笑", headword: "學校"))
        XCTAssertTrue(WordRecognizer.matches("茶", headword: "茶"))
        XCTAssertFalse(WordRecognizer.matches("查茶", headword: "茶"), "one character must be the whole answer")
        XCTAssertFalse(WordRecognizer.matches("", headword: "茶"))
    }

    // MARK: - 聞き分け (段2)

    func testListeningSetsDifferOnlyInTone() {
        for set in ListeningDrill.sets {
            XCTAssertGreaterThanOrEqual(set.choices.count, 2, set.id)
            for c in set.choices { XCTAssertEqual(c.tones.count, c.text.count, "\(set.id) \(c.text)") }
            XCTAssertEqual(Set(set.choices.map(\.tones)).count, set.choices.count, "\(set.id): every reading's tones differ")
        }
        XCTAssertEqual(ListeningDrill.sets.first?.choices.map(\.tones), [[1], [2], [3], [4]])
    }

    func testListeningSessionMixesVoicesAndNeverRepeatsASetInARow() {
        var rng = SplitMix(seed: 3)
        let turns: [ListeningDrill.Voice] = [.ai, .reference("F"), .reference("M")]
        let fixed = ListeningDrill.session(count: 12, natives: [], stats: ListeningStats(), using: &rng,
                                           recorded: { _, _ in true })
        XCTAssertEqual(fixed.count, 12)
        XCTAssertEqual(fixed.map(\.voice), (0..<12).map { turns[$0 % 3] }, "the AI voice, the woman, the man in turn")
        for (a, b) in zip(fixed, fixed.dropFirst()) { XCTAssertNotEqual(a.setId, b.setId) }
        let unrecorded = ListeningDrill.session(count: 6, natives: [], stats: ListeningStats(), using: &rng,
                                                recorded: { _, _ in false })
        XCTAssertTrue(unrecorded.allSatisfy { $0.voice == .ai }, "the AI voice where no recording is bundled")

        let natives = labTakes()
        XCTAssertEqual(ListeningDrill.nativeSets(natives).first?.set.choices.count, 4, "學校: 2-4, 4-4, 3-4, 2-1")
        let mixed = ListeningDrill.session(count: 12, natives: natives, stats: ListeningStats(), using: &rng,
                                           recorded: { _, _ in true })
        let isNative: (ListeningDrill.Question) -> Bool = { if case .native = $0.voice { true } else { false } }
        XCTAssertEqual(mixed.filter(isNative).count, 6)
        for q in mixed where isNative(q) {
            XCTAssertEqual(q.choices[q.answer].text, "學校")
        }
        XCTAssertEqual(mixed.filter { !isNative($0) }.map(\.voice), (0..<6).map { turns[$0 % 3] })
    }

    /// 全字庫's woman and man for every one-syllable word of the sets (but the woman's 溫), under 全字庫's names.
    func testTheRealVoicesCoverTheOneSyllableSets() throws {
        let bundle = Bundle(for: ToneJudge.self)
        let one = ListeningDrill.sets.flatMap(\.choices).filter { $0.tones.count == 1 }
        XCTAssertEqual(one.count, 39)
        XCTAssertEqual(one.prefix(4).compactMap(ReferenceVoices.syllable), ["ma", "ma2", "ma3", "ma4"])
        for c in one {
            for speaker in ReferenceVoices.speakers {
                let has = ReferenceVoices.url(c, speaker: speaker, bundle: bundle) != nil
                XCTAssertEqual(has, !(speaker == "F" && c.text == "溫"), "\(speaker) \(c.text) \(c.pinyin)")
            }
        }
        let two = try XCTUnwrap(ListeningDrill.sets.flatMap(\.choices).first { $0.tones.count == 2 })
        XCTAssertNil(ReferenceVoices.syllable(two), "words of two syllables stay in the AI voice")
        XCTAssertEqual(ReferenceVoices.plain("lǜ"), "lv")
        XCTAssertEqual(ReferenceVoices.plain("Táng"), "tang")
        let wen = try XCTUnwrap(one.first { $0.text == "溫" })
        let has: (ListeningDrill.Choice, String) -> Bool = { ReferenceVoices.url($0, speaker: $1, bundle: bundle) != nil }
        XCTAssertEqual(ReferenceVoices.turn(0, for: wen, has: has), .ai)
        XCTAssertEqual(ReferenceVoices.turn(1, for: wen, has: has), .ai, "the woman's 溫 is left out")
        XCTAssertEqual(ReferenceVoices.turn(2, for: wen, has: has), .reference("M"))

        var rng = SplitMix(seed: 5)
        let pair = TonePairDrill.session(pair: (2, 3), words: [], using: &rng, recorded: { _, _ in true })
        XCTAssertEqual(pair.map(\.voice), (0..<10).map { [ListeningDrill.Voice.ai, .reference("F"), .reference("M")][$0 % 3] })
    }

    func testListeningStatsSteerTowardMisses() {
        var stats = ListeningStats()
        XCTAssertEqual(stats.weight(for: [2]), 1)
        stats.record(heard: [2], chose: [3])
        stats.record(heard: [2], chose: [3])
        stats.record(heard: [3], chose: [2])
        stats.record(heard: [1], chose: [1])
        XCTAssertGreaterThan(stats.weight(for: [2]), stats.weight(for: [1]))
        XCTAssertEqual(stats.weight(for: [1]), 1)
        let worst = stats.worstPair
        XCTAssertEqual(worst?.0, 2)
        XCTAssertEqual(worst?.1, 3)
        XCTAssertEqual(worst?.2, 3)
    }

    // MARK: 段3 発音でキャッチ

    func testCatchTiersStartAtTheLine() {
        XCTAssertNil(PronunciationCatch.tier(PronunciationCatch.line - 1))
        XCTAssertEqual(PronunciationCatch.tier(PronunciationCatch.line), .nice)
        XCTAssertEqual(PronunciationCatch.tier(85), .great)
        XCTAssertEqual(PronunciationCatch.tier(95), .excellent)
        XCTAssertEqual(PronunciationCatch.tier(100), .excellent)
    }

    func testAnotherWordNeverCatchesEvenWithAGoodScore() {
        XCTAssertEqual(PronunciationCatch.outcome(score: 98, heard: .other("水餃")), .otherWord("水餃"))
        XCTAssertEqual(PronunciationCatch.outcome(score: 98, heard: .word), .caught(.excellent))
        // No recognition on this phone: the score alone decides.
        XCTAssertEqual(PronunciationCatch.outcome(score: 72, heard: .unavailable), .caught(.nice))
        XCTAssertEqual(PronunciationCatch.outcome(score: 40, heard: .word), .below)
    }

    func testAnEscapedWordWaitsForTheNextDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 20))!
        let later = evening.addingTimeInterval(60 * 30)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: evening)!
        let escaped = CatchRecord(state: .escaped, at: evening, score: nil)
        XCTAssertFalse(escaped.canRetry(now: later, calendar: calendar))
        XCTAssertTrue(escaped.canRetry(now: nextDay, calendar: calendar))
        XCTAssertTrue(CatchRecord(state: .waiting, at: evening, score: nil).canRetry(now: later, calendar: calendar))
    }

    // MARK: 段4 復習で発音

    private func part(_ text: String, _ zhuyin: String?, slot: Bool? = nil) -> ChunkPart {
        ChunkPart(text: text, pos: "v", slot: slot, zhuyin: zhuyin)
    }

    func testOnlyWholeReadFormulasCanBeSaid() {
        let good = UsageChunk(parts: [part("撐", "ㄔㄥ"), part("傘", "ㄙㄢˇ")], ja: "傘をさす")
        XCTAssertEqual(ReviewSpeak.speakable(good)?.text, "撐傘")
        XCTAssertEqual(ReviewSpeak.speakable(good)?.meaning, "傘をさす")
        // A swappable slot, a block without a reading, or a single character are not judged.
        XCTAssertNil(ReviewSpeak.speakable(UsageChunk(parts: [part("跟", "ㄍㄣ"), part("男朋友", "ㄋㄢˊ ㄆㄥˊ ㄧㄡˇ", slot: true)], ja: "")))
        XCTAssertNil(ReviewSpeak.speakable(UsageChunk(parts: [part("撐", nil), part("傘", "ㄙㄢˇ")], ja: "")))
        XCTAssertNil(ReviewSpeak.speakable(UsageChunk(parts: [part("傘", "ㄙㄢˇ")], ja: "")))
    }

    func testReviewSessionPutsDueWordsFirstAndMixesKinds() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let phrase = ReviewSpeak.Phrase(text: "撐傘", zhuyin: "ㄔㄥ ㄙㄢˇ", pinyin: nil, meaning: "傘をさす")
        func word(_ id: String, due: Date?, chunks: [ReviewSpeak.Phrase] = []) -> ReviewSpeak.Source {
            ReviewSpeak.Source(stickerId: id, headword: "雨傘", zhuyin: "ㄩˇ ㄙㄢˇ", pinyin: nil, meaning: "傘", chunks: chunks, dueAt: due)
        }
        let words = [word("new", due: nil), word("later", due: now.addingTimeInterval(3600)),
                     word("overdue", due: now.addingTimeInterval(-7200)), word("due", due: now.addingTimeInterval(-60)),
                     word("withChunk", due: nil, chunks: [phrase])]
        var rng = SplitMix(seed: 7)
        let items = ReviewSpeak.session(words, now: now, using: &rng)
        XCTAssertEqual(items.first?.source?.stickerId, "overdue")
        XCTAssertEqual(items.dropFirst().first?.source?.stickerId, "due")
        XCTAssertEqual(items.filter { $0.kind == .listen }.count, 2)
        XCTAssertEqual(items.first { $0.kind == .sayChunk }?.phrase?.text, "撐傘")
        // Every word at most once.
        let ids = items.compactMap { $0.source?.stickerId }
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(ids.count, words.count)
    }

    // MARK: 段5 毎日の発音練習

    private func attempt(_ score: Int, tones: [Int]? = nil, syllables: [Int]? = nil, at: Date) -> PronunciationHistory.Attempt {
        PronunciationHistory.Attempt(at: at, score: score, tones: tones, syllables: syllables)
    }

    func testTonePairsAndHardPairs() {
        let t = Date(timeIntervalSince1970: 2_000_000_000)
        let history: [String: [PronunciationHistory.Attempt]] = [
            "老師": [attempt(60, tones: [3, 1], at: t), attempt(62, tones: [3, 1], at: t), attempt(58, tones: [3, 1], at: t)],
            "學校": [attempt(90, tones: [2, 4], at: t), attempt(92, tones: [2, 4], at: t), attempt(88, tones: [2, 4], at: t)],
            // Saved before tones were kept: the dictionary's tones are used.
            "水餃": [attempt(80, at: t)],
        ]
        let pairs = DailyPractice.pairs(history, known: ["水餃": [3, 3]])
        XCTAssertEqual(pairs["3-1"], DailyPractice.Stat(average: 60, count: 3))
        XCTAssertEqual(pairs["2-4"], DailyPractice.Stat(average: 90, count: 3))
        XCTAssertEqual(pairs["3-3"], DailyPractice.Stat(average: 80, count: 1))
        // 3-3 has too few tries to be called hard; 3-1 is below 70.
        XCTAssertEqual(DailyPractice.hardPairs(pairs, own: DailyPractice.ownAverage(history)), ["3-1"])
    }

    func testToneStatsCountThreeBeforeThreeAsTwo() {
        let t = Date(timeIntervalSince1970: 2_000_000_000)
        let history = ["水餃": [attempt(70, tones: [3, 3], syllables: [50, 90], at: t)]]
        let stats = DailyPractice.toneStats(history)
        XCTAssertEqual(stats[2], DailyPractice.Stat(average: 50, count: 1))
        XCTAssertEqual(stats[3], DailyPractice.Stat(average: 90, count: 1))
    }

    func testStreakAndGrowth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 21))!
        func day(_ back: Int) -> Date { calendar.date(byAdding: .day, value: -back, to: now)! }
        let history = ["雨傘": [attempt(60, at: day(3)), attempt(70, at: day(2)), attempt(80, at: day(1)), attempt(90, at: day(1))]]
        // Nothing yet today: the streak counts up to yesterday.
        XCTAssertEqual(DailyPractice.streak(history, now: now, calendar: calendar), 3)
        let growth = DailyPractice.growth(history, days: 5, now: now, calendar: calendar)
        XCTAssertEqual(growth.map(\.average), [nil, 60, 70, 85, nil])
        XCTAssertEqual(DailyPractice.today(history, now: now, calendar: calendar), 0)
    }

    func testTodaysWordsPutHardPairsFirstAndSkipWordsSaidToday() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func src(_ w: String) -> ReviewSpeak.Source {
            ReviewSpeak.Source(stickerId: w, headword: w, zhuyin: nil, pinyin: nil, meaning: "", chunks: [], dueAt: nil)
        }
        let words = ["學校", "老師", "雨傘", "電腦", "水餃"].map(src)
        let tones = ["學校": [2, 4], "老師": [3, 1], "雨傘": [3, 3], "電腦": [4, 3], "水餃": [3, 3]]
        let history: [String: [PronunciationHistory.Attempt]] = [
            "電腦": [attempt(40, at: now)],
            "學校": [attempt(95, at: now.addingTimeInterval(-86400 * 2))],
        ]
        let out = DailyPractice.todaysWords(words, tones: tones, history: history, hard: ["3-3"], count: 4, now: now)
        XCTAssertEqual(out.map(\.headword), ["雨傘", "水餃", "老師", "學校"])
    }

    // MARK: Syllable cards, 聞き比べ by syllable, 通じる度

    func testEachSyllableCardSaysItsOwnFix() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let fourFour = try XCTUnwrap(ProsodyScore.score(try XCTUnwrap(learner([4, 4])), against: natives))
        // The word's advice is the weakest syllable's card.
        XCTAssertEqual(ProsodyScore.advice(forSyllable: 0, in: fourFour.syllables, nativeSeconds: natives.wordDuration), fourFour.advice)
        // A syllable already in range has nothing to fix.
        XCTAssertEqual(ProsodyScore.advice(forSyllable: 1, in: fourFour.syllables), .great)
        XCTAssertEqual(ProsodyScore.advice(forSyllable: 5, in: fourFour.syllables), .great)
    }

    func testSyllableClipsCutBetweenVoices() throws {
        let rate = 16_000.0
        let samples = [Float](repeating: 0.5, count: Int(rate))
        func syl(_ start: Double, _ end: Double) -> SyllableProsody {
            SyllableProsody(pitch: [], loudness: [], duration: end - start, meanLoudness: 0, start: start, end: end)
        }
        let take = ProsodyTake(syllables: [syl(0.20, 0.40), syl(0.50, 0.75)], pitchPercentiles: [0, 0, 0])
        let parts = SyllableClips.slices(samples, take: take, sampleRate: rate)
        XCTAssertEqual(parts.count, 2)
        // First: its consonant before the voice, and up to just before the next consonant.
        XCTAssertEqual(Double(parts[0].count) / rate, (0.45 - 0.08), accuracy: 0.002)
        // Second: from just after the first voice to a little after its own.
        XCTAssertEqual(Double(parts[1].count) / rate, (0.81 - 0.41), accuracy: 0.002)
        // Faded ends, so the cuts do not click.
        XCTAssertEqual(parts[0].first ?? 1, 0, accuracy: 0.0001)
        let order = SyllableClips.interleave(model: [[1], [2]], mine: [[3], []])
        XCTAssertEqual(order, [[1], [3], [2]])
    }

    func testUnderstoodRateCountsOnlyCheckedTries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
        func a(_ understood: Bool?, daysAgo: Int) -> PronunciationHistory.Attempt {
            PronunciationHistory.Attempt(at: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, score: 80, understood: understood)
        }
        let history = ["學校": [a(true, daysAgo: 0), a(false, daysAgo: 1), a(nil, daysAgo: 2), a(true, daysAgo: 3), a(false, daysAgo: 9)]]
        XCTAssertEqual(DailyPractice.understood(history, now: now, calendar: calendar), DailyPractice.Stat(average: 67, count: 3))
        XCTAssertEqual(DailyPractice.understood(history, now: now, calendar: calendar, endingDaysAgo: 7),
                       DailyPractice.Stat(average: 0, count: 1))
        XCTAssertNil(DailyPractice.understood(["x": [a(nil, daysAgo: 0)]], now: now, calendar: calendar))
    }

    // MARK: 変調

    /// 跑得很快・高興地笑: a light 得 / 地 a reading wrote dé / dì is read light (the gate then does not ask for a 2nd / 4th);
    /// a 得 / 地 in a word keeps its tone (the same cases as the server's `tw-reading.taiwan.test.ts`).
    func testALightDeAfterAVerbOrMannerWordIsReadLight() {
        func tones(_ w: String, _ py: String) -> [Int]? {
            WordTones.make(headword: w, zhuyin: nil, pinyin: py)?.syllables.map(\.tone)
        }
        XCTAssertEqual(tones("跑得很快", "pǎo dé hěn kuài"), [3, 5, 3, 4])
        XCTAssertEqual(WordTones.make(headword: "跑得很快", zhuyin: nil, pinyin: "pǎo dé hěn kuài")?.syllables[1].pinyin, "de")
        XCTAssertEqual(tones("說得對", "shuō dé duì"), [1, 5, 4])
        XCTAssertEqual(tones("看得到", "kàn dé dào"), [4, 5, 4])
        XCTAssertEqual(tones("看得出來", "kàn dé chū lái"), [4, 5, 1, 2])
        XCTAssertEqual(tones("高興地笑", "gāo xìng dì xiào"), [1, 4, 5, 4])
        XCTAssertEqual(tones("慢慢地走", "màn màn dì zǒu"), [4, 4, 5, 3])
        XCTAssertEqual(WordTones.make(headword: "看得見", zhuyin: "ㄎㄢˋ ㄉㄜˊ ㄐㄧㄢˋ", pinyin: nil)?.syllables.map(\.tone),
                       [4, 5, 4])
        // Words keep 得 dé / 地 dì.
        XCTAssertEqual(tones("值得", "zhí dé"), [2, 2])
        XCTAssertEqual(tones("得到", "dé dào"), [2, 4])
        XCTAssertEqual(tones("會得到", "huì dé dào"), [4, 2, 4])
        XCTAssertEqual(tones("恭喜得獎", "gōng xǐ dé jiǎng"), [1, 3, 2, 3])
        XCTAssertEqual(tones("不可多得", "bù kě duō dé"), [4, 3, 1, 2])
        XCTAssertEqual(tones("我得走", "wǒ děi zǒu"), [3, 3, 3])
        XCTAssertEqual(tones("草地", "cǎo dì"), [3, 4])
        XCTAssertEqual(tones("在草地上", "zài cǎo dì shàng"), [4, 3, 4, 4])
        XCTAssertEqual(tones("一般地鐵", "yī bān dì tiě"), [1, 1, 4, 3])
        // The gate no longer asks for a 2nd at the light de.
        let run = WordTones.make(headword: "跑得很快", zhuyin: nil, pinyin: "pǎo dé hěn kuài")!
        let heardLight = (0..<4).map { k in
            ToneJudge.Syllable(wanted: k == 1 ? 0.01 : 0.9, heard: k == 1 ? 5 : run.syllables[k].tone,
                               heardChance: k == 1 ? 0.8 : 0.9)
        }
        XCTAssertNil(SpeakGate.toneMiss(heardLight, surface: ToneSandhi.surface(run), line: 0.05))
    }

    /// A card's reading saved with a mainland tone (共識 gòng shí) is checked against the Taiwan one (MOE ㄍㄨㄥˋ ㄕˋ).
    func testASavedMainlandReadingIsCheckedTheTaiwanWay() {
        func word(_ w: String, _ py: String) -> WordTones? { WordTones.make(headword: w, zhuyin: nil, pinyin: py) }
        XCTAssertEqual(word("共識", "gòng shí")?.syllables.map(\.tone), [4, 4])
        XCTAssertEqual(word("共識", "gòng shí")?.syllables[1].pinyin, "shì")
        XCTAssertEqual(word("標識", "biāo shí")?.syllables[1].pinyin, "zhì")
        XCTAssertEqual(word("建築", "jiàn zhù")?.syllables.map(\.tone), [4, 2])
        XCTAssertEqual(word("木柵", "mù shān")?.syllables[1].pinyin, "zhà")
        XCTAssertEqual(word("物質", "wù zhì")?.syllables.map(\.tone), [4, 2])
        XCTAssertEqual(word("人質", "rén zhì")?.syllables.map(\.tone), [2, 4])
        XCTAssertEqual(word("價差", "jià chà")?.syllables.map(\.tone), [4, 1])
        XCTAssertEqual(word("差不多", "chà bù duō")?.syllables.map(\.tone), [4, 4, 1])
        XCTAssertEqual(word("只剩", "zhī shèng")?.syllables.map(\.tone), [3, 4])
        XCTAssertEqual(word("一隻", "yī zhī")?.syllables.map(\.tone), [1, 1])
        XCTAssertEqual(WordTones.make(headword: "共識", zhuyin: "ㄍㄨㄥˋ ㄕˊ", pinyin: nil)?.syllables.map(\.tone), [4, 4])
    }

    /// 下載 zǎi, 直播 bō, 突然 tū: natives say these two ways, so the judge takes either tone (`reading_variants.py`).
    @MainActor
    func testACharacterNativesSayTwoWaysTakesEitherTone() throws {
        XCTAssertEqual(TaiwanReading.otherTone("載", tone: 4), 3) // l10n-ignore
        XCTAssertEqual(TaiwanReading.otherTone("播", tone: 4), 1) // l10n-ignore
        XCTAssertEqual(TaiwanReading.otherTone("突", tone: 2), 1) // l10n-ignore
        XCTAssertNil(TaiwanReading.otherTone("載", tone: 3), "記載 zǎi: only the written tone") // l10n-ignore
        XCTAssertNil(TaiwanReading.otherTone("徒", tone: 2)) // l10n-ignore
        let judge = try XCTUnwrap(ToneJudge.shared)
        let take = try XCTUnwrap(learner([1, 2]))
        let two = tones("突然", [("tú", 2), ("rán", 2)]) // l10n-ignore
        let plain = tones("徒然", [("tú", 2), ("rán", 2)]) // l10n-ignore
        let either = try XCTUnwrap(judge.judge(take, word: two).first)
        let one = try XCTUnwrap(judge.judge(take, word: plain).first)
        XCTAssertGreaterThanOrEqual(either.wanted, one.wanted, "突 said in the 1st: at least as good as the 2nd alone")
        XCTAssertEqual(either.heard, one.heard)
    }

    func testToneSandhiForThirdTonesYiAndBu() {
        func said(_ w: String, _ t: [Int]) -> [Int] { ToneSandhi.saidTones(w, tones: t) }
        XCTAssertEqual(said("水餃", [3, 3]), [2, 3])
        XCTAssertEqual(said("展覽館", [3, 3, 3]), [2, 2, 3])
        XCTAssertEqual(said("雨傘", [3, 3]), [2, 3])
        XCTAssertEqual(said("學校", [2, 4]), [2, 4])
        // 一: before a 4th → 2nd, before 1/2/3 → 4th, kept at the end, after a number or 第, and in dates.
        XCTAssertEqual(said("一樣", [1, 4]), [2, 4])
        XCTAssertEqual(said("一起", [1, 3]), [4, 3])
        XCTAssertEqual(said("一天", [1, 1]), [4, 1])
        XCTAssertEqual(said("統一", [3, 1]), [3, 1])
        XCTAssertEqual(said("第一", [4, 1]), [4, 1])
        XCTAssertEqual(said("十一", [2, 1]), [2, 1])
        XCTAssertEqual(said("一月", [1, 4]), [1, 4])
        // 不: 2nd only before a 4th.
        XCTAssertEqual(said("不要", [4, 4]), [2, 4])
        XCTAssertEqual(said("不好", [4, 3]), [4, 3])
        // 一 said 4th before a 3rd does not start a 3-3 pair; a 3rd after it still pairs with the next 3rd.
        XCTAssertEqual(said("一起走", [1, 3, 3]), [4, 2, 3])
        let card = ToneSandhi.surface(Array("水餃"), tones: [3, 3])
        XCTAssertEqual(card[0].change, .thirdBeforeThird)
        XCTAssertNil(card[1].change)
        // A reading that does not match the characters is left as written.
        XCTAssertEqual(said("水餃子", [3, 3]), [3, 3])
    }

    // MARK: - ゴールデンボイス

    func testGoldenVoiceMovesTheLearnersOwnVoiceOntoTheNativeBand() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(80), high: ProsodyAnalyzer.semitones(180))
        // The learner says 4th + 4th (the first should rise), slower than the natives.
        let samples = word([4, 4], low: 85, high: 170, slower: 1.3, seed: 99)
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(samples, syllables: 2))
        let before = try XCTUnwrap(ProsodyScore.score(NormalizedSyllable.make(take, range: range), against: natives))
        let golden = try XCTUnwrap(GoldenVoice.make(samples, take: take, band: natives, range: range))
        let fixedTake = try XCTUnwrap(ProsodyAnalyzer.analyze(golden, syllables: 2))
        let fixed = NormalizedSyllable.make(fixedTake, range: range)
        let after = try XCTUnwrap(ProsodyScore.score(fixed, against: natives))
        // Since the pitch is read by SwiftF0 + YIN the slopes come out a little gentler (0.95 / -1.99 on this take), so
        // check the direction changed rather than an exact steepness; the band gap below checks the shape itself.
        XCTAssertLessThan(NormalizedSyllable.make(take, range: range)[0].slope, 0, "the learner's first syllable fell")
        XCTAssertGreaterThan(fixed[0].slope, 0.5, "the first syllable now rises")
        XCTAssertLessThan(fixed[1].slope, -1.5, "the second still falls")
        for (k, s) in fixed.enumerated() {
            let gap = zip(s.levels, natives.syllables[k].levels).map { abs($0 - $1) }.reduce(0, +) / Double(s.levels.count)
            XCTAssertLessThan(gap, 0.5, "syllable \(k) lands on the band")
        }
        XCTAssertLessThan(before.total, ProsodyScore.good)
        XCTAssertGreaterThanOrEqual(after.total, ProsodyScore.good)
        // The word got closer to the natives' length.
        let wordBefore = NormalizedSyllable.wordDuration(NormalizedSyllable.make(take, range: range))
        XCTAssertLessThan(abs(NormalizedSyllable.wordDuration(fixed) - natives.wordDuration),
                          abs(wordBefore - natives.wordDuration))
    }

    func testGoldenVoiceKeepsARightTakeAsItWas() throws {
        let natives = try XCTUnwrap(band([1, 4]))
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(80), high: ProsodyAnalyzer.semitones(180))
        let samples = word([1, 4], low: 85, high: 170, seed: 7)
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(samples, syllables: 2))
        let golden = try XCTUnwrap(GoldenVoice.make(samples, take: take, band: natives, range: range))
        let after = try XCTUnwrap(ProsodyScore.score(
            NormalizedSyllable.make(try XCTUnwrap(ProsodyAnalyzer.analyze(golden, syllables: 2)), range: range),
            against: natives))
        XCTAssertGreaterThanOrEqual(after.total, ProsodyScore.good)
        // Lengths stay within the stretch the voice allows.
        XCTAssertEqual(Double(golden.count), Double(samples.count), accuracy: Double(samples.count) * 0.3)
        XCTAssertNil(GoldenVoice.make(samples, take: take, band: try XCTUnwrap(band([1, 4, 4])), range: range),
                     "a band of another length is refused")
    }

    func testGoldenVoiceRatiosStayInTheirRange() throws {
        let natives = try XCTUnwrap(band([2, 4]))
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(word([2, 4], low: 85, high: 170, slower: 2, seed: 3),
                                                         syllables: 2))
        let ratios = GoldenVoice.ratios(take: take, band: natives)
        XCTAssertEqual(ratios.count, 2)
        XCTAssertTrue(ratios.allSatisfy { GoldenVoice.ratioRange.contains($0) })
        XCTAssertTrue(ratios.allSatisfy { $0 < 1 }, "a slow take is shortened")
    }

    // MARK: - ビフォー・アフター

    func testKeepsTheFirstAndTheBestTryOnly() {
        let uid = "test-keeps-\(UUID().uuidString)"
        defer { PronunciationKeeps.removeAll(userId: uid) }
        let voice = word([2, 4], low: 85, high: 170)
        var pair = PronunciationKeeps.keep(voice, score: 60, headword: "學校", userId: uid)
        XCTAssertEqual(pair.first?.score, 60)
        XCTAssertFalse(pair.improved)
        pair = PronunciationKeeps.keep(voice, score: 55, headword: "學校", userId: uid)
        XCTAssertNil(pair.best, "a worse try is not kept")
        pair = PronunciationKeeps.keep(voice, score: 82, headword: "學校", userId: uid)
        XCTAssertEqual(pair.best?.score, 82)
        pair = PronunciationKeeps.keep(voice, score: 70, headword: "學校", userId: uid)
        XCTAssertEqual(pair.best?.score, 82, "the best stays until beaten")
        XCTAssertEqual(PronunciationKeeps.pair("學校", userId: uid), pair)
        let best = PronunciationKeeps.audioURL("學校", .best, userId: uid)
        let kept = AudioSamples.decode((try? Data(contentsOf: best)) ?? Data()) ?? []
        XCTAssertEqual(Double(kept.count), Double(voice.count), accuracy: Double(voice.count) * 0.02)
        PronunciationKeeps.remove("學校", userId: uid)
        XCTAssertNil(PronunciationKeeps.pair("學校", userId: uid))
    }

    // MARK: - 舌・唇・息の推定と発音の習熟度

    func testPinyinIsCutIntoInitialFinalAndVowel() {
        func parts(_ p: String) -> String {
            guard let x = PinyinParts.parse(p) else { return "nil" }
            return "\(x.initial)+\(x.final)"
        }
        XCTAssertEqual(parts("zhuāng"), "zh+uang")
        XCTAssertEqual(parts("yuè"), "+üe")
        XCTAssertEqual(parts("xué"), "x+üe")
        XCTAssertEqual(parts("qù"), "q+ü")
        XCTAssertEqual(parts("wǒ"), "+uo")
        XCTAssertEqual(parts("yī"), "+i")
        XCTAssertEqual(parts("yǒu"), "+iu")
        XCTAssertEqual(parts("nǚ"), "n+ü")
        XCTAssertEqual(PinyinParts.parse("tú")?.kind, .aspirated)
        XCTAssertEqual(PinyinParts.parse("dì")?.kind, .unaspirated)
    }

    func testHexagonSplitsTonesFromToneChangesAndCountsSyllables() {
        let now = Date()
        typealias Part = PronunciationHistory.Part
        func a(_ daysAgo: Double, tones: [Int], parts: [Part]) -> PronunciationHistory.Attempt {
            PronunciationHistory.Attempt(at: now.addingTimeInterval(-daysAgo * 86_400), score: 80, tones: tones,
                                         syllables: parts.map(\.pitch), understood: true, parts: parts)
        }
        // 雨傘 (3-3): the first syllable is a tone change (said 2), the second a plain 3rd.
        let rain = (0..<5).map { _ in a(1, tones: [3, 3], parts: [Part(pitch: 60, length: 90, loudness: 80, consonant: nil),
                                                                   Part(pitch: 90, length: 90, loudness: 80, consonant: nil)]) }
        // 桌子 (1-5): 桌 a plain 1st with an unaspirated zh, 子 light.
        let table = (0..<4).map { _ in a(2, tones: [1, 5], parts: [Part(pitch: 80, length: 70, loudness: 60, consonant: 100),
                                                                    Part(pitch: 50, length: 70, loudness: 60, consonant: 70)]) }
        // Last week: tones lower.
        let old = (0..<8).map { _ in a(9, tones: [3, 3], parts: [Part(pitch: 50, length: 90, loudness: 80, consonant: nil),
                                                                  Part(pitch: 70, length: 90, loudness: 80, consonant: nil)]) }
        let history = ["雨傘": rain + old, "桌子": table]
        let r = PronunciationSkills.report(history, now: now)
        XCTAssertEqual(r.values[.tone], 86, "5 × 90 and 4 × 80 over 9 syllables")
        XCTAssertEqual(r.values[.sandhi], 56, "5 × 60 and 4 × 50")
        XCTAssertEqual(r.values[.consonant], 85, "8 syllables with a stop: 4 × 100, 4 × 70")
        // 母音 is measured only where the AI ear's model is in the build (PhoneEar.forLearners); this history has
        // no vowel marks either way.
        XCTAssertNil(r.values[.vowel])
        if PronunciationSkills.measured.contains(.vowel) {
            XCTAssertEqual(r.missing(.vowel), PronunciationSkills.minSyllables, "measured, none yet: 「あと 8 音節」")
        } else {
            XCTAssertEqual(r.missing(.vowel), 0, "not measured (準備中) is not 「あと n 音節」")
        }
        XCTAssertEqual(r.before[.tone], 70)
        XCTAssertEqual(r.mostImproved, .tone)
        XCTAssertNotNil(r.overall)
        XCTAssertEqual(r.tries, 9)
        // Too few syllables: no number, and how many are still needed.
        let few = PronunciationSkills.report(["桌子": Array(table.prefix(2))], now: now)
        XCTAssertNil(few.values[.tone])
        XCTAssertEqual(few.missing(.tone), 6)
        XCTAssertNil(few.overall, "ネイティブ度 needs 声調")
        XCTAssertFalse(PronunciationSkills.trend(history, now: now).isEmpty)
    }
    func testToneVariantsChangeOnlyTheChosenSyllable() throws {
        // 學校 (2-4): the commonest confusion first — the 2nd tone heard as a 3rd.
        let change = try XCTUnwrap(ToneVariants.pick("學校", tones: [2, 4], worstPair: nil))
        XCTAssertEqual(change, ToneVariants.Change(syllable: 0, from: 2, to: 3))
        XCTAssertEqual(ToneVariants.pick("學校", tones: [2, 4], worstPair: (1, 4))?.to, 1, "the learner's own worst pair")
        XCTAssertNil(ToneVariants.pick("一起", tones: [1, 3], worstPair: nil), "一 moves with its neighbour")
        // 雨傘 (3-3) is said 2-3: the first syllable is a 2nd tone as said.
        XCTAssertEqual(ToneVariants.pick("雨傘", tones: [3, 3], worstPair: nil)?.from, 2)

        let samples = word([2, 4], low: 85, high: 170, seed: 5)
        let take = try XCTUnwrap(ProsodyAnalyzer.analyze(samples, syllables: 2))
        let range = try XCTUnwrap(ToneVariants.range(of: take))
        let made = try XCTUnwrap(ToneVariants.make(samples, take: take, range: range,
                                                   change: ToneVariants.Change(syllable: 0, from: 2, to: 4)))
        let after = NormalizedSyllable.make(try XCTUnwrap(ProsodyAnalyzer.analyze(made, syllables: 2)), range: range)
        let before = NormalizedSyllable.make(take, range: range)
        XCTAssertGreaterThan(before[0].slope, 0, "the model's first syllable rose")
        XCTAssertLessThan(after[0].slope, -1, "now it falls like a 4th")
        XCTAssertLessThan(after[1].slope, -1, "the second still falls")
        XCTAssertEqual(Double(made.count), Double(samples.count), accuracy: Double(samples.count) * 0.05, "same length")
    }
    func testBreathLabFindsTheNativesLine() {
        var r = BreathLab.Report()
        r.aspirated = [0.070, 0.080, 0.065, 0.050, 0.020]
        r.unaspirated = [0.012, 0.018, nil, 0.030]
        XCTAssertEqual(r.aspiratedNoFix, 4, "20 ms is too little breath for an aspirated stop")
        XCTAssertEqual(r.unaspiratedNoFix, 4, "no noise at all is right for an unaspirated one")
        XCTAssertEqual(r.bestLine ?? 0, 0.031, accuracy: 1e-9, "just above every unaspirated one")
        XCTAssertEqual(BreathLab.Report.median(r.unaspirated) ?? 1, 0.015, accuracy: 1e-9)
    }
    // MARK: - 直す所（SpeakDiagnosis）

    func tones(_ headword: String, _ syllables: [(String, Int)]) -> WordTones {
        WordTones(headword: headword, syllables: zip(headword, syllables).map {
            WordTones.Syllable(char: String($0.0), pinyin: $0.1.0, tone: $0.1.1)
        })
    }

    func diagnose(_ said: [Int], band natives: [Int], word: WordTones, slower: Double = 1,
                  breaths: [ConsonantScore.Breath] = [], phones: [[PhoneEar.Verdict]?] = []) throws -> SpeakDiagnosis {
        let band = try XCTUnwrap(band(natives))
        let take = try XCTUnwrap(learner(said, slower: slower))
        let score = try XCTUnwrap(ProsodyScore.score(take, against: band))
        return SpeakDiagnosis.make(take: take, band: band, score: score, word: word, breaths: breaths, phones: phones)
    }

    /// The right tones: nothing to fix, and the try's elements are there (声調・強弱・リズム; no 変調 in this word).
    func testRightTonesHaveNothingToFix() throws {
        let d = try diagnose([2, 4], band: [2, 4], word: tones("學校", [("xué", 2), ("xiào", 4)]))
        XCTAssertTrue(d.issues.isEmpty, "\(d.issues)")
        XCTAssertNotNil(d.elements[.tone])
        XCTAssertNotNil(d.elements[.rhythm])
        XCTAssertNil(d.elements[.sandhi])
        XCTAssertNil(d.elements[.consonant])
    }

    /// A low 3rd where the rising 2nd belongs: the first thing to fix is that syllable's rise, a tone matter.
    func testASwappedToneIsNamedOnItsSyllable() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let three = try diagnose([3, 4], band: [2, 4], word: word)
        let first = try XCTUnwrap(three.issues.first)
        XCTAssertEqual(first.syllable, 0)
        XCTAssertTrue([.riseWrongWay, .riseShort, .pitchLow].contains(first.kind), "\(first.kind)")
        XCTAssertEqual(first.skill, .tone)
        let level = try diagnose([2, 1], band: [2, 4], word: word)
        XCTAssertEqual(level.issues.first?.syllable, 1, "a level 1st where the falling 4th belongs")
    }

    /// 3+3 said as written (the first still low): 「第3声のまま」, under 変調・軽声.
    func testThreeThreeWithoutItsChange() throws {
        let d = try diagnose([3, 3], band: [2, 3], word: tones("雨傘", [("yǔ", 3), ("sǎn", 3)]))
        let first = try XCTUnwrap(d.issues.first)
        XCTAssertEqual(first.kind, .sandhi33)
        XCTAssertEqual(first.syllable, 0)
        XCTAssertEqual(first.skill, .sandhi)
    }

    /// A light syllable said as long as a full one: that, not its pitch.
    func testALightSyllableSaidFull() throws {
        let d = try diagnose([1, 1], band: [1, 5], word: tones("桌子", [("zhuō", 1), ("zi", 5)]))
        let light = try XCTUnwrap(d.issues.first { $0.kind == .neutralLong })
        XCTAssertEqual(light.syllable, 1)
        XCTAssertGreaterThan(light.mine, light.model)
        XCTAssertFalse(d.issues.contains { $0.syllable == 1 && $0.unit == .movement }, "a light syllable's pitch is not blamed")
    }

    /// Twice as slow: the whole word's speed, in seconds against the natives'.
    func testMuchSlowerIsTheWholeWord() throws {
        let d = try diagnose([2, 4], band: [2, 4], word: tones("學校", [("xué", 2), ("xiào", 4)]), slower: 2.2)
        let slow = try XCTUnwrap(d.issues.first { $0.kind == .tempoSlow })
        XCTAssertNil(slow.syllable)
        XCTAssertGreaterThan(slow.mine, 1.6 * slow.model)
    }

    /// 地圖's t said without its breath: 「息が足りない」 with the ms, and 子音 drops for the try.
    func testAMissingBreathIsNamedWithItsMilliseconds() throws {
        let breaths = [ConsonantScore.Breath(kind: .unaspirated, initial: "d", vot: 0.012, judged: .right),
                       ConsonantScore.Breath(kind: .aspirated, initial: "t", vot: 0.018, judged: .tooShort)]
        let d = try diagnose([4, 2], band: [4, 2], word: tones("地圖", [("dì", 4), ("tú", 2)]), breaths: breaths)
        let breath = try XCTUnwrap(d.issues.first { $0.kind == .breathShort })
        XCTAssertEqual(breath.syllable, 1)
        XCTAssertEqual(breath.mine, 18, accuracy: 1e-9)
        XCTAssertEqual(breath.model, SpeakDiagnosis.aspiratedTarget)
        XCTAssertEqual(breath.skill, .consonant)
        XCTAssertEqual(d.elements[.consonant], 68, "(100 + 35) / 2")
    }

    // MARK: - The AI ear in 直す所 (PhoneEar)

    func heard(_ part: PhoneEar.Part, _ wanted: String, as heard: String? = nil, logP: Double = -0.05,
               line: Double? = -2) -> PhoneEar.Verdict {
        PhoneEar.Verdict(part: part, wanted: wanted, logP: logP, line: line, heard: heard ?? wanted, heardP: 0.9)
    }

    /// 知道 with 知's vowel heard as 「i」 (an 「イ」 after zh): 「母音が違う音に聞こえる」 on that syllable, with how
    /// likely the wanted sound was against the natives' line, and 母音 drops for the try.
    func testAVowelHeardAsAnotherIsNamed() throws {
        let phones: [[PhoneEar.Verdict]?] = [
            [heard(.initial, "zh"), heard(.final, "-i(zh)", as: "i", logP: -4)],
            [heard(.initial, "d"), heard(.final, "ao")],
        ]
        let d = try diagnose([1, 4], band: [1, 4], word: tones("知道", [("zhī", 1), ("dào", 4)]), phones: phones)
        let vowel = try XCTUnwrap(d.issues.first { $0.kind == .vowelSound })
        XCTAssertEqual(vowel.syllable, 0)
        XCTAssertEqual(vowel.wanted, "-i(zh)")
        XCTAssertEqual(vowel.heard, "i")
        XCTAssertEqual(vowel.skill, .vowel)
        XCTAssertEqual(vowel.unit, .chance)
        XCTAssertEqual(vowel.mine, exp(-4), accuracy: 1e-9)
        XCTAssertEqual(vowel.model, exp(-2), accuracy: 1e-9)
        XCTAssertFalse(d.issues.contains { $0.kind == .consonantSound }, "both consonants were heard right")
        XCTAssertEqual(d.elements[.vowel], 68, "(35 + 100) / 2")
        XCTAssertEqual(d.elements[.consonant], 100)
    }

    /// zh said like z, -ing like -in: many people in Taiwan say them so and the review gate passes them, so the ear
    /// does not name them as a thing to fix and counts them as close (70), not wrong (35).
    func testTaiwanMergedSoundsAreNotNamed() throws {
        let phones: [[PhoneEar.Verdict]?] = [
            [heard(.initial, "zh", as: "z", logP: -4), heard(.final, "-i(zh)", as: "-i(z)", logP: -4)],
            [heard(.initial, "d"), heard(.final, "ao")],
        ]
        let d = try diagnose([1, 4], band: [1, 4], word: tones("知道", [("zhī", 1), ("dào", 4)]), phones: phones)
        XCTAssertFalse(d.issues.contains { $0.kind == .consonantSound })
        XCTAssertFalse(d.issues.contains { $0.kind == .vowelSound })
        XCTAssertEqual(d.elements[.consonant], 85, "(70 + 100) / 2")
        XCTAssertEqual(d.elements[.vowel], 85)
        XCTAssertTrue(PhoneEar.taiwanSame("ing", "in"))
        XCTAssertTrue(PhoneEar.taiwanSame("s", "sh"))
        XCTAssertFalse(PhoneEar.taiwanSame("zh", "j"), "zh heard as j is a real mistake")
        XCTAssertFalse(PhoneEar.taiwanSame("an", "ang"), "-an/-ang are kept apart in Taiwan")
    }

    /// The breath already names a consonant with its ms: the AI ear does not name the same consonant twice. A sound
    /// with no natives' line is not judged, and a sound under the line but still heard as itself is not named.
    func testTheAIEarDoesNotRepeatTheBreath() throws {
        let breaths = [ConsonantScore.Breath(kind: .unaspirated, initial: "d", vot: 0.012, judged: .right),
                       ConsonantScore.Breath(kind: .aspirated, initial: "t", vot: 0.018, judged: .tooShort)]
        let phones: [[PhoneEar.Verdict]?] = [
            [heard(.initial, "d", line: nil), heard(.final, "i", logP: -3)],
            [heard(.initial, "t", as: "d", logP: -5), heard(.final, "u")],
        ]
        let d = try diagnose([4, 2], band: [4, 2], word: tones("地圖", [("dì", 4), ("tú", 2)]), breaths: breaths,
                             phones: phones)
        XCTAssertNotNil(d.issues.first { $0.kind == .breathShort && $0.syllable == 1 })
        XCTAssertFalse(d.issues.contains { $0.kind == .consonantSound })
        XCTAssertFalse(d.issues.contains { $0.kind == .vowelSound }, "「i」 under the line but heard as 「i」")
        // 子音: d 100 (breath right, the ear has no line), t 35 (the lower of breath and ear). 母音: the weak 「i」
        // is close (70), not a mistake — natives' right sounds fall there too; u 100.
        XCTAssertEqual(d.elements[.consonant], 68)
        XCTAssertEqual(d.elements[.vowel], 85)
    }

    /// Only mistakes worth naming are named: a sound learners say for it (知 heard with the 「i」 of ジ, 四 with the
    /// 「u」 of ス, ü heard as u), or another the ear is very sure of. An unexpected sound the ear is not sure of is close.
    func testOnlyLikelyOrSureMistakesAreNamed() {
        func v(_ wanted: String, as heard: String, logP: Double, heardP: Double = 0.9) -> PhoneEar.Verdict {
            PhoneEar.Verdict(part: .final, wanted: wanted, logP: logP, line: -2, heard: heard, heardP: heardP)
        }
        XCTAssertTrue(v("-i(zh)", as: "i", logP: -3).named, "知 said like ジ")
        XCTAssertTrue(v("-i(z)", as: "u", logP: -3).named, "四 said like ス")
        XCTAssertTrue(v("v", as: "u", logP: -3).named)
        XCTAssertTrue(v("vn", as: "ing", logP: -3).named, "「in」 said for 「vn」, heard as its Taiwan twin")
        XCTAssertTrue(v("e", as: "ei", logP: -3).named, "e like エ")
        XCTAssertFalse(v("a", as: "e", logP: -3).named, "not a usual mix-up, and the ear is not sure")
        XCTAssertTrue(v("a", as: "e", logP: -6).named, "not usual, but about 360 times likelier")
        XCTAssertFalse(v("an", as: "ang", logP: -1).named, "above the line")
        XCTAssertFalse(v("ing", as: "in", logP: -6).named, "the sounds Taiwan does not keep apart")
        XCTAssertFalse(v("a", as: "a", logP: -6, heardP: 0.002).named, "heard as itself")
        XCTAssertTrue(PhoneEar.mixUp("zh", "j"))
        XCTAssertFalse(PhoneEar.mixUp("zh", "b"))
    }

    /// The parts of the score: the consonant is the ear's where it judged one, else the breath's; without the ear the
    /// breath alone.
    func testPhoneScores() {
        XCTAssertNil(PhoneEar.score(heard(.final, "a", line: nil)))
        XCTAssertEqual(PhoneEar.score(heard(.final, "a")), 100)
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", as: "e")), 70, "above the line, closer to another")
        XCTAssertEqual(PhoneEar.score(heard(.final, "an", as: "ang", logP: -3)), 35, "a usual mix-up")
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", as: "e", logP: -3)), 70, "unusual and not sure: close")
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", as: "e", logP: -6)), 35, "unusual but sure")
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", logP: -3)), 70, "weak but heard as itself")
        let none = PhoneEar.syllableScores([], breaths: [100, nil])
        XCTAssertEqual(none.consonants, [100, nil])
        XCTAssertTrue(none.vowels.isEmpty)
        let both = PhoneEar.syllableScores([[heard(.initial, "t", as: "d", logP: -3), heard(.final, "u")], nil],
                                           breaths: [100, 35])
        XCTAssertEqual(both.consonants, [35, 35])
        XCTAssertEqual(both.vowels, [100, nil])
        // The ear heard the consonant right: the breath's length out of range does not lower it.
        let earRight = PhoneEar.syllableScores([[heard(.initial, "t"), heard(.final, "u")]], breaths: [35])
        XCTAssertEqual(earRight.consonants, [100])
        XCTAssertEqual(PhoneEar.toneless("Lǜ"), "lü")
        XCTAssertEqual(PhoneEar.toneless("zhī"), "zhi")
        XCTAssertEqual(PhoneEar.parts(PhoneEar.toneless("xué")).final, "ve")
    }

    /// The list is at most three long, most important first, and a polish line only when there is nothing to fix.
    func testIssuesAreOrderedAndFew() throws {
        let breaths = [ConsonantScore.Breath(kind: .unaspirated, initial: "d", vot: 0.012, judged: .right),
                       ConsonantScore.Breath(kind: .aspirated, initial: "t", vot: nil, judged: .tooShort)]
        let d = try diagnose([1, 3], band: [4, 2], word: tones("地圖", [("dì", 4), ("tú", 2)]), slower: 2.2, breaths: breaths)
        XCTAssertLessThanOrEqual(d.issues.count, SpeakDiagnosis.maxIssues)
        XCTAssertEqual(d.issues.map(\.cost), d.issues.map(\.cost).sorted(by: >))
        XCTAssertNil(d.polish)
    }

    // MARK: - The review's pass line (SpeakGate) and the weak points (PronunciationWeakness)

    func gateVerdict(_ said: [Int], band natives: [Int], word: WordTones,
                     heard: PronunciationCatch.Heard) throws -> SpeakVerdict {
        let band = try XCTUnwrap(band(natives))
        let take = try XCTUnwrap(learner(said))
        let score = try XCTUnwrap(ProsodyScore.score(take, against: band))
        let d = SpeakDiagnosis.make(take: take, band: band, score: score, word: word, breaths: [], phones: [])
        return SpeakVerdict(score: score, heard: heard, take: take, trace: [], diagnosis: d)
    }

    /// The phone took it for the word: it passes (the review is for remembering the word) — only the score is shown,
    /// no lines — unless the tone judge clearly hears a syllable in another tone (under `heardWordLine`): a recognizer
    /// leans toward the word it knows (owner 2026-12-06: もう一度言わせる). Then the same two lines as without recognition.
    @MainActor
    func testTheGatePassesWhatTheRecognitionHeard() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let right = try gateVerdict([2, 4], band: [2, 4], word: word, heard: .word)
        let ok = SpeakGate.check(right, word: word)
        XCTAssertTrue(ok.passed)
        XCTAssertNil(ok.problem)
        XCTAssertNil(ok.advice)
        XCTAssertEqual(ok.score, right.score?.total)

        let swapped = try gateVerdict([4, 4], band: [2, 4], word: word, heard: .word)
        XCTAssertEqual(SpeakGate.decide(heard: .word, take: swapped.take, word: word, score: swapped.score, judge: nil).reason,
                       .passed, "without the tone judge the recognition alone decides")
        let judge = try XCTUnwrap(ToneJudge.shared)
        let first = try XCTUnwrap(judge.judge(swapped.take, word: word).first)
        let c = SpeakGate.check(swapped, word: word)
        if first.wanted < SpeakGate.heardWordLine {
            XCTAssertEqual(c.reason, .pitch(syllable: 0), "學 said in the 4th: asked again")
            XCTAssertFalse((c.problem ?? "").isEmpty)
            XCTAssertFalse((c.advice ?? "").isEmpty)
        } else {
            XCTAssertTrue(c.passed, "not clearly another tone: the recognition decides")
        }
        XCTAssertGreaterThan(SpeakGate.heardWordLine, 0)
        XCTAssertLessThan(SpeakGate.heardWordLine, judge.weights.line, "stricter than the line without recognition")
    }

    /// What the recognition wrote is read by its characters' readings: the same sounds (舒 for 書), or a sound most
    /// Taiwanese speakers do not keep apart (資 zī for 知 zhī), is the word; one tone apart names the syllable and the tone.
    @MainActor
    func testTheGateReadsWhatTheRecognitionWrote() {
        let zhidao = tones("知道", [("zhī", 1), ("dào", 4)])
        XCTAssertEqual(SpeakGate.compare(heard: "知道。", word: zhidao), .same)
        XCTAssertEqual(SpeakGate.compare(heard: "資道", word: zhidao), .same, "zh/z")
        let shu = tones("書", [("shū", 1)])
        XCTAssertEqual(SpeakGate.compare(heard: "舒", word: shu), .same, "both shū")
        XCTAssertEqual(SpeakGate.compare(heard: "樹", word: shu), .tone(0, 4))
        XCTAssertEqual(SpeakGate.compare(heard: "水", word: shu), .other)
        XCTAssertEqual(SpeakGate.compare(heard: "hello", word: shu), .other)
        XCTAssertTrue(SpeakGate.taiwanSame("leng", "len"))
        XCTAssertTrue(SpeakGate.taiwanSame("xing", "xin"))
        XCTAssertFalse(SpeakGate.taiwanSame("lang", "lan"), "never after a")
        XCTAssertFalse(SpeakGate.taiwanSame("shu", "xu"))
    }

    /// 書 said in the 4th and heard as 樹: not passed, one line on what (the syllable and the tone it was heard as) and
    /// one on how to say it.
    @MainActor
    func testAToneHeardAsAnotherSaysWhatAndHow() throws {
        let word = tones("書", [("shū", 1)])
        let v = try gateVerdict([4], band: [1], word: word, heard: .other("樹"))
        let c = SpeakGate.check(v, word: word)
        XCTAssertFalse(c.passed)
        XCTAssertEqual(c.reason, .otherWord("樹", syllable: 0, tone: 4))
        XCTAssertFalse((c.problem ?? "").isEmpty)
        XCTAssertFalse((c.advice ?? "").isEmpty)
        XCTAssertEqual(c.issue?.syllable, 0)
    }

    /// Without recognition the pitch decides: a whole tone said as another stops it, on that syllable; a 3+3 said as
    /// written still passes (natives change it, a listener still hears the word); the right tones pass.
    @MainActor
    func testWithoutRecognitionThePitchDecides() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        XCTAssertTrue(SpeakGate.check(try gateVerdict([2, 4], band: [2, 4], word: word, heard: .unavailable), word: word).passed)
        let swapped = SpeakGate.check(try gateVerdict([4, 4], band: [2, 4], word: word, heard: .unavailable), word: word)
        XCTAssertEqual(swapped.reason, .pitch(syllable: 0))
        XCTAssertNotNil(swapped.problem)
        XCTAssertNotNil(swapped.advice)
        let umbrella = tones("雨傘", [("yǔ", 3), ("sǎn", 3)])
        XCTAssertTrue(SpeakGate.check(try gateVerdict([3, 3], band: [2, 3], word: umbrella, heard: .unavailable),
                                      word: umbrella).passed)
    }

    /// The lab measures the very decision the review makes (`SpeakGate.decide` is what `check` says before its lines).
    @MainActor
    func testTheDecisionIsTheCheck() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        for (said, heard) in [([2, 4], PronunciationCatch.Heard.unavailable), ([4, 4], .unavailable), ([4, 4], .word),
                              ([2, 4], .other("學笑")), ([2, 4], .other("海"))] {
            let v = try gateVerdict(said, band: [2, 4], word: word, heard: heard)
            XCTAssertEqual(SpeakGate.decide(heard: heard, take: v.take, word: word, score: v.score).reason,
                           SpeakGate.check(v, word: word).reason, "\(said) \(heard)")
        }
    }

    /// The recognition wrote both syllables in other tones (雪小 for 學校): taking one back does not pass the word — every
    /// syllable it wrote differently has to be one the pitch says was right.
    @MainActor
    func testEverySyllableHeardInAnotherToneIsChecked() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let diffs = try XCTUnwrap(SpeakGate.toneDifferences(heard: "雪小", word: word))
        XCTAssertEqual(diffs.map { $0.syllable }, [0, 1])
        XCTAssertEqual(diffs.map { $0.tone }, [3, 3])
        XCTAssertEqual(SpeakGate.toneDifferences(heard: "學校", word: word)?.count, 0)
        XCTAssertNil(SpeakGate.toneDifferences(heard: "海", word: word))
        let v = try gateVerdict([2, 1], band: [2, 4], word: word, heard: .other("雪小"))
        let score = try XCTUnwrap(v.score)
        let reason = SpeakGate.decide(heard: v.heard, take: v.take, word: word, score: score, judge: nil).reason
        XCTAssertNotEqual(reason, .passed, "the 2nd syllable was said in the 1st tone")
        if score.syllables[0].total >= ProsodyScore.good {
            XCTAssertEqual(reason, .otherWord("雪小", syllable: 1, tone: 3), "the 1st is taken back, the 2nd is not")
        }
        let right = try gateVerdict([2, 4], band: [2, 4], word: word, heard: .other("雪小"))
        if let s = right.score, s.syllables.allSatisfy({ $0.total >= ProsodyScore.good }) {
            XCTAssertEqual(SpeakGate.decide(heard: right.heard, take: right.take, word: word, score: s, judge: nil).reason,
                           .passed, "both said right: both taken back")
        }
    }

    /// The pass-line table on lab recordings: right readings counted as passed or not, changed ones as stopped or not;
    /// with recognition only the recordings run through it, without it every one but a changed sound.
    @MainActor
    func testTheLabPassLineTableCounts() throws {
        var takes = labTakes()
        XCTAssertEqual(takes.count, 15)
        let none = GateLab.evaluate(takes)
        XCTAssertEqual(none.withRecognition.right.all + none.withRecognition.tone.all, 0, "nothing run through recognition")
        XCTAssertEqual(none.without.right.all, 6)
        XCTAssertEqual(none.without.tone.all, 9)
        XCTAssertEqual(none.unread, 0)
        // The recognition heard a right reading as the word, a changed one as the word too, and nothing in a third.
        let right = try XCTUnwrap(takes.firstIndex { $0.isCorrect })
        let changed = try XCTUnwrap(takes.firstIndex { !$0.isCorrect })
        let silent = try XCTUnwrap(takes.lastIndex { $0.isCorrect })
        takes[right].heard = "學校"
        takes[right].heardBy = "test"
        takes[changed].heard = "學校。"
        takes[changed].heardBy = "test"
        takes[silent].heard = ""
        takes[silent].heardBy = "—"
        XCTAssertEqual(GateLab.heard(takes[right]), .word)
        XCTAssertEqual(GateLab.heard(takes[silent]), .unavailable)
        XCTAssertNil(GateLab.heard(takes[1 + changed]))
        let some = GateLab.evaluate(takes)
        XCTAssertEqual(some.withRecognition.right.all, 2)
        XCTAssertGreaterThanOrEqual(some.withRecognition.right.hit, 1, "heard as the word: passed")
        XCTAssertEqual(some.withRecognition.tone.all, 1)
        // Heard as the word with a tone changed: stopped only where the tone judge clearly hears another tone (學校 has no
        // tone natives change, so both syllables are judged).
        let word = try XCTUnwrap(WordTones.make(headword: "學校", zhuyin: takes[changed].zhuyin, pinyin: nil))
        let judged = ToneJudge.shared?.judge(NormalizedSyllable.make(takes[changed].take, range: takes[changed].range),
                                             word: word) ?? []
        let stopped = judged.contains { $0.wanted < SpeakGate.heardWordLine }
        XCTAssertEqual(some.withRecognition.tone.hit, stopped ? 1 : 0)
        XCTAssertEqual(some.misses.contains { $0.take.id == takes[changed].id && $0.recognition && $0.reason == .passed },
                       !stopped)
        XCTAssertEqual(some.without.right.all, 6)
        // How lenient the recognition was: the changed tone it took for the word, and how many the tone judge stopped.
        XCTAssertEqual(none.leniency, GateLab.Leniency(), "nothing run through recognition")
        XCTAssertEqual(some.leniency.toneTakenAsWord, GateLab.Count(hit: 1, all: 1))
        XCTAssertEqual(some.leniency.judgeStops, GateLab.Count(hit: stopped ? 1 : 0, all: 1))
        XCTAssertEqual(some.leniency.rightKept.all, 1, "the right reading heard as the word (not the silent one)")
    }

    /// The AI ear's columns of the pass-line table: empty without its tones; with tones that clearly hear another tone
    /// on every syllable, every right reading is stopped (`ToneJudge.withEar`).
    @MainActor
    func testTheLabPassLineTableWithTheAIEar() throws {
        let takes = labTakes()
        let none = GateLab.evaluate(takes)
        XCTAssertEqual(none.earWithout, GateLab.Column(), "no AI ear: no columns")
        guard ToneJudge.shared != nil else { return }
        let deaf: [Int: Double] = [1: 0.0002, 2: 0.0002, 3: 0.0002, 4: 0.0002, 5: 0.9992]
        let ears = Dictionary(uniqueKeysWithValues: takes.map { ($0.id, [[Int: Double]?](repeating: deaf, count: 2)) })
        let report = GateLab.evaluate(takes, ears: ears)
        XCTAssertEqual(report.earWithout.right.all, 6)
        XCTAssertEqual(report.earWithout.right.hit, 0, "the ear clearly hears another tone: every right reading stopped")
        XCTAssertEqual(report.earWithout.tone, GateLab.Count(hit: 9, all: 9))
        XCTAssertEqual(report.without, none.without, "the columns without the AI ear do not change")
    }

    /// The lab's words-range rows: each recording gets a range from the same speaker's OTHER right readings (never its
    /// own, never another speaker's), only with `LearnerVoiceRange.wordsAtLeast` of them; the width ratio is per speaker.
    @MainActor
    func testTheLabTakesEachRangeFromTheSpeakersOtherRightReadings() throws {
        var takes: [LabTake] = []
        for v in [("A", 180.0, 360.0), ("B", 95.0, 190.0)] {
            let range = SpeakerRange(low: ProsodyAnalyzer.semitones(v.1 * 0.9), high: ProsodyAnalyzer.semitones(v.2 * 1.1))
            for (i, said) in ([[2, 4], [2, 4], [2, 4], [2, 4], [2, 4], [2, 4], [4, 4]] as [[Int]]).enumerated() {
                let take = try XCTUnwrap(ProsodyAnalyzer.analyze(word(said, low: v.1, high: v.2, seed: 400 + UInt64(i)),
                                                                 syllables: 2))
                takes.append(LabTake(id: UUID(), at: Date(), speaker: v.0, gender: "unknown", headword: "學校",
                                     zhuyin: "ㄒㄩㄝˊ ㄒㄧㄠˋ", correctTones: [2, 4], saidTones: said, range: range,
                                     take: take, heard: nil, heardBy: nil))
            }
        }
        let ranges = GateLab.wordsRanges(takes)
        XCTAssertEqual(ranges.count, takes.count, "6 right readings each: 5 others for a right one, 6 for the changed one")
        // A right reading's range leaves its own words out; the changed reading's uses all six.
        let a = takes.filter { $0.speaker == "A" }
        let others = a.dropFirst().filter(\.isCorrect).compactMap { LearnerVoiceRange.moments(of: $0.take) }
        XCTAssertEqual(ranges[a[0].id], SpeakerRange.fromWords(others))
        let all = a.filter(\.isCorrect).compactMap { LearnerVoiceRange.moments(of: $0.take) }
        XCTAssertEqual(ranges[a[6].id], SpeakerRange.fromWords(all))
        // The high voice's range sits about an octave above the low voice's.
        let high = try XCTUnwrap(ranges[a[0].id]), low = try XCTUnwrap(ranges[takes[7].id])
        XCTAssertGreaterThan((high.low + high.high) / 2, (low.low + low.high) / 2 + 6)
        // Too few others: no range (the speaker keeps only 4 right readings).
        let few = Array(takes.prefix(4)) + [takes[6]]
        XCTAssertTrue(GateLab.wordsRanges(few).isEmpty)
        XCTAssertEqual(GateLab.widthRatios(takes).count, 2)
        XCTAssertTrue(GateLab.widthRatios(few).isEmpty)
        let report = GateLab.evaluate(takes)
        XCTAssertEqual(report.wordsRange.right.all, 12)
        XCTAssertEqual(report.wordsRange.tone.all, 2)
    }

    /// The recognition first wrote another word (海), and the word is among its next candidates: the tone judge takes
    /// it back when every syllable's right tone is at `rescueLine` — never without the judge, never for a candidate that
    /// is another word, and the first candidate that is the word decides.
    @MainActor
    func testTheRecognitionsOtherCandidatesTakeTheWordBack() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let judge = try XCTUnwrap(ToneJudge.shared)
        XCTAssertGreaterThan(SpeakGate.rescueLine, judge.weights.line, "stricter than without recognition")
        XCTAssertLessThan(SpeakGate.rescueLine, judge.weights.sure)
        let right = try gateVerdict([2, 4], band: [2, 4], word: word, heard: .other("海"))
        let clear = judge.judge(right.take, word: word).allSatisfy { $0.wanted >= SpeakGate.rescueLine }
        func decide(_ v: SpeakVerdict, _ alternatives: [String], judge: ToneJudge? = ToneJudge.shared) -> SpeakGate.Reason {
            SpeakGate.decide(heard: v.heard, alternatives: alternatives, take: v.take, word: word, score: v.score,
                             judge: judge).reason
        }
        XCTAssertEqual(decide(right, []), .otherWord("海", syllable: nil, tone: nil), "the first text alone")
        XCTAssertEqual(decide(right, ["海嘯", "學校。"]) == .passed, clear, "the word second among the candidates")
        XCTAssertEqual(decide(right, ["海嘯", "孩子"]), .otherWord("海", syllable: nil, tone: nil), "no candidate is the word")
        XCTAssertNotEqual(decide(right, ["學校"], judge: nil), .passed, "never without the tone judge")
        // The word in other tones (雪小): besides, every syllable written differently has to be one the judge is sure of.
        let sure = judge.judge(right.take, word: word).allSatisfy { $0.wanted >= judge.weights.sure }
        XCTAssertEqual(decide(right, ["雪小"]) == .passed, clear && sure)
        // A whole tone said as another: not taken back when the judge clearly hears it.
        let swapped = try gateVerdict([4, 4], band: [2, 4], word: word, heard: .other("海"))
        if judge.judge(swapped.take, word: word).contains(where: { $0.wanted < SpeakGate.rescueLine }) {
            XCTAssertNotEqual(decide(swapped, ["學校"]), .passed)
        }
        // The check says what the decision says, and a word heard first is not looked at again.
        var withCandidates = right
        withCandidates.alternatives = ["學校"]
        XCTAssertEqual(SpeakGate.check(withCandidates, word: word).passed, clear)
        let heardWord = try gateVerdict([2, 4], band: [2, 4], word: word, heard: .word)
        XCTAssertEqual(SpeakGate.decide(heard: .word, alternatives: ["海"], take: heardWord.take, word: word,
                                        score: heardWord.score).reason,
                       SpeakGate.decide(heard: .word, take: heardWord.take, word: word, score: heardWord.score).reason)
    }

    /// The candidates for the whole text: each piece's alternatives with the other pieces as heard, without the text
    /// itself, without repeats (「科技。」 is 「科技」), at most `alternativesKept`.
    func testTheRecognitionsCandidatesForTheWholeText() {
        XCTAssertEqual(WordRecognizer.candidates(pieces: ["可記"], alternatives: [["可記", "科技", "科技。", "客機"]]),
                       ["科技", "客機"])
        XCTAssertEqual(WordRecognizer.candidates(pieces: ["我", "可記"], alternatives: [[], ["科技"]]), ["我科技"])
        XCTAssertEqual(WordRecognizer.candidates(pieces: ["一"], alternatives: [["二", "三", "四", "五", "六", "七"]]).count,
                       WordRecognizer.alternativesKept)
        XCTAssertEqual(WordRecognizer.candidates(pieces: [], alternatives: []), [])
    }

    /// The lab counts what the candidates change: right readings taken back, changed tones let through; recordings
    /// recognized before the candidates were kept are run again.
    @MainActor
    func testTheLabCountsWhatTheCandidatesChange() throws {
        var takes = labTakes()
        let right = try XCTUnwrap(takes.firstIndex { $0.isCorrect })
        let changed = try XCTUnwrap(takes.firstIndex { !$0.isCorrect })
        XCTAssertTrue(takes[right].needsRecognition)
        takes[right].heard = "海"
        takes[right].heardBy = "test"
        XCTAssertTrue(takes[right].needsRecognition, "recognized before the candidates were kept")
        takes[right].heardAlternatives = ["學校"]
        XCTAssertFalse(takes[right].needsRecognition)
        takes[changed].heard = "海"
        takes[changed].heardBy = "test"
        takes[changed].heardAlternatives = ["學校"]
        var silent = takes[right]
        silent.heardBy = "—"
        silent.heardAlternatives = nil
        XCTAssertFalse(silent.needsRecognition, "no engine on this phone: nothing to run again")
        let report = GateLab.evaluate(takes)
        func clear(_ t: LabTake) throws -> Bool {
            let w = try XCTUnwrap(WordTones.make(headword: t.headword, zhuyin: t.zhuyin, pinyin: nil))
            let judged = ToneJudge.shared?.judge(NormalizedSyllable.make(t.take, range: t.range), word: w) ?? []
            return !judged.isEmpty && judged.allSatisfy { $0.wanted >= SpeakGate.rescueLine }
        }
        let rightClear = try clear(takes[right]), changedClear = try clear(takes[changed])
        XCTAssertEqual(report.rescue.right, GateLab.Count(hit: rightClear ? 1 : 0, all: 1))
        XCTAssertEqual(report.rescue.tone.all, 1)
        XCTAssertEqual(report.rescue.tone.hit, changedClear ? 1 : 0)
        XCTAssertEqual(report.rescue.sound.all, 0)
        XCTAssertEqual(report.withRecognition.right.hit, report.rescue.right.hit, "the only right reading run through it")
    }

    /// Three tries, then 不正解; a try with nothing heard uses none.
    @MainActor
    func testThreeTriesThenWrong() throws {
        let miss = SpeakGate.Check(reason: .pitch(syllable: 0), score: 50)
        XCTAssertEqual(SpeakGate.step(miss, used: 1), .again(left: 2))
        XCTAssertEqual(SpeakGate.step(miss, used: 2), .again(left: 1))
        XCTAssertEqual(SpeakGate.step(miss, used: 3), .wrong)
        XCTAssertEqual(SpeakGate.step(SpeakGate.Check(reason: .notHeard, score: nil), used: 1), .again(left: 2))
        XCTAssertFalse(SpeakGate.Check(reason: .notHeard, score: nil).countsAsTry)
        XCTAssertEqual(SpeakGate.step(SpeakGate.Check(reason: .passed, score: 90), used: 3), .next)
        let silent = SpeakGate.check(SpeakVerdict(score: nil, heard: .unavailable, take: [], trace: []),
                                     word: tones("書", [("shū", 1)]))
        XCTAssertEqual(silent.reason, .notHeard)
        XCTAssertNotNil(silent.problem)
    }

    /// Every try keeps where it was said, the pass line and what was off (numbers and sound names, never the voice);
    /// the weak points add the marks up over four weeks and pick the learner's own words to practise.
    @MainActor
    func testTriesKeepTheirMarksAndTheWeakPointsAddThemUp() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let day: TimeInterval = 86_400
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let v = try gateVerdict([3, 4], band: [2, 4], word: word, heard: .other("雪校"))
        let gate = SpeakGate.check(v, word: word)
        XCTAssertEqual(gate.reason, .otherWord("雪校", syllable: 0, tone: 3))
        let a = try XCTUnwrap(PronunciationHistory.attempt(word, verdict: v, source: .review, gate: gate, at: now - day))
        XCTAssertEqual(a.source, .review)
        XCTAssertEqual(a.passed, false)
        let marks = try XCTUnwrap(a.marks)
        XCTAssertTrue(marks.contains { $0.kind == PronunciationHistory.Mark.heardTone && $0.tone == 2 && $0.heard == "3" })
        XCTAssertTrue(marks.contains { $0.syllable == 0 && $0.tone == 2 && $0.kind != PronunciationHistory.Mark.heardTone })

        let heardTone = PronunciationHistory.Mark(kind: PronunciationHistory.Mark.heardTone, syllable: 0, tone: 2, heard: "3")
        let tea = PronunciationHistory.Attempt(at: now - 3 * day, score: 55, source: .review, passed: false, marks: [heardTone])
        let older = PronunciationHistory.Attempt(at: now - 5 * day, score: 58, source: .review, passed: false, marks: marks)
        let r = PronunciationWeakness.report(["學校": [older, a], "茶": [tea]], now: now)
        let top = try XCTUnwrap(r.mistakes.first { $0.kind == PronunciationHistory.Mark.heardTone })
        XCTAssertEqual(top.count, 3)
        XCTAssertEqual(top.tone, 2)
        XCTAssertEqual(top.heard, "3")
        XCTAssertEqual(top.words, ["學校", "茶"], "most recent first")
        XCTAssertEqual(r.passRate, 0)
        XCTAssertEqual(r.gateTries, 3)

        let words = [word, tones("茶", [("chá", 2)]), tones("書", [("shū", 1)]), tones("時間", [("shí", 2), ("jiān", 1)])]
        let practice = PronunciationWeakness.practiceWords(for: top, words: words)
        XCTAssertEqual(Array(practice.prefix(2)), ["學校", "茶"])
        XCTAssertTrue(practice.contains("時間"), "another word with a 2nd tone")
        XCTAssertFalse(practice.contains("書"))
        XCTAssertTrue(PronunciationWeakness.report([:], now: now).mistakes.isEmpty)
    }

    // MARK: - Why a tone came out wrong (ToneTriage)

    /// A slip is one syllable said in another tone than natives say there: the dictionary's tone (what is remembered),
    /// the tone after the changes (what is said), and what the try sounded like. Neutral syllables and a try that had
    /// the natives' tone give none.
    func testASlipIsOneSyllableSaidInAnotherTone() throws {
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let slip = try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3))
        XCTAssertEqual(slip, ToneSlip(headword: "學校", syllable: 0, written: 2, wanted: 2, heard: 3))
        XCTAssertFalse(slip.isChanged)
        XCTAssertFalse(slip.saidAsWritten)
        XCTAssertNil(ToneSlip.make(word: school, syllable: 0, heard: 2), "the natives' tone: no slip")
        XCTAssertNil(ToneSlip.make(word: school, syllable: 2, heard: 3), "no such syllable")

        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        let asWritten = try XCTUnwrap(ToneSlip.make(word: hello, syllable: 0, heard: 3))
        XCTAssertEqual(asWritten.written, 3)
        XCTAssertEqual(asWritten.wanted, 2, "3 + 3: natives say the first as a 2nd")
        XCTAssertTrue(asWritten.saidAsWritten)
        XCTAssertNil(ToneSlip.make(word: hello, syllable: 0, heard: 2), "said as natives say it")
        XCTAssertEqual(ToneSlip.make(word: hello, syllable: 0, heard: 4)?.saidAsWritten, false)

        let table = tones("桌子", [("zhuō", 1), ("zi", 5)])
        XCTAssertNil(ToneSlip.make(word: table, syllable: 1, heard: 4), "neutral syllables are left out")
    }

    /// The two quick checks give the cause, in the order practice has to go: the rule (said as written, the tone
    /// known), then a pair not heard, then a tone not known, and only then the saying.
    func testTheCauseFollowsTheTwoChecks() throws {
        let school = try XCTUnwrap(ToneSlip.make(word: tones("學校", [("xué", 2), ("xiào", 4)]), syllable: 0, heard: 3))
        XCTAssertTrue(ToneTriage.decide(school, knewTone: true, heard: [true, true]) == (.saying, nil))
        XCTAssertTrue(ToneTriage.decide(school, knewTone: true, heard: [false, true]) == (.hearing, nil),
                      "one of the two missed: the pair is not heard")
        XCTAssertTrue(ToneTriage.decide(school, knewTone: false, heard: [true, false]) == (.hearing, .memory))
        XCTAssertTrue(ToneTriage.decide(school, knewTone: false, heard: [true, true]) == (.memory, nil))
        XCTAssertTrue(ToneTriage.decide(school, knewTone: true, heard: []) == (.saying, nil),
                      "the two versions could not be made: hearing is not judged")
        XCTAssertEqual(ToneTriage.hearingTrials, 2)

        let hello = try XCTUnwrap(ToneSlip.make(word: tones("你好", [("nǐ", 3), ("hǎo", 3)]), syllable: 0, heard: 3))
        XCTAssertTrue(ToneTriage.decide(hello, knewTone: true, heard: [true, true]) == (.rule, nil))
        XCTAssertTrue(ToneTriage.decide(hello, knewTone: true, heard: [true, false]) == (.rule, .hearing))
        XCTAssertTrue(ToneTriage.decide(hello, knewTone: false, heard: [true, true]) == (.memory, nil),
                      "the written tone not known: not the rule")
    }

    /// The listening counts say whether a pair is heard only once there are enough questions on it.
    func testTheListeningCountsSayWhetherAPairIsHeard() {
        var stats = ListeningStats()
        XCTAssertNil(ToneTriage.hearsPair(stats, 2, 3))
        for _ in 0..<2 { stats.record(heard: [2], chose: [3]) }
        for _ in 0..<2 { stats.record(heard: [2], chose: [2]) }
        XCTAssertTrue(stats.pair(2, 3) == (4, 2))
        XCTAssertTrue(stats.pair(3, 2) == (4, 2), "both directions together")
        XCTAssertEqual(ToneTriage.hearsPair(stats, 2, 3), false, "half missed")
        XCTAssertNil(ToneTriage.hearsPair(stats, 1, 4), "no questions on that pair")
        for _ in 0..<12 { stats.record(heard: [3], chose: [3]) }
        XCTAssertTrue(stats.pair(2, 3) == (16, 2))
        XCTAssertEqual(ToneTriage.hearsPair(stats, 2, 3), true, "an eighth missed")
        stats.record(heard: [2, 4], chose: [3, 4])
        XCTAssertTrue(stats.pair(2, 3) == (16, 2), "whole-word questions are not counted for a single pair")
    }

    /// Without asking, the records give a cause only when they say one: the same syllable's finding of the last two
    /// weeks, a tone said as written at a change, a pair the listening counts show as not heard.
    func testTheRecordsGiveACauseOnlyWhenTheySayOne() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let slip = try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3))
        XCTAssertNil(ToneTriage.guess(slip, last: nil, listening: ListeningStats(), now: now))

        var deaf = ListeningStats()
        for _ in 0..<3 { deaf.record(heard: [3], chose: [2]) }
        deaf.record(heard: [2], chose: [2])
        let heard = try XCTUnwrap(ToneTriage.guess(slip, last: nil, listening: deaf, now: now))
        XCTAssertEqual(heard.cause, .hearing)
        XCTAssertFalse(heard.asked)

        let found = ToneTriage.Finding(slip: slip, cause: .memory, also: nil, asked: true, at: now.addingTimeInterval(-3 * 86_400))
        let again = try XCTUnwrap(ToneTriage.guess(slip, last: found, listening: ListeningStats(), now: now))
        XCTAssertEqual(again.cause, .memory)
        XCTAssertFalse(again.asked)
        XCTAssertEqual(again.at, now)
        var old = found
        old.at = now.addingTimeInterval(-20 * 86_400)
        XCTAssertNil(ToneTriage.guess(slip, last: old, listening: ListeningStats(), now: now), "older than two weeks")
        let other = try XCTUnwrap(ToneSlip.make(word: school, syllable: 1, heard: 1))
        XCTAssertNil(ToneTriage.guess(other, last: found, listening: ListeningStats(), now: now), "another syllable")

        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        let asWritten = try XCTUnwrap(ToneSlip.make(word: hello, syllable: 0, heard: 3))
        XCTAssertEqual(ToneTriage.guess(asWritten, last: nil, listening: ListeningStats(), now: now)?.cause, .rule)
        let rule = ToneTriage.Finding(slip: asWritten, cause: .rule, also: nil, asked: true, at: now.addingTimeInterval(-86_400))
        let fourth = try XCTUnwrap(ToneSlip.make(word: hello, syllable: 0, heard: 4))
        XCTAssertNil(ToneTriage.guess(fourth, last: rule, listening: ListeningStats(), now: now),
                     "a rule finding is not used again for a try that was not said as written")
    }

    /// The causes of the last four weeks count each word's syllable once, by its latest finding.
    func testTheCausesCountEachSyllableOnce() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let a = try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3))
        let b = try XCTUnwrap(ToneSlip.make(word: school, syllable: 1, heard: 1))
        func finding(_ slip: ToneSlip, _ cause: ToneCause, days: Double) -> ToneTriage.Finding {
            ToneTriage.Finding(slip: slip, cause: cause, also: nil, asked: true, at: now.addingTimeInterval(-days * 86_400))
        }
        let counts = ToneTriage.causes([finding(a, .memory, days: 9), finding(a, .saying, days: 2), finding(b, .hearing, days: 5),
                                        finding(b, .memory, days: 40)], now: now)
        XCTAssertEqual(counts, [.saying: 1, .hearing: 1])
        XCTAssertTrue(ToneTriage.causes([], now: now).isEmpty)
    }

    /// 「こう聞こえました」 writes the syllable in the tone it sounded like: the mark goes on a or e, the o of ou, else the
    /// last vowel; the neutral tone has none.
    func testPinyinInAnotherTone() {
        XCTAssertEqual(PinyinTone.retone("xué", to: 3), "xuě")
        XCTAssertEqual(PinyinTone.retone("hǎo", to: 4), "hào")
        XCTAssertEqual(PinyinTone.retone("liú", to: 4), "liù")
        XCTAssertEqual(PinyinTone.retone("guì", to: 1), "guī")
        XCTAssertEqual(PinyinTone.retone("lǜ", to: 2), "lǘ")
        XCTAssertEqual(PinyinTone.retone("ōu", to: 3), "ǒu")
        XCTAssertEqual(PinyinTone.retone("xióng", to: 1), "xiōng")
        XCTAssertEqual(PinyinTone.retone("zi", to: 5), "zi")
        XCTAssertEqual(PinyinTone.retone("tú", to: 2), "tú")
    }

    /// A try the pass line stops on one syllable's tone carries the slip the cause check works on.
    @MainActor
    func testAStoppedToneCarriesItsSlip() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let stopped = SpeakGate.check(try gateVerdict([4, 4], band: [2, 4], word: word, heard: .unavailable), word: word)
        XCTAssertEqual(stopped.reason, .pitch(syllable: 0))
        if let slip = stopped.slip {
            XCTAssertEqual(slip.headword, "學校")
            XCTAssertEqual(slip.syllable, 0)
            XCTAssertEqual(slip.wanted, 2)
            XCTAssertNotEqual(slip.heard, 2)
            XCTAssertEqual(ToneTriage.slip(stopped), slip)
        }
        XCTAssertNil(SpeakGate.check(try gateVerdict([2, 4], band: [2, 4], word: word, heard: .unavailable), word: word).slip)
        let heardTone = SpeakGate.check(try gateVerdict([2, 4], band: [2, 4], word: word, heard: .other("學笑")), word: word)
        if case .otherWord(_, syllable: let k?, tone: let tone?) = heardTone.reason {
            XCTAssertEqual(heardTone.slip, ToneSlip.make(word: word, syllable: k, heard: tone))
        }
    }

    // MARK: - The practice for a pair that is not heard (TonePairDrill)

    /// Whether a pair is heard now comes from the latest answers: misses from before the practice age out.
    func testAPairMissedAtFirstIsHeardAfterPractice() {
        var stats = ListeningStats()
        for _ in 0..<4 { stats.record(heard: [2], chose: [3]) }
        XCTAssertEqual(ToneTriage.hearsPair(stats, 2, 3), false)
        for _ in 0..<ListeningStats.recentKept { stats.record(heard: [2], chose: [2]) }
        XCTAssertTrue(stats.pair(2, 3) == (16, 4), "the lifetime counts keep the early misses")
        XCTAssertTrue(stats.recentPair(2, 3) == (12, 0), "the latest twelve do not")
        XCTAssertEqual(ToneTriage.hearsPair(stats, 2, 3), true)
        XCTAssertEqual(stats.recent?["2"]?.count, ListeningStats.recentKept)

        // Counts saved before the latest answers were kept still say what they said.
        var old = ListeningStats()
        old.asked = ["2": 6, "3": 2]
        old.confusions = ["2>3": 3]
        XCTAssertEqual(ToneTriage.hearsPair(old, 2, 3), false)
        XCTAssertTrue(old.recentPair(2, 3) == (0, 0))
    }

    /// A session on a pair: ten questions, each tone the answer five times; the slip's word first among the learner's
    /// own words, at most four of them, each once and only on a syllable said as written in one of the two tones; the
    /// rest one-syllable real words, never the same set twice in a row.
    func testAPairSessionMixesFixedWordsAndTheLearnersOwn() {
        let milk = tones("牛奶", [("niú", 2), ("nǎi", 3)])
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        let map = tones("地圖", [("dì", 4), ("tú", 2)])
        let tea = tones("茶", [("chá", 2)])
        let cup = tones("一杯", [("yī", 1), ("bēi", 1)])
        XCTAssertEqual(TonePairDrill.ownSyllables(milk, 2, 3), [0, 1])
        XCTAssertEqual(TonePairDrill.ownSyllables(school, 2, 3), [0])
        XCTAssertEqual(TonePairDrill.ownSyllables(hello, 2, 3), [1], "the first is said as a 2nd but written as a 3rd: not asked")
        XCTAssertEqual(TonePairDrill.ownSyllables(tea, 2, 3), [], "one-syllable words are the fixed sets' job")
        XCTAssertEqual(TonePairDrill.ownSyllables(cup, 1, 2), [])
        XCTAssertEqual(TonePairDrill.sets(2, 3).count, 10)
        XCTAssertEqual(TonePairDrill.sets(1, 2).count, 9, "買 has no 1st-tone partner in its set")

        var rng = SplitMix(seed: 11)
        let session = TonePairDrill.session(pair: (2, 3), first: map, words: [milk, school, hello, tea, cup, map, milk],
                                            using: &rng)
        XCTAssertEqual(session.count, 10)
        XCTAssertEqual(session.filter { $0.tone == 2 }.count, 5)
        XCTAssertEqual(session.filter { $0.tone == 3 }.count, 5)
        XCTAssertTrue(session.allSatisfy { Set([$0.tone, $0.other]) == Set([2, 3]) })
        XCTAssertEqual(Set(session.map(\.id)).count, 10)
        var own: [String] = []
        var lastSet = ""
        for (i, q) in session.enumerated() {
            switch q.kind {
            case .own(let word, let k, let moved):
                own.append(word.headword)
                XCTAssertTrue([1, 3, 6, 8].contains(i), "own words come second, fourth, seventh and ninth")
                let natural = ToneSandhi.surface(word)[k].said
                XCTAssertTrue(TonePairDrill.ownSyllables(word, 2, 3).contains(k))
                XCTAssertEqual(moved, natural != q.tone, "moved only when the tone played is not the word's own")
                lastSet = ""
            case .set(let id, let played, let other):
                XCTAssertNotEqual(id, lastSet, "never the same set twice in a row")
                XCTAssertEqual(played.tones, [q.tone])
                XCTAssertEqual(other.tones, [q.other])
                lastSet = id
            }
        }
        XCTAssertEqual(own.first, "地圖", "the slip's word first")
        XCTAssertEqual(Set(own), ["地圖", "牛奶", "學校", "你好"])
        XCTAssertEqual(own.count, 4)

        var again = SplitMix(seed: 11)
        let none = TonePairDrill.session(pair: (1, 4), words: [], using: &again)
        XCTAssertEqual(none.count, 10)
        XCTAssertTrue(none.allSatisfy { if case .set = $0.kind { true } else { false } })
        XCTAssertTrue(TonePairDrill.session(pair: (2, 2), words: [milk], using: &again).isEmpty)
        XCTAssertTrue(TonePairDrill.session(pair: (2, 5), words: [milk], using: &again).isEmpty)
    }

    /// The pairs to practise: what a cause check found not heard in the last four weeks (the latest first), then the
    /// pair the counts show as mixed up most — each only until the latest answers show it as heard.
    func testThePairsToTrainComeFromTheFindingsAndTheCounts() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let rise = try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3))
        let fall = try XCTUnwrap(ToneSlip.make(word: school, syllable: 1, heard: 1))
        func finding(_ slip: ToneSlip, _ cause: ToneCause, also: ToneCause? = nil, days: Double) -> ToneTriage.Finding {
            ToneTriage.Finding(slip: slip, cause: cause, also: also, asked: true, at: now.addingTimeInterval(-days * day))
        }
        let findings = [finding(rise, .hearing, days: 6), finding(fall, .rule, also: .hearing, days: 2),
                        finding(rise, .saying, days: 1), finding(fall, .hearing, days: 40)]
        var stats = ListeningStats()
        func pairs() -> [[Int]] { TonePairDrill.pairsToTrain(findings: findings, stats: stats, now: now).map { [$0.0, $0.1] } }
        XCTAssertEqual(pairs(), [[1, 4], [2, 3]], "the latest finding of the ear first, lower tone first")

        for _ in 0..<3 { stats.record(heard: [1], chose: [2]) }
        XCTAssertEqual(pairs(), [[1, 4], [2, 3], [1, 2]], "then the pair the counts show most")

        for _ in 0..<6 { stats.record(heard: [2], chose: [2]); stats.record(heard: [3], chose: [3]) }
        XCTAssertEqual(pairs(), [[1, 4], [1, 2]], "2 and 3 are heard now")
        XCTAssertTrue(TonePairDrill.pairsToTrain(findings: [], stats: ListeningStats(), now: now).isEmpty)
    }

    // MARK: - 変調の練習 (ToneRuleDrill)

    /// Which syllables the rule practice can ask, and the tone natives say: the third tones of a run but the last
    /// change; the last, and a third before another tone, keep theirs; 一 by what follows it; 不 before a fourth.
    func testTheRulePracticeAsksTheSyllablesThatChangeAndTheOnesThatKeepTheirTone() {
        typealias Ask = ToneRuleDrill.Ask
        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        XCTAssertEqual(ToneRuleDrill.asks(hello, rule: .third),
                       [Ask(syllable: 0, said: 2, changes: true, reason: .thirdBeforeThird),
                        Ask(syllable: 1, said: 3, changes: false, reason: .thirdLast)])
        let hall = tones("展覽館", [("zhǎn", 3), ("lǎn", 3), ("guǎn", 3)])
        XCTAssertEqual(ToneRuleDrill.asks(hall, rule: .third).map(\.said), [2, 2, 3])
        let teacher = tones("老師", [("lǎo", 3), ("shī", 1)])
        XCTAssertEqual(ToneRuleDrill.asks(teacher, rule: .third),
                       [Ask(syllable: 0, said: 3, changes: false, reason: .thirdBeforeOther)])
        let apple = tones("蘋果", [("píng", 2), ("guǒ", 3)])
        XCTAssertTrue(ToneRuleDrill.asks(apple, rule: .third).isEmpty, "a last third tone after another tone is not about the rule")
        let sister = tones("姐姐", [("jiě", 3), ("jie", 5)])
        XCTAssertTrue(ToneRuleDrill.asks(sister, rule: .third).isEmpty, "words with a neutral tone are left out")
        XCTAssertTrue(ToneRuleDrill.asks(tones("好", [("hǎo", 3)]), rule: .third).isEmpty)

        let same = tones("一樣", [("yī", 1), ("yàng", 4)])
        XCTAssertEqual(ToneRuleDrill.asks(same, rule: .yi), [Ask(syllable: 0, said: 2, changes: true, reason: .yiBeforeFourth)])
        // A reading that writes 一 already changed gives the same answer, and the character's own tone is still the 1st.
        let sameChanged = tones("一樣", [("yí", 2), ("yàng", 4)])
        XCTAssertEqual(ToneRuleDrill.asks(sameChanged, rule: .yi), ToneRuleDrill.asks(same, rule: .yi))
        XCTAssertEqual(ToneRuleDrill.ownTone(sameChanged, 0), 1)
        let day = tones("一天", [("yī", 1), ("tiān", 1)])
        XCTAssertEqual(ToneRuleDrill.asks(day, rule: .yi), [Ask(syllable: 0, said: 4, changes: true, reason: .yiBeforeOther)])
        let firstPlace = tones("第一", [("dì", 4), ("yī", 1)])
        XCTAssertEqual(ToneRuleDrill.asks(firstPlace, rule: .yi), [Ask(syllable: 1, said: 1, changes: false, reason: .yiKeeps)])
        let january = tones("一月", [("yī", 1), ("yuè", 4)])
        XCTAssertEqual(ToneRuleDrill.asks(january, rule: .yi), [Ask(syllable: 0, said: 1, changes: false, reason: .yiKeeps)])
        XCTAssertTrue(ToneRuleDrill.asks(same, rule: .third).isEmpty)
        XCTAssertTrue(ToneRuleDrill.asks(hello, rule: .yi).isEmpty)

        let dont = tones("不要", [("bù", 4), ("yào", 4)])
        XCTAssertEqual(ToneRuleDrill.asks(dont, rule: .bu), [Ask(syllable: 0, said: 2, changes: true, reason: .buBeforeFourth)])
        let bad = tones("不好", [("bù", 4), ("hǎo", 3)])
        XCTAssertEqual(ToneRuleDrill.asks(bad, rule: .bu), [Ask(syllable: 0, said: 4, changes: false, reason: .buKeeps)])
        XCTAssertEqual(ToneRuleDrill.ownTone(tones("不要", [("bú", 2), ("yào", 4)]), 0), 4)
        XCTAssertEqual(ToneRuleDrill.ownTone(hello, 1), 3)

        // Every fixed word reads, and has something to ask for its rule; each rule has changes and tones kept.
        for rule in ToneRuleDrill.Rule.allCases {
            let words = ToneRuleDrill.fixedWords(rule)
            XCTAssertEqual(words.count, ToneRuleDrill.fixed[rule]?.count)
            XCTAssertEqual(Set(words.map(\.headword)).count, words.count)
            for w in words { XCTAssertFalse(ToneRuleDrill.asks(w, rule: rule).isEmpty, w.headword) }
            let all = words.flatMap { ToneRuleDrill.asks($0, rule: rule) }
            XCTAssertGreaterThanOrEqual(all.filter(\.changes).count, 6)
            XCTAssertGreaterThanOrEqual(all.filter { !$0.changes }.count, 4)
            XCTAssertTrue(all.allSatisfy { rule.choices.contains($0.said) })
        }
    }

    /// A session on a rule: eight questions, three of them syllables that keep their tone, no word twice; the slip's
    /// word first, on the syllable that changes; at most four of the learner's own words.
    func testARuleSessionStartsWithTheSlipsWordAndMixesChangesWithTonesKept() {
        let umbrella = tones("雨傘", [("yǔ", 3), ("sǎn", 3)])
        let fruit = tones("水果", [("shuǐ", 3), ("guǒ", 3)])
        let phone = tones("手機", [("shǒu", 3), ("jī", 1)])
        let boss = tones("老闆", [("lǎo", 3), ("bǎn", 3)])
        let wash = tones("洗澡", [("xǐ", 3), ("zǎo", 3)])
        let map = tones("地圖", [("dì", 4), ("tú", 2)])
        var rng = SplitMix(seed: 7)
        let session = ToneRuleDrill.session(rule: .third, first: umbrella, words: [fruit, phone, boss, wash, map, umbrella],
                                            using: &rng)
        XCTAssertEqual(session.count, 8)
        XCTAssertEqual(session.first?.word.headword, "雨傘")
        XCTAssertEqual(session.first?.ask, ToneRuleDrill.Ask(syllable: 0, said: 2, changes: true, reason: .thirdBeforeThird))
        XCTAssertEqual(Set(session.map { $0.word.headword }).count, 8, "no word twice")
        XCTAssertEqual(Set(session.map(\.id)).count, 8)
        XCTAssertEqual(session.filter { !$0.ask.changes }.count, 3)
        XCTAssertEqual(session.filter(\.own).count, 4, "the slip's word and three more of the learner's")
        XCTAssertFalse(session.contains { $0.word.headword == "地圖" }, "a word the rule has nothing to ask about")
        for q in session {
            XCTAssertEqual(q.rule, .third)
            XCTAssertTrue(ToneRuleDrill.asks(q.word, rule: .third).contains(q.ask))
        }

        var other = SplitMix(seed: 3)
        let yi = ToneRuleDrill.session(rule: .yi, words: [map], using: &other)
        XCTAssertEqual(yi.count, 8)
        XCTAssertTrue(yi.allSatisfy { !$0.own && $0.word.headword.contains("一") })
        XCTAssertEqual(yi.filter { !$0.ask.changes }.count, 3)
        XCTAssertTrue(yi.allSatisfy { [1, 2, 4].contains($0.ask.said) })
        let bu = ToneRuleDrill.session(rule: .bu, words: [], using: &other)
        XCTAssertEqual(bu.count, 8)
        XCTAssertEqual(bu.filter { !$0.ask.changes }.count, 3)
        XCTAssertTrue(ToneRuleDrill.session(rule: .bu, words: [], count: 0, using: &other).isEmpty)
    }

    /// The rule a slip belongs to, when a rule counts as known, and which rules the daily page offers: those a slip of
    /// the last four weeks was put down to, the latest first, until the latest answers show the rule as known.
    func testTheRulesToTrainComeFromTheFindingsUntilTheAnswersShowTheRuleAsKnown() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let third = try XCTUnwrap(ToneSlip.make(word: tones("你好", [("nǐ", 3), ("hǎo", 3)]), syllable: 0, heard: 3))
        let yi = try XCTUnwrap(ToneSlip.make(word: tones("一樣", [("yī", 1), ("yàng", 4)]), syllable: 0, heard: 1))
        let bu = try XCTUnwrap(ToneSlip.make(word: tones("不要", [("bù", 4), ("yào", 4)]), syllable: 0, heard: 4))
        let plain = try XCTUnwrap(ToneSlip.make(word: tones("地圖", [("dì", 4), ("tú", 2)]), syllable: 1, heard: 3))
        XCTAssertEqual(ToneRuleDrill.rule(of: third), .third)
        XCTAssertEqual(ToneRuleDrill.rule(of: yi), .yi)
        XCTAssertEqual(ToneRuleDrill.rule(of: bu), .bu)
        XCTAssertNil(ToneRuleDrill.rule(of: plain), "no change at this syllable")

        XCTAssertNil(ToneRuleDrill.knows([true, true, true, true, true]), "too few answers to say")
        XCTAssertEqual(ToneRuleDrill.knows([true, true, true, true, true, true]), true)
        XCTAssertEqual(ToneRuleDrill.knows([true, true, true, false, true, true, true, true]), true, "one miss in eight still passes")
        XCTAssertEqual(ToneRuleDrill.knows([true, false, true, false, true, true, true, true]), false)
        let full = ToneRuleDrill.adding(true, to: Array(repeating: false, count: ToneRuleDrill.recentKept))
        XCTAssertEqual(full.count, ToneRuleDrill.recentKept)
        XCTAssertEqual(full.last, true)

        func finding(_ slip: ToneSlip, _ cause: ToneCause, also: ToneCause? = nil, daysAgo: Double) -> ToneTriage.Finding {
            ToneTriage.Finding(slip: slip, cause: cause, also: also, asked: true, at: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let findings = [finding(third, .rule, daysAgo: 5), finding(yi, .rule, also: .hearing, daysAgo: 1),
                        finding(bu, .rule, daysAgo: 40), finding(plain, .memory, daysAgo: 2)]
        XCTAssertEqual(ToneRuleDrill.rulesToTrain(findings: findings, recent: [:], now: now), [.yi, .third])
        let known = Array(repeating: true, count: 8)
        XCTAssertEqual(ToneRuleDrill.rulesToTrain(findings: findings, recent: [.yi: known], now: now), [.third])
        XCTAssertEqual(ToneRuleDrill.rulesToTrain(findings: findings, recent: [.yi: known, .third: known], now: now), [])
        XCTAssertEqual(ToneRuleDrill.rulesToTrain(findings: findings, recent: [.third: [true, false, false]], now: now),
                       [.yi, .third], "too few answers: still offered")
    }

    /// The spoken step: on a 3rd tone, 一 or 不 that becomes a 2nd (the judge hears that change not made; not 一 said as a 4th),
    /// "not made" only when the syllable sounds like its own tone AND the said tone is unlikely, else "unclear".
    func testTheSpokenStepTellsTheChangeMadeFromTheChangeNotMade() throws {
        let nihao = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        let asks = ToneRuleDrill.asks(nihao, rule: .third)
        let change = try XCTUnwrap(asks.first { $0.changes })
        let keep = try XCTUnwrap(asks.first { !$0.changes })
        XCTAssertEqual(change.syllable, 0)
        XCTAssertEqual(change.said, 2)
        func question(_ ask: ToneRuleDrill.Ask, rule: ToneRuleDrill.Rule = .third) -> ToneRuleDrill.Question {
            ToneRuleDrill.Question(id: "q", rule: rule, word: nihao, ask: ask, own: false)
        }
        XCTAssertTrue(ToneRuleDrill.canSpeak(question(change)))
        XCTAssertFalse(ToneRuleDrill.canSpeak(question(keep)), "the last 3rd keeps its tone: nothing to hear changed")
        let yiyang = tones("一樣", [("yī", 1), ("yàng", 4)])
        let yiAsk = try XCTUnwrap(ToneRuleDrill.asks(yiyang, rule: .yi).first { $0.changes })
        XCTAssertEqual(yiAsk.said, 2)
        XCTAssertTrue(ToneRuleDrill.canSpeak(ToneRuleDrill.Question(id: "y", rule: .yi, word: yiyang, ask: yiAsk, own: false)),
                      "一 said as a 2nd: the judge hears it kept level")
        let yitian = tones("一天", [("yī", 1), ("tiān", 1)])
        let yiFourth = try XCTUnwrap(ToneRuleDrill.asks(yitian, rule: .yi).first { $0.changes })
        XCTAssertEqual(yiFourth.said, 4)
        XCTAssertFalse(ToneRuleDrill.canSpeak(ToneRuleDrill.Question(id: "t", rule: .yi, word: yitian, ask: yiFourth, own: false)),
                       "一 said as a 4th falls too little in natives' speech to tell from a 1st")
        let buyao = tones("不要", [("bù", 4), ("yào", 4)])
        let buAsk = try XCTUnwrap(ToneRuleDrill.asks(buyao, rule: .bu).first { $0.changes })
        XCTAssertTrue(ToneRuleDrill.canSpeak(ToneRuleDrill.Question(id: "b", rule: .bu, word: buyao, ask: buAsk, own: false)))
        XCTAssertEqual(ToneRuleDrill.ownTone(buyao, buAsk.syllable), 4)

        let own = ToneRuleDrill.ownTone(nihao, change.syllable)
        XCTAssertEqual(own, 3)
        func heard(_ tone: Int, wanted: Double) -> ToneJudge.Syllable {
            ToneJudge.Syllable(wanted: wanted, heard: tone, heardChance: tone == 2 ? wanted : 0.7)
        }
        XCTAssertEqual(ToneRuleDrill.spoken(heard(2, wanted: 0.8), ask: change, own: own), .made)
        XCTAssertEqual(ToneRuleDrill.spoken(heard(2, wanted: 0.35), ask: change, own: own), .made, "heard as the 2nd decides")
        XCTAssertEqual(ToneRuleDrill.spoken(heard(3, wanted: 0.05), ask: change, own: own), .notMade)
        XCTAssertEqual(ToneRuleDrill.spoken(heard(3, wanted: ToneRuleDrill.spokenLine), ask: change, own: own), .unclear,
                       "the 2nd still likely: do not say the change was not made")
        XCTAssertEqual(ToneRuleDrill.spoken(heard(4, wanted: 0.05), ask: change, own: own), .unclear, "another tone: ask again")

        // 一 / 不: a stricter line (natives' 一 / 不 often rise only a little).
        let buOwn = ToneRuleDrill.ownTone(buyao, buAsk.syllable)
        XCTAssertEqual(ToneRuleDrill.spoken(heard(2, wanted: 0.4), ask: buAsk, own: buOwn, rule: .bu), .made)
        XCTAssertEqual(ToneRuleDrill.spoken(heard(4, wanted: 0.01), ask: buAsk, own: buOwn, rule: .bu), .notMade)
        XCTAssertEqual(ToneRuleDrill.spoken(heard(4, wanted: 0.05), ask: buAsk, own: buOwn, rule: .bu), .unclear,
                       "a 2nd still somewhat likely: do not say 不 was kept")
        XCTAssertEqual(ToneRuleDrill.spoken(heard(1, wanted: 0.01), ask: yiAsk, own: 1, rule: .yi), .notMade)
        XCTAssertLessThan(ToneRuleDrill.notMadeLine(.yi), ToneRuleDrill.notMadeLine(.third))
    }

    // MARK: - 声の動かし方の練習 (ToneSayDrill)

    /// The target of a slip: the syllable's tone as natives say it, with the tone said before it, else after it, else
    /// alone; a syllable that a rule changes belongs to the rule practice.
    func testTheVoicePracticeTargetsTheSlipsPairOfTones() throws {
        typealias Target = ToneSayDrill.Target
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let second = try XCTUnwrap(ToneSlip.make(word: school, syllable: 1, heard: 1))
        XCTAssertEqual(ToneSayDrill.target(second, word: school), Target(tone: 4, neighbour: 2, before: true))
        XCTAssertEqual(ToneSayDrill.target(second, word: school)?.key, "2-4>")
        let first = try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3))
        XCTAssertEqual(ToneSayDrill.target(first, word: school), Target(tone: 2, neighbour: 4, before: false),
                       "nothing before it: the tone after it")
        XCTAssertEqual(ToneSayDrill.target(first, word: school)?.key, "<2-4")

        let horse = tones("馬", [("mǎ", 3)])
        let alone = try XCTUnwrap(ToneSlip.make(word: horse, syllable: 0, heard: 2))
        XCTAssertEqual(ToneSayDrill.target(alone, word: horse), Target(tone: 3, neighbour: nil, before: false))
        XCTAssertEqual(ToneSayDrill.target(alone, word: horse)?.key, "3")

        let dumpling = tones("水餃", [("shuǐ", 3), ("jiǎo", 3)])
        let changed = try XCTUnwrap(ToneSlip.make(word: dumpling, syllable: 0, heard: 3))
        XCTAssertNil(ToneSayDrill.target(changed, word: dumpling), "a 3rd tone said as a 2nd: the rule practice's")
        let kept = try XCTUnwrap(ToneSlip.make(word: dumpling, syllable: 1, heard: 2))
        XCTAssertEqual(ToneSayDrill.target(kept, word: dumpling), Target(tone: 3, neighbour: 2, before: true),
                       "the last 3rd keeps its tone, after the 2nd the first one is said as")
        XCTAssertEqual(Target(tone: 2, neighbour: 1, before: true).order.map { $0.tone }, [1, 2])
        XCTAssertEqual(Target(tone: 2, neighbour: 1, before: false).order.map { $0.isTarget }, [true, false])
    }

    /// The syllables that fit a pair: the target tone as said, no rule changing it, the neighbour's tone on its side;
    /// words with 一 or 不 left out; a tone alone only in one-syllable words. Every fixed word reads, and every pair
    /// but 3 + 3 has some.
    func testTheVoicePracticeFindsTheSyllablesThatFitThePair() {
        typealias Target = ToneSayDrill.Target
        let afterFirst = Target(tone: 2, neighbour: 1, before: true)
        XCTAssertEqual(ToneSayDrill.places(tones("中文", [("zhōng", 1), ("wén", 2)]), afterFirst), [1])
        XCTAssertEqual(ToneSayDrill.places(tones("今天回家", [("jīn", 1), ("tiān", 1), ("huí", 2), ("jiā", 1)]), afterFirst), [2])
        XCTAssertTrue(ToneSayDrill.places(tones("學校", [("xué", 2), ("xiào", 4)]), afterFirst).isEmpty, "a 2nd, not after a 1st")
        XCTAssertTrue(ToneSayDrill.places(tones("中文", [("zhōng", 1), ("wén", 2)]),
                                          Target(tone: 2, neighbour: 1, before: false)).isEmpty, "the 1st has to come after")
        XCTAssertTrue(ToneSayDrill.places(tones("一年", [("yī", 1), ("nián", 2)]), afterFirst).isEmpty, "一 is left out")
        XCTAssertTrue(ToneSayDrill.places(tones("不同", [("bù", 4), ("tóng", 2)]),
                                          Target(tone: 2, neighbour: 4, before: true)).isEmpty, "不 is left out")
        let dumpling = tones("水餃", [("shuǐ", 3), ("jiǎo", 3)])
        XCTAssertTrue(ToneSayDrill.places(dumpling, Target(tone: 2, neighbour: 3, before: false)).isEmpty,
                      "a 2nd only by the 3 + 3 rule")
        XCTAssertEqual(ToneSayDrill.places(dumpling, Target(tone: 3, neighbour: 2, before: true)), [1])
        let alone = Target(tone: 3, neighbour: nil, before: false)
        XCTAssertEqual(ToneSayDrill.places(tones("馬", [("mǎ", 3)]), alone), [0])
        XCTAssertTrue(ToneSayDrill.places(tones("牛奶", [("niú", 2), ("nǎi", 3)]), alone).isEmpty)

        let read = ToneSayDrill.fixed.compactMap { WordTones.make(headword: $0.text, zhuyin: nil, pinyin: $0.pinyin) }
        XCTAssertEqual(read.count, ToneSayDrill.fixed.count, "every fixed word reads")
        XCTAssertEqual(Set(read.map(\.headword)).count, read.count)
        XCTAssertTrue(read.allSatisfy { $0.syllables.count == 2 && $0.syllables.allSatisfy { (1...4).contains($0.tone) } })
        for a in 1...4 {
            for b in 1...4 where !(a == 3 && b == 3) {
                XCTAssertFalse(ToneSayDrill.fixedWords(Target(tone: b, neighbour: a, before: true)).isEmpty, "\(a)-\(b)>")
                XCTAssertFalse(ToneSayDrill.fixedWords(Target(tone: a, neighbour: b, before: false)).isEmpty, "<\(a)-\(b)")
            }
            XCTAssertFalse(ToneSayDrill.fixedWords(Target(tone: a, neighbour: nil, before: false)).isEmpty, "\(a)")
        }
        XCTAssertTrue(ToneSayDrill.fixedWords(Target(tone: 3, neighbour: 3, before: true)).isEmpty, "no 3 + 3 word")
    }

    /// A session: the slip's word first and again last; up to three of the learner's other words between, then fixed
    /// words; no word twice in a row; shorter when there are not enough words; the same with the same generator.
    func testAVoiceSessionStartsAndEndsWithTheSlipsWord() {
        let target = ToneSayDrill.Target(tone: 2, neighbour: 1, before: true)
        let welcome = tones("歡迎", [("huān", 1), ("yíng", 2)])
        let words = [
            tones("公園", [("gōng", 1), ("yuán", 2)]), tones("新聞", [("xīn", 1), ("wén", 2)]),
            tones("森林", [("sēn", 1), ("lín", 2)]), tones("中文", [("zhōng", 1), ("wén", 2)]),
            tones("學校", [("xué", 2), ("xiào", 4)]), welcome,
        ]
        var rng = SplitMix(seed: 5)
        let session = ToneSayDrill.session(target: target, first: (word: welcome, syllable: 1), words: words, using: &rng)
        XCTAssertEqual(session.count, ToneSayDrill.length)
        XCTAssertEqual(session.first?.id, ToneSayDrill.firstId)
        XCTAssertEqual(session.last?.id, ToneSayDrill.lastId)
        XCTAssertEqual(session.first?.word.headword, "歡迎")
        XCTAssertEqual(session.last?.word.headword, "歡迎")
        XCTAssertEqual(session.first?.syllable, 1)
        XCTAssertEqual(Set(session.map(\.id)).count, session.count)
        let middle = Array(session.dropFirst().dropLast())
        XCTAssertFalse(middle.contains { $0.word.headword == "歡迎" })
        XCTAssertEqual(Set(middle.map { $0.word.headword }).count, middle.count, "no word twice")
        XCTAssertEqual(middle.filter(\.own).count, ToneSayDrill.ownMost, "three of the learner's words, then fixed")
        XCTAssertFalse(middle.contains { $0.word.headword == "學校" }, "a word that does not fit")
        for item in middle { XCTAssertTrue(ToneSayDrill.places(item.word, target).contains(item.syllable), item.word.headword) }
        for (a, b) in zip(session, session.dropFirst()) { XCTAssertNotEqual(a.word.headword, b.word.headword) }

        var again = SplitMix(seed: 5)
        XCTAssertEqual(ToneSayDrill.session(target: target, first: (word: welcome, syllable: 1), words: words, using: &again),
                       session, "the same generator gives the same session")

        // Without the learner's words the fixed words fill — 中文 and 家人 for 1 + 2 besides the slip's word: shorter.
        var other = SplitMix(seed: 3)
        let fixedOnly = ToneSayDrill.session(target: target, first: (word: welcome, syllable: 1), words: [], using: &other)
        XCTAssertEqual(fixedOnly.map(\.word.headword).first, "歡迎")
        XCTAssertEqual(fixedOnly.map(\.word.headword).last, "歡迎")
        XCTAssertEqual(Set(fixedOnly.dropFirst().dropLast().map(\.word.headword)), ["中文", "家人"])
        XCTAssertTrue(fixedOnly.dropFirst().dropLast().allSatisfy { !$0.own })
        XCTAssertEqual(ToneSayDrill.session(target: target, words: [], using: &other).count, 3, "no slip's word: the fixed ones")

        // Nothing fits but the slip's word: once, never twice in a row.
        let sister = tones("姐姐", [("jiě", 3), ("jie", 5)])
        let lonely = ToneSayDrill.session(target: ToneSayDrill.Target(tone: 3, neighbour: 5, before: false),
                                          first: (word: sister, syllable: 0), words: [], using: &other)
        XCTAssertEqual(lonely.map(\.id), [ToneSayDrill.firstId])
        XCTAssertTrue(ToneSayDrill.session(target: target, words: words, count: 0, using: &other).isEmpty)
    }

    /// A try: heard as the target tone is a clear pass; heard as another tone with the target still likely (from the
    /// line) passes, leaning; else a miss. A pair counts as said well from six first tries, 85 % passed.
    func testAVoiceTryPassesClearlyOrLeaningOrMisses() {
        func heard(_ tone: Int, wanted: Double) -> ToneJudge.Syllable {
            ToneJudge.Syllable(wanted: wanted, heard: tone, heardChance: tone == 2 ? wanted : 0.6)
        }
        XCTAssertEqual(ToneSayDrill.outcome(heard(2, wanted: 0.7), tone: 2), .clean)
        XCTAssertEqual(ToneSayDrill.outcome(heard(3, wanted: 0.35), tone: 2), .close)
        XCTAssertEqual(ToneSayDrill.outcome(heard(3, wanted: ToneSayDrill.line), tone: 2), .close, "the line itself passes")
        XCTAssertEqual(ToneSayDrill.outcome(heard(3, wanted: 0.05), tone: 2), .miss)
        XCTAssertTrue(ToneSayDrill.Outcome.clean.passes)
        XCTAssertTrue(ToneSayDrill.Outcome.close.passes)
        XCTAssertFalse(ToneSayDrill.Outcome.miss.passes)

        XCTAssertNil(ToneSayDrill.knows([true, true, true, true, true]), "too few first tries to say")
        XCTAssertEqual(ToneSayDrill.knows(Array(repeating: true, count: 6)), true)
        XCTAssertEqual(ToneSayDrill.knows([true, true, true, false, true, true, true, true]), true, "one miss in eight")
        XCTAssertEqual(ToneSayDrill.knows([true, false, true, false, true, true, true, true]), false)
        let full = ToneSayDrill.adding(true, to: Array(repeating: false, count: ToneSayDrill.recentKept))
        XCTAssertEqual(full.count, ToneSayDrill.recentKept)
        XCTAssertEqual(full.last, true)
    }

    /// The pairs the daily page offers: from the slips of the last four weeks put down to the voice (as the cause or the
    /// other one), the latest first, each pair once, until the latest first tries show it said well; a slip whose word
    /// is not among the learner's words is left out.
    func testTheVoicePairsToTrainComeFromRecentFindingsUntilSaidWell() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let chinese = tones("中文", [("zhōng", 1), ("wén", 2)])
        let milk = tones("牛奶", [("niú", 2), ("nǎi", 3)])
        let plane = tones("飛機", [("fēi", 1), ("jī", 1)])
        func finding(_ word: WordTones, _ k: Int, heard: Int, _ cause: ToneCause, also: ToneCause? = nil,
                     daysAgo: Double) throws -> ToneTriage.Finding {
            let slip = try XCTUnwrap(ToneSlip.make(word: word, syllable: k, heard: heard))
            return ToneTriage.Finding(slip: slip, cause: cause, also: also, asked: true,
                                      at: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let findings = try [
            finding(school, 1, heard: 1, .saying, daysAgo: 3),
            finding(chinese, 1, heard: 3, .hearing, also: .saying, daysAgo: 1),
            finding(milk, 1, heard: 2, .saying, daysAgo: 40),
            finding(plane, 1, heard: 4, .saying, daysAgo: 2),
            finding(school, 1, heard: 3, .saying, daysAgo: 6),
            finding(milk, 0, heard: 3, .memory, daysAgo: 1),
        ]
        let words = [school, chinese, milk]
        let picks = ToneSayDrill.targetsToTrain(findings: findings, words: words, recent: [:], now: now)
        XCTAssertEqual(picks.map(\.target.key), ["1-2>", "2-4>"], "latest first; old, other causes and unknown words out")
        XCTAssertEqual(picks.first?.word.headword, "中文")
        XCTAssertEqual(picks.first?.syllable, 1)
        let said = Array(repeating: true, count: 8)
        XCTAssertEqual(ToneSayDrill.targetsToTrain(findings: findings, words: words, recent: ["1-2>": said], now: now)
                           .map(\.target.key), ["2-4>"])
        XCTAssertEqual(ToneSayDrill.targetsToTrain(findings: findings, words: words, recent: ["2-4>": [true, true]], now: now)
                           .map(\.target.key), ["1-2>", "2-4>"], "too few first tries: still offered")
        XCTAssertTrue(ToneSayDrill.targetsToTrain(findings: findings, words: [], recent: [:], now: now).isEmpty)
    }

    // MARK: - The tones remembered with each word (ToneMemory)

    /// Right answers push the next question further away (1, 3, 7, 14, 30 days); a miss brings it back the next day
    /// and starts the gaps again.
    func testToneMemoryGapsGrowAndAMissStartsAgain() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        var r = ToneMemory.answered(nil, right: true, now: t0)
        XCTAssertEqual(r.asked, 1)
        XCTAssertEqual(r.right, 1)
        XCTAssertEqual(r.streak, 1)
        XCTAssertEqual(r.due, t0.addingTimeInterval(day))
        r = ToneMemory.answered(r, right: true, now: t0)
        XCTAssertEqual(r.due, t0.addingTimeInterval(3 * day))
        r = ToneMemory.answered(r, right: false, now: t0)
        XCTAssertEqual(r.streak, 0)
        XCTAssertEqual(r.right, 2)
        XCTAssertEqual(r.asked, 3)
        XCTAssertEqual(r.due, t0.addingTimeInterval(day), "a miss: tomorrow")
        r = ToneMemory.answered(r, right: true, now: t0)
        XCTAssertEqual(r.due, t0.addingTimeInterval(day), "the gaps start again")
        for _ in 0..<8 { r = ToneMemory.answered(r, right: true, now: t0) }
        XCTAssertEqual(r.due, t0.addingTimeInterval(30 * day), "never further than the last step")
        XCTAssertEqual(ToneMemory.answered(nil, right: false, now: t0).due, t0.addingTimeInterval(day))
    }

    /// The dictionary's tones are what is remembered: every syllable, the changes natives make not asked.
    func testToneMemoryAsksTheDictionarysTones() {
        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        XCTAssertTrue(ToneMemory.isRight([3, 3], word: hello))
        XCTAssertFalse(ToneMemory.isRight([2, 3], word: hello), "the tone natives say is not the answer")
        XCTAssertFalse(ToneMemory.isRight([3], word: hello))
        XCTAssertTrue(ToneMemory.isRight([1, 5], word: tones("桌子", [("zhuō", 1), ("zi", 5)])))
    }

    /// Today's words: the ones whose time has come (longest overdue first), then words never asked whose tone went
    /// wrong lately — a tone not known before a tone heard as another, the newest first — up to the limit.
    func testToneMemoryPicksTodaysWords() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        let school = tones("學校", [("xué", 2), ("xiào", 4)])
        let hello = tones("你好", [("nǐ", 3), ("hǎo", 3)])
        let map = tones("地圖", [("dì", 4), ("tú", 2)])
        let milk = tones("牛奶", [("niú", 2), ("nǎi", 3)])
        let table = tones("桌子", [("zhuō", 1), ("zi", 5)])
        let words = [school, hello, map, milk, table]
        func record(dueIn days: Double) -> ToneMemory.Record {
            ToneMemory.Record(asked: 1, right: 1, streak: 1, last: now.addingTimeInterval(-day), due: now.addingTimeInterval(days * day))
        }
        let records = ["學校": record(dueIn: -1), "你好": record(dueIn: -3), "桌子": record(dueIn: 2), "珍珠": record(dueIn: -9)]
        let slip = try XCTUnwrap(ToneSlip.make(word: map, syllable: 1, heard: 3))
        let findings = [
            ToneTriage.Finding(slip: slip, cause: .hearing, also: .memory, asked: true, at: now.addingTimeInterval(-2 * day)),
            ToneTriage.Finding(slip: try XCTUnwrap(ToneSlip.make(word: school, syllable: 0, heard: 3)), cause: .memory, also: nil,
                               asked: true, at: now.addingTimeInterval(-day)),
        ]
        let heardTone = PronunciationHistory.Mark(kind: PronunciationHistory.Mark.heardTone, syllable: 0, tone: 2, heard: "3")
        let history = [
            "牛奶": [PronunciationHistory.Attempt(at: now.addingTimeInterval(-day), score: 60, marks: [heardTone])],
            "桌子": [PronunciationHistory.Attempt(at: now.addingTimeInterval(-day), score: 60, marks: [heardTone])],
        ]
        let today = ToneMemory.today(words: words, records: records, findings: findings, history: history, now: now)
        XCTAssertEqual(today.map(\.headword), ["你好", "學校", "地圖", "牛奶"],
                       "overdue first; then the tone not known; then the tone heard as another; 桌子 is not due; 珍珠 is not a word here")
        XCTAssertEqual(ToneMemory.today(words: words, records: records, findings: findings, history: history, now: now, limit: 2)
            .map(\.headword), ["你好", "學校"])
        let stale = [ToneTriage.Finding(slip: slip, cause: .memory, also: nil, asked: true, at: now.addingTimeInterval(-40 * day))]
        XCTAssertTrue(ToneMemory.today(words: [map], records: [:], findings: stale, history: [:], now: now).isEmpty,
                      "a slip from more than four weeks ago brings nothing in")
    }
}
