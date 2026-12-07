import Accelerate
import CoreML
import Foundation

// 声の高さの測り方（2026-11-29、オーナーが「SwiftF0 を iPhone で動かす」を了承。数は tools/pronunciation-lab/README.md）:
// 合成の台湾華語の声で、正しい読みが範囲内になる率が YIN だけの 87.7 % から 97.5 % に上がった。YIN は 3 声の低い所の
// かすれ声（声の波が 2 回に 1 回強くなる）を 1 オクターブ低く測り、アプリのオクターブ直しでも戻らなかった。
// SwiftF0 は声のある所とおおよその高さを決め、YIN はその近くで細かい高さを出す（`PitchFusion`）。声は端末の外に出さない。

/// SwiftF0 (MIT, Lars Nieradzik, https://github.com/lars76/swift-f0; `SwiftF0License`) on the phone: a small network
/// that reads three spectrograms and gives a pitch and a voicing confidence every 16 ms.
///
/// The steps (each checked against the original model in `SwiftF0Tests`, with the numbers of
/// tools/pronunciation-lab/swiftf0_ref.py):
///  1. front end — frames every 256 samples, each centred on its frame (zeros outside the audio); for 1024-, 2048- and
///     512-point windows the magnitude spectrum through a 128-band filter bank, log → features [3, 128, frames];
///  2. network (Core ML, `SwiftF0Network`) → logits over 95 pitch bins and a voicing logit per frame;
///  3. decoding — the best bin within `fmin…fmax` and its two neighbours, softmax-weighted on log frequency → Hz; the
///     sigmoid of the voicing logit → confidence (0 when the best bin overall lies outside `fmin…fmax`).
nonisolated final class SwiftF0: @unchecked Sendable {
    /// nil when the model or its front end cannot be loaded (the app then measures with YIN alone).
    static let shared: SwiftF0? = SwiftF0(bundle: .main)

    static let hop = 256
    static let framePeriod = 0.016
    /// A frame's result depends on the audio this many frames to each side (the 2048-point window and the network's
    /// reach — 176 ms, rounded up). Audio cut into pieces keeps this much on each side of the frames it keeps.
    static let reach = 12
    /// The longest piece of audio given to the network at once, frames.
    static let piece = 2048

    nonisolated struct Frontend: Decodable, Sendable {
        nonisolated struct Bank: Decodable, Sendable {
            let bins: Int
            let rows: [Int]
            let cols: [Int]
            let values: [Float]
        }

        let hop: Int
        let ffts: [Int]
        let bands: Int
        let windows: [String: [Float]]
        let banks: [String: Bank]
        let binHz: [Double]
        let binLog: [Double]
    }

    /// SwiftF0's frames: frame k (absolute, from the start of the recording) is at `k × 0.016` s.
    nonisolated struct Track: Sendable, Equatable {
        var first: Int
        var hz: [Double]
        var confidence: [Double]

        var count: Int { hz.count }
        func time(_ k: Int) -> Double { Double(first + k) * SwiftF0.framePeriod }
    }

    let frontend: Frontend
    private let model: MLModel
    /// One network call at a time (the microphone's thread and an analysis can ask together).
    private let lock = NSLock()

    init?(bundle: Bundle) {
        guard let json = bundle.url(forResource: "SwiftF0Frontend", withExtension: "json"),
              let data = try? Data(contentsOf: json),
              let frontend = try? JSONDecoder().decode(Frontend.self, from: data),
              frontend.ffts.count == 3, frontend.binHz.count == frontend.binLog.count,
              let url = bundle.url(forResource: "SwiftF0Network", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        // The CPU in 32-bit floats: the same numbers as the original model (the network is small; the GPU and the
        // Neural Engine would round to 16 bits and add a start-up cost).
        config.computeUnits = .cpuOnly
        guard let model = try? MLModel(contentsOf: url, configuration: config) else { return nil }
        self.frontend = frontend
        self.model = model
    }

    // MARK: - The whole pipeline

    /// SwiftF0 over all of `samples` (16 kHz mono): frame k at sample 256k, `samples.count / 256` frames (at least 1).
    func track(_ samples: [Float], fmin: Double = PitchTracker.minF0, fmax: Double = PitchTracker.maxF0) -> Track? {
        samples.withUnsafeBufferPointer { track($0, first: 0, fmin: fmin, fmax: fmax) }
    }

    /// SwiftF0 over `audio`, whose first sample is sample `256 × first` of the recording. Long audio goes to the network
    /// in pieces of `piece` frames with `reach` frames of audio on each side, so every frame sees what it would see if
    /// the whole audio went at once.
    func track(_ audio: UnsafeBufferPointer<Float>, first: Int, fmin: Double, fmax: Double) -> Track? {
        let total = max(audio.count / Self.hop, 1)
        var hz: [Double] = []
        var confidence: [Double] = []
        hz.reserveCapacity(total)
        confidence.reserveCapacity(total)
        var start = 0
        while start < total {
            let end = min(total, start + Self.piece)
            let from = max(0, start - Self.reach)
            let to = end == total ? audio.count : min(audio.count, (end + Self.reach) * Self.hop)
            let slice = UnsafeBufferPointer(rebasing: audio[(from * Self.hop)..<to])
            guard let part = run(slice, fmin: fmin, fmax: fmax) else { return nil }
            let skip = start - from
            let keep = end - start
            guard part.hz.count >= skip + keep else { return nil }
            hz.append(contentsOf: part.hz[skip..<(skip + keep)])
            confidence.append(contentsOf: part.confidence[skip..<(skip + keep)])
            start = end
        }
        return Track(first: first, hz: hz, confidence: confidence)
    }

    /// One piece: front end, network, decoding.
    func run(_ audio: UnsafeBufferPointer<Float>, fmin: Double, fmax: Double) -> (hz: [Double], confidence: [Double])? {
        let input = features(audio)
        guard let output = network(input.values, frames: input.frames) else { return nil }
        return decode(pitch: output.pitch, voicing: output.voicing, frames: input.frames, fmin: fmin, fmax: fmax)
    }

    // MARK: - 1. Front end

    /// Features [3][bands][frames], flattened in that order (the network's input layout).
    func features(_ x: UnsafeBufferPointer<Float>) -> (frames: Int, values: [Float]) {
        let n = x.count
        let t = max(n / Self.hop, 1)
        let bands = frontend.bands
        var out = [Float](repeating: 0, count: 3 * bands * t)
        for (ch, nfft) in frontend.ffts.enumerated() {
            guard let window = frontend.windows[String(nfft)], window.count == nfft,
                  let bank = frontend.banks[String(nfft)],
                  let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(nfft), .FORWARD) else { continue }
            defer { vDSP_DFT_DestroySetup(setup) }
            var inReal = [Float](repeating: 0, count: nfft)
            let inImag = [Float](repeating: 0, count: nfft)
            var outReal = [Float](repeating: 0, count: nfft)
            var outImag = [Float](repeating: 0, count: nfft)
            var magnitude = [Float](repeating: 0, count: bank.bins)
            var band = [Float](repeating: 0, count: bands)
            let half = nfft / 2
            for k in 0..<t {
                let start = k * Self.hop - half
                for j in 0..<nfft {
                    let i = start + j
                    inReal[j] = (i >= 0 && i < n) ? x[i] * window[j] : 0
                }
                vDSP_DFT_Execute(setup, inReal, inImag, &outReal, &outImag)
                for b in 0..<bank.bins {
                    magnitude[b] = (outReal[b] * outReal[b] + outImag[b] * outImag[b]).squareRoot()
                }
                for c in 0..<bands { band[c] = 0 }
                for e in bank.rows.indices {
                    band[bank.cols[e]] += magnitude[bank.rows[e]] * bank.values[e]
                }
                for c in 0..<bands {
                    out[(ch * bands + c) * t + k] = log(band[c] + 1e-8)
                }
            }
        }
        return (t, out)
    }

    // MARK: - 2. Network

    /// Pitch logits [bins][frames] (flattened) and voicing logits [frames].
    func network(_ features: [Float], frames t: Int) -> (pitch: [Float], voicing: [Float])? {
        let bands = frontend.bands
        guard features.count == 3 * bands * t else { return nil }
        lock.lock()
        defer { lock.unlock() }
        do {
            let input = MLMultiArray(MLShapedArray<Float>(scalars: features, shape: [1, 3, bands, t]))
            let provider = try MLDictionaryFeatureProvider(dictionary: ["features": MLFeatureValue(multiArray: input)])
            let result = try model.prediction(from: provider)
            guard let pitch = result.featureValue(for: "pitch")?.multiArrayValue,
                  let voicing = result.featureValue(for: "voicing")?.multiArrayValue else { return nil }
            let p = MLShapedArray<Float>(converting: pitch).scalars
            let v = MLShapedArray<Float>(converting: voicing).scalars
            guard p.count == frontend.binHz.count * t, v.count == t else { return nil }
            return (p, v)
        } catch {
            return nil
        }
    }

    // MARK: - 3. Decoding

    func decode(pitch: [Float], voicing: [Float], frames t: Int, fmin: Double, fmax: Double)
        -> (hz: [Double], confidence: [Double]) {
        let bins = frontend.binHz.count
        let allowed = frontend.binHz.map { $0 >= fmin && $0 <= fmax }
        var hz = [Double](repeating: 0, count: t)
        var confidence = [Double](repeating: 0, count: t)
        for k in 0..<t {
            func logit(_ b: Int) -> Double { Double(pitch[b * t + k]) }
            var best = 0
            var bestValue = -Double.infinity
            var overall = 0
            var overallValue = -Double.infinity
            for b in 0..<bins {
                let v = logit(b)
                if v > overallValue { overallValue = v; overall = b }
                if allowed[b], v > bestValue { bestValue = v; best = b }
            }
            // The best bin and its neighbours, a neighbour outside the band (or the bins) counting as −∞.
            let around = [best - 1, best, best + 1]
            let values = around.map { b -> Double in (b >= 0 && b < bins && allowed[b]) ? logit(b) : -.infinity }
            let top = values.max() ?? 0
            let weights = values.map { $0 == -.infinity ? 0 : exp($0 - top) }
            let sum = weights.reduce(0, +)
            var logHz = 0.0
            for (w, b) in zip(weights, around) {
                logHz += (sum > 0 ? w / sum : 0) * frontend.binLog[min(max(b, 0), bins - 1)]
            }
            hz[k] = exp(logHz)
            confidence[k] = allowed[overall] ? 1 / (1 + exp(-Double(voicing[k]))) : 0
        }
        return (hz, confidence)
    }
}

/// The pitch the app measures with: SwiftF0 decides where there is voice and roughly how high, YIN gives the exact pitch
/// near it (tools/pronunciation-lab/fusion.py, the same rule). Every frame depends only on frames up to `edge` away, so
/// a recording measured while it comes in and measured whole give the same frames.
///
/// For each 10 ms frame (`PitchTracker`'s grid; its loudness is YIN's):
///  1. SwiftF0 hears voice (confidence ≥ 0.5): YIN's pitch when it is within `near` semitones of SwiftF0's, or an octave
///     off within `near` (folded back); else SwiftF0's. Aperiodicity = 0.6 × (1 − confidence), so the app's limit of 0.3
///     falls on SwiftF0's own line.
///  2. SwiftF0 hears no voice, but within `edge` frames of a frame of step 1 YIN finds a clear period on every frame on
///     the way (aperiodicity < 0.3) and the pitch moves smoothly (≤ `near` semitones a frame): YIN's pitch and
///     aperiodicity. SwiftF0 hears the softest first and last frames of a voice late; an octave slip never moves
///     smoothly, so creaky voice is not let back in.
///  3. Otherwise no voice.
nonisolated enum PitchFusion {
    static let near = 1.0
    static let edge = 3
    static let clear = 0.3

    /// The time of grid frame `i` (the middle of its 40 ms window).
    static func time(_ i: Int) -> Double {
        (Double(i * PitchTracker.hop) + Double(PitchTracker.window) / 2) / PitchTracker.sampleRate
    }

    /// SwiftF0 on the grid: the confidence linearly between its frames (held at the ends), the Hz of the nearest frame
    /// (the earlier on a tie).
    static func sample(_ track: SwiftF0.Track, at time: Double) -> (hz: Double?, confidence: Double) {
        let n = track.count
        guard n > 0 else { return (nil, 0) }
        let c: Double
        if time <= track.time(0) {
            c = track.confidence[0]
        } else if time >= track.time(n - 1) {
            c = track.confidence[n - 1]
        } else {
            var k = min(max(Int((time / SwiftF0.framePeriod).rounded(.down)) - track.first, 0), n - 2)
            while k + 1 < n - 1, track.time(k + 1) <= time { k += 1 }
            while k > 0, track.time(k) > time { k -= 1 }
            let t0 = track.time(k), t1 = track.time(k + 1)
            c = track.confidence[k] + (track.confidence[k + 1] - track.confidence[k]) * (time - t0) / (t1 - t0)
        }
        let k0 = min(max(Int((time / SwiftF0.framePeriod).rounded(.down)) - track.first, 0), n - 1)
        let k1 = min(k0 + 1, n - 1)
        let k = abs(track.time(k1) - time) < abs(track.time(k0) - time) ? k1 : k0
        let hz = track.hz[k]
        return ((c >= 0.5 && hz > 0) ? hz : nil, c)
    }

    private static func semitones(_ hz: Double) -> Double { 12 * log2(hz / 100) }

    /// The fused frames for grid frames `emit`. `yin` holds YIN's frames from grid frame `yinFirst` on, covering `emit`
    /// widened by `edge` on each side where the recording has them; `track` covers the same times.
    static func fuse(yin: [ProsodyFrame], yinFirst: Int, track: SwiftF0.Track, emit: Range<Int>) -> [ProsodyFrame] {
        let lo = max(yinFirst, emit.lowerBound - edge)
        let hi = min(yinFirst + yin.count, emit.upperBound + edge)
        guard lo < hi else { return [] }
        func y(_ i: Int) -> ProsodyFrame { yin[i - yinFirst] }
        var core: [Int: Double] = [:]
        var confidence: [Int: Double] = [:]
        for i in lo..<hi {
            let s = sample(track, at: time(i))
            confidence[i] = s.confidence
            guard let swift = s.hz else { continue }
            var f0 = swift
            if let mine = y(i).f0 {
                let d = semitones(mine) - semitones(swift)
                for octave in [0.0, 12.0, -12.0] where abs(d - octave) <= near {
                    f0 = mine * pow(2, -octave / 12)
                    break
                }
            }
            core[i] = f0
        }
        func clearPitch(_ i: Int) -> Double? {
            guard let f = y(i).f0, y(i).aperiodicity < clear else { return nil }
            return f
        }
        func reachesVoice(_ i: Int) -> Bool {
            guard let own = clearPitch(i) else { return false }
            for step in [-1, 1] {
                var previous = own
                for d in 1...edge {
                    let j = i + step * d
                    guard j >= lo, j < hi else { break }
                    if let c = core[j] {
                        if abs(semitones(previous) - semitones(c)) <= near { return true }
                        break
                    }
                    guard let next = clearPitch(j), abs(semitones(previous) - semitones(next)) <= near else { break }
                    previous = next
                }
            }
            return false
        }
        return emit.compactMap { i -> ProsodyFrame? in
            guard i >= lo, i < hi else { return nil }
            let frame = y(i)
            let c = confidence[i] ?? 0
            if let f0 = core[i] {
                return ProsodyFrame(time: frame.time, f0: f0, aperiodicity: 0.6 * (1 - c), db: frame.db)
            }
            if reachesVoice(i) {
                return ProsodyFrame(time: frame.time, f0: frame.f0, aperiodicity: frame.aperiodicity, db: frame.db)
            }
            return ProsodyFrame(time: frame.time, f0: nil, aperiodicity: 0.6 * (1 - c), db: frame.db)
        }
    }
}
