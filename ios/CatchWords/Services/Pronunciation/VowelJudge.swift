import Accelerate
import Foundation

// 母音の AI の判定（2026-11-29、オーナー「VowelJudge の PR を出して OK」）。フォルマント（声の響き）を1つずつ拾う舌の推定は、
// 本物のネイティブの声（AISHELL-3、111 人）でネイティブの 68% に「舌を動かして」を出し、間違った母音を 17% しか見抜けなかった
// （tools/pronunciation-lab/vowel_real.py・vowel_ai.py）。音の形（log-mel）から母音を直接見分ける小さな学習モデルに替えると、
// 聞いたことのない話者で母音を 86% 当て、ネイティブを 5% しか間違いと言わない線で間違った母音を 63% 見抜く。端末の中だけで
// 動き（掛け算だけ）、声は外に出さない。学習のデータは AISHELL-3（Apache 2.0、`ThirdParty/AISHELL3`）。
// 台湾の声での数は発音ラボの録音で決める（それまで画面では母音は「準備中」— オーナー 11-29）。

/// Which plain vowel (a o e i u ü) a syllable sounds like, and how sure: a 64-unit network on the vowel's log-mel
/// spectrum (mean and spread over its middle), its pitch, and its spectrum against the whole recording's (which takes
/// the speaker's voice and the room out). The weights and the front end's numbers are `VowelJudge.json`, written by
/// `tools/pronunciation-lab/vowel_ai.py --export`; `VowelJudgeTests` checks this file against that script.
nonisolated final class VowelJudge: @unchecked Sendable {
    static let shared = VowelJudge(bundle: .main)

    nonisolated struct Weights: Decodable, Sendable {
        nonisolated struct Layer: Decodable, Sendable {
            var weights: [[Double]]
            var bias: [Double]
        }

        var vowels: [String]
        var melBands: Int
        var fft: Int
        var window: Int
        var hop: Int
        var filterbank: [[Double]]
        var mean: [Double]
        var scale: [Double]
        var hidden: Layer
        var output: Layer
        /// The probability of the vowel the word wants under which a syllable is called wrong: 5 % of natives' right
        /// vowels fall under it (speakers held out).
        var line: Double
    }

    nonisolated struct Verdict: Sendable, Equatable {
        /// Each vowel's probability, in `vowels` order.
        var probabilities: [Double]
        var vowels: [String]
        /// The probability of the vowel the word wants.
        var target: Double
        /// The vowel it sounds most like.
        var heard: String
        /// Under the natives' 5 % line: call it the wrong vowel.
        var wrong: Bool
    }

    let weights: Weights
    private let hamming: [Double]

    init(weights: Weights) {
        self.weights = weights
        let n = weights.window
        hamming = (0..<n).map { 0.54 - 0.46 * cos(2 * Double.pi * Double($0) / Double(n - 1)) }
    }

    convenience init?(bundle: Bundle) {
        guard let url = bundle.url(forResource: "VowelJudge", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let w = try? JSONDecoder().decode(Weights.self, from: data) else { return nil }
        self.init(weights: w)
    }

    // MARK: - The front end

    /// The log-mel spectrum of `from…to` seconds (16 kHz): per band its mean and its spread over the frames (25 ms
    /// Hamming windows every 10 ms, a 512-point spectrum), after taking out the stretch's overall level. nil when the
    /// stretch is shorter than one window.
    func logMel(_ x: [Float], from: Double, to: Double, sampleRate: Double = PitchTracker.sampleRate) -> [Double]? {
        let w = weights
        let a = max(0, Int(from * sampleRate)), b = min(x.count, Int(to * sampleRate))
        guard b - a >= w.window, let setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(w.fft), .FORWARD) else {
            return nil
        }
        defer { vDSP_DFT_DestroySetupD(setup) }
        var frames: [[Double]] = []
        var re = [Double](repeating: 0, count: w.fft), im = [Double](repeating: 0, count: w.fft)
        var outRe = [Double](repeating: 0, count: w.fft), outIm = [Double](repeating: 0, count: w.fft)
        var s = a
        while s + w.window <= b {
            for j in 0..<w.fft { re[j] = j < w.window ? Double(x[s + j]) * hamming[j] : 0 }
            vDSP_DFT_ExecuteD(setup, re, im, &outRe, &outIm)
            let bins = w.fft / 2 + 1
            var power = [Double](repeating: 0, count: bins)
            for k in 0..<bins { power[k] = outRe[k] * outRe[k] + outIm[k] * outIm[k] }
            frames.append(w.filterbank.map { row in
                var sum = 0.0
                for k in 0..<min(row.count, bins) { sum += row[k] * power[k] }
                return log(sum + 1e-10)
            })
            s += w.hop
        }
        guard !frames.isEmpty else { return nil }
        let level = frames.joined().reduce(0, +) / Double(frames.count * w.melBands)
        var mean = [Double](repeating: 0, count: w.melBands), spread = mean
        for m in 0..<w.melBands {
            let v = frames.map { $0[m] - level }
            let mu = v.reduce(0, +) / Double(v.count)
            mean[m] = mu
            spread[m] = (v.map { ($0 - mu) * ($0 - mu) }.reduce(0, +) / Double(v.count)).squareRoot()
        }
        return mean + spread
    }

    /// The network's input for one vowel: its log-mel (80), its pitch in semitones over 100 Hz ÷ 12, and its log-mel
    /// mean minus the whole recording's (40).
    func input(_ x: [Float], from: Double, to: Double, pitchSemitones: Double) -> [Double]? {
        guard let vowel = logMel(x, from: from, to: to),
              let whole = logMel(x, from: 0, to: Double(x.count) / PitchTracker.sampleRate) else { return nil }
        let n = weights.melBands
        return vowel + [pitchSemitones / 12] + (0..<n).map { vowel[$0] - whole[$0] }
    }

    // MARK: - The network

    func probabilities(_ input: [Double]) -> [Double] {
        let w = weights
        let z = input.indices.map { (input[$0] - w.mean[$0]) / (w.scale[$0] == 0 ? 1 : w.scale[$0]) }
        let hidden = zip(w.hidden.weights, w.hidden.bias).map { row, b in
            max(0, zip(row, z).reduce(b) { $0 + $1.0 * $1.1 })
        }
        let logits = zip(w.output.weights, w.output.bias).map { row, b in zip(row, hidden).reduce(b) { $0 + $1.0 * $1.1 } }
        let top = logits.max() ?? 0
        let e = logits.map { exp($0 - top) }
        let sum = e.reduce(0, +)
        return e.map { $0 / sum }
    }

    /// The vowel in `from…to` against the one the word wants (`target`: "a" "o" "e" "i" "u" "ü"). nil when the stretch
    /// is too short or the target is not one of the six.
    func judge(_ x: [Float], from: Double, to: Double, pitchSemitones: Double, target: String) -> Verdict? {
        guard let k = weights.vowels.firstIndex(of: target),
              let input = input(x, from: from, to: to, pitchSemitones: pitchSemitones) else { return nil }
        let p = probabilities(input)
        let best = p.indices.max { p[$0] < p[$1] } ?? k
        return Verdict(probabilities: p, vowels: weights.vowels, target: p[k], heard: weights.vowels[best],
                       wrong: p[k] < weights.line)
    }
}
