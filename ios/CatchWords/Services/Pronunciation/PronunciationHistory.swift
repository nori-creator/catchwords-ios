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
        /// The parts of the score the skill chart is drawn from (0–100): 声調 (height and movement), リズム (length),
        /// 強弱 (loudness), 子音 (the stops' breath), 母音 (the vowel's tongue and lips). nil when not measured — attempts
        /// saved before 2026-11-29 evening, or a word without a stop / without a model to compare the vowels with.
        var pitch: Int? = nil
        var length: Int? = nil
        var loudness: Int? = nil
        var consonant: Int? = nil
        var vowel: Int? = nil
        /// Each syllable's parts (0–100), for the hexagon's split into 声調 and 変調・軽声 (案 A): nil on older tries.
        var parts: [Part]? = nil
        /// Where the try was said (nil before 2026-12-06).
        var source: Source? = nil
        /// The review's pass line (`SpeakGate`): nil where there is none (発音チェック, 毎日の練習).
        var passed: Bool? = nil
        /// What was off, for the learner's own analysis (`PronunciationWeakness`): the diagnosis's things to fix and, when
        /// the phone heard another word, that. nil before 2026-12-06; empty when nothing was off.
        var marks: [Mark]? = nil
    }

    /// Where a try was said (owner 2026-12-06: the review's tries are kept in the background for the analysis).
    nonisolated enum Source: String, Codable, Sendable, Equatable, CaseIterable {
        case review, preview, check, capture = "catch", daily
    }

    /// One thing that was off in a try: numbers and sound names only (never the voice).
    nonisolated struct Mark: Codable, Sendable, Equatable {
        /// A `SpeakIssue.Kind` raw value, or `heardTone` / `heardOther` (the phone heard another tone / another word).
        var kind: String
        var syllable: Int?
        /// The tone natives say on that syllable (1–4, 5 light), when the mark is on one.
        var tone: Int?
        /// The sound it is about (an initial or a final, `PhoneEar` names), for the consonant, vowel and breath marks.
        var sound: String?
        /// What it was heard as: a sound name, or the tone the phone heard (「4」).
        var heard: String?

        static let heardTone = "heardTone"
        static let heardOther = "heardOther"
    }

    nonisolated struct Part: Codable, Sendable, Equatable {
        /// 高さと動き (the pitch's height and movement), 長さ (its share and the word's speed), 強弱 (its loudness shape).
        var pitch: Int
        var length: Int
        var loudness: Int
        /// The stop's or affricate's breath (right 100, close 70, wrong 35); nil when the syllable has none. With the AI
        /// ear (`PhoneEar`), the lower of that and the consonant's sound.
        var consonant: Int?
        /// The vowel part's sound by the AI ear (`PhoneEar.score`); nil without it.
        var vowel: Int? = nil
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
                                            syllables: score.syllables.map(\.total), understood: understood))
    }

    /// A judged try with every part the skill chart uses, where it was said, the review's pass line, and what was off.
    static func add(_ word: WordTones, verdict: SpeakVerdict, source: Source? = nil, gate: SpeakGate.Check? = nil) {
        guard let attempt = attempt(word, verdict: verdict, source: source, gate: gate) else { return }
        add(word.headword, attempt: attempt)
    }

    nonisolated static func attempt(_ word: WordTones, verdict: SpeakVerdict, source: Source? = nil,
                                    gate: SpeakGate.Check? = nil, at: Date = Date()) -> Attempt? {
        guard let score = verdict.score else { return nil }
        return Attempt(at: at, score: score.total, tones: word.syllables.map(\.tone),
                       syllables: score.syllables.map(\.total), understood: verdict.understood,
                       pitch: score.pitch, length: score.length, loudness: score.loudness,
                       consonant: verdict.consonant, vowel: verdict.vowel,
                       parts: parts(score, consonants: verdict.consonants, vowels: verdict.vowels),
                       source: source, passed: gate?.passed, marks: marks(word, verdict: verdict, gate: gate))
    }

    /// The marks of a try: the diagnosis's things to fix (up to three), and what the phone heard when it was another
    /// word.
    nonisolated static func marks(_ word: WordTones, verdict: SpeakVerdict, gate: SpeakGate.Check?) -> [Mark] {
        let surface = ToneSandhi.surface(word)
        func tone(_ k: Int?) -> Int? {
            guard let k, surface.indices.contains(k) else { return nil }
            return surface[k].said
        }
        func initial(_ k: Int?) -> String? {
            guard let k, word.syllables.indices.contains(k) else { return nil }
            return PhoneEar.parts(PhoneEar.toneless(word.syllables[k].pinyin)).initial
        }
        var out: [Mark] = (verdict.diagnosis?.issues ?? []).map { issue in
            switch issue.kind {
            case .consonantSound, .vowelSound:
                Mark(kind: issue.kind.rawValue, syllable: issue.syllable, tone: tone(issue.syllable), sound: issue.wanted,
                     heard: issue.heard)
            case .breathShort, .breathLong:
                Mark(kind: issue.kind.rawValue, syllable: issue.syllable, tone: tone(issue.syllable),
                     sound: initial(issue.syllable))
            default:
                Mark(kind: issue.kind.rawValue, syllable: issue.syllable, tone: tone(issue.syllable))
            }
        }
        // A try stopped on a syllable's pitch (no recognition, or the judge clearly heard another tone) also names the
        // syllable and the tone it sounded like, so the carry-over check (`ToneCarry.observations`) knows where it broke.
        if case .pitch(let k)? = gate?.reason, let slip = gate?.slip, slip.syllable == k {
            out.append(Mark(kind: Mark.heardTone, syllable: k, tone: tone(k), heard: String(slip.heard)))
        }
        if case .otherWord(_, let k, let heardTone)? = gate?.reason {
            if let k {
                out.append(Mark(kind: Mark.heardTone, syllable: k, tone: tone(k), heard: heardTone.map(String.init)))
            } else {
                out.append(Mark(kind: Mark.heardOther))
            }
        }
        return out
    }

    /// Each syllable's parts, weighed inside the pitch as the score weighs them.
    nonisolated static func parts(_ score: ProsodyScore, consonants: [Int?], vowels: [Int?] = []) -> [Part] {
        let w = ProsodyScore.weights
        return score.syllables.enumerated().map { k, s in
            let pitch = (w.height * s.height + w.movement * s.movement) / max(w.height + w.movement, 1e-9)
            return Part(pitch: Int((100 * pitch).rounded()), length: Int((100 * s.length).rounded()),
                        loudness: Int((100 * s.loudness).rounded()),
                        consonant: consonants.indices.contains(k) ? consonants[k] : nil,
                        vowel: vowels.indices.contains(k) ? vowels[k] : nil)
        }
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
