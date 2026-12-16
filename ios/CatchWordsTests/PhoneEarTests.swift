import XCTest
@testable import CatchWords

/// The consonant and vowel heads on the phone against `tools/pronunciation-lab/phone_heads.py` (`PhoneEarFixture.json`):
/// the same pinyin → sound names, the same thirds of the frames, the same log-probabilities.
final class PhoneEarTests: XCTestCase {
    struct Fixture: Decodable {
        struct Syllable: Decodable {
            var head: String
            var pinyin: String
            var input: String
            var logProbabilities: [Double]
        }

        struct Span: Decodable {
            var start: Double
            var end: Double
            var thirds: [Float]?
        }

        var syllables: [Syllable]
        var parts: [[String]]
        var frames: [[Float]]
        var spans: [Span]
    }

    static let fixture: Fixture? = {
        guard let url = Bundle(for: PhoneEarTests.self).url(forResource: "PhoneEarFixture", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Fixture.self, from: data)
    }()

    private func load() throws -> (Fixture, PhoneEar) {
        let fixture = try XCTUnwrap(Self.fixture, "PhoneEarFixture.json in the test bundle")
        let ear = try XCTUnwrap(PhoneEar.shared, "PhoneEar.json in the app")
        return (fixture, ear)
    }

    /// Every syllable of the data is cut into (initial, final) as `phone_ai.split` cuts it.
    /// The checks asked on the main thread are file checks, and agree with where the model is (Sentry 2026-12-10: loading
    /// the model there stopped the app). In the test host the model is not in the app, so the sentence chain is off.
    func testAvailabilityIsAFileCheck() {
        XCTAssertEqual(HubertEar.isInstalled, HubertEar.modelURL() != nil)
        XCTAssertEqual(PhoneEar.forLearners, HubertEar.isInstalled)
        if !HubertEar.isInstalled { XCTAssertFalse(SentenceEar.isAvailable) }
        HubertEar.warmUp()
        HubertEar.warmUp()
    }

    func testPartsMatchThePython() throws {
        let (fixture, _) = try load()
        XCTAssertGreaterThan(fixture.parts.count, 300)
        for row in fixture.parts {
            let p = PhoneEar.parts(row[0])
            XCTAssertEqual(p.initial, row[1], row[0])
            XCTAssertEqual(p.final, row[2], row[0])
        }
        // The app writes ü; tone numbers are dropped.
        XCTAssertEqual(PhoneEar.parts("lü4").final, "v")
        XCTAssertEqual(PhoneEar.parts("nüe").final, "ve")
        XCTAssertEqual(PhoneEar.parts("zhi").final, "-i(zh)")
        XCTAssertEqual(PhoneEar.parts("si").final, "-i(z)")
        XCTAssertEqual(PhoneEar.parts("an").initial, "∅")
        XCTAssertEqual(PhoneEar.display("van"), "üan")
        XCTAssertEqual(PhoneEar.display("uei"), "ui")
    }

    /// Frames centred in the span, averaged in thirds the way numpy's array_split cuts them.
    func testThirds() throws {
        let (fixture, ear) = try load()
        for span in fixture.spans {
            let got = ear.thirds(fixture.frames, from: span.start, to: span.end)
            guard let want = span.thirds else {
                XCTAssertNil(got, "\(span.start)…\(span.end)")
                continue
            }
            let g = try XCTUnwrap(got)
            XCTAssertEqual(g.count, want.count)
            for (a, b) in zip(g, want) { XCTAssertEqual(a, b, accuracy: 1e-4) }
        }
    }

    /// The heads give the script's log-probabilities for the same inputs.
    func testHeadsMatchThePython() throws {
        let (fixture, ear) = try load()
        XCTAssertFalse(fixture.syllables.isEmpty)
        for s in fixture.syllables {
            let input = try XCTUnwrap(PhoneEar.floats(s.input))
            let got: [Double]
            if s.head == PhoneEar.toneHeadName {
                got = try XCTUnwrap(ear.toneHead.flatMap { PhoneEar.logProbabilities($0, input: input) }, s.pinyin)
            } else {
                let part = try XCTUnwrap(PhoneEar.Part(rawValue: s.head))
                got = try XCTUnwrap(ear.logProbabilities(part, input: input))
            }
            XCTAssertEqual(got.count, s.logProbabilities.count)
            for (a, b) in zip(got, s.logProbabilities) { XCTAssertEqual(a, b, accuracy: 0.02, s.pinyin) }
        }
    }

    /// The tone head gives a chance for each tone 1–5 that adds up to 1 (the fixture has one syllable of each of the
    /// four tones from `tone_ear_words.py export`).
    func testToneChances() throws {
        let (fixture, ear) = try load()
        let tones = fixture.syllables.filter { $0.head == PhoneEar.toneHeadName }
        XCTAssertEqual(tones.count, 4)
        XCTAssertEqual(ear.toneHead?.classes, ["1", "2", "3", "4", "5"])
        for s in tones {
            let chances = try XCTUnwrap(ear.toneChances(input: try XCTUnwrap(PhoneEar.floats(s.input))))
            XCTAssertEqual(Set(chances.keys), [1, 2, 3, 4, 5])
            XCTAssertEqual(chances.values.reduce(0, +), 1, accuracy: 1e-6, s.pinyin)
        }
        let take = ProsodyTake(syllables: [], pitchPercentiles: [0, 0, 0])
        XCTAssertNil(ear.tones(frames: fixture.frames, take: take))
    }

    /// A verdict names the wanted sound, how likely it is, and what it sounds most like.
    func testVerdict() throws {
        let (fixture, ear) = try load()
        let s = try XCTUnwrap(fixture.syllables.first { $0.head == "final" })
        let input = try XCTUnwrap(PhoneEar.floats(s.input))
        let verdicts = ear.judge(input: input, syllable: s.pinyin)
        let final = try XCTUnwrap(verdicts.first { $0.part == .final })
        XCTAssertEqual(final.wanted, PhoneEar.parts(s.pinyin).final)
        XCTAssertLessThanOrEqual(final.logP, 0)
        XCTAssertGreaterThan(final.heardP, 0)
        XCTAssertLessThanOrEqual(final.heardP, 1)
    }

    /// Each syllable is looked for from where the voice before it ended; the first a little before its own voice.
    func testSpans() {
        func syl(_ start: Double, _ end: Double) -> SyllableProsody {
            SyllableProsody(pitch: [], loudness: [], duration: end - start, meanLoudness: 0, start: start, end: end)
        }
        let take = ProsodyTake(syllables: [syl(0.30, 0.55), syl(0.62, 0.90)], pitchPercentiles: [0, 0, 0])
        let spans = PhoneEar.spans(take)
        XCTAssertEqual(spans[0].from, 0.18, accuracy: 1e-9)
        XCTAssertEqual(spans[0].to, 0.55, accuracy: 1e-9)
        XCTAssertEqual(spans[1].from, 0.55, accuracy: 1e-9)
        XCTAssertEqual(spans[1].to, 0.90, accuracy: 1e-9)
        XCTAssertNil(PhoneEar.shared.flatMap { $0.judge(samples: [], take: take, syllables: ["zhi", "dao"], ear: nil) })
        // The tones: each syllable's own voice, a little before and 0.08 s after.
        let tones = PhoneEar.toneSpans(take)
        XCTAssertEqual(tones[0].from, 0.18, accuracy: 1e-9)
        XCTAssertEqual(tones[0].to, 0.63, accuracy: 1e-9)
        XCTAssertEqual(tones[1].from, 0.56, accuracy: 1e-9)
        XCTAssertEqual(tones[1].to, 0.98, accuracy: 1e-9)
    }
}
