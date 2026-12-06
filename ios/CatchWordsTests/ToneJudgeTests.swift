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
