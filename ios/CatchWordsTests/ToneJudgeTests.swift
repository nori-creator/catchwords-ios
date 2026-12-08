import XCTest
@testable import CatchWords

/// The tone judge on the phone against the script that trained it (`tools/pronunciation-lab/cv_tone_judge.py --export`):
/// the same inputs from the same measures, the same chances from the same inputs (`ToneJudgeFixture.json`, made-up
/// words — no one's voice is in it).
final class ToneJudgeTests: XCTestCase {
    struct Case: Decodable {
        struct Syl: Decodable {
            let levels: [Double]
            let loudness: [Double]
            let share: Double
            let duration: Double
            let meanLoudness: Double
            let start: Double
            let end: Double
        }

        let take: [Syl]
        let said: [Int]
        let features: [[Double]]
        let chances: [[Double]]
    }

    func load() throws -> (ToneJudge, [Case]) {
        let judge = try XCTUnwrap(ToneJudge(bundle: Bundle(for: ToneJudge.self)), "ToneJudge.json in the app")
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ToneJudgeFixture", withExtension: "json"))
        return (judge, try JSONDecoder().decode([Case].self, from: Data(contentsOf: url)))
    }

    func testTheWeightsAreWhole() throws {
        let (judge, _) = try load()
        let w = judge.weights
        XCTAssertEqual(w.tones, [1, 2, 3, 4, 5])
        XCTAssertEqual(w.mean.count, ToneJudge.featureCount)
        XCTAssertEqual(w.scale.count, ToneJudge.featureCount)
        XCTAssertEqual(w.members.count, 5)
        for net in w.members {
            XCTAssertEqual(net.hidden.weights.first?.count, ToneJudge.featureCount)
            XCTAssertEqual(net.hidden.weights.count, net.hidden.bias.count)
            XCTAssertEqual(net.output.weights.count, w.tones.count)
            XCTAssertEqual(net.output.weights.first?.count, net.hidden.bias.count)
        }
        XCTAssertGreaterThan(w.line, 0)
        XCTAssertLessThan(w.line, w.sure)
        XCTAssertLessThan(w.sure, 1)
    }

    func testInputsAndChancesMatchTheScript() throws {
        let (judge, cases) = try load()
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let take = c.take.map {
                NormalizedSyllable(levels: $0.levels, loudness: $0.loudness, share: $0.share, duration: $0.duration,
                                   meanLoudness: $0.meanLoudness, start: $0.start, end: $0.end)
            }
            for k in take.indices {
                let f = ToneJudge.features(take, said: c.said, at: k)
                XCTAssertEqual(f.count, ToneJudge.featureCount)
                for (i, (a, b)) in zip(f, c.features[k]).enumerated() {
                    XCTAssertEqual(a, b, accuracy: 1e-6, "said \(c.said) syllable \(k) input \(i)")
                }
                let p = judge.chances(f)
                XCTAssertEqual(p.reduce(0, +), 1, accuracy: 1e-9)
                for (a, b) in zip(p, c.chances[k]) { XCTAssertEqual(a, b, accuracy: 1e-4, "said \(c.said) syllable \(k)") }
            }
        }
    }

    /// The textbook 3rd (下がって上がる) counts as a 3rd, and said where a 2nd is wanted it is caught; a careful 2nd that
    /// dips a little before it rises, and the low falling 3rd of Taiwanese speech, are left to the networks.
    func testATextbookThirdIsCreditedAndAThirdForASecondIsCaught() throws {
        let dip = try XCTUnwrap(ToneDip([2.8, 2.5, 2.0, 1.5, 1.2, 1.1, 1.4, 2.0, 2.6, 3.0]))
        XCTAssertEqual(dip.low, 1.1, accuracy: 1e-9)
        XCTAssertEqual(dip.at, 5.0 / 9, accuracy: 1e-9)
        XCTAssertTrue(dip.creditsThird)
        XCTAssertTrue(dip.stopsSecond)

        let heardAsSecond = ToneJudge.Syllable(wanted: 0.2, heard: 2, heardChance: 0.7)
        let third = ToneJudge.withDip(heardAsSecond, said: 3, dip: dip, third: 0.2)
        XCTAssertEqual(third.heard, 3)
        XCTAssertGreaterThanOrEqual(third.wanted, ToneJudge.dipChance)
        XCTAssertEqual(third.heardChance, third.wanted)

        let second = ToneJudge.withDip(ToneJudge.Syllable(wanted: 0.7, heard: 2, heardChance: 0.7), said: 2, dip: dip,
                                       third: 0.2)
        XCTAssertEqual(second.heard, 3)
        XCTAssertLessThan(second.wanted, 0.02)
        XCTAssertGreaterThanOrEqual(second.heardChance, ToneJudge.dipChance)

        let rising = try XCTUnwrap(ToneDip([2.6, 2.4, 2.1, 1.9, 2.0, 2.4, 2.9, 3.3, 3.6, 3.8]))
        XCTAssertFalse(rising.creditsThird)
        XCTAssertFalse(rising.stopsSecond)
        let kept = ToneJudge.Syllable(wanted: 0.8, heard: 2, heardChance: 0.8)
        XCTAssertEqual(ToneJudge.withDip(kept, said: 2, dip: rising, third: 0.1), kept)

        let falling = try XCTUnwrap(ToneDip([2.4, 2.2, 1.9, 1.6, 1.4, 1.2, 1.1, 1.0, 1.0, 0.9]))
        XCTAssertFalse(falling.creditsThird)
        let low = ToneJudge.Syllable(wanted: 0.9, heard: 3, heardChance: 0.9)
        XCTAssertEqual(ToneJudge.withDip(low, said: 3, dip: falling, third: 0.9), low)

        // A shallow dip (the shape between): credited as a 3rd where one is wanted, not enough to stop a 2nd.
        let shallow = ToneDip(start: 2.7, low: 1.55, end: 2.4, at: 0.5)
        XCTAssertTrue(shallow.creditsThird)
        XCTAssertFalse(shallow.stopsSecond)
        // A 2nd at the end of what was said that falls deep and comes back only a little: teachers hear a 2nd.
        let tail = ToneDip(start: 2.77, low: 1.33, end: 2.02, at: 0.56)
        XCTAssertTrue(tail.creditsThird)
        XCTAssertFalse(tail.stopsSecond)
        XCTAssertTrue(ToneDip(start: 2.77, low: 1.33, end: 2.3, at: 0.56).stopsSecond)
        XCTAssertNil(ToneDip([2, 1, 2]))
    }

    /// The made-up words are said with clear tones: the judge hears each syllable as its own tone.
    func testClearTonesAreHeardAsThemselves() throws {
        let (judge, cases) = try load()
        for c in cases {
            let take = c.take.map {
                NormalizedSyllable(levels: $0.levels, loudness: $0.loudness, share: $0.share, duration: $0.duration,
                                   meanLoudness: $0.meanLoudness, start: $0.start, end: $0.end)
            }
            for k in take.indices where c.said[k] != 5 {
                let p = judge.chances(ToneJudge.features(take, said: c.said, at: k))
                XCTAssertGreaterThanOrEqual(p[c.said[k] - 1], judge.weights.line, "said \(c.said) syllable \(k)")
            }
        }
    }
}
