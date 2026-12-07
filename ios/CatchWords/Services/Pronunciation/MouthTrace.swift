import Foundation

/// 口の動きのトレース（オーナー 2026-11-29、別のセッション経由「自分の顔に上からそのポイントで…口の動きを…重なるように…最初に
/// 自分の口を大きく開いた位置とかのデータを測定して…正しい発音の平均値となる動き方を…色で判定…正しければ緑」、参考は骨格の点と線を
/// 体に重ね「あなた／プロ」の差を色で出す動画）.
///
/// Mouths differ in size and reach, so nothing is compared in raw camera numbers: the learner first makes four shapes —
/// lips closed and relaxed, mouth wide open, lips rounded forward, lips pulled wide — and every reading afterwards is a
/// share of their own reach (0 = at rest, 1 = as far as they can). The model's shape for a vowel is a share too
/// (natives measured in 発音ラボ, each on their own reach; until then the textbook shape), so 「口をあと 20% 開いて」 means 20 %
/// of *your* reach. Only numbers are kept, on this phone.
nonisolated enum MouthPose: String, CaseIterable, Codable, Sendable {
    case rest, open, round, spread
}

/// The three movements the coach talks about, each a share of the learner's reach (0…1, may pass 1).
nonisolated struct MouthMeasures: Codable, Sendable, Equatable {
    var open: Double
    var round: Double
    var spread: Double

    static let zero = MouthMeasures(open: 0, round: 0, spread: 0)

    subscript(_ m: Movement) -> Double {
        switch m {
        case .open: open
        case .round: round
        case .spread: spread
        }
    }

    nonisolated enum Movement: String, CaseIterable, Sendable { case open, round, spread }

    /// The raw ARKit movements each measure is read from.
    static func raw(_ b: [String: Double]) -> MouthMeasures {
        func v(_ k: String) -> Double { min(1, max(0, b[k] ?? 0)) }
        return MouthMeasures(open: v("jawOpen"),
                             round: max(v("mouthPucker"), v("mouthFunnel")),
                             spread: (v("mouthStretch_L") + v("mouthStretch_R") + v("mouthSmile_L") + v("mouthSmile_R")) / 4)
    }
}

/// The learner's reach: the raw measures at rest and at the end of each movement.
nonisolated struct MouthRange: Codable, Sendable, Equatable {
    var rest: MouthMeasures
    var peak: MouthMeasures

    /// A movement whose reach is smaller than this was not really made during the measuring; it is not judged.
    static let minimumReach = 0.08

    func reach(_ m: MouthMeasures.Movement) -> Double { peak[m] - rest[m] }
    func usable(_ m: MouthMeasures.Movement) -> Bool { reach(m) >= Self.minimumReach }

    /// Raw camera numbers → shares of this learner's reach.
    func share(_ raw: MouthMeasures) -> MouthMeasures {
        func s(_ m: MouthMeasures.Movement) -> Double { usable(m) ? (raw[m] - rest[m]) / reach(m) : 0 }
        return MouthMeasures(open: s(.open), round: s(.round), spread: s(.spread))
    }

    /// Shares → the raw ARKit movements that make them on this face (for drawing the model's mouth on it).
    func blend(_ share: MouthMeasures) -> [String: Double] {
        func r(_ m: MouthMeasures.Movement) -> Double { max(0, min(1, rest[m] + share[m] * reach(m))) }
        let spread = r(.spread)
        return ["jawOpen": r(.open), "mouthPucker": r(.round), "mouthFunnel": 0.6 * r(.round),
                "mouthStretch_L": spread, "mouthStretch_R": spread, "mouthSmile_L": 0.6 * spread, "mouthSmile_R": 0.6 * spread]
    }

    /// From the four shapes, each the median of its readings.
    static func from(_ poses: [MouthPose: MouthMeasures]) -> MouthRange? {
        guard let rest = poses[.rest], let open = poses[.open], let round = poses[.round], let spread = poses[.spread]
        else { return nil }
        return MouthRange(rest: rest, peak: MouthMeasures(open: max(open.open, rest.open),
                                                          round: max(round.round, rest.round),
                                                          spread: max(spread.spread, rest.spread)))
    }

    static func median(_ readings: [MouthMeasures]) -> MouthMeasures? {
        guard !readings.isEmpty else { return nil }
        func mid(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        return MouthMeasures(open: mid(readings.map(\.open)), round: mid(readings.map(\.round)),
                             spread: mid(readings.map(\.spread)))
    }
}

/// The model mouth for a vowel, as shares of a reach.
nonisolated enum MouthModel {
    /// The textbook shape of each vowel in Taiwan Mandarin — a, wide open; o and u rounded (u the most), ü rounded with
    /// the jaw nearly closed; i pulled wide; e half open and relaxed. Replaced by the natives' measured shares when the
    /// lab has them (`NativeFace.shares`).
    static let textbook: [MouthVowel: MouthMeasures] = [
        .a: MouthMeasures(open: 0.75, round: 0.05, spread: 0.2),
        .o: MouthMeasures(open: 0.4, round: 0.6, spread: 0.0),
        .e: MouthMeasures(open: 0.4, round: 0.05, spread: 0.25),
        .i: MouthMeasures(open: 0.1, round: 0.0, spread: 0.65),
        .u: MouthMeasures(open: 0.12, round: 0.85, spread: 0.0),
        .ü: MouthMeasures(open: 0.1, round: 0.7, spread: 0.0),
    ]

    nonisolated enum Fit: Equatable, Sendable { case good, short, over }

    /// How far from the model's share still counts as the same shape.
    static let tolerance = 0.18

    static func fit(_ now: Double, model: Double) -> Fit {
        let d = now - model
        if abs(d) <= tolerance { return .good }
        return d < 0 ? .short : .over
    }

    /// The movement furthest from the model (beyond tolerance), with how much of the reach is missing (+) or too much (−).
    static func worst(_ now: MouthMeasures, model: MouthMeasures, range: MouthRange) -> (MouthMeasures.Movement, Double)? {
        MouthMeasures.Movement.allCases
            .filter { range.usable($0) }
            .map { ($0, model[$0] - now[$0]) }
            .filter { abs($0.1) > tolerance }
            .max { abs($0.1) < abs($1.1) }
    }
}

extension NativeFace {
    /// Each vowel's mouth as shares of each native's own reach (their quietest and widest readings across all their
    /// recordings), averaged over the speakers who reached far enough. A movement a speaker hardly made in the lab is
    /// left out for them.
    nonisolated static func shares(_ takes: [(take: LabTake, frames: [Frame])]) -> [MouthVowel: MouthMeasures] {
        var bySpeaker: [String: [(take: LabTake, frames: [Frame])]] = [:]
        for t in takes { bySpeaker[t.take.speaker, default: []].append(t) }
        var sums: [MouthVowel: [MouthMeasures.Movement: (Double, Int)]] = [:]
        for (_, own) in bySpeaker {
            let all = own.flatMap(\.frames).map { MouthMeasures.raw($0.v) }
            guard all.count >= 10 else { continue }
            func pct(_ v: [Double], _ p: Double) -> Double {
                let s = v.sorted()
                return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
            }
            var low = MouthMeasures.zero, high = MouthMeasures.zero
            for m in MouthMeasures.Movement.allCases {
                let v = all.map { $0[m] }
                switch m {
                case .open: low.open = pct(v, 0.05); high.open = pct(v, 0.98)
                case .round: low.round = pct(v, 0.05); high.round = pct(v, 0.98)
                case .spread: low.spread = pct(v, 0.05); high.spread = pct(v, 0.98)
                }
            }
            let range = MouthRange(rest: low, peak: high)
            for (vowel, target) in targets(own) {
                let share = range.share(MouthMeasures(open: target.lips.open, round: target.lips.round, spread: target.lips.spread))
                for m in MouthMeasures.Movement.allCases where range.usable(m) {
                    let cur = sums[vowel]?[m] ?? (0, 0)
                    sums[vowel, default: [:]][m] = (cur.0 + share[m], cur.1 + 1)
                }
            }
        }
        var out: [MouthVowel: MouthMeasures] = [:]
        for (vowel, per) in sums {
            let base = MouthModel.textbook[vowel] ?? .zero
            func avg(_ m: MouthMeasures.Movement) -> Double { per[m].map { $0.0 / Double($0.1) } ?? base[m] }
            out[vowel] = MouthMeasures(open: avg(.open), round: avg(.round), spread: avg(.spread))
        }
        return out
    }
}

/// The learner's reach, per account, on this phone only (removed at sign-out).
nonisolated enum MouthRangeStore {
    private static func key(_ userId: String?) -> String { "pron.mouthRange.\(userId ?? "-")" }

    static func load(userId: String?) -> MouthRange? {
        guard let data = UserDefaults.standard.data(forKey: key(userId)) else { return nil }
        return try? JSONDecoder().decode(MouthRange.self, from: data)
    }

    static func save(_ range: MouthRange, userId: String?) {
        if let data = try? JSONEncoder().encode(range) { UserDefaults.standard.set(data, forKey: key(userId)) }
    }

    static func removeRecords(userId: String?) { UserDefaults.standard.removeObject(forKey: key(userId)) }
}
