import Foundation

/// 段5「毎日の発音練習ページ」(owner 2026-11-29). Everything here is worked out from the learner's own judged tries on
/// this phone (`PronunciationHistory`: the tones and each syllable's score, never the voice):
/// - **色の表**: every two-tone pair (first syllable × second), coloured by how the learner says words with that pair.
/// - **声調ごと**: each tone's average over every syllable said with it (as said: 変調 counted as said, `ToneSandhi`).
/// - **苦手**: the pairs and tones clearly below the learner's own average, with enough tries to tell.
/// - **成長**: the daily average, and the days in a row they practised.
/// - **今日の 5 語**: words with the hard pairs first, then words never said, then the lowest scores.
/// 段5's pass line is that the hard pairs found here match what a native hears; the owner checks that over a week.
nonisolated enum DailyPractice {
    typealias Attempt = PronunciationHistory.Attempt

    /// Tries needed before a pair or a tone is coloured or called hard.
    static let minTries = 3
    /// Below this average a pair is hard even when the learner's own average is low too.
    static let hardLine = 70
    /// …or this far below the learner's own average.
    static let belowOwn = 10

    nonisolated struct Stat: Sendable, Equatable {
        var average: Int
        var count: Int
    }

    nonisolated struct DayPoint: Sendable, Equatable, Identifiable {
        var day: Date
        var average: Int?
        var count: Int
        var id: Date { day }
    }

    /// The tones of an attempt: its own (saved with it), else the dictionary's for that word.
    static func tones(_ a: Attempt, headword: String, known: [String: [Int]]) -> [Int]? {
        if let t = a.tones, !t.isEmpty { return t }
        return known[headword]
    }

    /// Two-syllable words' totals by tone pair, 「1-4」.
    static func pairs(_ history: [String: [Attempt]], known: [String: [Int]] = [:]) -> [String: Stat] {
        var sums: [String: (Int, Int)] = [:]
        for (headword, list) in history {
            for a in list {
                guard let t = tones(a, headword: headword, known: known), t.count == 2 else { continue }
                let key = "\(t[0])-\(t[1])"
                let s = sums[key] ?? (0, 0)
                sums[key] = (s.0 + a.score, s.1 + 1)
            }
        }
        return sums.mapValues { Stat(average: Int((Double($0.0) / Double($0.1)).rounded()), count: $0.1) }
    }

    /// Every syllable's score by the tone it is said with (変調: 3-3 → 2-3, 一, 不 — `ToneSandhi`). Only attempts
    /// that kept each syllable's score count.
    static func toneStats(_ history: [String: [Attempt]]) -> [Int: Stat] {
        var sums: [Int: (Int, Int)] = [:]
        for (headword, list) in history {
            for a in list {
                guard let t = a.tones, let scores = a.syllables, t.count == scores.count else { continue }
                for (tone, score) in zip(ToneSandhi.saidTones(headword, tones: t), scores) {
                    let s = sums[tone] ?? (0, 0)
                    sums[tone] = (s.0 + score, s.1 + 1)
                }
            }
        }
        return sums.mapValues { Stat(average: Int((Double($0.0) / Double($0.1)).rounded()), count: $0.1) }
    }

    /// The learner's average over every try.
    static func ownAverage(_ history: [String: [Attempt]]) -> Int? {
        let all = history.values.flatMap { $0 }
        guard !all.isEmpty else { return nil }
        return Int((Double(all.map(\.score).reduce(0, +)) / Double(all.count)).rounded())
    }

    /// The hard pairs, hardest first: enough tries, and below 70 or clearly below the learner's own average.
    static func hardPairs(_ pairs: [String: Stat], own: Int?) -> [String] {
        let line = max(hardLine, (own ?? hardLine) - belowOwn)
        return pairs.filter { $0.value.count >= minTries && $0.value.average < line }
            .sorted { $0.value.average == $1.value.average ? $0.key < $1.key : $0.value.average < $1.value.average }
            .map(\.key)
    }

    /// The hardest tone (as said), when one stands out.
    static func hardTone(_ tones: [Int: Stat], own: Int?) -> Int? {
        let line = max(hardLine, (own ?? hardLine) - belowOwn)
        return tones.filter { $0.value.count >= minTries && $0.value.average < line }
            .min { $0.value.average == $1.value.average ? $0.key < $1.key : $0.value.average < $1.value.average }?.key
    }

    /// The daily average for the last `days` days (oldest first; nil = no practice that day).
    static func growth(_ history: [String: [Attempt]], days: Int = 14, now: Date = Date(),
                       calendar: Calendar = .current) -> [DayPoint] {
        let today = calendar.startOfDay(for: now)
        var byDay: [Date: (Int, Int)] = [:]
        for a in history.values.flatMap({ $0 }) {
            let d = calendar.startOfDay(for: a.at)
            let s = byDay[d] ?? (0, 0)
            byDay[d] = (s.0 + a.score, s.1 + 1)
        }
        return (0..<days).reversed().compactMap { back -> DayPoint? in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let s = byDay[day]
            return DayPoint(day: day, average: s.map { Int((Double($0.0) / Double($0.1)).rounded()) }, count: s?.1 ?? 0)
        }
    }

    /// Days in a row with at least one try, ending today (or yesterday, when today has none yet).
    static func streak(_ history: [String: [Attempt]], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(history.values.flatMap { $0 }.map { calendar.startOfDay(for: $0.at) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day), let yesterday = calendar.date(byAdding: .day, value: -1, to: day) { day = yesterday }
        var n = 0
        while days.contains(day) {
            n += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return n
    }

    /// 通じる度 over the `days` days ending today: the share of tries the phone's recognition heard as the word. Only
    /// tries that were checked count (nil when none were).
    static func understood(_ history: [String: [Attempt]], days: Int = 7, now: Date = Date(),
                           calendar: Calendar = .current, endingDaysAgo: Int = 0) -> Stat? {
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1 - endingDaysAgo, to: today),
              let start = calendar.date(byAdding: .day, value: -days, to: end) else { return nil }
        let checked = history.values.flatMap { $0 }.filter { $0.at >= start && $0.at < end }.compactMap(\.understood)
        guard !checked.isEmpty else { return nil }
        let yes = checked.filter { $0 }.count
        return Stat(average: Int((Double(yes) * 100 / Double(checked.count)).rounded()), count: checked.count)
    }

    /// Tries made today.
    static func today(_ history: [String: [Attempt]], now: Date = Date(), calendar: Calendar = .current) -> Int {
        history.values.flatMap { $0 }.filter { calendar.isDate($0.at, inSameDayAs: now) }.count
    }

    /// Today's words: the hard pairs' words first (hardest pair first), then words never said, then the lowest last
    /// scores; none already said today. `words`: the dex, newest first.
    static func todaysWords(_ words: [ReviewSpeak.Source], tones: [String: [Int]], history: [String: [Attempt]],
                            hard: [String], count: Int = 5, now: Date = Date(), calendar: Calendar = .current) -> [ReviewSpeak.Source] {
        func pair(_ w: ReviewSpeak.Source) -> String? {
            guard let t = tones[w.headword], t.count == 2 else { return nil }
            return "\(t[0])-\(t[1])"
        }
        let fresh = words.filter { w in !(history[w.headword] ?? []).contains { calendar.isDate($0.at, inSameDayAs: now) } }
        var out: [ReviewSpeak.Source] = []
        func take(_ w: ReviewSpeak.Source) {
            guard out.count < count, !out.contains(where: { $0.headword == w.headword }) else { return }
            out.append(w)
        }
        for p in hard {
            for w in fresh where pair(w) == p { take(w) }
        }
        for w in fresh where (history[w.headword] ?? []).isEmpty { take(w) }
        let scored = fresh.filter { !(history[$0.headword] ?? []).isEmpty }
            .sorted { (history[$0.headword]?.last?.score ?? 0) < (history[$1.headword]?.last?.score ?? 0) }
        for w in scored { take(w) }
        return out
    }
}
