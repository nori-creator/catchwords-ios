import Foundation

/// 苦手のまとめ (owner 2026-12-06: 「日々のアウトプットの裏でその人の発音のデータを蓄積しといて、で自分がどこが弱いか、どんな
/// 発音をよく間違えるかっていうのを自分で後からチェック分析できるようにして、でそれ専用の問題とかも作って、その強化、自分の苦手な
/// ところで強化できるようにして」). Built only from the marks kept on this phone (`PronunciationHistory.Attempt.marks`):
/// what was off, how often, whether it is getting rarer, the words it came up on, and the words to practise it with.
nonisolated enum PronunciationWeakness {
    nonisolated enum Trend: Sendable, Equatable { case fewer, more, same, unknown }

    nonisolated struct Mistake: Sendable, Equatable, Identifiable {
        /// What groups the tries: the mark's kind and, where it matters, the tone or the sound.
        var kind: String
        var tone: Int?
        var sound: String?
        /// What it was most often heard as (a sound, or a tone 「3」).
        var heard: String?
        /// Tries with this mark in the window, and their share of the tries.
        var count: Int
        var share: Double
        var trend: Trend
        /// The words it came up on, most recent first.
        var words: [String]
        var id: String { [kind, tone.map(String.init) ?? "", sound ?? ""].joined(separator: "|") }
    }

    nonisolated struct Report: Sendable, Equatable {
        /// Most first, up to `shown`.
        var mistakes: [Mistake]
        /// Tries in the window with marks kept (from 2026-12-06).
        var tries: Int
        /// 復習・予習: tries with a pass line in the last 14 days, and the share that passed.
        var gateTries: Int
        var passRate: Double?
    }

    static let window: TimeInterval = 28 * 86_400
    static let half: TimeInterval = 14 * 86_400
    /// A mistake is shown once it came up on this many tries.
    static let minCount = 3
    static let shown = 5
    /// Tries in each half needed to say whether a mistake got rarer.
    static let trendTries = 6

    /// Marks grouped by kind and tone or sound. Marks of length, loudness and speed are grouped by kind alone: a tone
    /// does not change how they are fixed.
    static func key(_ m: PronunciationHistory.Mark) -> (kind: String, tone: Int?, sound: String?) {
        switch SpeakIssue.Kind(rawValue: m.kind) {
        case .pitchLow?, .pitchHigh?, .riseShort?, .riseWrongWay?, .fallShort?, .startLow?, .notLowEnough?, .tailRise?,
             .notLevel?, .followShape?:
            return (m.kind, m.tone, nil)
        case .consonantSound?, .vowelSound?, .breathShort?, .breathLong?:
            return (m.kind, nil, m.sound)
        case .some:
            return (m.kind, nil, nil)
        case nil:
            return m.kind == PronunciationHistory.Mark.heardTone ? (m.kind, m.tone, nil) : (m.kind, nil, nil)
        }
    }

    static func report(_ all: [String: [PronunciationHistory.Attempt]], now: Date = Date()) -> Report {
        let from = now.addingTimeInterval(-window), middle = now.addingTimeInterval(-half)
        var tries: [(word: String, at: Date, marks: [PronunciationHistory.Mark])] = []
        var gate: [Bool] = []
        for (word, list) in all {
            for a in list where a.at >= from && a.at <= now {
                if let marks = a.marks { tries.append((word, a.at, marks)) }
                if let passed = a.passed, a.at >= middle { gate.append(passed) }
            }
        }
        tries.sort { $0.at > $1.at }
        let recentTries = tries.filter { $0.at >= middle }.count
        let beforeTries = tries.count - recentTries

        struct Group {
            var kind: String
            var tone: Int?
            var sound: String?
            var count = 0
            var recent = 0
            var words: [String] = []
            var heard: [String: Int] = [:]
        }
        var groups: [String: Group] = [:]
        for t in tries {
            var seen = Set<String>()
            for m in t.marks {
                let k = key(m)
                let id = [k.kind, k.tone.map(String.init) ?? "", k.sound ?? ""].joined(separator: "|")
                guard seen.insert(id).inserted else { continue }
                var g = groups[id] ?? Group(kind: k.kind, tone: k.tone, sound: k.sound)
                g.count += 1
                if t.at >= middle { g.recent += 1 }
                if !g.words.contains(t.word) { g.words.append(t.word) }
                if let h = m.heard, !h.isEmpty { g.heard[h, default: 0] += 1 }
                groups[id] = g
            }
        }
        let mistakes = groups.values
            .filter { $0.count >= minCount }
            .map { g -> Mistake in
                var trend = Trend.unknown
                if recentTries >= trendTries, beforeTries >= trendTries {
                    let lately = Double(g.recent) / Double(recentTries)
                    let then = Double(g.count - g.recent) / Double(beforeTries)
                    trend = lately < then * 0.75 ? .fewer : lately > max(then * 1.25, then + 0.05) ? .more : .same
                }
                let heard = g.heard.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
                return Mistake(kind: g.kind, tone: g.tone, sound: g.sound, heard: heard, count: g.count,
                               share: Double(g.count) / Double(max(tries.count, 1)), trend: trend, words: g.words)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id }
        let passRate = gate.isEmpty ? nil : Double(gate.filter { $0 }.count) / Double(gate.count)
        return Report(mistakes: Array(mistakes.prefix(shown)), tries: tries.count, gateTries: gate.count,
                      passRate: passRate)
    }

    // MARK: - Practice

    /// Words to practise a mistake with: the words it came up on first, then the learner's other words that have the
    /// same tone (or the 3+3, the light syllable, the sound) — so the practice is the learner's own vocabulary.
    static func practiceWords(for mistake: Mistake, words: [WordTones], limit: Int = 5) -> [String] {
        var out = Array(mistake.words.prefix(limit))
        guard out.count < limit else { return out }
        for w in words where !out.contains(w.headword) && fits(w, mistake) {
            out.append(w.headword)
            if out.count == limit { break }
        }
        return out
    }

    static func fits(_ w: WordTones, _ m: Mistake) -> Bool {
        let surface = ToneSandhi.surface(w)
        switch SpeakIssue.Kind(rawValue: m.kind) {
        case .sandhi33?:
            return surface.contains { $0.change == .thirdBeforeThird }
        case .neutralLong?:
            return w.syllables.contains { $0.tone == 5 }
        case .consonantSound?, .breathShort?, .breathLong?:
            guard let sound = m.sound else { return false }
            return w.syllables.contains { PhoneEar.parts(PhoneEar.toneless($0.pinyin)).initial == sound }
        case .vowelSound?:
            guard let sound = m.sound else { return false }
            return w.syllables.contains { PhoneEar.parts(PhoneEar.toneless($0.pinyin)).final == sound }
        case .tempoSlow?, .tempoFast?, .syllableLong?, .syllableShort?:
            return w.syllables.count >= 2
        case .louder?, .softer?:
            return true
        default:
            guard let tone = m.tone else { return w.syllables.count >= 2 }
            return surface.contains { $0.said == tone }
        }
    }
}
