import Foundation

/// 声調の記憶: whether the learner knows which tones a word has, apart from being able to say them. Learners hear and
/// say single tones well long before the tone stored with each word is firm (Pelzl, Lau, Guo & DeKeyser 2019, Studies
/// in Second Language Acquisition 41), so the tones of a word are asked on their own: the word without its reading, a
/// tone picked for every syllable. Asked again after longer and longer gaps while the answers are right, the next day
/// after a miss — recalling at growing intervals is what keeps a memory (the same idea as the app's review).
///
/// The gaps (1, 3, 7, 14, 30 days) and five words a day are this app's choice, not from a study of tone memory.
nonisolated enum ToneMemory {
    nonisolated struct Record: Codable, Sendable, Equatable {
        var asked = 0
        var right = 0
        /// Right answers in a row (0 after a miss).
        var streak = 0
        var last: Date
        var due: Date
    }

    /// Days to the next question after 1, 2, 3… right answers in a row.
    static let steps: [Double] = [1, 3, 7, 14, 30]
    /// A miss comes back after this many days.
    static let afterMiss: Double = 1
    static let perDay = 5
    /// How far back a tone slip brings a word in that was never asked.
    static let window: TimeInterval = 28 * 86_400

    /// The record after an answer.
    static func answered(_ old: Record?, right: Bool, now: Date = Date()) -> Record {
        var r = old ?? Record(last: now, due: now)
        r.asked += 1
        if right {
            r.right += 1
            r.streak += 1
        } else {
            r.streak = 0
        }
        let days = right ? steps[min(r.streak, steps.count) - 1] : afterMiss
        r.last = now
        r.due = now.addingTimeInterval(days * 86_400)
        return r
    }

    /// Whether the picked tones are the dictionary's, every syllable (the changes natives make when saying the word are
    /// not asked: what is remembered is the dictionary's tone).
    static func isRight(_ picked: [Int], word: WordTones) -> Bool {
        picked == word.syllables.map(\.tone)
    }

    /// The words to ask today, at most `limit`: first the words asked before whose time has come (the longest overdue
    /// first), then words never asked whose tone went wrong lately — a slip found to be a tone not known
    /// (`ToneTriage`), then a syllable heard in another tone — the newest first.
    static func today(words: [WordTones], records: [String: Record], findings: [ToneTriage.Finding],
                      history: [String: [PronunciationHistory.Attempt]], now: Date = Date(),
                      limit: Int = perDay) -> [WordTones] {
        var byHead: [String: WordTones] = [:]
        for w in words where byHead[w.headword] == nil { byHead[w.headword] = w }
        let due = records.filter { $0.value.due <= now && byHead[$0.key] != nil }
            .sorted { $0.value.due < $1.value.due || ($0.value.due == $1.value.due && $0.key < $1.key) }
            .map { $0.key }

        // Never asked: (rank, when) per word — 0 a tone not known, 1 a tone heard as another.
        var fresh: [String: (rank: Int, at: Date)] = [:]
        func note(_ head: String, rank: Int, at: Date) {
            guard records[head] == nil, byHead[head] != nil, at <= now, now.timeIntervalSince(at) < window else { return }
            if let old = fresh[head], (old.rank, -old.at.timeIntervalSince1970) <= (rank, -at.timeIntervalSince1970) { return }
            fresh[head] = (rank, at)
        }
        for f in findings where f.cause == .memory || f.also == .memory {
            note(f.slip.headword, rank: 0, at: f.at)
        }
        for (head, tries) in history {
            for a in tries where (a.marks ?? []).contains(where: { $0.kind == PronunciationHistory.Mark.heardTone }) {
                note(head, rank: 1, at: a.at)
            }
        }
        let new = fresh.sorted {
            ($0.value.rank, -$0.value.at.timeIntervalSince1970, $0.key) < ($1.value.rank, -$1.value.at.timeIntervalSince1970, $1.key)
        }.map { $0.key }
        return (due + new).prefix(limit).compactMap { byHead[$0] }
    }
}

/// The records, per account, on this phone only.
@MainActor
enum ToneMemoryRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.tonememory.\(userId ?? "-")" }

    static var all: [String: ToneMemory.Record] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let records = try? JSONDecoder().decode([String: ToneMemory.Record].self, from: data) else { return [:] }
        return records
    }

    /// Notes an answer for the word.
    static func answer(_ headword: String, right: Bool, now: Date = Date()) {
        var records = all
        records[headword] = ToneMemory.answered(records[headword], right: right, now: now)
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
