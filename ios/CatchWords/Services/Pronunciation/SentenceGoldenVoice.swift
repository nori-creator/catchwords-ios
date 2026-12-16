import Foundation

/// 「直したあなた」for a read sentence: the learner's own recording with only its speed, its pauses and the width of its
/// melody moved toward the Taiwanese natives' (`SentenceNorms`). The word version (`GoldenVoice`) moves each syllable onto
/// the natives' band and needs the syllable times; these three changes need none — the speed is one stretch of the whole
/// speech, the pauses are where `SentenceProsody` found them, the melody is widened around its own middle — so they run
/// on what the phone already measures, with the same TD-PSOLA (`GoldenVoice.psola`). Nothing leaves the phone.
///
/// The rules are Claude's (2026-12-07), from the natives' table: tried first in the lab on Taiwanese natives' sentences
/// made slow, paused and flat (tools/pronunciation-lab/sentence_golden.py, 60 held-out speakers, measured again the way
/// `SentenceProsody` measures): readings 1.5 times slower flagged for speed 70 % → 2 %, a melody half as wide flagged
/// 55 % → 9 %, 0.35 s pauses between words flagged 98 % → 10 %; each fix leaves the other two measures as they were,
/// and the natives' own sentences stay inside their range.
nonisolated enum SentenceGoldenVoice {
    /// A pause inside the speech is shortened to this (seconds) — a breath-less gap, no longer a stop.
    static let pauseTo = 0.12
    /// At most this much faster (a slow reading) or slower (a rushed one).
    static let fastest = 1.6
    static let slowest = 1.3
    /// The melody is widened at most this much.
    static let widest = 2.0

    struct Plan: Sendable, Equatable {
        /// New length ÷ old for the sounding speech.
        var ratio: Double
        /// How much the melody's distance from its middle is multiplied.
        var widen: Double
        /// The melody's middle (median of the voiced frames, semitones).
        var middle: Double
        var start: Double
        var end: Double
        var pauses: [ClosedRange<Double>]

        /// Whether the remade recording would differ from the learner's.
        var changesSomething: Bool {
            abs(ratio - 1) > 0.02 || widen > 1.02 || pauses.contains { $0.upperBound - $0.lowerBound > pauseTo }
        }
    }

    /// Speed under the natives' 25th percentile → their median, over their 95th → their 75th, otherwise as said; every
    /// pause shortened; a melody narrower than the natives' 25th percentile widened toward their median width.
    static func plan(_ p: SentenceProsody, pitch: [Double?]) -> Plan {
        let rate = SentenceNorms.rate
        var ratio = 1.0
        if p.rate < rate[2] {
            ratio = max(p.rate / rate[3], 1 / fastest)
        } else if p.rate > rate[6] {
            ratio = min(p.rate / rate[4], slowest)
        }
        var widen = 1.0
        if let r = p.range, r > 0, r < SentenceNorms.range[2] {
            widen = min(SentenceNorms.range[3] / r, widest)
        }
        let voiced = pitch.compactMap { $0 }.sorted()
        let middle = voiced.isEmpty ? 0 : ProsodyAnalyzer.percentile(voiced, 0.5)
        return Plan(ratio: ratio, widen: widen, middle: middle, start: p.start, end: p.end, pauses: p.pauseSpans)
    }

    /// The remade recording, or nil when the sentence could not be measured or there is nothing to change.
    static func make(_ samples: [Float], syllables: Int, sampleRate sr: Double = PitchTracker.sampleRate) -> [Float]? {
        guard !samples.isEmpty, syllables > 0 else { return nil }
        let frames = PitchTracker.frames(samples)
        let pitch = ProsodyAnalyzer.track(frames)
        guard let firstTime = frames.first?.time,
              let prosody = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: syllables) else { return nil }
        let planned = Self.plan(prosody, pitch: pitch)
        guard planned.changesSomething else { return nil }
        return remake(samples, pitch: pitch, firstFrameTime: firstTime, frameStep: ProsodyAnalyzer.frameSeconds,
                      plan: planned, sampleRate: sr)
    }

    static func remake(_ x: [Float], pitch: [Double?], firstFrameTime: Double, frameStep: Double, plan: Plan,
                       sampleRate sr: Double) -> [Float] {
        let n = Double(x.count)
        func frameIndex(_ sample: Int) -> Int { Int(((Double(sample) / sr - firstFrameTime) / frameStep).rounded()) }
        func target(_ sample: Int) -> Double? {
            guard plan.widen > 1.0 else { return nil }
            let i = frameIndex(sample)
            guard pitch.indices.contains(i), let own = pitch[i] else { return nil }
            let near = pitch[max(0, i - 4)...min(pitch.count - 1, i + 4)].compactMap { $0 }
            let trend = near.reduce(0, +) / Double(max(near.count, 1))
            let wobble = min(max(own - trend, -GoldenVoice.residualLimit), GoldenVoice.residualLimit)
            return plan.middle + plan.widen * (trend - plan.middle) + wobble
        }
        // Time map, output → input: before the speech as it was; the speech between pauses × ratio; each pause cut to
        // `pauseTo`; after the speech as it was.
        var knotsIn: [Double] = [0], knotsOut: [Double] = [0]
        func go(_ to: Double, scale: Double) {
            let to = min(max(to, knotsIn.last ?? 0), n)
            guard to > (knotsIn.last ?? 0) else { return }
            knotsOut.append((knotsOut.last ?? 0) + (to - (knotsIn.last ?? 0)) * scale)
            knotsIn.append(to)
        }
        go(plan.start * sr, scale: 1)
        for pause in plan.pauses {
            go(pause.lowerBound * sr, scale: plan.ratio)
            let length = pause.upperBound - pause.lowerBound
            go(pause.upperBound * sr, scale: length > pauseTo ? pauseTo / length : 1)
        }
        go(plan.end * sr, scale: plan.ratio)
        go(n, scale: 1)
        return GoldenVoice.psola(x, pitch: pitch, firstFrameTime: firstFrameTime, frameStep: frameStep,
                                 knotsIn: knotsIn, knotsOut: knotsOut, sampleRate: sr, target: target)
    }
}
