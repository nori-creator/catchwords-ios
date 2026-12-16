import XCTest
@testable import CatchWords

/// The learned vowel judge against the script that trained it (`tools/pronunciation-lab/vowel_ai.py --export`): the
/// same front end on the same signal, the same probabilities from the same inputs (`VowelJudgeFixture.json`).
final class VowelJudgeTests: XCTestCase {
    struct Fixture: Decodable {
        let signal: [Double]
        let start: Double
        let end: Double
        let front: [Double]
        let wholeMean: [Double]
        let inputs: [[Double]]
        let probabilities: [[Double]]
    }

    func load() throws -> (VowelJudge, Fixture) {
        let judge = try XCTUnwrap(VowelJudge(bundle: Bundle(for: VowelJudge.self)), "VowelJudge.json in the app")
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "VowelJudgeFixture", withExtension: "json"))
        return (judge, try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)))
    }

    func testTheWeightsAreWhole() throws {
        let (judge, _) = try load()
        let w = judge.weights
        XCTAssertEqual(w.vowels, ["a", "o", "e", "i", "u", "ü"])
        XCTAssertEqual(w.filterbank.count, w.melBands)
        XCTAssertEqual(w.mean.count, 2 * w.melBands + 1 + w.melBands)
        XCTAssertEqual(w.hidden.weights.first?.count, w.mean.count)
        XCTAssertEqual(w.output.weights.count, w.vowels.count)
        XCTAssertGreaterThan(w.line, 0)
        XCTAssertLessThan(w.line, 0.5)
    }

    func testFrontEndMatchesTheScript() throws {
        let (judge, f) = try load()
        let x = f.signal.map { Float($0) }
        let front = try XCTUnwrap(judge.logMel(x, from: f.start, to: f.end))
        XCTAssertEqual(front.count, f.front.count)
        for (k, (a, b)) in zip(front, f.front).enumerated() {
            XCTAssertEqual(a, b, accuracy: 2e-3, "band value \(k)")
        }
        let whole = try XCTUnwrap(judge.logMel(x, from: 0, to: Double(x.count) / PitchTracker.sampleRate))
        for (k, (a, b)) in zip(whole.prefix(f.wholeMean.count), f.wholeMean).enumerated() {
            XCTAssertEqual(a, b, accuracy: 2e-3, "whole band \(k)")
        }
    }

    func testNetworkMatchesTheScript() throws {
        let (judge, f) = try load()
        for (input, expected) in zip(f.inputs, f.probabilities) {
            let p = judge.probabilities(input)
            XCTAssertEqual(p.reduce(0, +), 1, accuracy: 1e-9)
            for (a, b) in zip(p, expected) { XCTAssertEqual(a, b, accuracy: 1e-6) }
        }
    }

    func testTooShortIsNothing() throws {
        let (judge, _) = try load()
        XCTAssertNil(judge.logMel([Float](repeating: 0, count: 300), from: 0, to: 0.02))
        XCTAssertNil(judge.judge([Float](repeating: 0.1, count: 16_000), from: 0.1, to: 0.5, pitchSemitones: 10, target: "x"))
    }
}
