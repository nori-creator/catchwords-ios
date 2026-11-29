import Foundation

/// 段3「発音でキャッチ」(owner 2026-11-29: 「ある程度の基準以上の正確性で発音できるとキャッチできて、何回も間違えると
/// キャッチできない」). After choosing what to learn, the learner says it; the word is caught when the score reaches the
/// line **and** the phone heard that very word (a right tone on another word does not catch). Three tries; each miss
/// shows one thing to fix. Decided the same day: an escaped word stays in the dex as a shadow and can be tried again
/// from the next day; 「あとで言う」 keeps it waiting at home (said on a train or in class, it is not lost).
///
/// The line (70 for now) is set from 段0's table: where natives nearly always pass and a changed tone does not.
nonisolated enum PronunciationCatch {
    static let line = 70
    static let tries = 3

    nonisolated enum Tier: String, Sendable, Equatable {
        case nice, great, excellent
    }

    /// What the phone's own recognition made of the try.
    nonisolated enum Heard: Sendable, Equatable {
        case word
        case other(String)
        /// No on-device recognition for Taiwan Mandarin on this phone (or not allowed): the word is not checked.
        case unavailable
    }

    nonisolated enum Outcome: Sendable, Equatable {
        case caught(Tier)
        /// In range or not, the phone heard another word.
        case otherWord(String)
        case below
    }

    static func tier(_ score: Int) -> Tier? {
        switch score {
        case 95...: .excellent
        case 85...: .great
        case line...: .nice
        default: nil
        }
    }

    static func outcome(score: Int, heard: Heard) -> Outcome {
        if case .other(let text) = heard { return .otherWord(text) }
        guard let tier = tier(score) else { return .below }
        return .caught(tier)
    }
}

/// Where each word stands in 発音でキャッチ on this phone (the prototype keeps it here; at integration the dex keeps it).
nonisolated struct CatchRecord: Codable, Sendable, Equatable {
    nonisolated enum State: String, Codable, Sendable {
        case caught, escaped, waiting
    }

    var state: State
    var at: Date
    var score: Int?

    /// An escaped word may be tried again from the next calendar day.
    func canRetry(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        state != .escaped || !calendar.isDate(at, inSameDayAs: now)
    }
}

@MainActor
enum CatchRecords {
    nonisolated private static func key(_ userId: String?) -> String { "pron.catch.\(userId ?? "-")" }

    static func all() -> [String: CatchRecord] {
        guard let data = UserDefaults.standard.data(forKey: key(SupabaseClient.shared.userId)),
              let saved = try? JSONDecoder().decode([String: CatchRecord].self, from: data) else { return [:] }
        return saved
    }

    static func set(_ record: CatchRecord, for stickerId: String) {
        var saved = all()
        saved[stickerId] = record
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: key(SupabaseClient.shared.userId))
        }
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId))
    }
}
