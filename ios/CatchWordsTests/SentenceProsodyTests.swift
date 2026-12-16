import XCTest
@testable import CatchWords

/// `SentenceProsody` (speed, pauses and pitch range of a read sentence from the recording alone) and the natives'
/// ranges it is scored against (tools/pronunciation-lab/sentence_score.py, `from_voice`).
final class SentenceProsodyTests: XCTestCase {

    /// 10 ms frames over `seconds`; voice (pitch `pitch(t)`, loud) where `voiced(t)`, quiet silence elsewhere.
    private func recording(seconds: Double, loud: Double = -20, quiet: Double = -70,
                           voiced: (Double) -> Bool, pitch: (Double) -> Double = { _ in 10 },
                           loudness: ((Double) -> Double)? = nil) -> ([ProsodyFrame], [Double?]) {
        let n = Int(seconds / 0.01)
        var frames: [ProsodyFrame] = [], track: [Double?] = []
        for k in 0..<n {
            let t = Double(k) * 0.01 + 0.005
            let on = voiced(t)
            let db = on ? (loudness?(t) ?? loud) : quiet
            frames.append(ProsodyFrame(time: t, f0: on ? 200 : nil, aperiodicity: on ? 0.05 : 0.9, db: db))
            track.append(on ? pitch(t) : nil)
        }
        return (frames, track)
    }

    func testRateCountsTheSoundingTimeWithMargins() throws {
        let (frames, track) = recording(seconds: 3.0, voiced: { $0 > 0.5 && $0 < 2.5 })
        let p = try XCTUnwrap(SentenceProsody.measure(frames: frames, pitch: track, syllables: 8))
        XCTAssertEqual(p.pauses, 0)
        // 2.0 s of voice + 0.10 s before + 0.06 s after (the first and last consonants' room)
        XCTAssertEqual(p.end - p.start, 2.15, accuracy: 0.02)
        // here the margins are silent, so they are quiet frames and do not count as sounding time
        XCTAssertEqual(p.rate, 8 / 2.0, accuracy: 0.05)
    }

    func testAQuietVoicelessGapIsAPauseAndLeavesTheSoundingTime() throws {
        let (frames, track) = recording(seconds: 3.0, voiced: { ($0 > 0.5 && $0 < 1.4) || ($0 > 1.7 && $0 < 2.5) })
        let p = try XCTUnwrap(SentenceProsody.measure(frames: frames, pitch: track, syllables: 8))
        XCTAssertEqual(p.pauses, 1)
        XCTAssertEqual(p.rate, 8 / (2.0 - 0.3), accuracy: 0.05)
        // a short gap (a stop consonant) is not a pause
        let (f2, t2) = recording(seconds: 3.0, voiced: { ($0 > 0.5 && $0 < 1.4) || ($0 > 1.48 && $0 < 2.5) })
        XCTAssertEqual(SentenceProsody.measure(frames: f2, pitch: t2, syllables: 8)?.pauses, 0)
    }

    func testAClickOrABreathBeforeTheSentenceIsNotItsStart() throws {
        // a 30 ms voiced click at 0.1 s and a soft voiced breath (25 dB under) at 0.25–0.35 s
        let (frames, track) = recording(seconds: 3.0,
                                        voiced: { ($0 > 0.1 && $0 < 0.13) || ($0 > 0.25 && $0 < 0.35) || ($0 > 0.5 && $0 < 2.5) },
                                        loudness: { $0 < 0.4 && $0 > 0.2 ? -45 : -20 })
        let p = try XCTUnwrap(SentenceProsody.measure(frames: frames, pitch: track, syllables: 8))
        XCTAssertEqual(p.start, 0.4, accuracy: 0.02)
    }

    func testRangeIsTheFifthToNinetyFifthPercentile() throws {
        let (frames, track) = recording(seconds: 3.0, voiced: { $0 > 0.5 && $0 < 2.5 }, pitch: { ($0 - 0.5) * 5 })
        let p = try XCTUnwrap(SentenceProsody.measure(frames: frames, pitch: track, syllables: 8))
        XCTAssertEqual(try XCTUnwrap(p.range), 9.0, accuracy: 0.2)
    }

    func testNothingToMeasure() {
        let (frames, track) = recording(seconds: 1.0, voiced: { _ in false })
        XCTAssertNil(SentenceProsody.measure(frames: frames, pitch: track, syllables: 5))
        XCTAssertNil(SentenceProsody.measure(frames: [], pitch: [], syllables: 5))
    }

    func testScoresFollowTheNativesRanges() {
        let table = SentenceNorms.rate
        XCTAssertEqual(SentenceNorms.lowSideScore(table[3], table: table, zero: 2), 100)
        XCTAssertEqual(SentenceNorms.lowSideScore(table[2], table: table, zero: 2), 100)
        XCTAssertEqual(SentenceNorms.lowSideScore(table[0], table: table, zero: 2), 70)
        XCTAssertEqual(SentenceNorms.lowSideScore(2.0, table: table, zero: 2), 0)
        XCTAssertEqual(SentenceNorms.lowSideScore(1.0, table: table, zero: 2), 0)
        let between = SentenceNorms.lowSideScore((table[0] + table[2]) / 2, table: table, zero: 2)
        XCTAssertTrue((84...86).contains(between))

        let native = SentenceProsody(rate: 4.6, pauses: 0, syllables: 8, range: 8.3, start: 0, end: 2)
        XCTAssertEqual(SentenceNorms.results(native).map(\.score), [100, 100, 100])
        XCTAssertFalse(SentenceNorms.results(native).contains { $0.off })

        let slow = SentenceProsody(rate: 2.8, pauses: 2, syllables: 8, range: 3.5, start: 0, end: 3)
        let r = SentenceNorms.results(slow)
        XCTAssertEqual(r.map(\.element), [.speed, .pauses, .range])
        XCTAssertTrue(r.allSatisfy(\.off))
        XCTAssertEqual(r[1].score, 50)
        XCTAssertLessThan(r[0].score, 70)
        XCTAssertLessThan(r[2].score, 70)

        // one pause in a long sentence is still what natives do
        let long = SentenceProsody(rate: 4.6, pauses: 1, syllables: 14, range: 8, start: 0, end: 3)
        XCTAssertFalse(SentenceNorms.results(long)[1].off)
        XCTAssertEqual(SentenceNorms.results(long)[1].score, 100)
    }
}
