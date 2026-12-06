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
        let aiOnly = ListeningDrill.session(count: 12, natives: [], stats: ListeningStats(), using: &rng)
        XCTAssertEqual(aiOnly.count, 12)
        XCTAssertTrue(aiOnly.allSatisfy { $0.voice == .ai })
        for (a, b) in zip(aiOnly, aiOnly.dropFirst()) { XCTAssertNotEqual(a.setId, b.setId) }

        let natives = labTakes()
        XCTAssertEqual(ListeningDrill.nativeSets(natives).first?.set.choices.count, 4, "學校: 2-4, 4-4, 3-4, 2-1")
        let mixed = ListeningDrill.session(count: 12, natives: natives, stats: ListeningStats(), using: &rng)
        XCTAssertEqual(mixed.filter { if case .native = $0.voice { return true } else { return false } }.count, 6)
        for q in mixed where q.voice != .ai {
            XCTAssertEqual(q.choices[q.answer].text, "學校")
        }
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

    // MARK: - 文の区切り (段8)

    func testSentenceCharactersAreAlignedAndUnheardOnesShareTheGap() {
        let pieces = [WordRecognizer.TimedPiece(text: "我想", start: 0.1, end: 0.5),
                      WordRecognizer.TimedPiece(text: "和", start: 0.5, end: 0.7),
                      WordRecognizer.TimedPiece(text: "奶茶。", start: 0.7, end: 1.1)]
        let heard = SentenceTiming.characters(pieces)
        XCTAssertEqual(heard.map(\.char), Array("我想和奶茶"))
        XCTAssertEqual(heard[1].start, 0.3, accuracy: 1e-9)
        let chars = SentenceTiming.align(expected: Array("我想喝奶茶"), heard: heard)
        XCTAssertEqual(chars.map(\.heard), [true, true, false, true, true])
        XCTAssertEqual(chars[2].start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(chars[2].end, 0.7, accuracy: 1e-9)
        XCTAssertTrue(SentenceTiming.align(expected: Array("學校"), heard: heard).isEmpty, "nothing in common")
    }

    func testSentenceBoundaryMovesOntoTheLoudnessDipAndEachCharacterIsMeasured() throws {
        // 2nd + 4th: the first syllable is voiced 0.21–0.49 s, a pause to 0.52, a consonant's noise, the second 0.58–0.80.
        let samples = word([2, 4], low: 100, high: 200)
        let frames = PitchTracker.frames(samples)
        let rough = [SentenceTiming.Char(char: "學", start: 0.20, end: 0.56, heard: true),
                     SentenceTiming.Char(char: "校", start: 0.56, end: 0.82, heard: true)]
        let snapped = SentenceTiming.snap(rough, frames: frames)
        XCTAssertEqual(snapped[0].end, snapped[1].start)
        XCTAssertTrue((0.49...0.55).contains(snapped[0].end), "moved onto the pause: \(snapped[0].end)")
        let take = try XCTUnwrap(SentenceTiming.take(snapped, frames: frames))
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(100), high: ProsodyAnalyzer.semitones(200))
        let s = NormalizedSyllable.make(take, range: range)
        XCTAssertGreaterThan(s[0].slope, 1, "the 2nd tone rises")
        XCTAssertLessThan(s[1].slope, -2, "the 4th tone falls")
    }

    // MARK: - 口元 (段7)

    func testMouthShapeAndTheOneThingToChange() {
        let a = MouthShape.from(["jawOpen": 0.7, "mouthPucker": 0.05, "mouthFunnel": 0.1, "mouthStretch_L": 0.1,
                                 "mouthStretch_R": 0.1, "mouthSmile_L": 0.0, "mouthSmile_R": 0.0])
        XCTAssertEqual(a.open, 0.7, accuracy: 1e-9)
        XCTAssertEqual(a.round, 0.1, accuracy: 1e-9)
        XCTAssertEqual(a.spread, 0.05, accuracy: 1e-9)
        let u = MouthShape(open: 0.15, round: 0.6, spread: 0.05)
        XCTAssertEqual(MouthCoach.hint(u, target: u), .good)
        XCTAssertEqual(MouthCoach.hint(MouthShape(open: 0.15, round: 0.2, spread: 0.05), target: u), .roundMore)
        XCTAssertEqual(MouthCoach.hint(MouthShape(open: 0.5, round: 0.55, spread: 0.05), target: u), .openLess)
        XCTAssertFalse(MouthCoach.distinct(u, MouthShape(open: 0.18, round: 0.55, spread: 0.08)))
        XCTAssertTrue(MouthCoach.distinct(u, a))
        XCTAssertEqual(MouthShape.median([u, a, u])?.open ?? 0, 0.15, accuracy: 1e-9)
    }

    func testTheVowelEachSyllableIsShapedAround() {
        XCTAssertEqual(MouthVowel.of(pinyin: "xué"), .ü)
        XCTAssertEqual(MouthVowel.of(pinyin: "lǜ"), .ü)
        XCTAssertEqual(MouthVowel.of(pinyin: "jiā"), .a)
        XCTAssertEqual(MouthVowel.of(pinyin: "duō"), .o)
        XCTAssertEqual(MouthVowel.of(pinyin: "hē"), .e)
        XCTAssertEqual(MouthVowel.of(pinyin: "bù"), .u)
        XCTAssertEqual(MouthVowel.of(pinyin: "nǐ"), .i)
        XCTAssertNil(MouthVowel.of(pinyin: "shī"), "the apical i has no lip shape of its own")
    }

    // MARK: - 舌・唇・息の推定と発音の習熟度

    /// A vowel: a pulse train at `f0` through a smoothed source and four resonators (the source–filter model).
    func vowel(f0: Double, formants: [Double], seconds: Double = 0.4) -> [Float] {
        let sr = PitchTracker.sampleRate
        let n = Int(seconds * sr)
        var y = [Double](repeating: 0, count: n)
        var t = 0.0
        while Int(t) < n { y[Int(t)] = 1; t += sr / f0 }
        for _ in 0..<2 {
            var prev = 0.0
            for i in 0..<n { prev = y[i] + 0.95 * prev; y[i] = prev }
        }
        for (f, bw) in zip(formants, [60.0, 90, 120, 150]) {
            let r = exp(-Double.pi * bw / sr), th = 2 * Double.pi * f / sr
            let a1 = -2 * r * cos(th), a2 = r * r, g = 1 - r
            var z1 = 0.0, z2 = 0.0
            for i in 0..<n {
                let z = g * y[i] - a1 * z1 - a2 * z2
                z2 = z1; z1 = z; y[i] = z
            }
        }
        let peak = y.map(abs).max() ?? 1
        return y.map { Float(0.3 * $0 / peak) }
    }

    func testFormantsOfSyntheticVowels() throws {
        let cases: [(String, Double, [Double])] = [
            ("i", 120, [280, 2250, 2900, 3500]), ("a", 120, [750, 1250, 2600, 3500]),
            ("i-f", 230, [320, 2750, 3300, 4200]), ("a-f", 230, [900, 1500, 2900, 4000]),
        ]
        for (name, f0, f) in cases {
            let got = try XCTUnwrap(FormantTracker.formants(vowel(f0: f0, formants: f), from: 0.05, to: 0.35), name)
            XCTAssertEqual(got.f1, f[0], accuracy: f[0] * 0.2, "\(name) F1")
            XCTAssertEqual(got.f2, f[1], accuracy: f[1] * 0.1, "\(name) F2")
        }
        // The back rounded vowel's weak F3 is still found.
        XCTAssertNotNil(FormantTracker.formants(vowel(f0: 120, formants: [320, 800, 2400, 3300]), from: 0.05, to: 0.35))
    }

    func testVowelPlacesAreTheSameForAManAndAWomanAndSayWhichWayToMove() throws {
        func place(_ f0: Double, _ f: [Double]) throws -> VowelPlace {
            VowelPlace(try XCTUnwrap(FormantTracker.formants(vowel(f0: f0, formants: f), from: 0.05, to: 0.35)))
        }
        let iMan = try place(120, [280, 2250, 2900, 3500]), iWoman = try place(230, [320, 2750, 3300, 4200])
        let aMan = try place(120, [750, 1250, 2600, 3500]), uWoman = try place(230, [370, 900, 2700, 3800])
        XCTAssertEqual(iMan.closeness, iWoman.closeness, accuracy: 0.3)
        XCTAssertEqual(iMan.backness, iWoman.backness, accuracy: 0.3)
        XCTAssertGreaterThan(iMan.tongueHeight, aMan.tongueHeight + 0.4)
        XCTAssertGreaterThan(uWoman.tongueBack, iMan.tongueBack + 0.5)
        // A learner saying a where the model says i: raise the tongue; the gap is the whole way.
        let gap = VowelGap(learner: aMan, model: iWoman)
        XCTAssertEqual(gap.fix, .raiseTongue)
        XCTAssertEqual(gap.shortfall(\.closeness), 100)
        XCTAssertLessThan(gap.score, 50)
        XCTAssertEqual(VowelGap(learner: iMan, model: iWoman).fix, .none)
        XCTAssertEqual(VowelGap(learner: iMan, model: uWoman).fix, .tongueBack)
    }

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
        XCTAssertEqual(PinyinParts.parse("zhuāng")?.nucleus, .a)
        XCTAssertNil(PinyinParts.parse("shī")?.nucleus, "the apical i has no lip shape of its own")
        XCTAssertEqual(PinyinParts.parse("xué")?.nucleus, .e)
        XCTAssertEqual(PinyinParts.parse("lǜ")?.nucleus, .ü)
    }

    func testMusclesFromTheFacesBlendShapes() {
        let m = FacialMuscle.activations(["mouthPucker": 0.7, "mouthFunnel": 0.4, "jawOpen": 0.2,
                                          "mouthStretch_L": 0.1, "mouthStretch_R": 0.3, "mouthSmile_L": 0.0])
        XCTAssertEqual(m[.orbicularisOris] ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertEqual(m[.risorius] ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(m[.jawOpeners] ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(m[.zygomaticus] ?? 1, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(FacialMuscle.roles(.u)[.orbicularisOris] ?? 0, FacialMuscle.roles(.i)[.orbicularisOris] ?? 1)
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
        XCTAssertNil(r.values[.vowel], "母音 is 準備中")
        XCTAssertEqual(r.missing(.vowel), 0, "not measured is not 「あと n 音節」")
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
    func testNativeFaceTargetsPerVowel() {
        func syl(_ start: Double, _ end: Double) -> SyllableProsody {
            SyllableProsody(pitch: [], loudness: [], duration: end - start, meanLoudness: 0, start: start, end: end)
        }
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(100), high: ProsodyAnalyzer.semitones(200))
        func take(_ speaker: String, said: [Int]) -> LabTake {
            LabTake(id: UUID(), at: Date(), speaker: speaker, gender: "female", headword: "大衣", zhuyin: "ㄉㄚˋ ㄧ",
                    correctTones: [4, 1], saidTones: said, range: range,
                    take: ProsodyTake(syllables: [syl(0.1, 0.3), syl(0.35, 0.6)], pitchPercentiles: [0, 5, 10]),
                    heard: nil, heardBy: nil)
        }
        // 大 (a): the jaw wide open; 衣 (i): the lips spread.
        var frames: [NativeFace.Frame] = []
        for k in 0..<60 {
            let t = Double(k) * 0.01
            frames.append(NativeFace.Frame(t: t, v: t <= 0.3 ? ["jawOpen": 0.6] : ["jawOpen": 0.1, "mouthStretch_L": 0.4,
                                                                                    "mouthStretch_R": 0.4]))
        }
        let targets = NativeFace.targets([(take("A", said: [4, 1]), frames), (take("B", said: [4, 1]), frames),
                                          (take("A", said: [1, 1]), frames.map { var f = $0; f.v = ["jawOpen": 0]; return f })])
        XCTAssertEqual(targets[.a]?.muscles[.jawOpeners] ?? 0, 0.6, accuracy: 1e-9, "a wrong reading is not a model")
        XCTAssertEqual(targets[.a]?.speakers, 2)
        XCTAssertEqual(targets[.a]?.syllables, 2)
        XCTAssertEqual(targets[.i]?.muscles[.risorius] ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertGreaterThan(targets[.i]?.lips.spread ?? 0, targets[.a]?.lips.spread ?? 1)
    }
    func testVowelLabLeavesTheSpeakerOut() {
        let places: [MouthVowel: (Double, Double)] = [.a: (1.7, 0.9), .i: (3.6, 0.3), .u: (3.4, 1.9)]
        var samples: [VowelLab.Sample] = []
        for (k, speaker) in ["A", "B", "C"].enumerated() {
            for (v, p) in places {
                let wobble = Double(k) * 0.05
                samples.append(VowelLab.Sample(speaker: speaker, vowel: v,
                                               place: VowelPlace(closeness: p.0 + wobble, backness: p.1 - wobble)))
            }
        }
        // C's 「u」 said like an 「i」 (fronted): no longer in range, and heard as i.
        samples.append(VowelLab.Sample(speaker: "C", vowel: .u, place: VowelPlace(closeness: 3.6, backness: 0.35)))
        let r = VowelLab.evaluate(samples)
        XCTAssertEqual(r.speakers, 3)
        XCTAssertEqual(r.judged, 10)
        XCTAssertEqual(r.noFix, 9)
        XCTAssertEqual(r.classified, 10)
        XCTAssertEqual(r.classifiedRight, 9)
        XCTAssertEqual(r.confusions.first, VowelLab.Confusion(said: .u, heard: .i, count: 1))
        XCTAssertEqual(r.perVowel[.u], [3, 4])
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
    func testMouthTraceUsesTheLearnersOwnReach() throws {
        // A small mouth: the jaw opens only to 0.4, the lips round to 0.5 and spread to 0.3.
        let range = try XCTUnwrap(MouthRange.from([
            .rest: MouthMeasures(open: 0.05, round: 0.05, spread: 0.05),
            .open: MouthMeasures(open: 0.45, round: 0.05, spread: 0.1),
            .round: MouthMeasures(open: 0.1, round: 0.55, spread: 0.0),
            .spread: MouthMeasures(open: 0.05, round: 0.0, spread: 0.35),
        ]))
        let share = range.share(MouthMeasures(open: 0.35, round: 0.05, spread: 0.11))
        XCTAssertEqual(share.open, 0.75, accuracy: 1e-9, "0.35 is three quarters of this learner's reach")
        XCTAssertEqual(share.round, 0, accuracy: 1e-9)
        // 「a」 needs 75 % of the reach open: this is just right; a quarter less is short.
        let a = try XCTUnwrap(MouthModel.textbook[.a])
        XCTAssertNil(MouthModel.worst(share, model: a, range: range))
        let half = range.share(MouthMeasures(open: 0.2, round: 0.05, spread: 0.11))
        let worst = try XCTUnwrap(MouthModel.worst(half, model: a, range: range))
        XCTAssertEqual(worst.0, .open)
        XCTAssertGreaterThan(worst.1, 0, "open more")
        // The model drawn on this face asks for this face's own numbers.
        XCTAssertEqual(range.blend(a)["jawOpen"] ?? 0, 0.35, accuracy: 1e-9)
        // A movement not really made while measuring is not judged.
        let flat = MouthRange(rest: .zero, peak: MouthMeasures(open: 0.5, round: 0.03, spread: 0.4))
        XCTAssertFalse(flat.usable(.round))
        XCTAssertNil(MouthModel.worst(MouthMeasures(open: 0.1, round: 0, spread: 0.65), model: MouthModel.textbook[.i]!, range: flat))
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
        // still counts low (35) though it is not named; u 100.
        XCTAssertEqual(d.elements[.consonant], 68)
        XCTAssertEqual(d.elements[.vowel], 68)
    }

    /// The parts of the score: the consonant is the lower of the breath and the ear; without the ear the breath alone.
    func testPhoneScores() {
        XCTAssertNil(PhoneEar.score(heard(.final, "a", line: nil)))
        XCTAssertEqual(PhoneEar.score(heard(.final, "a")), 100)
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", as: "e")), 70, "above the line, closer to another")
        XCTAssertEqual(PhoneEar.score(heard(.final, "a", as: "e", logP: -3)), 35)
        let none = PhoneEar.syllableScores([], breaths: [100, nil])
        XCTAssertEqual(none.consonants, [100, nil])
        XCTAssertTrue(none.vowels.isEmpty)
        let both = PhoneEar.syllableScores([[heard(.initial, "t", as: "d", logP: -3), heard(.final, "u")], nil],
                                           breaths: [100, 35])
        XCTAssertEqual(both.consonants, [35, 35])
        XCTAssertEqual(both.vowels, [100, nil])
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

    /// The phone took it for the word: a Taiwanese listener would, so it passes, whatever the pitch (the review is for
    /// remembering the word). Only the score is shown; no lines.
    @MainActor
    func testTheGatePassesWhatTheRecognitionHeard() throws {
        let word = tones("學校", [("xué", 2), ("xiào", 4)])
        let v = try gateVerdict([4, 4], band: [2, 4], word: word, heard: .word)
        let c = SpeakGate.check(v, word: word)
        XCTAssertTrue(c.passed)
        XCTAssertNil(c.problem)
        XCTAssertNil(c.advice)
        XCTAssertEqual(c.score, v.score?.total)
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
}
