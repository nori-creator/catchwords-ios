import Foundation

/// A lesson's word quiz (the 単語 step's 小テスト): ten questions on the lesson's words — heard and written (MTC's 聽寫,
/// the characters chosen from four of the lesson's words), from the meaning to the characters, and said aloud (passed
/// by the pronunciation work's pass line: 「通じた」 is right). 80% passes the step (`CourseProgress.passMark`).
nonisolated enum CourseQuiz {
    /// One word of the lesson as the quiz asks it.
    struct Word: Equatable, Sendable {
        let id: String
        let word: String
        let pinyin: String
        let zhuyin: String
        let gloss: String
    }

    enum Kind: String, Sendable {
        /// The word heard; its characters chosen (聽寫).
        case listen
        /// The meaning read; the characters chosen.
        case meaning
        /// The characters and meaning read; the word said aloud.
        case say
    }

    struct Question: Identifiable, Equatable, Sendable {
        let id: Int
        let kind: Kind
        let word: Word
        /// The four characters to choose from (the word among them), for `listen` and `meaning`.
        let choices: [String]
    }

    static let size = 10

    /// The quiz on `words`: as many different words as it can (each word once while there are enough), listen 4,
    /// meaning 3, say 3 — or listen 6, meaning 4 where the phone cannot hear Chinese.
    static func questions(_ words: [Word], canSpeak: Bool, seed: UInt64, count: Int = size) -> [Question] {
        let usable = words.filter { !$0.word.isEmpty }
        guard !usable.isEmpty else { return [] }
        var rng = SeededRandom(seed: seed)
        var pool = usable.shuffled(using: &rng)
        while pool.count < count { pool += usable.shuffled(using: &rng) }
        let picked = Array(pool.prefix(count))
        let plan: [Kind] = canSpeak
            ? Array(repeating: .listen, count: 4) + Array(repeating: .meaning, count: 3) + Array(repeating: .say, count: 3)
            : Array(repeating: .listen, count: 6) + Array(repeating: .meaning, count: 4)
        var kinds = Array(plan.prefix(count)).shuffled(using: &rng)
        while kinds.count < count { kinds.append(.listen) }
        // A word without a meaning is not asked from its meaning.
        for i in kinds.indices where kinds[i] == .meaning && picked[i].gloss.isEmpty { kinds[i] = .listen }
        return picked.enumerated().map { i, w in
            let kind = kinds[i]
            let choices = kind == .say ? [] : ([w.word] + distractors(for: w, among: usable, count: 3, rng: &rng)).shuffled(using: &rng)
            return Question(id: i, kind: kind, word: w, choices: choices)
        }
    }

    /// Wrong choices from the lesson's other words: the ones that look most like it first (sharing a character, then the
    /// same length), so the right one is chosen by knowing it, not by its shape.
    static func distractors(for w: Word, among words: [Word], count: Int, rng: inout SeededRandom) -> [String] {
        let chars = Set(w.word)
        // In the lesson's order without repeats (a `Set` would change the order from run to run), shuffled with the
        // quiz's seed, then the closest first — ties keep the shuffled order, so one seed always gives one quiz.
        var seen: Set<String> = [w.word]
        let others = words.map(\.word).filter { seen.insert($0).inserted }
        let ranked = others.shuffled(using: &rng).enumerated().sorted { a, b in
            let ca = closeness(a.element, to: w.word, chars: chars), cb = closeness(b.element, to: w.word, chars: chars)
            return ca != cb ? ca > cb : a.offset < b.offset
        }
        return ranked.prefix(count).map(\.element)
    }

    private static func closeness(_ a: String, to word: String, chars: Set<Character>) -> Int {
        let shared = Set(a).intersection(chars).count
        let sameLength = a.count == word.count ? 1 : 0
        return shared * 2 + sameLength
    }

    /// The score out of 100.
    static func score(correct: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(correct) * 100 / Double(total)).rounded())
    }
}
