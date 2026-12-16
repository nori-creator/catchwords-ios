import XCTest
@testable import CatchWords

/// 「直したあなた」for a sentence (`SentenceGoldenVoice`): a slow, paused, flat reading comes out faster, without the
/// pause and with a wider melody, measured the way the app measures it (`SentenceProsody`); a native-like one is left
/// alone. Synthetic voices — a buzz with harmonics whose pitch follows a tone shape, as in `PronunciationTests`.
final class SentenceGoldenVoiceTests: XCTestCase {
    struct Syl {
        var levels: [Double]
        var seconds: Double
        var pauseAfter: Double = 0
    }

    /// A sentence on a 100–200 Hz voice: each syllable a short voiceless consonant (noise), the voice, a small gap.
    func sentence(_ syllables: [Syl], seed: UInt64 = 1) -> [Float] {
        var rng = PronunciationTests.SplitMix(seed: seed)
        let sr = PitchTracker.sampleRate
        let range = SpeakerRange(low: ProsodyAnalyzer.semitones(100), high: ProsodyAnalyzer.semitones(200))
        var out = [Float](repeating: 0, count: Int(0.25 * sr))
        for s in syllables {
            for _ in 0..<Int(0.04 * sr) { out.append(Float(rng.gaussian() * 0.02)) }
            let n = Int(s.seconds * sr)
            var phase = 0.0
            for i in 0..<n {
                let t = Double(i) / Double(max(1, n - 1))
                let hz = ProsodyAnalyzer.hertz(range.semitones(atLevel: PronunciationTests.interpolate(s.levels, at: t)))
                phase += 2 * Double.pi * hz / sr
                var v = 0.0
                for h in 1...7 { v += 0.6 / Double(h) * sin(Double(h) * phase) }
                out.append(Float(v * pow(sin(Double.pi * t), 0.5) * 0.3))
            }
            out.append(contentsOf: [Float](repeating: 0, count: Int((0.02 + s.pauseAfter) * sr)))
        }
        out.append(contentsOf: [Float](repeating: 0, count: Int(0.25 * sr)))
        return out.map { $0 + Float(rng.gaussian() * 0.001) }
    }

    func measure(_ x: [Float], syllables: Int) throws -> SentenceProsody {
        let frames = PitchTracker.frames(x)
        return try XCTUnwrap(SentenceProsody.measure(frames: frames, pitch: ProsodyAnalyzer.track(frames),
                                                     syllables: syllables))
    }

    /// Tone shapes squeezed toward the middle of the voice (a flat reading), or as natives move.
    func shapes(flat: Bool) -> [[Double]] {
        let tones: [[Double]] = [[4.4, 4.4, 4.3], [2.6, 3.2, 4.3], [2.4, 1.6, 1.8], [4.6, 3.4, 1.8]]
        var out: [[Double]] = []
        for k in 0..<10 {
            let shape: [Double] = tones[(k * 3 + 1) % 4]
            out.append(flat ? shape.map { (level: Double) -> Double in 3 + (level - 3) * 0.3 } : shape)
        }
        return out
    }

    func testASlowPausedFlatReadingComesOutFasterUnbrokenAndWider() throws {
        let slow = shapes(flat: true).enumerated().map { k, levels in
            Syl(levels: levels, seconds: 0.30, pauseAfter: k == 4 ? 0.45 : 0.0)
        }
        let samples = sentence(slow, seed: 5)
        let before = try measure(samples, syllables: 10)
        XCTAssertLessThan(before.rate, SentenceNorms.rate[2], "the reading is slower than most natives")
        XCTAssertEqual(before.pauses, 1)
        XCTAssertEqual(before.pauseSpans.count, 1)
        let range = try XCTUnwrap(before.range)
        XCTAssertLessThan(range, SentenceNorms.range[2], "the melody is narrower than most natives'")

        let fixed = try XCTUnwrap(SentenceGoldenVoice.make(samples, syllables: 10))
        let after = try measure(fixed, syllables: 10)
        XCTAssertGreaterThan(after.rate, before.rate * 1.3, "faster")
        XCTAssertGreaterThanOrEqual(after.rate, SentenceNorms.rate[2] * 0.95, "about the natives' speed")
        XCTAssertLessThanOrEqual(after.rate, SentenceNorms.rate[4] * 1.1)
        XCTAssertEqual(after.pauses, 0, "the pause is shortened under a pause")
        XCTAssertGreaterThan(try XCTUnwrap(after.range), range * 1.5, "a wider melody")
        XCTAssertLessThan(fixed.count, samples.count)
    }

    func testANativeLikeReadingIsLeftAlone() throws {
        let natural = shapes(flat: false).map { Syl(levels: $0, seconds: 0.15) }
        let samples = sentence(natural, seed: 9)
        let p = try measure(samples, syllables: 10)
        XCTAssertGreaterThanOrEqual(p.rate, SentenceNorms.rate[2])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(p.range), SentenceNorms.range[2])
        XCTAssertNil(SentenceGoldenVoice.make(samples, syllables: 10), "nothing to fix")
    }

    func testThePlanStaysInItsLimits() {
        let crawl = SentenceProsody(rate: 1.5, pauses: 0, syllables: 8, range: 1.0, start: 0, end: 6)
        let plan = SentenceGoldenVoice.plan(crawl, pitch: [10, 11, nil, 12])
        XCTAssertEqual(plan.ratio, 1 / SentenceGoldenVoice.fastest, accuracy: 1e-9)
        XCTAssertEqual(plan.widen, SentenceGoldenVoice.widest, accuracy: 1e-9)
        XCTAssertEqual(plan.middle, 11, accuracy: 1e-9)
        let rush = SentenceProsody(rate: 9, pauses: 0, syllables: 8, range: 9, start: 0, end: 1)
        let p2 = SentenceGoldenVoice.plan(rush, pitch: [10])
        XCTAssertGreaterThan(p2.ratio, 1, "a rushed reading is slowed")
        XCTAssertLessThanOrEqual(p2.ratio, SentenceGoldenVoice.slowest)
        XCTAssertEqual(p2.widen, 1)
    }
}
