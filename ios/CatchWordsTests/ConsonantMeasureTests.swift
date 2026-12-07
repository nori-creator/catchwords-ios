import XCTest
@testable import CatchWords

/// 段6 (子音・母音): the consonant measures — the initial a syllable should have, the breath of a stop, the hiss of a
/// fricative — on signals whose answer is known, and against tools/pronunciation-lab/consonants.py (`ConsonantFixture`).
final class ConsonantMeasureTests: XCTestCase {
    func testInitialsFromZhuyin() {
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄊㄨˊ").initial, "t")
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄊㄨˊ").kind, .aspirated)
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄉㄧˋ").kind, .unaspirated)
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄕ").kind, .fricative)
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "˙ㄗ").initial, "z")
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄧㄣ").kind, .noInitial)
        XCTAssertEqual(ConsonantMeasure.initial(ofZhuyin: "ㄋㄞˇ").kind, .sonorant)
    }

    /// Silence, a burst of noise `breath` long, then a voice: the measured breath is the burst.
    func stop(breath: Double, seed: UInt64) -> (samples: [Float], voice: Double) {
        var rng = PronunciationTests.SplitMix(seed: seed)
        let sr = PitchTracker.sampleRate
        var out: [Float] = (0..<Int(0.25 * sr)).map { _ in Float(rng.gaussian() * 0.0005) }
        out += (0..<Int(breath * sr)).map { _ in Float(rng.gaussian() * 0.08) }
        let voice = Double(out.count) / sr
        var phase = 0.0
        for i in 0..<Int(0.25 * sr) {
            phase += 2 * Double.pi * 150 / sr
            var v = 0.0
            for h in 1...8 { v += 0.5 / Double(h) * sin(Double(h) * phase) }
            let ramp = min(1, Double(i) / (0.005 * sr))
            out.append(Float(0.3 * v * ramp + rng.gaussian() * 0.0005))
        }
        out += (0..<Int(0.2 * sr)).map { _ in Float(rng.gaussian() * 0.0005) }
        return (out, voice)
    }

    func testBreathOfAStop() {
        let cases: [(Double, ConsonantMeasure.Kind, ConsonantMeasure.Aspiration)] = [
            (0.015, .unaspirated, .right), (0.075, .aspirated, .right),
        ]
        for (breath, kind, expected) in cases {
            let (samples, voice) = stop(breath: breath, seed: 3)
            let onset = ConsonantMeasure.onset(samples, windowStart: 0, voiceStart: voice + 0.008)
            let vot = try? XCTUnwrap(onset.vot)
            XCTAssertEqual(vot ?? 0, breath, accuracy: 0.008, "breath \(breath)")
            XCTAssertEqual(ConsonantMeasure.judge(kind, vot: onset.vot), expected)
        }
        XCTAssertEqual(ConsonantMeasure.judge(.aspirated, vot: 0.015), .tooShort, "a t said like a d")
        XCTAssertEqual(ConsonantMeasure.judge(.aspirated, vot: nil), .tooShort, "no breath heard at all")
        XCTAssertEqual(ConsonantMeasure.judge(.unaspirated, vot: 0.08), .tooLong)
        XCTAssertNil(ConsonantMeasure.judge(.fricative, vot: 0.1))
    }

    func testCentroidFollowsTheBrightnessOfTheHiss() throws {
        var rng = PronunciationTests.SplitMix(seed: 9)
        let white = (0..<2400).map { _ in Float(rng.gaussian()) }
        let bright = zip(white.dropFirst(), white).map { $0 - $1 }          // high frequencies up
        let dark = zip(white.dropFirst(), white).map { ($0 + $1) / 2 }      // high frequencies down
        let c = try [dark, white, bright].map { try XCTUnwrap(ConsonantMeasure.centroid($0[...])) }
        XCTAssertLessThan(c[0], c[1])
        XCTAssertLessThan(c[1], c[2])
    }

    struct Fixture: Decodable {
        struct Case: Decodable {
            struct Measured: Decodable {
                let vot: Double?
                let centroid: Double?
            }

            let label: String
            let zhuyin: String
            let pcm: [Int]
            let onsets: [Measured]
        }

        let cases: [Case]
    }

    /// 地圖 said right and with the medial t unaspirated: the phone measures what the lab measured, and judges the
    /// mistake (the medial t's breath ≈ 22 ms instead of ≈ 76 ms).
    func testMatchesTheLab() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ConsonantFixture", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        for c in fixture.cases {
            let samples = c.pcm.map { Float($0) / 32767 }
            let take = try XCTUnwrap(ProsodyAnalyzer.analyze(samples, syllables: c.onsets.count), c.label)
            let onsets = ConsonantMeasure.onsets(samples, take: take)
            let kinds = c.zhuyin.split(separator: " ").map { ConsonantMeasure.initial(ofZhuyin: String($0)).kind }
            for (k, (got, expected)) in zip(onsets, c.onsets).enumerated() {
                XCTAssertEqual(got.vot == nil, expected.vot == nil, "\(c.label) syllable \(k)")
                // 8 ms: a cut one 10 ms frame apart moves the voice onset found by a step or three.
                if let a = got.vot, let b = expected.vot { XCTAssertEqual(a, b, accuracy: 0.008, "\(c.label) syllable \(k)") }
                XCTAssertEqual(ConsonantMeasure.judge(kinds[k], vot: got.vot), ConsonantMeasure.judge(kinds[k], vot: expected.vot))
            }
            let medial = ConsonantMeasure.judge(kinds[1], vot: onsets[1].vot)
            let wanted: ConsonantMeasure.Aspiration = c.label == "right" ? .right : .tooShort
            XCTAssertEqual(medial, wanted, c.label)
        }
    }
}
