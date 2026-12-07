import XCTest
@testable import CatchWords

/// SwiftF0 on the phone against the original model, step by step, on a synthetic creaky word (`SwiftF0Fixture.json`,
/// made by tools/pronunciation-lab/build_swiftf0.py with the numpy SwiftF0 that matches onnxruntime to 1e-5):
/// the front end, the Core ML network, the decoding, and the 10 ms fusion with YIN; then the live path against the
/// whole recording.
final class SwiftF0Tests: XCTestCase {
    struct Fixture: Decodable {
        struct Fused: Decodable {
            let f0: Double?
            let aperiodicity: Double
            let db: Double
        }

        let pcm: [Int]
        let frames: Int
        let featureStep: Int
        let features: [Float]
        let pitchStep: Int
        let pitch: [Float]
        let voicing: [Float]
        let hz: [Double]
        let confidence: [Double]
        let fused: [Fused]
    }

    static let fixture: Fixture? = {
        guard let url = Bundle(for: SwiftF0Tests.self).url(forResource: "SwiftF0Fixture", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Fixture.self, from: data)
    }()

    func load() throws -> (Fixture, SwiftF0, [Float]) {
        let fixture = try XCTUnwrap(Self.fixture, "SwiftF0Fixture.json in the test bundle")
        let model = try XCTUnwrap(SwiftF0.shared, "SwiftF0Network.mlmodelc and SwiftF0Frontend.json in the app")
        return (fixture, model, fixture.pcm.map { Float($0) / 32767 })
    }

    func testFrontEndMatchesTheOriginal() throws {
        let (fixture, model, audio) = try load()
        let (frames, values) = audio.withUnsafeBufferPointer { model.features($0) }
        XCTAssertEqual(frames, fixture.frames)
        var worst: Float = 0
        for (n, expected) in fixture.features.enumerated() {
            worst = max(worst, abs(values[n * fixture.featureStep] - expected))
        }
        XCTAssertLessThan(worst, 2e-3, "log filter-bank features")
    }

    func testNetworkMatchesTheOriginal() throws {
        let (fixture, model, audio) = try load()
        let (frames, values) = audio.withUnsafeBufferPointer { model.features($0) }
        let (pitch, voicing) = try XCTUnwrap(model.network(values, frames: frames))
        var worst: Float = 0
        for (n, expected) in fixture.pitch.enumerated() {
            worst = max(worst, abs(pitch[n * fixture.pitchStep] - expected))
        }
        XCTAssertLessThan(worst, 2e-2, "pitch logits")
        XCTAssertEqual(voicing.count, fixture.voicing.count)
        let voicingWorst = zip(voicing, fixture.voicing).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(voicingWorst, 2e-2, "voicing logits")
    }

    func testPitchMatchesTheOriginal() throws {
        let (fixture, model, audio) = try load()
        let track = try XCTUnwrap(model.track(audio))
        XCTAssertEqual(track.count, fixture.hz.count)
        for k in 0..<min(track.count, fixture.hz.count) {
            XCTAssertEqual(track.confidence[k], fixture.confidence[k], accuracy: 2e-2, "confidence, frame \(k)")
            if fixture.confidence[k] > 0.5 {
                XCTAssertEqual(track.hz[k] / fixture.hz[k], 1, accuracy: 2e-3, "Hz, frame \(k)")
            }
        }
    }

    /// The frames the app measures with: SwiftF0 where the voice is, YIN's exact pitch near it.
    func testFusedFramesMatchTheReference() throws {
        let (fixture, _, audio) = try load()
        let frames = PitchTracker.frames(audio)
        XCTAssertEqual(frames.count, fixture.fused.count)
        var disagree = 0
        for (f, e) in zip(frames, fixture.fused) {
            XCTAssertEqual(f.db, e.db, accuracy: 1e-3)
            switch (f.f0, e.f0) {
            case let (a?, b?): XCTAssertEqual(a / b, 1, accuracy: 2e-3)
            case (nil, nil): break
            default: disagree += 1
            }
        }
        // A frame right at the edge of the voice may fall either way on float rounding; no more than one in a hundred.
        XCTAssertLessThanOrEqual(disagree, max(1, frames.count / 100), "voiced / not voiced")
        // The creaky 3rd tone is not measured an octave low: every voiced frame within ±3 semitones of SwiftF0's
        // reading, which the reference checked against the voice's real pitch.
        XCTAssertGreaterThan(frames.compactMap(\.f0).count, 40)
    }

    /// A recording measured while it comes in (the microphone's stretches of about 21 ms) gives the frames of the whole
    /// recording, so the line drawn while speaking is the line that is scored.
    func testLiveFramesAreTheWholeRecordingsFrames() throws {
        let (_, _, audio) = try load()
        let whole = PitchTracker.frames(audio)
        var heard: [Float] = []
        var live: [ProsodyFrame] = []
        var analysed = 0
        var at = 0
        while at < audio.count {
            let next = min(audio.count, at + 341)
            heard.append(contentsOf: audio[at..<next])
            at = next
            let made = PitchTracker.frames(heard, from: analysed, upTo: heard.count)
            analysed += made.count * PitchTracker.hop
            live += made
        }
        XCTAssertGreaterThan(live.count, whole.count - 30, "only the last ~0.2 s waits for the whole recording")
        for (i, (a, b)) in zip(live, whole).enumerated() {
            XCTAssertEqual(a.time, b.time, accuracy: 1e-9)
            XCTAssertEqual(a.db, b.db, accuracy: 1e-6)
            XCTAssertEqual(a.f0 == nil, b.f0 == nil, "frame \(i)")
            if let x = a.f0, let y = b.f0 { XCTAssertEqual(x / y, 1, accuracy: 1e-4, "frame \(i)") }
        }
    }

    func testYINAloneIsStillThere() {
        let sr = PitchTracker.sampleRate
        let tone: [Float] = (0..<Int(0.5 * sr)).map { i in Float(0.3 * sin(2 * Double.pi * 150 * Double(i) / sr)) }
        let found = PitchTracker.yinFrames(tone).compactMap(\.f0).sorted()
        XCTAssertGreaterThan(found.count, 30)
        XCTAssertEqual(found[found.count / 2], 150, accuracy: 3)
    }
}
