import Foundation

/// A lesson's word quiz (the 単語 step's 小テスト): ten questions on the lesson's words, every one a chunk of the word —
/// never the word alone (owner 2026-12-10: 「喜歡って発音しても覚えないし、使えない。outputで使えるような型で覚えたい。
/// 公式で覚えたい。使えない意味のない覚え方はしたくない」): the chunk chosen for its meaning with the formula in view and
/// then said, a chunk said from its meaning (the formula as the hint), and the similar words told apart in a sentence.
/// The questions are made by the review's planner (`ReviewPlan.make`) and heard through the pronunciation work's pass line
/// (「通じた」 is right, three tries). 80% passes the step (`CourseProgress.passMark`). A test, taken again until it passes:
/// nothing of it goes into the words' own review.
nonisolated enum CourseQuiz {
    static let size = 10

    /// The stage the test's questions are made at: wrong chunks one word apart (`ReviewPlan.level` .near), the formula in
    /// view as the hint for saying a chunk, two words to tell apart.
    static let stage: BookStage = .hear

    /// The ten forms: 選んで言う 4, チャンクを言う 3, 使い分け 3 (in that share for another count), never the same form twice
    /// in a row: each next one is the form with the most left that differs from the last, the seed choosing among equals.
    static func plan(count: Int = size, seed: UInt64) -> [ReviewForm] {
        guard count > 0 else { return [] }
        let base: [ReviewForm] = Array(repeating: .chooseSay, count: 4) + Array(repeating: .sayChunk, count: 3)
            + Array(repeating: .contrast, count: 3)
        var left: [ReviewForm: Int] = [:]
        for i in 0..<count { left[base[i % base.count], default: 0] += 1 }
        var rng = SeededRandom(seed: seed)
        var out: [ReviewForm] = []
        while out.count < count {
            let open = left.keys.filter { left[$0, default: 0] > 0 }
            let differ = open.filter { $0 != out.last }
            let pool = differ.isEmpty ? open : differ
            guard let most = pool.map({ left[$0, default: 0] }).max() else { break }
            // In a fixed order before the seed picks (a dictionary's order changes from run to run).
            let top = ReviewForm.allCases.filter { pool.contains($0) && left[$0, default: 0] == most }
            let pick = top[Int(rng.next() % UInt64(top.count))]
            out.append(pick)
            left[pick, default: 0] -= 1
        }
        return out
    }

    /// The form a question falls back to when its word has not the material for the planned one (使い分け needs the study
    /// pack's sentence pair): 使い分け → 選んで言う → チャンクを言う.
    static func fallbacks(_ form: ReviewForm) -> [ReviewForm] {
        switch form {
        case .contrast: [.contrast, .chooseSay, .sayChunk]
        case .chooseSay: [.chooseSay, .sayChunk]
        case .sayChunk: [.sayChunk, .chooseSay]
        default: [form, .chooseSay, .sayChunk]
        }
    }

    /// The words asked (their ids): each word once while there are enough, in the seed's order; with fewer words than
    /// questions they come round again (asked with another of their chunks), never the same word twice in a row.
    static func words(_ ids: [String], count: Int = size, seed: UInt64) -> [String] {
        var seen: Set<String> = []
        let unique = ids.filter { seen.insert($0).inserted }
        guard !unique.isEmpty, count > 0 else { return [] }
        var rng = SeededRandom(seed: seed)
        var out: [String] = []
        while out.count < count {
            var round = unique.shuffled(using: &rng)
            if round.count > 1, round.first == out.last { round.swapAt(0, 1) }
            out += round
        }
        return Array(out.prefix(count))
    }

    /// The fewest of the lesson's words that must have their chunks written before the test is given (a test on two words
    /// is not a test of the lesson).
    static func minimumReady(of total: Int) -> Int { min(total, 4) }

    /// The score out of 100.
    static func score(correct: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(correct) * 100 / Double(total)).rounded())
    }
}
