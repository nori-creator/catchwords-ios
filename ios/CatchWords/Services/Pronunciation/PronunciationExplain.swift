import Foundation

/// 発音の「説明する AI」 (the redesign's order 7, owner 2026-12-07 「3. はい」 — numbers may go to the server, never the
/// voice): the phone measures, a text AI on the server only puts the measured numbers into words in the display
/// language (server `explainPronunciation`, `pron-explain.ts`). Two uses:
///
/// - `try`: under one spoken try's detailed result, 「AI に説明してもらう」 — the next thing to do with the voice, and why.
/// - `week`: on the daily practice page, 「今週のまとめ」 — what got better, the one thing to work on, why, the plan, and
///   one practice of this page.
///
/// What leaves the phone: the word practised and its reading, each syllable's tones (dictionary / said in the word / the
/// tone heard) and the chance of the right one, the score, whether the phone understood the word, the things to fix
/// with the learner's number and the natives', the cause found; for the week, counts and averages only. Nothing else —
/// no recording, no transcript. Developers only for now (`enabled`).
nonisolated enum PronunciationExplain {
    /// Behind the developer flag until the privacy policy and the AI consent screen say it (owner's call).
    @MainActor static var enabled: Bool { AdminAccess.shared.isAdmin }

    // MARK: - What is sent

    struct TrySyllable: Codable, Sendable, Equatable {
        var char: String
        var pinyin: String
        var written: Int
        var said: Int
        var heard: Int?
        var chance: Double?
    }

    struct TryIssue: Codable, Sendable, Equatable {
        var kind: String
        var syllable: Int?
        var mine: Double
        var model: Double
    }

    struct TryFacts: Codable, Sendable, Equatable {
        var kind = "try"
        var word: String
        var syllables: [TrySyllable]
        var score: Int
        var understood: Bool?
        var issues: [TryIssue]
        var cause: String?
    }

    struct SkillWeek: Codable, Sendable, Equatable {
        var skill: String
        var now: Int?
        var before: Int?
    }

    struct Slip: Codable, Sendable, Equatable {
        var wanted: Int
        var heard: Int
        var count: Int
    }

    struct IssueCount: Codable, Sendable, Equatable {
        var kind: String
        var count: Int
    }

    struct Confusion: Codable, Sendable, Equatable {
        var a: Int
        var b: Int
        var wrong: Double
    }

    struct SentenceWeek: Codable, Sendable, Equatable {
        var rate: Double
        var pauses: Double
    }

    struct Understood: Codable, Sendable, Equatable {
        var yes: Int
        var of: Int
    }

    struct WeekFacts: Codable, Sendable, Equatable {
        var kind = "week"
        var days: Int
        var tries: Int
        var skills: [SkillWeek]
        var slips: [Slip]
        var issues: [IssueCount]
        var listening: [Confusion]
        var sentence: SentenceWeek?
        var understood: Understood?
    }

    // MARK: - What comes back

    struct TryExplanation: Codable, Sendable, Equatable {
        var advice: String
        var why: String
    }

    struct WeekExplanation: Codable, Sendable, Equatable {
        var good: String
        var focus: String
        var why: String
        var plan: String
        var practice: String?
    }

    // MARK: - Building the facts

    /// The judged try as numbers. `judged` is the tone judge's answer for the try (empty when it could not judge).
    static func tryFacts(word: WordTones, score: Int, understood: Bool?, judged: [ToneJudge.Syllable],
                         issues: [SpeakIssue], cause: ToneCause?) -> TryFacts {
        // No `[safe:]`: it is the app's (main actor) subscript, and this runs anywhere.
        let surface = ToneSandhi.surface(word)
        let syllables = word.syllables.enumerated().map { k, s in
            let j: ToneJudge.Syllable? = judged.indices.contains(k) ? judged[k] : nil
            return TrySyllable(char: s.char, pinyin: s.pinyin, written: s.tone,
                               said: surface.indices.contains(k) ? surface[k].said : s.tone,
                               heard: j?.heard,
                               chance: j.map { ($0.wanted * 1000).rounded() / 1000 })
        }
        let sent = issues.prefix(3).map { i in
            TryIssue(kind: i.kind.rawValue, syllable: i.syllable, mine: rounded(i.mine), model: rounded(i.model))
        }
        return TryFacts(word: word.headword, syllables: syllables, score: max(0, min(100, score)),
                        understood: understood, issues: Array(sent), cause: cause?.rawValue)
    }

    /// The last 7 days as counts and averages (the skill report, the marks of the history, the listening counts, the
    /// sentence readings).
    static func weekFacts(history: [String: [PronunciationHistory.Attempt]], listening: ListeningStats,
                          sentences: [SentenceReading.Result], said: [SentenceHistory.Entry] = [], now: Date = Date(),
                          calendar: Calendar = .current) -> WeekFacts {
        let from = now.addingTimeInterval(-7 * 86_400)
        let week = history.values.flatMap { $0 }.filter { $0.at >= from && $0.at <= now }
        let days = Set(week.map { calendar.startOfDay(for: $0.at) }).count

        let report = PronunciationSkills.report(history, sentences: said, days: 7, now: now)
        let skills = PronunciationSkill.allCases.compactMap { skill -> SkillWeek? in
            let a = report.values[skill], b = report.before[skill]
            return a == nil && b == nil ? nil : SkillWeek(skill: skill.rawValue, now: a, before: b)
        }

        var slips: [String: Slip] = [:]
        var issues: [String: Int] = [:]
        let issueKinds = Set(SpeakIssue.Kind.allCases.map(\.rawValue))
        for mark in week.flatMap({ $0.marks ?? [] }) {
            if mark.kind == PronunciationHistory.Mark.heardTone {
                guard let wanted = mark.tone, (1...4).contains(wanted), let h = mark.heard.flatMap(Int.init),
                      (1...4).contains(h), h != wanted else { continue }
                slips["\(wanted)>\(h)", default: Slip(wanted: wanted, heard: h, count: 0)].count += 1
            } else if issueKinds.contains(mark.kind) {
                issues[mark.kind, default: 0] += 1
            }
        }
        let topSlips = slips.values.sorted { ($0.count, $1.wanted * 10 + $1.heard) > ($1.count, $0.wanted * 10 + $0.heard) }
        let topIssues = issues.map { IssueCount(kind: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.kind) > ($1.count, $0.kind) }

        let read = sentences.filter { $0.date >= from && $0.date <= now }
        let sentence = read.isEmpty ? nil : SentenceWeek(
            rate: rounded(read.map(\.rate).reduce(0, +) / Double(read.count)),
            pauses: rounded(Double(read.map(\.pauses).reduce(0, +)) / Double(read.count)))

        let checked = week.compactMap(\.understood)
        let understood = checked.isEmpty ? nil : Understood(yes: checked.filter { $0 }.count, of: checked.count)

        return WeekFacts(days: days, tries: week.count, skills: skills, slips: Array(topSlips.prefix(5)),
                         issues: Array(topIssues.prefix(5)), listening: confusions(listening), sentence: sentence,
                         understood: understood)
    }

    /// The single-tone pairs the recent listening answers mix up (`ListeningStats.recent`): both directions together,
    /// a pair only with 4 answers or more, the worst three.
    static func confusions(_ stats: ListeningStats) -> [Confusion] {
        let recent = stats.recent ?? [:]
        var out: [Confusion] = []
        for a in 1...3 {
            for b in (a + 1)...4 {
                let asA = recent[String(a)] ?? [], asB = recent[String(b)] ?? []
                let total = asA.count + asB.count
                guard total >= 4 else { continue }
                let wrong = asA.filter { $0 == b }.count + asB.filter { $0 == a }.count
                guard wrong > 0 else { continue }
                out.append(Confusion(a: a, b: b, wrong: rounded(Double(wrong) / Double(total))))
            }
        }
        return Array(out.sorted { ($0.wrong, $1.a) > ($1.wrong, $0.a) }.prefix(3))
    }

    static func rounded(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    // MARK: - Calling the server

    private struct Reply<T: Decodable>: Decodable {
        var explanation: T?
    }

    /// The facts as the JSON dictionary `NativeAPI.call` sends.
    static func payload<T: Encodable>(_ facts: T) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(facts),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    /// nil: the server had nothing usable, or it could not be reached (the screen keeps its own fixed lines).
    @MainActor static func explain(_ facts: TryFacts) async -> TryExplanation? {
        guard let body = payload(facts),
              let reply = try? await NativeAPI.call("explainPronunciation", body, as: Reply<TryExplanation>.self,
                                                   timeout: 30) else { return nil }
        return reply.explanation
    }

    @MainActor static func explain(_ facts: WeekFacts) async -> WeekExplanation? {
        guard let body = payload(facts),
              let reply = try? await NativeAPI.call("explainPronunciation", body, as: Reply<WeekExplanation>.self,
                                                   timeout: 30) else { return nil }
        return reply.explanation
    }
}

/// The week's summary kept on this phone until the week's numbers change (one AI call a week, not one per visit).
/// Per account; removed with the account.
@MainActor
enum PronunciationExplainRecords {
    nonisolated struct Kept: Codable, Sendable, Equatable {
        var facts: PronunciationExplain.WeekFacts
        var explanation: PronunciationExplain.WeekExplanation
        var at: Date
    }

    nonisolated private static func key(_ userId: String?) -> String { "pron.explainWeek.\(userId ?? "-")" }

    /// The summary made in the last 7 days, if any.
    static func kept(now: Date = Date()) -> Kept? {
        guard let data = UserDefaults.standard.data(forKey: key(SupabaseClient.shared.userId)),
              let kept = try? JSONDecoder().decode(Kept.self, from: data),
              now.timeIntervalSince(kept.at) < 7 * 86_400 else { return nil }
        return kept
    }

    static func keep(_ facts: PronunciationExplain.WeekFacts, _ explanation: PronunciationExplain.WeekExplanation) {
        guard let data = try? JSONEncoder().encode(Kept(facts: facts, explanation: explanation, at: Date())) else { return }
        UserDefaults.standard.set(data, forKey: key(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId))
    }
}
