import XCTest
@testable import CatchWords

/// `SentenceAligner`: the phone's own arithmetic against the lab's (`SentenceAlignerFixture.json`, written by
/// `tools/pronunciation-lab/export_sentence_aligner.py` — the network's numbers on three frames of a synthetic voice,
/// placements of made-up readings, and made-up heads and frames for the placement that knows what each syllable
/// sounds like; no person's voice).
final class SentenceAlignerTests: XCTestCase {
    struct Fixture: Decodable {
        struct Case: Decodable {
            var count: Int
            var logp: [[Double]]
            var spans: [[Int]]?
            var starts: [Double]?
            var ends: [Double]?
        }

        struct Head: Decodable {
            var thirds: Int
            var classes: [String]
            var mean: [Float]
            var scale: [Float]
            var weights: [Float]
            var bias: [Float]
        }

        struct Cell: Decodable {
            var part: String
            var sound: String
            var length: Int
            var at: Int
            var value: Double
        }

        struct SoundCase: Decodable {
            var syllables: [String]
            var frames: [[Float]]
            var logp: [[Double]]
            var cells: [Cell]
            var spans: [[Int]]
            var plain: [[Int]]
            var starts: [Double]
            var ends: [Double]
        }

        struct Sounds: Decodable {
            var dims: Int
            var heads: [String: Head]
            var cases: [SoundCase]
        }

        var rows: [[Float]]
        var logp: [[Double]]
        var cases: [Case]
        var sounds: Sounds
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SentenceAlignerFixture", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private func pairs(_ spans: [(start: Int, end: Int)]?) -> [[Int]]? {
        spans.map { $0.map { [$0.start, $0.end] } }
    }

    func testTheNetworkGivesTheLabsNumbers() throws {
        let aligner = try XCTUnwrap(SentenceAligner.shared, "SentenceAligner.json is in the app")
        let f = try fixture()
        let got = aligner.logLikelihoods(f.rows)
        XCTAssertEqual(got.count, f.logp.count)
        for (mine, want) in zip(got, f.logp) {
            XCTAssertEqual(mine.count, 3)
            for (a, b) in zip(mine, want) { XCTAssertEqual(a, b, accuracy: 0.02) }
        }
    }

    func testFramesOfAnotherSizeAreNotRead() throws {
        let aligner = try XCTUnwrap(SentenceAligner.shared)
        XCTAssertTrue(aligner.logLikelihoods([[0, 1, 2]]).isEmpty)
        XCTAssertTrue(aligner.logLikelihoods([]).isEmpty)
        XCTAssertNil(aligner.times(frames: [], syllables: ["ma", "shi", "ba"], phone: nil))
    }

    func testThePlacementIsTheLabs() throws {
        let aligner = try XCTUnwrap(SentenceAligner.shared)
        let f = try fixture()
        XCTAssertFalse(f.cases.isEmpty)
        var stops = 0
        for c in f.cases {
            let at = SentenceAligner.place(c.logp, count: c.count, minFrames: aligner.minFrames,
                                           maxFrames: aligner.maxFrames)
            XCTAssertEqual(pairs(at), c.spans, "\(c.count) syllables on \(c.logp.count) frames")
            guard let at, let starts = c.starts, let ends = c.ends else { continue }
            let got = aligner.seconds(at)
            XCTAssertEqual(got.count, c.count)
            for (mine, want) in zip(got, zip(starts, ends)) {
                XCTAssertEqual(mine.start, want.0, accuracy: 0.0005)
                XCTAssertEqual(mine.end, want.1, accuracy: 0.0005)
            }
            for k in 1..<max(at.count, 1) where at[k].start > at[k - 1].end { stops += 1 }
        }
        XCTAssertGreaterThan(stops, 0, "one of the cases has a stop inside the sentence, placed as a silence")
    }

    func testEverySyllableHasItsShortestLengthAndTheOrderHolds() {
        // 3 syllables on 30 frames whose readings say nothing: any placement, but a legal one.
        let flat = [[Double]](repeating: [0, 0, 0], count: 30)
        let at = SentenceAligner.place(flat, count: 3, minFrames: 3, maxFrames: 60)
        XCTAssertEqual(at?.count, 3)
        if let at {
            for span in at { XCTAssertGreaterThanOrEqual(span.end - span.start, 3) }
            for k in 1..<at.count { XCTAssertGreaterThanOrEqual(at[k].start, at[k - 1].end) }
            XCTAssertGreaterThanOrEqual(at[0].start, 0)
            XCTAssertLessThanOrEqual(at[2].end, 30)
        }
        // Too short a recording for that many syllables, and nothing to place.
        XCTAssertNil(SentenceAligner.place(flat, count: 10, minFrames: 3, maxFrames: 60))
        XCTAssertNil(SentenceAligner.place(flat, count: 0))
        XCTAssertNil(SentenceAligner.place([[0, 0]], count: 1))
    }

    func testAStartReadingPullsTheSyllableThere() {
        // 40 frames: silence, a syllable from frame 10, one from frame 22, silence from frame 32.
        var logp = [[Double]](repeating: [0, -8, -8], count: 40)
        for t in 10..<32 { logp[t] = [-8, -8, 0] }
        logp[10] = [-8, 0, -8]
        logp[22] = [-8, 0, -8]
        XCTAssertEqual(pairs(SentenceAligner.place(logp, count: 2, minFrames: 3, maxFrames: 60)), [[10, 22], [22, 32]])
    }

    func testAStopInsideTheSentenceIsLeftOutOfTheSyllables() {
        // 60 frames: a syllable from frame 5 to 17, 20 frames of silence, a syllable from frame 37 to 50.
        var logp = [[Double]](repeating: [0, -8, -8], count: 60)
        for t in 5..<17 { logp[t] = [-8, -8, 0] }
        for t in 37..<50 { logp[t] = [-8, -8, 0] }
        logp[5] = [-8, 0, -8]
        logp[37] = [-8, 0, -8]
        XCTAssertEqual(pairs(SentenceAligner.place(logp, count: 2, minFrames: 3, maxFrames: 60)), [[5, 17], [37, 50]])
        // With no silence allowed between two syllables shorter than the stop, the first one would take it.
        let none = SentenceAligner.place(logp, count: 2, gapCost: 5, minGap: 100, minFrames: 3, maxFrames: 60)
        XCTAssertNotNil(none)
        XCTAssertEqual(none?.first?.end, none?.last?.start)
    }

    // MARK: - What each syllable sounds like

    private func phone(_ f: Fixture) throws -> PhoneEar {
        var heads: [PhoneEar.Part: PhoneEar.Head] = [:]
        for (name, h) in f.sounds.heads {
            let part = try XCTUnwrap(PhoneEar.Part(rawValue: name))
            heads[part] = PhoneEar.Head(thirds: h.thirds, classes: h.classes, mean: h.mean, scale: h.scale,
                                        weights: h.weights, bias: h.bias,
                                        lines: [Double?](repeating: nil, count: h.classes.count))
        }
        return PhoneEar(heads: heads)
    }

    func testTheHeadsNumbersOnAStretchAreTheLabs() throws {
        let f = try fixture()
        let ear = try phone(f)
        for c in f.sounds.cases {
            let identity = try XCTUnwrap(SentenceAligner.identity(frames: c.frames, syllables: c.syllables, phone: ear,
                                                                  minFrames: 3, maxFrames: 60))
            XCTAssertEqual(identity.total, c.frames.count)
            XCTAssertEqual(identity.classes.count, c.syllables.count)
            var checked = 0
            for cell in c.cells {
                guard let part = PhoneEar.Part(rawValue: cell.part), let head = ear.heads[part],
                      let k = head.classes.firstIndex(of: cell.sound),
                      let table = identity.tables[part]?[k] else { continue }     // a sound this sentence has not
                XCTAssertEqual(Double(table[(cell.length - 3) * identity.total + cell.at]), cell.value, accuracy: 0.002,
                               "\(cell.sound) on \(cell.length) frames from \(cell.at)")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 0)
        }
        // 「ke」: sounds the made-up heads do not know — it has no say of its own.
        let unknown = try XCTUnwrap(f.sounds.cases.first { $0.syllables.contains("ke") })
        let identity = try XCTUnwrap(SentenceAligner.identity(frames: unknown.frames, syllables: unknown.syllables,
                                                              phone: ear, minFrames: 3, maxFrames: 60))
        let at = try XCTUnwrap(unknown.syllables.firstIndex(of: "ke"))
        XCTAssertTrue(identity.sounds(at).isEmpty)
        XCTAssertEqual(identity.value(at, length: 10, from: 4), 0)
        XCTAssertEqual(identity.sounds(0).count, 2)
        // A head for frames of another size is not used.
        XCTAssertNil(SentenceAligner.identity(frames: [[0, 1], [0]], syllables: ["ma"], phone: ear, minFrames: 3,
                                              maxFrames: 60))
        let other = try XCTUnwrap(SentenceAligner.identity(frames: [[Float]](repeating: [0, 1], count: 9),
                                                           syllables: ["ma"], phone: ear, minFrames: 3, maxFrames: 60))
        XCTAssertTrue(other.tables.isEmpty)
    }

    func testWhatASyllableSoundsLikeGuidesThePlacement() throws {
        let f = try fixture()
        let ear = try phone(f)
        var moved = 0
        for c in f.sounds.cases {
            let identity = try XCTUnwrap(SentenceAligner.identity(frames: c.frames, syllables: c.syllables, phone: ear,
                                                                  minFrames: 3, maxFrames: 60))
            let with = SentenceAligner.place(c.logp, count: c.syllables.count, identity: identity, minFrames: 3,
                                             maxFrames: 60)
            let without = SentenceAligner.place(c.logp, count: c.syllables.count, minFrames: 3, maxFrames: 60)
            XCTAssertEqual(pairs(with), c.spans, c.syllables.joined(separator: " "))
            XCTAssertEqual(pairs(without), c.plain, c.syllables.joined(separator: " "))
            // A weight of nothing is the readings alone.
            XCTAssertEqual(pairs(SentenceAligner.place(c.logp, count: c.syllables.count, identity: identity, weight: 0,
                                                       minFrames: 3, maxFrames: 60)), c.plain)
            if c.spans != c.plain { moved += 1 }
        }
        XCTAssertGreaterThan(moved, 0, "in one case the reader misses a start: the sounds put the syllable back")
        // An identity made for another recording or another sentence is refused.
        let c = try XCTUnwrap(f.sounds.cases.first)
        let identity = try XCTUnwrap(SentenceAligner.identity(frames: c.frames, syllables: c.syllables, phone: ear,
                                                              minFrames: 3, maxFrames: 60))
        XCTAssertNil(SentenceAligner.place(c.logp, count: c.syllables.count - 1, identity: identity, minFrames: 3,
                                           maxFrames: 60))
        XCTAssertNil(SentenceAligner.place(Array(c.logp.dropLast()), count: c.syllables.count, identity: identity,
                                           minFrames: 3, maxFrames: 60))
    }

    // MARK: - A recording longer than the model takes

    func testAShortRecordingIsOneWindow() {
        let w = HubertEar.windows(samples: 5 * 16_000)
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(w[0].from, 0)
        XCTAssertEqual(w[0].to, 5 * 16_000)
        XCTAssertEqual(w[0].keep.lowerBound, 0)
    }

    func testTheWindowsFramesJoinAsOneRecordings() {
        // 20 s: windows at 0, 6 and 12 s, each of 8 s (399 frames of the model), kept from the middle of an overlap
        // to the middle of the next — together, one frame every 20 ms from the first to the last.
        let count = 20 * 16_000
        let windows = HubertEar.windows(samples: count)
        XCTAssertEqual(windows.map(\.from), [0, 6 * 16_000, 12 * 16_000])
        XCTAssertEqual(windows.last?.to, count)
        var times: [Double] = []
        for w in windows {
            XCTAssertLessThanOrEqual(w.to - w.from, HubertEar.maxSamples)
            let rows = (w.to - w.from - 400) / 320 + 1
            for k in w.keep where k < rows { times.append(Double(w.from) / 16_000 + 0.0125 + 0.02 * Double(k)) }
        }
        XCTAssertEqual(times.count, HubertEar.frameCount(samples: count), accuracy: 1)
        XCTAssertEqual(times.first ?? -1, 0.0125, accuracy: 1e-9)
        for k in 1..<times.count { XCTAssertEqual(times[k] - times[k - 1], 0.02, accuracy: 1e-6) }
    }
}
