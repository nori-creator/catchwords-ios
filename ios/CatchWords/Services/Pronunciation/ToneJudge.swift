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

    /// Every syllable of a try, against the tones natives say in the word. `ear`: the AI ear's chance of each tone per
    /// syllable (`PhoneEar.tones`, test builds only), taken in by `withEar`.
    func judge(_ take: [NormalizedSyllable], word: WordTones, ear: [[Int: Double]?]? = nil) -> [Syllable] {
        guard take.count == word.syllables.count, !take.isEmpty else { return [] }
        let said = ToneSandhi.surface(word).map(\.said)
        return take.indices.map { k in
            let p = chances(Self.features(take, said: said, at: k))
            let index = p.indices.max { p[$0] < p[$1] } ?? 0
            let wanted = weights.tones.firstIndex(of: said[k]).map { p[$0] } ?? 0
            let plain = Syllable(wanted: wanted, heard: weights.tones[index], heardChance: p[index])
            let third = weights.tones.firstIndex(of: 3).map { p[$0] } ?? 0
            let dip = ToneDip(take[k].levels)
            var s = Self.withDip(plain, said: said[k], dip: dip, third: third)
            // A character natives say two ways (下載 zǎi, 直播 bō, 突然 tū): either tone is the word.
            let written = word.syllables[k]
            if said[k] == written.tone, let other = TaiwanReading.otherTone(written.char, tone: written.tone),
               let i = weights.tones.firstIndex(of: other) {
                let alt = Self.withDip(Syllable(wanted: p[i], heard: plain.heard, heardChance: plain.heardChance),
                                       said: other, dip: dip, third: third)
                s.wanted = max(s.wanted, alt.wanted)
            }
            if let ear, ear.count == take.count, let chances = ear[k] {
                let other = said[k] == written.tone ? TaiwanReading.otherTone(written.char, tone: written.tone) : nil
                s = Self.withEar(s, said: said[k], other: other, ear: chances, line: weights.line)
            }
            return s
        }
    }

    /// Syllable `k`'s chance of being heard as `said[k]`, with the dip rule — `judge`'s `wanted` without the two-reading
    /// and AI-ear steps. For a recording the app made itself, whose tones are known (聞き分け 2.0's widened model,
    /// `ToneFading.keeps`): `said` is taken as it is, not passed through the tone changes again.
    func wanted(at k: Int, in take: [NormalizedSyllable], said: [Int]) -> Double {
        guard take.indices.contains(k), take.count == said.count else { return 0 }
        let p = chances(Self.features(take, said: said, at: k))
        let index = p.indices.max { p[$0] < p[$1] } ?? 0
        let wanted = weights.tones.firstIndex(of: said[k]).map { p[$0] } ?? 0
        let third = weights.tones.firstIndex(of: 3).map { p[$0] } ?? 0
        return Self.withDip(Syllable(wanted: wanted, heard: weights.tones[index], heardChance: p[index]),
                            said: said[k], dip: ToneDip(take[k].levels), third: third).wanted
    }

    /// The AI ear (Chinese HuBERT's layer 10 and a tone head learned on Taiwanese natives' words heard alone,
    /// `PhoneEar.tones`) next to the pitch judge, at the review's pass line. The ear hears the voice's quality, creak
    /// and timing as well as its height, so it catches tones the pitch judge lets through and knows right tones the
    /// pitch judge doubts; it cannot hear a tone whose height alone is wrong, so the pitch judge still decides those.
    /// - Stop: the ear gives the wanted tone under `earStop` (0.0005) — whatever the pitch judge says.
    /// - Let through: the pitch judge is under its line but not sure of another tone (more than `earRescueFloor`, 0.01 —
    ///   a deep dip where a 2nd is wanted, which `withDip` sets to 0.01, stays stopped) and the ear gives the wanted tone
    ///   `earRescue` (0.5) or more.
    ///
    /// OMPAL (46 learners, three teachers' marks per syllable, each word cut out and heard alone as the app cuts it —
    /// span C) and 全字庫 (a woman's and a man's 1,411 syllables said alone; wrong ones: the height alone moved to
    /// another tone), the pitch judge alone → with the ear (2026-12-08): teacher-right syllables stopped 9.9 → 10.0 %,
    /// teacher-wrong 52.0 → 59.8 %, natives 6.8 → 5.1 %; 全字庫 right readings stopped 0.9 → 0.7 % (0.0005 lowered from
    /// 0.001: 10.7 / 61.6 / 5.6 / 0.9 % — fewer right readings stopped for 1.8 points of wrong ones), height-only swaps
    /// 94.0 → 92.2 % (`tools/pronunciation-lab/tone_ear_words.py rules`, `cns_tone_ear.py`).
    static func withEar(_ s: Syllable, said: Int, other: Int?, ear: [Int: Double], line: Double) -> Syllable {
        guard let right = ear[said] else { return s }
        let e = max(right, other.flatMap { ear[$0] } ?? 0)
        var s = s
        if e < earStop {
            s.wanted = min(s.wanted, e)
            if s.heard == said || s.heard == other, let top = ear.max(by: { $0.value < $1.value }) {
                s.heard = top.key
                s.heardChance = top.value
            }
        } else if e >= earRescue, s.wanted > earRescueFloor, s.wanted < line {
            s.wanted = line
        }
        return s
    }

    static let earStop = 0.0005
    static let earRescue = 0.5
    static let earRescueFloor = 0.01

    /// The textbook 3rd tone (下がって上がる, 214), read from the syllable's own shape. The networks learned the low
    /// falling 3rd of Taiwanese speech and hear a careful dip as a 2nd: on the two 全字庫 voices (real, careful
    /// syllables) only 24 % of 3rds got a chance of 0.5, and a 3rd said where a 2nd was wanted passed the review's line
    /// 92 % of the time (Japanese learners' most common slip). A larger fall before the turn is what makes listeners
    /// hear a 3rd rather than a 2nd (Shen & Lin 1991; Moore & Jongman 1997). `tools/pronunciation-lab/careful_third.py`.
    /// - A clear dip where a 3rd is wanted counts as a 3rd (全字庫 3rds at 0.5 or more: 24 → 84 %; a careful 2nd said
    ///   for a 3rd credited 1.4 → 3.2 %; ordinary 1st, 2nd, 4th and near misses: unchanged).
    /// - A deep dip where a 2nd is wanted is heard as a 3rd (全字庫 3rds said for a 2nd stopped 8 → 59 %; natives'
    ///   2nds stopped: careful 0.2 → 0.9 %, a short utterance said whole 4.8 → 5.2 %). Both lines were set on those
    ///   two voices; the lab's recordings of a Taiwanese helper decide them again (発音ラボ → 精度).
    static func withDip(_ s: Syllable, said: Int, dip: ToneDip?, third: Double) -> Syllable {
        guard let dip else { return s }
        var s = s
        if said == 3, dip.creditsThird {
            s.wanted = max(s.wanted, dipChance)
            s.heard = 3
            s.heardChance = s.wanted
        } else if said == 2, dip.stopsSecond {
            s.wanted = min(s.wanted, 0.01)
            s.heard = 3
            s.heardChance = max(third, dipChance)
        }
        return s
    }

    /// What a clear dip is worth: the review's sure line (`SpeakGate.sureLine`) — full credit in the health check,
    /// 「はっきり」 in the practice.
    static let dipChance = 0.5
}

/// One syllable's dip on the speaker's 1…5 scale: where it starts, its lowest point and how far in, where it ends.
nonisolated struct ToneDip: Sendable, Equatable {
    var start: Double
    var low: Double
    var end: Double
    /// The lowest point's place, 0 (the start) … 1 (the end).
    var at: Double

    init?(_ levels: [Double]) {
        guard levels.count >= 6 else { return nil }
        let inner = levels.indices.dropFirst().dropLast()
        guard let i = inner.min(by: { levels[$0] < levels[$1] }) else { return nil }
        start = (levels[0] + levels[1]) / 2
        end = (levels[levels.count - 2] + levels[levels.count - 1]) / 2
        low = levels[i]
        at = Double(i) / Double(levels.count - 1)
    }

    init(start: Double, low: Double, end: Double, at: Double) {
        self.start = start
        self.low = low
        self.end = end
        self.at = at
    }

    func clear(low most: Double, drop: Double, rise: Double) -> Bool {
        low <= most && start - low >= drop && end - low >= rise && (0.2...0.8).contains(at)
    }

    /// Enough of a dip to count as a 3rd where the word wants one.
    var creditsThird: Bool { clear(low: 1.6, drop: 1.0, rise: 0.5) }
    /// Deep enough to be a 3rd where the word wants a 2nd (stricter: stopping a native's 2nd costs more than crediting),
    /// and back up to 2.2 at its end: a 2nd at the end of what was said often falls and comes back only a little, and
    /// teachers hear that as a 2nd (OMPAL: the rule's stops on teacher-accepted 2nds 14 → 4, careful 3rds caught 59 → 56 %).
    var stopsSecond: Bool { clear(low: 1.4, drop: 1.2, rise: 0.5) && end >= 2.2 }
}
