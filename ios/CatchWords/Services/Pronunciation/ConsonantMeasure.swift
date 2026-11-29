import Accelerate
import Foundation

// 段6「子音・母音」の測る仕組み（2026-11-29、オーナー「待ち時間があったら設計図を進めて」。設計書のエンジン①・制作の順番の段6）。
// 端末の中だけで測る。合成の声での確かめと数は tools/pronunciation-lab/consonants.py・stage6_eval.py（同じ手順の Python）。
// 線は研究の値からの仮の物 — 台湾人の協力者の録音（正しく・わざと子音を変えて）で、声調と同じように数で決め直す。

/// What the consonant before each syllable does: how long the breath runs from the burst to the voice (有気・無気), and
/// how high the hiss of a fricative is (舌の位置). Measured on the recording the app already has and its syllable cut.
///
/// - Aspiration: Mandarin unaspirated stops are short-lag (≈ 0–30 ms), aspirated long-lag (> 40 ms; Taiwan Mandarin's
///   ≈ 50–90 ms — Lee 2015, NCCU). A Japanese speaker aspirates a word-initial voiceless stop but hardly a medial one
///   (藤本 2023): 地圖 dì-tú's t, 珍珠奶茶's last ch. On synthetic speech (24 voices) the line at 47–49 ms tells them
///   apart 100 % / 99.8 % of the time and catches the medial mistake 97.9 % of 48 tries (stage6_eval.py); the breath
///   is measured within ±7.5 ms for 9 stops in 10 (vot_accuracy in the lab README).
/// - Place of a fricative: the centre of gravity of its hiss — a retroflex (zh ch sh) lower than j q x, lower than a
///   dental (z c s). Taiwan speakers range from a clear contrast to a merger (Lee-Kim & Chou 2022), so this is measured,
///   not yet judged. The app keeps 16 kHz audio (nothing above 8 kHz); an /s/ hisses around 6–8 kHz and above, so a
///   judgement of place wants the microphone's own rate.
nonisolated enum ConsonantMeasure {
    nonisolated enum Kind: String, Sendable, Equatable {
        case aspirated, unaspirated, fricative, sonorant, noInitial
    }

    nonisolated struct Onset: Sendable, Equatable {
        /// Where the consonant's noise begins, seconds (nil: no noise — a sonorant, a glide, a vowel).
        var burst: Double?
        /// Where the syllable's voice begins, refined to 2 ms.
        var voicing: Double
        /// Burst → voicing, seconds.
        var vot: Double?
        /// Centre of gravity of the noise above 1 kHz, Hz.
        var centroid: Double?
    }

    nonisolated enum Aspiration: Sendable, Equatable {
        case right, close, tooShort, tooLong
    }

    static let sampleRate = PitchTracker.sampleRate
    /// The provisional line between unaspirated and aspirated, and the band around it that is 「あと少し」.
    static let aspirationLine = 0.045
    static let aspirationMargin = 0.010

    // MARK: - The consonant a syllable should start with

    private static let initials: [Character: (String, Kind)] = [
        "ㄅ": ("b", .unaspirated), "ㄆ": ("p", .aspirated), "ㄉ": ("d", .unaspirated), "ㄊ": ("t", .aspirated),
        "ㄍ": ("g", .unaspirated), "ㄎ": ("k", .aspirated), "ㄐ": ("j", .unaspirated), "ㄑ": ("q", .aspirated),
        "ㄓ": ("zh", .unaspirated), "ㄔ": ("ch", .aspirated), "ㄗ": ("z", .unaspirated), "ㄘ": ("c", .aspirated),
        "ㄈ": ("f", .fricative), "ㄙ": ("s", .fricative), "ㄕ": ("sh", .fricative), "ㄒ": ("x", .fricative),
        "ㄏ": ("h", .fricative), "ㄇ": ("m", .sonorant), "ㄋ": ("n", .sonorant), "ㄌ": ("l", .sonorant),
        "ㄖ": ("r", .sonorant),
    ]

    /// The initial of one zhuyin syllable (「ㄊㄨˊ」→ t, aspirated); a syllable without one (「ㄧㄣ」) is `.noInitial`.
    static func initial(ofZhuyin syllable: String) -> (initial: String, kind: Kind) {
        for c in syllable where c != "˙" {
            if let hit = initials[c] { return (hit.0, hit.1) }
            return ("", .noInitial)
        }
        return ("", .noInitial)
    }

    // MARK: - Measuring

    /// One onset per syllable of `take`: the window runs from the previous syllable's voice (or 0.35 s before the first).
    static func onsets(_ samples: [Float], take: ProsodyTake) -> [Onset] {
        take.syllables.indices.map { k in
            let s = take.syllables[k]
            let window = k > 0 ? take.syllables[k - 1].end : max(0, s.start - 0.35)
            return onset(samples, windowStart: window, voiceStart: s.start)
        }
    }

    static func onset(_ x: [Float], windowStart: Double, voiceStart coarse: Double) -> Onset {
        let voice = refineVoicing(x, near: coarse, notBefore: windowStart)
        let a = Int(max(0, windowStart) * sampleRate), b = min(x.count, Int(voice * sampleRate))
        guard b - a >= Int(0.008 * sampleRate) else { return Onset(burst: nil, voicing: voice, vot: nil, centroid: nil) }
        let segment = Array(x[a..<b]) + [Float](repeating: 0, count: envelopeWindow)
        let high = bandEnergy(segment, band: 1500...7900)
        guard !high.isEmpty else { return Onset(burst: nil, voicing: voice, vot: nil, centroid: nil) }
        let sorted = high.sorted()
        let floor = ProsodyAnalyzer.percentile(sorted, 0.1)
        let peak = sorted.last ?? floor
        guard peak - floor >= 10 else { return Onset(burst: nil, voicing: voice, vot: nil, centroid: nil) }
        guard let first = high.firstIndex(where: { $0 > floor + 0.5 * (peak - floor) }) else {
            return Onset(burst: nil, voicing: voice, vot: nil, centroid: nil)
        }
        let burst = Double(a + first * envelopeHop) / sampleRate
        let noiseFrom = Int(burst * sampleRate)
        let c = noiseFrom < b ? centroid(x[noiseFrom..<b]) : nil
        return Onset(burst: burst, voicing: voice, vot: voice - burst, centroid: c)
    }

    /// Where periodic voice really starts near the app's 10 ms cut: the first 2 ms step from `near − 30 ms` on (never
    /// before `notBefore`, where the previous syllable's voice ended) where the band under 500 Hz is within 15 dB of
    /// the syllable's and the signal repeats itself (normalised autocorrelation ≥ 0.5 at a pitch lag of 65–400 Hz).
    /// Without the bound a medial syllable's search could start in the previous vowel's last periods and take them for
    /// this syllable's voice (地圖 with an unaspirated t then measured no breath at all).
    static func refineVoicing(_ x: [Float], near coarse: Double, notBefore: Double = 0, search: Double = 0.03) -> Double {
        let step = Double(envelopeHop) / sampleRate
        let frames = x.count >= envelopeWindow ? (x.count - envelopeWindow) / envelopeHop + 1 : 0
        let start = max(0, Int((coarse - search) / step), Int((notBefore / step - 1e-9).rounded(.up)))
        let end = min(frames, Int((coarse + search) / step))
        guard end > start else { return coarse }
        // Only the frames looked at (frame i of the whole recording = frame i − start of this slice).
        let last = min(frames, end + 25)
        let from = start * envelopeHop
        let low = bandEnergy(Array(x[from..<min(x.count, (last - 1) * envelopeHop + envelopeWindow)]), band: 60...500)
        let target = low.max() ?? 0
        let n = 400
        for i in start..<end where low[i - start] >= target - 15 {
            let s = i * envelopeHop
            guard s + n <= x.count else { break }
            var w = Array(x[s..<(s + n)])
            let mean = w.reduce(0, +) / Float(n)
            for j in 0..<n { w[j] -= mean }
            var zero: Float = 0
            vDSP_dotpr(w, 1, w, 1, &zero, vDSP_Length(n))
            guard zero > 0 else { continue }
            var best: Float = -1
            w.withUnsafeBufferPointer { p in
                guard let base = p.baseAddress else { return }
                for lag in Int(sampleRate / 400)..<Int(sampleRate / 65) {
                    var v: Float = 0
                    vDSP_dotpr(base, 1, base + lag, 1, &v, vDSP_Length(n - lag))
                    best = max(best, v / zero)
                }
            }
            if best >= 0.5 { return Double(i) * step }
        }
        return coarse
    }

    /// Centre of gravity, above `from` Hz, of the middle 60 % of a noise (Hann window, a 1024-point spectrum).
    static func centroid(_ noise: ArraySlice<Float>, from: Double = 1000) -> Double? {
        let n = noise.count
        guard n >= 160 else { return nil }
        let lo = noise.startIndex + Int(0.2 * Double(n)), hi = noise.startIndex + Int(0.8 * Double(n))
        let m = hi - lo
        guard m > 1 else { return nil }
        let size = 1024
        var real = [Float](repeating: 0, count: size)
        for j in 0..<min(m, size) {
            let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(j) / Double(m - 1))
            real[j] = noise[lo + j] * Float(w)
        }
        let power = spectrum(real)
        var sum = 0.0, weighted = 0.0
        for k in power.indices {
            let f = Double(k) * sampleRate / Double(size)
            guard f >= from else { continue }
            sum += Double(power[k])
            weighted += f * Double(power[k])
        }
        return sum > 0 ? weighted / sum : nil
    }

    // MARK: - Judging (provisional)

    /// nil when the syllable does not start with a stop or an affricate. No noise heard before the voice (`vot` nil) is
    /// no breath at all: wrong for an aspirated stop (the Japanese speaker's medial mistake often leaves no audible
    /// release), right for an unaspirated one. On synthetic speech no right aspirated stop went unheard (0 of 84).
    static func judge(_ kind: Kind, vot: Double?) -> Aspiration? {
        switch kind {
        case .aspirated:
            guard let vot else { return .tooShort }
            if vot >= aspirationLine { return .right }
            return vot >= aspirationLine - aspirationMargin ? .close : .tooShort
        case .unaspirated:
            guard let vot else { return .right }
            if vot < aspirationLine - aspirationMargin { return .right }
            return vot < aspirationLine ? .close : .tooLong
        default:
            return nil
        }
    }

    // MARK: - Band energy every 2 ms

    static let envelopeHop = 32
    static let envelopeWindow = 80
    private static let envelopeSize = 128

    /// Energy in `band` (Hz), dB, every 2 ms over 5 ms: a Hann window, a 128-point spectrum, the bins inside summed.
    static func bandEnergy(_ x: [Float], band: ClosedRange<Double>) -> [Double] {
        let count = x.count >= envelopeWindow ? (x.count - envelopeWindow) / envelopeHop + 1 : 0
        guard count > 0, let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(envelopeSize), .FORWARD) else { return [] }
        defer { vDSP_DFT_DestroySetup(setup) }
        let window = (0..<envelopeWindow).map { i in
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i + 1) / Double(envelopeWindow + 1)))
        }
        let bins = (0...(envelopeSize / 2)).filter { band.contains(Double($0) * sampleRate / Double(envelopeSize)) }
        var out = [Double](repeating: 0, count: count)
        var frame = [Float](repeating: 0, count: envelopeSize)
        for i in 0..<count {
            let s = i * envelopeHop
            for j in 0..<envelopeWindow { frame[j] = x[s + j] * window[j] }
            let power = spectrum(frame, setup: setup)
            var sum = 0.0
            for k in bins { sum += Double(power[k]) }
            out[i] = 10 * log10(sum / Double(envelopeSize) + 1e-12)
        }
        return out
    }

    /// |X[k]|² for k = 0…n/2 of a real frame (n a power of two).
    private static func spectrum(_ real: [Float]) -> [Float] {
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(real.count), .FORWARD) else { return [] }
        defer { vDSP_DFT_DestroySetup(setup) }
        return spectrum(real, setup: setup)
    }

    private static func spectrum(_ real: [Float], setup: vDSP_DFT_Setup) -> [Float] {
        let n = real.count
        let imag = [Float](repeating: 0, count: n)
        var outReal = [Float](repeating: 0, count: n)
        var outImag = [Float](repeating: 0, count: n)
        vDSP_DFT_Execute(setup, real, imag, &outReal, &outImag)
        return (0...(n / 2)).map { outReal[$0] * outReal[$0] + outImag[$0] * outImag[$0] }
    }
}
