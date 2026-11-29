import Foundation

/// The learner's scores per word on this device (the coach shows how they moved). Only numbers and dates — never the
/// voice. Per account; removed with the account.
@MainActor
enum PronunciationHistory {
    nonisolated struct Attempt: Codable, Sendable, Equatable {
        let at: Date
        let score: Int
        /// The word's tones as the dictionary writes them (1–4, 5 neutral), and each syllable's score: the daily page
        /// finds the tones and tone pairs the learner finds hard from these. nil on attempts saved before 2026-11-29.
        var tones: [Int]? = nil
        var syllables: [Int]? = nil
        /// 通じる度: the phone's own recognition heard the word (false: another word; nil: not checked).
        var understood: Bool? = nil
        /// Each syllable's parts, 0–100 — what the 発音の成長 hexagon adds up (`PronunciationProfile`). nil on attempts
        /// saved before 2026-11-29 (the hexagon leaves those out).
        var parts: [Parts]? = nil
    }

    /// One syllable of a judged try, split the way the hexagon's elements are: the pitch (height and movement), the
    /// length and the loudness against the natives' band, and the breath of its stop when that was measured.
    nonisolated struct Parts: Codable, Sendable, Equatable {
        var pitch: Int
        var length: Int
        var loudness: Int
        /// 有気・無気 (段6 `ConsonantMeasure`): 100 right, 60 close, 0 wrong; nil when the syllable has no stop or it
        /// was not measured.
        var consonant: Int? = nil

        init(pitch: Int, length: Int, loudness: Int, consonant: Int? = nil) {
            self.pitch = pitch
            self.length = length
            self.loudness = loudness
            self.consonant = consonant
        }

        init(_ s: ProsodyScore.Syllable) {
            self.init(pitch: Int((50 * (s.height + s.movement)).rounded()), length: Int((100 * s.length).rounded()),
                      loudness: Int((100 * s.loudness).rounded()))
        }
    }

    private static let perWord = 30
    private static let words = 300

    nonisolated private static func key(_ userId: String?) -> String { "pron.history.\(userId ?? "-")" }

    private static func all() -> [String: [Attempt]] {
        guard let data = UserDefaults.standard.data(forKey: key(SupabaseClient.shared.userId)),
              let saved = try? JSONDecoder().decode([String: [Attempt]].self, from: data) else { return [:] }
        return saved
    }

    static func attempts(_ headword: String) -> [Attempt] { all()[headword] ?? [] }

    /// Every word's attempts (the daily page).
    static func everything() -> [String: [Attempt]] { all() }

    /// A judged try: the total, and the tones with each syllable's score.
    static func add(_ word: WordTones, score: ProsodyScore, understood: Bool? = nil) {
        add(word.headword, attempt: Attempt(at: Date(), score: score.total, tones: word.syllables.map(\.tone),
                                            syllables: score.syllables.map(\.total), understood: understood,
                                            parts: score.syllables.map { Parts($0) }))
    }

    static func add(_ headword: String, score: Int) {
        add(headword, attempt: Attempt(at: Date(), score: score))
    }

    private static func add(_ headword: String, attempt: Attempt) {
        var saved = all()
        var list = saved[headword] ?? []
        list.append(attempt)
        saved[headword] = Array(list.suffix(perWord))
        if saved.count > words {
            let oldest = saved.sorted { ($0.value.last?.at ?? .distantPast) < ($1.value.last?.at ?? .distantPast) }
            for (word, _) in oldest.prefix(saved.count - words) { saved[word] = nil }
        }
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: key(SupabaseClient.shared.userId))
        }
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId))
    }
}
