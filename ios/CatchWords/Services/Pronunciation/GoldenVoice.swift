import Foundation

/// ゴールデンボイス（声調と長さの版）: the learner's own recording with its pitch moved onto the natives' band and each
/// syllable's length moved toward the natives' share — "you, saying it right". Learners who practise with their own
/// voice remade with a native's prosody improve more (Golden Speaker Builder, Ding et al. 2019; with PSOLA-modified
/// own voices, Henderson & Skarnitzl 2022 — the gain lasted three months). Done on the phone with TD-PSOLA (pitch-
/// synchronous overlap-add): nothing is sent, and the voice stays the learner's (only its melody and timing change;
/// consonants and vowels are left as said — fixing those needs voice conversion, a later step with consent).
///
/// Checked first on synthetic voices (/home/claude/proto/golden.py): a falling 4th moved onto a rising 2nd band lands
/// within 0.1–0.15 levels of the band; lengths follow the ratios asked.
nonisolated enum GoldenVoice {
    /// Hop between marks where there is no voice (5 ms).
    static let unvoicedStep = 80
    /// How far a syllable's length may be stretched or squeezed.
    static let ratioRange: ClosedRange<Double> = 0.75...1.33
    /// How far the whole word's speed may change toward the natives'.
    static let tempoRange: ClosedRange<Double> = 0.8...1.25
    /// The learner's own small wobbles kept on top of the target melody (semitones, either way).
    static let residualLimit = 0.6

    /// The remade recording, or nil when the take and the band do not match (different numbers of syllables).
    static func make(_ samples: [Float], take: ProsodyTake, band: ProsodyBand, range: SpeakerRange,
                     sampleRate: Double = PitchTracker.sampleRate) -> [Float]? {
        guard !samples.isEmpty, take.syllables.count == band.syllables.count, !take.syllables.isEmpty else { return nil }
        let frames = PitchTracker.frames(samples)
        let pitch = ProsodyAnalyzer.track(frames)
        guard let firstTime = frames.first?.time else { return nil }
        let step = ProsodyAnalyzer.frameSeconds
        let times = take.syllables.map { (start: $0.start, end: $0.end) }
        let ratios = Self.ratios(take: take, band: band)
        let targets = band.syllables.map(\.levels)
        return remake(samples, pitch: pitch, firstFrameTime: firstTime, frameStep: step, syllables: times,
                      targets: targets, range: range, ratios: ratios, sampleRate: sampleRate)
    }

    /// Each syllable's stretch: toward the natives' share of the word, and the whole word toward the natives' speed.
    static func ratios(take: ProsodyTake, band: ProsodyBand) -> [Double] {
        let lengths = take.syllables.map(\.duration)
        let total = max(lengths.reduce(0, +), 1e-6)
        let word = max((take.syllables.last?.end ?? 0) - (take.syllables.first?.start ?? 0), 1e-6)
        let tempo = band.wordDuration > 0 ? min(max(band.wordDuration / word, tempoRange.lowerBound), tempoRange.upperBound) : 1
        return zip(lengths, band.syllables).map { length, native in
            let target = native.share * total * tempo
            return min(max(target / max(length, 1e-3), ratioRange.lowerBound), ratioRange.upperBound)
        }
    }

    /// TD-PSOLA. `pitch`: the learner's semitones per frame (nil = no voice); `targets`: per syllable, the natives'
    /// levels across it; `ratios`: per syllable, its new length ÷ old.
    static func remake(_ x: [Float], pitch: [Double?], firstFrameTime: Double, frameStep: Double,
                       syllables: [(start: Double, end: Double)], targets: [[Double]], range: SpeakerRange,
                       ratios: [Double], sampleRate sr: Double) -> [Float] {
        let n = x.count
        func frameIndex(_ seconds: Double) -> Int { Int(((seconds - firstFrameTime) / frameStep).rounded()) }
        func smoothedAt(_ i: Int) -> Double? {
            let near = pitch[max(0, i - 4)...min(pitch.count - 1, i + 4)].compactMap { $0 }
            return near.isEmpty ? nil : near.reduce(0, +) / Double(near.count)
        }
        func targetAt(_ sample: Int) -> Double? {
            let t = Double(sample) / sr
            for (k, s) in syllables.enumerated() where t >= s.start - 0.005 && t <= s.end + 0.005 {
                let p = min(1, max(0, (t - s.start) / max(s.end - s.start, 1e-6)))
                let level = interpolate(targets[k], at: p)
                var residual = 0.0
                let i = frameIndex(t)
                if pitch.indices.contains(i), let own = pitch[i], let trend = smoothedAt(i) {
                    residual = min(max(own - trend, -residualLimit), residualLimit)
                }
                return range.semitones(atLevel: level) + residual
            }
            return nil
        }

        // Time map, output → input: each syllable's voiced stretch scaled by its ratio, everything else as it was.
        var knotsIn: [Double] = [0], knotsOut: [Double] = [0]
        var curIn = 0.0, curOut = 0.0
        for (s, r) in zip(syllables, ratios) {
            let a = s.start * sr, b = s.end * sr
            guard a >= curIn else { continue }
            curOut += a - curIn
            curIn = a
            knotsIn.append(curIn); knotsOut.append(curOut)
            curOut += (b - a) * r
            curIn = b
            knotsIn.append(curIn); knotsOut.append(curOut)
        }
        curOut += Double(n) - curIn
        knotsIn.append(Double(n)); knotsOut.append(curOut)
        return psola(x, pitch: pitch, firstFrameTime: firstFrameTime, frameStep: frameStep, knotsIn: knotsIn,
                     knotsOut: knotsOut, sampleRate: sr, target: targetAt)
    }

    /// TD-PSOLA (pitch-synchronous overlap-add), shared by the word and the sentence versions. Analysis marks on `x`
    /// (one per period where `pitch` has voice, on the waveform's local peak; every 5 ms elsewhere); `knotsIn` /
    /// `knotsOut` map output samples to input samples (both rising, the same count); `target` gives the pitch wanted
    /// (semitones) at an input sample, nil to keep the voice's own.
    static func psola(_ x: [Float], pitch: [Double?], firstFrameTime: Double, frameStep: Double, knotsIn: [Double],
                      knotsOut: [Double], sampleRate sr: Double, target: (Int) -> Double?) -> [Float] {
        let n = x.count
        func semitonesAt(_ sample: Int) -> Double? {
            let i = Int(((Double(sample) / sr - firstFrameTime) / frameStep).rounded())
            return pitch.indices.contains(i) ? pitch[i] : nil
        }
        // Analysis marks: one per period where there is voice (on the waveform's local peak), every 5 ms elsewhere.
        var marks: [(at: Int, period: Int, voiced: Bool)] = []
        var s = 0
        while s < n {
            guard let st = semitonesAt(s) else {
                marks.append((s, unvoicedStep, false))
                s += unvoicedStep
                continue
            }
            let period = max(20, Int(sr / ProsodyAnalyzer.hertz(st)))
            let lo = max(0, s - period / 3), hi = min(n, s + period / 3 + 1)
            if hi > lo {
                var best = lo
                var peak: Float = -1
                for k in lo..<hi where abs(x[k]) > peak {
                    peak = abs(x[k])
                    best = k
                }
                s = best
            }
            marks.append((s, period, true))
            s += period
        }
        guard !marks.isEmpty else { return x }

        let outLength = max(1, Int(knotsOut.last ?? 0))
        func inputTime(_ out: Double) -> Double {
            guard let j = knotsOut.lastIndex(where: { $0 <= out }), j + 1 < knotsOut.count else { return knotsIn.last ?? 0 }
            let span = knotsOut[j + 1] - knotsOut[j]
            let f = span > 0 ? (out - knotsOut[j]) / span : 0
            return knotsIn[j] + f * (knotsIn[j + 1] - knotsIn[j])
        }

        // Synthesis: a windowed two-period grain from the nearest analysis mark at every new period.
        var y = [Float](repeating: 0, count: outLength + 2_048)
        var w = [Float](repeating: 0, count: outLength + 2_048)
        var tOut = 0.0
        var nearest = 0
        while tOut < Double(outLength) {
            let tIn = inputTime(tOut)
            while nearest + 1 < marks.count, abs(Double(marks[nearest + 1].at) - tIn) <= abs(Double(marks[nearest].at) - tIn) {
                nearest += 1
            }
            let mark = marks[nearest]
            var newPeriod = Double(unvoicedStep)
            if mark.voiced {
                let original = sr / Double(mark.period)
                var hz = original
                if let wanted = target(Int(tIn)) { hz = ProsodyAnalyzer.hertz(wanted) }
                hz = min(max(hz, original / 2), original * 2)
                newPeriod = sr / hz
            }
            let half = mark.period
            let origin = Int(tOut.rounded()) - half
            for j in 0..<(2 * half) {
                let src = mark.at - half + j
                let dst = origin + j
                guard src >= 0, src < n, dst >= 0, dst < y.count else { continue }
                let win = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(j) / Double(2 * half)))
                y[dst] += x[src] * win
                w[dst] += win
            }
            tOut += max(newPeriod, 20)
        }
        var out = [Float](repeating: 0, count: outLength)
        for i in 0..<outLength { out[i] = y[i] / max(w[i], 0.3) }
        return out
    }

    static func interpolate(_ values: [Double], at p: Double) -> Double {
        guard values.count > 1 else { return values.first ?? 3 }
        let x = min(max(p, 0), 1) * Double(values.count - 1)
        let i = min(Int(x), values.count - 2)
        let f = x - Double(i)
        return values[i] * (1 - f) + values[i + 1] * f
    }
}
