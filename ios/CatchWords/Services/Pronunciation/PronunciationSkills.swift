import Foundation

/// 発音の習熟度 — the parts of Mandarin pronunciation, each 0–100 from the learner's own tries on this phone (オーナー
/// 2026-11-29「中国語の発音の要素をもとにこのそれぞれの数値をグラフ化また数値化して…ユーザーに見えるように」). Each part is the
/// same measurement the coach scores a try with, so the chart and the cards never disagree:
/// 声調 = pitch height and movement against the natives' band (`ProsodyScore.pitch`), 子音 = the stops' breath
/// (`ConsonantScore`), 母音 = the tongue's place against the model (`VowelScore`, an estimate), リズム = syllable length and
/// the word's speed (`ProsodyScore.length`), 強弱 = loudness and the light neutral tone (`ProsodyScore.loudness`),
/// 通じる度 = how often the phone's own recognition heard the word.
nonisolated enum PronunciationSkill: String, CaseIterable, Sendable, Identifiable {
    case tone, consonant, vowel, rhythm, stress, intelligibility

    var id: String { rawValue }

    /// The part's value in one attempt (nil when it was not measured).
    func value(_ a: PronunciationHistory.Attempt) -> Double? {
        switch self {
        case .tone: a.pitch.map(Double.init)
        case .consonant: a.consonant.map(Double.init)
        case .vowel: a.vowel.map(Double.init)
        case .rhythm: a.length.map(Double.init)
        case .stress: a.loudness.map(Double.init)
        case .intelligibility: a.understood.map { $0 ? 100 : 0 }
        }
    }
}

nonisolated struct SkillReport: Sendable, Equatable {
    /// Each part over the period (nil: fewer than `minimumTries` measured tries).
    var values: [PronunciationSkill: Int]
    /// The same over the period before (for 「+n」).
    var before: [PronunciationSkill: Int]
    /// The mean of the parts that have a value.
    var overall: Int?
    var tries: Int

    /// The part with the most room to grow (lowest), when there is one below the natives' range.
    var focus: PronunciationSkill? {
        values.filter { $0.value < ProsodyScore.good }.min { $0.value < $1.value }?.key
    }
}

nonisolated enum PronunciationSkills {
    static let minimumTries = 3

    static func report(_ history: [String: [PronunciationHistory.Attempt]], days: Int = 14, now: Date = Date()) -> SkillReport {
        let all = history.values.flatMap { $0 }
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        let earlier = start.addingTimeInterval(-Double(days) * 86_400)
        let current = all.filter { $0.at > start && $0.at <= now }
        let previous = all.filter { $0.at > earlier && $0.at <= start }
        let values = summary(current)
        let overall = values.isEmpty ? nil : Int((Double(values.values.reduce(0, +)) / Double(values.count)).rounded())
        return SkillReport(values: values, before: summary(previous), overall: overall, tries: current.count)
    }

    static func summary(_ attempts: [PronunciationHistory.Attempt]) -> [PronunciationSkill: Int] {
        var out: [PronunciationSkill: Int] = [:]
        for skill in PronunciationSkill.allCases {
            let v = attempts.compactMap { skill.value($0) }
            guard v.count >= minimumTries else { continue }
            out[skill] = Int((v.reduce(0, +) / Double(v.count)).rounded())
        }
        return out
    }

    /// One point per day with tries, the last `days` days: the day's overall (or one part's) average — 「直近の練習」.
    static func trend(_ history: [String: [PronunciationHistory.Attempt]], skill: PronunciationSkill? = nil,
                      days: Int = 14, now: Date = Date(), calendar: Calendar = .current) -> [(day: Date, value: Int)] {
        let all = history.values.flatMap { $0 }
        let today = calendar.startOfDay(for: now)
        var out: [(day: Date, value: Int)] = []
        for back in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let those = all.filter { $0.at >= day && $0.at < next }
            let v: [Double] = skill.map { s in those.compactMap { s.value($0) } } ?? those.map { Double($0.score) }
            guard !v.isEmpty else { continue }
            out.append((day, Int((v.reduce(0, +) / Double(v.count)).rounded())))
        }
        return out
    }
}
