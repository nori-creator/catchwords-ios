import Foundation

// 声調の判定（2026-12-06、オーナー「予習や復習問題の発音機能の精度を極限まで高めることだけに集中して」）。
// 帯の点（ProsodyScore）は「ネイティブの線にどれだけ近いか」で、1語だけをはっきり言った声は文の中の声から遠く、別の声調を
// 言った声が広い帯に入ることもある。こちらは聞き手の問い — 「この高さは、ここでは何声に聞こえるか」 — に答える。
// 学びの元は Common Voice 台灣華語の、台湾生まれの話者の本物の声（CC0。録音はラボの外に出さず、重みだけ）。
// 作り方と数は tools/pronunciation-lab/cv_tone_judge.py。

/// The chance of each tone for one syllable of a word, from the app's own measures of it and its neighbours (pitch on the
/// speaker's 1–5 scale, its share of the word, loudness) and the neighbours' tones as the word has them. The syllable's own
/// tone is never an input: the review knows which tone it wants and asks how likely the voice is to be heard as it.
/// Five small 1-hidden-layer networks, their chances averaged (`ToneJudge.json`, written by
/// `cv_tone_judge.py --export`; `ToneJudgeTests` checks the same inputs give the same chances as the script). Five
/// passed more right readings and near misses than one at the same stop rate for a tone said as another.
nonisolated final class ToneJudge: @unchecked Sendable {
    static let shared = ToneJudge(bundle: .main)

    nonisolated struct Weights: Decodable, Sendable {
        nonisolated struct Layer: Decodable, Sendable {
            /// Rows = outputs, columns = inputs.
            var weights: [[Double]]
            var bias: [Double]
        }

        /// The tones of the output, in order (1…5, 5 = neutral).
        nonisolated struct Network: Decodable, Sendable {
            var hidden: Layer
            var output: Layer
        }

        var tones: [Int]
        /// The inputs' standardization, shared by every network.
        var mean: [Double]
        var scale: [Double]
        var members: [Network]
        /// The wanted tone's chance under which a syllable is said as another tone (the review asks again): set where a
        /// small share of Taiwanese natives' own syllables fall, speakers held out (`cv_tone_judge.py`).
        var line: Double
        /// When the phone's recognition heard another tone, the wanted tone's chance at or above which the voice is
        /// taken as right anyway (the recognition hears a word said alone less surely than its sounds).
        var sure: Double

        private enum CodingKeys: String, CodingKey { case tones, mean, scale, members, hidden, output, line, sure }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tones = try c.decode([Int].self, forKey: .tones)
            mean = try c.decode([Double].self, forKey: .mean)
            scale = try c.decode([Double].self, forKey: .scale)
            // The first weights were one network at the top level.
            members = try c.decodeIfPresent([Network].self, forKey: .members)
                ?? [Network(hidden: c.decode(Layer.self, forKey: .hidden), output: c.decode(Layer.self, forKey: .output))]
            line = try c.decode(Double.self, forKey: .line)
            sure = try c.decode(Double.self, forKey: .sure)
        }
    }

    let weights: Weights

    init(weights: Weights) { self.weights = weights }

    convenience init?(bundle: Bundle) {
        guard let url = bundle.url(forResource: "ToneJudge", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let w = try? JSONDecoder().decode(Weights.self, from: data) else { return nil }
        self.init(weights: w)
    }

    static let featureCount = 45

    /// Syllable `k`'s inputs, in `cv_tone_judge.features` order. `said` = each syllable's tone as natives say it
    /// (`ToneSandhi.surface`).
    static func features(_ take: [NormalizedSyllable], said: [Int], at k: Int) -> [Double] {
        let s = take[k]
        let means = take.map { $0.levels.reduce(0, +) / Double(max($0.levels.count, 1)) }
        let wordMean = means.reduce(0, +) / Double(max(means.count, 1))
        var out = s.levels
        out += s.levels.map { $0 - wordMean }
        out += [s.slope, take.count > 1 ? s.share : 0.5, s.meanLoudness / 10, wordMean]
        for j in [k - 1, k + 1] {
            if take.indices.contains(j) {
                let t = take[j]
                let edge = j < k ? (t.levels.last ?? 0) : (t.levels.first ?? 0)
                let own = j < k ? (s.levels.first ?? 0) : (s.levels.last ?? 0)
                out += [1, means[j] - wordMean, edge - own, t.slope]
                let tone = said.indices.contains(j) ? said[j] : 0
                out += (1...5).map { $0 == tone ? 1 : 0 }
            } else {
                out += [Double](repeating: 0, count: 9)
            }
        }
        out += [take.count == 1 ? 1 : 0, k == 0 ? 1 : 0, k == take.count - 1 ? 1 : 0]
        return out
    }

    /// Each tone's chance for the inputs, in `weights.tones` order: the networks' chances averaged.
    func chances(_ input: [Double]) -> [Double] {
        let w = weights
        let x = zip(zip(input, w.mean), w.scale).map { ($0.0 - $0.1) / ($1 == 0 ? 1 : $1) }
        var total = [Double](repeating: 0, count: w.tones.count)
        for net in w.members {
            for (i, p) in Self.softmax(net, x).enumerated() where i < total.count { total[i] += p }
        }
        let n = Double(max(w.members.count, 1))
        return total.map { $0 / n }
    }

    private static func softmax(_ net: Weights.Network, _ x: [Double]) -> [Double] {
        let h = zip(net.hidden.weights, net.hidden.bias).map { row, b in
            max(0, zip(row, x).reduce(b) { $0 + $1.0 * $1.1 })
        }
        let z = zip(net.output.weights, net.output.bias).map { row, b in zip(row, h).reduce(b) { $0 + $1.0 * $1.1 } }
        let top = z.max() ?? 0
        let e = z.map { exp($0 - top) }
        let sum = e.reduce(0, +)
        return e.map { $0 / sum }
    }

    nonisolated struct Syllable: Sendable, Equatable {
        /// The chance of the tone natives say here.
        var wanted: Double
        /// The tone it sounds most like, and its chance.
        var heard: Int
        var heardChance: Double
    }

    /// Every syllable of a try, against the tones natives say in the word.
    func judge(_ take: [NormalizedSyllable], word: WordTones) -> [Syllable] {
        guard take.count == word.syllables.count, !take.isEmpty else { return [] }
        let said = ToneSandhi.surface(word).map(\.said)
        return take.indices.map { k in
            let p = chances(Self.features(take, said: said, at: k))
            let index = p.indices.max { p[$0] < p[$1] } ?? 0
            let wanted = weights.tones.firstIndex(of: said[k]).map { p[$0] } ?? 0
            return Syllable(wanted: wanted, heard: weights.tones[index], heardChance: p[index])
        }
    }
}
