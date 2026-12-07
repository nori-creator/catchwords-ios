import XCTest
@testable import CatchWords

/// The AI ear on the phone (`HubertEar`, Core ML, 8-bit weights) against PyTorch's frames for the same audio
/// (`HubertEarFixture.json`: a synthetic voice saying 學校, from tools/pronunciation-lab/synth.py — no person's voice).
/// The model is only in builds that put it in (`.github/actions/hubert-ear`); without it the test is skipped.
final class HubertEarTests: XCTestCase {
    struct Fixture: Decodable {
        var wave: [Float]
        var frames: Int
        var dims: Int
        var checkRows: [Int]
        var check: [[Float]]
    }

    func testFramesMatchPyTorch() throws {
        guard let ear = HubertEar.shared else { throw XCTSkip("ChineseHuBERT10 is not in this build") }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "HubertEarFixture", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let start = Date()
        let frames = try XCTUnwrap(ear.frames(fixture.wave))
        let seconds = Date().timeIntervalSince(start)
        print("HubertEar: \(fixture.wave.count) samples → \(frames.count) frames in \(String(format: "%.3f", seconds)) s")
        XCTAssertEqual(frames.count, fixture.frames, accuracy: 1)
        XCTAssertEqual(frames.first?.count, fixture.dims)
        // 8-bit weights and 16-bit arithmetic move the frames a little: the direction stays (PyTorch with the same
        // rounding gives a cosine of 0.992 at the lowest on this audio).
        for (row, want) in zip(fixture.checkRows, fixture.check) where frames.indices.contains(row) {
            let got = frames[row]
            let dot = zip(got, want).reduce(0) { $0 + Double($1.0) * Double($1.1) }
            let a = sqrt(got.reduce(0) { $0 + Double($1) * Double($1) })
            let b = sqrt(want.reduce(0) { $0 + Double($1) * Double($1) })
            let cosine = dot / max(a * b, 1e-12)
            print("HubertEar row \(row): cosine \(String(format: "%.4f", cosine))")
            XCTAssertGreaterThan(cosine, 0.95, "row \(row)")
        }
    }

    /// The whole chain on the phone: the ear's frames → the consonant and vowel judges give a verdict per syllable.
    func testJudgesRunOnTheEar() throws {
        guard HubertEar.shared != nil else { throw XCTSkip("ChineseHuBERT10 is not in this build") }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "HubertEarFixture", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let phone = try XCTUnwrap(PhoneEar.shared)
        // 學校 in the fixture: 0.25 s of silence, then about 0.3 s per syllable.
        func syl(_ start: Double, _ end: Double) -> SyllableProsody {
            SyllableProsody(pitch: [], loudness: [], duration: end - start, meanLoudness: 0, start: start, end: end)
        }
        let take = ProsodyTake(syllables: [syl(0.27, 0.58), syl(0.62, 0.95)], pitchPercentiles: [0, 0, 0])
        let verdicts = try XCTUnwrap(phone.judge(samples: fixture.wave, take: take, syllables: ["xue", "xiao"]))
        XCTAssertEqual(verdicts.count, 2)
        for v in verdicts.compactMap({ $0 }) {
            XCTAssertTrue(v.contains { $0.part == .initial })
            XCTAssertTrue(v.contains { $0.part == .final })
        }
        print("HubertEar 學校: \(verdicts.map { $0?.map { "\($0.wanted)→\($0.heard)" } ?? [] })")
    }
}
