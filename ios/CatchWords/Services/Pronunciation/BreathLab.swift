import Foundation

/// Is the breath check (`ConsonantMeasure`, burst → voice) right for natives? On the lab's right readings, every
/// aspirated initial (p t k q ch c) should be judged aspirated and every unaspirated one (b d g j zh z) not — the coach
/// may only say 「息をもっと強く」 if natives almost never hear it. The line itself (45 ms) came from synthetic speech and
/// the literature; the natives' own best line is shown beside it so it can be moved on evidence.
nonisolated enum BreathLab {
    nonisolated struct Report: Sendable, Equatable {
        /// Burst → voice of each initial (seconds; nil = no noise heard before the voice).
        var aspirated: [Double?] = []
        var unaspirated: [Double?] = []
        var speakers = 0

        /// Judged right or close (no breath fix shown).
        var aspiratedNoFix: Int { aspirated.filter { ConsonantMeasure.judge(.aspirated, vot: $0) != .tooShort }.count }
        var unaspiratedNoFix: Int { unaspirated.filter { ConsonantMeasure.judge(.unaspirated, vot: $0) != .tooLong }.count }

        /// The line (seconds) that tells the natives' two kinds apart best (balanced accuracy, 20–90 ms); nil with fewer
        /// than three of each.
        var bestLine: Double? {
            let a = aspirated.map { $0 ?? 0 }, u = unaspirated.map { $0 ?? 0 }
            guard a.count >= 3, u.count >= 3 else { return nil }
            var best: (line: Double, score: Double)?
            for ms in stride(from: 20, through: 90, by: 1) {
                let line = Double(ms) / 1000
                let score = Double(a.filter { $0 >= line }.count) / Double(a.count)
                    + Double(u.filter { $0 < line }.count) / Double(u.count)
                if best == nil || score > best!.score { best = (line, score) }
            }
            return best?.line
        }

        static func median(_ v: [Double?]) -> Double? {
            let s = v.map { $0 ?? 0 }.sorted()
            guard !s.isEmpty else { return nil }
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
    }

    static func evaluate(_ takes: [LabTake], audio: (UUID) -> [Float]?) -> Report {
        var r = Report()
        var speakers = Set<String>()
        for take in takes where take.isCorrect {
            let n = take.take.syllables.count
            let spelled = PinyinZhuyin.pinyin(fromZhuyin: take.zhuyin, want: n)?.split(separator: " ").map(String.init) ?? []
            guard spelled.count == n else { continue }
            let kinds = spelled.map { PinyinParts.parse($0)?.kind ?? .noInitial }
            guard kinds.contains(where: { $0 == .aspirated || $0 == .unaspirated }), let samples = audio(take.id) else { continue }
            let onsets = ConsonantMeasure.onsets(samples, take: take.take)
            for (kind, onset) in zip(kinds, onsets) {
                switch kind {
                case .aspirated: r.aspirated.append(onset.vot)
                case .unaspirated: r.unaspirated.append(onset.vot)
                default: continue
                }
                speakers.insert(take.speaker)
            }
        }
        r.speakers = speakers.count
        return r
    }
}
