import Foundation

/// 段4「復習で発音」(owner 2026-11-29: 「発音練習・使い方（チャンク）を声で言う・聞き分け」). A short spoken review of the
/// learner's own words, three kinds of question mixed:
/// - **写真を見て言う**: the photo and the meaning; the learner says the word (the reading stays hidden until they try).
/// - **使い方を言う**: one of the word's usage formulas (帶傘 / 撐傘…) with its translation; the learner says it.
/// - **聞き分け**: one 2-choice tone question (`ListeningDrill`), in a native voice when the lab has one.
/// Judged exactly as 発音でキャッチ (`SpeakJudge`: the native band and the phone's recognition). The prototype changes
/// no review schedule; at integration a good try counts as remembering the word.
nonisolated enum ReviewSpeak {
    /// A word of the dex as the session needs it (built from the sticker on the screen side).
    nonisolated struct Source: Sendable, Equatable {
        var stickerId: String
        var headword: String
        var zhuyin: String?
        var pinyin: String?
        var meaning: String
        /// Usage formulas that can be said: Han characters only, a reading for every block (`speakable`).
        var chunks: [Phrase]
        /// When the word's review comes due (nil: no review yet).
        var dueAt: Date?
    }

    /// A formula to say, with its reading and its translation in the reader's language.
    nonisolated struct Phrase: Sendable, Equatable {
        var text: String
        var zhuyin: String
        var pinyin: String?
        var meaning: String
    }

    nonisolated enum Kind: String, Sendable, Equatable {
        case sayWord, sayChunk, listen
    }

    nonisolated struct Item: Sendable, Equatable, Identifiable {
        var id: String
        var kind: Kind
        /// The word the item comes from (none for 聞き分け).
        var source: Source?
        /// 使い方を言う: the formula.
        var phrase: Phrase?
        /// 聞き分け: the question.
        var listening: ListeningDrill.Question?

        /// What is said and judged: the word, or the formula.
        var spoken: (text: String, zhuyin: String?, pinyin: String?)? {
            switch kind {
            case .sayWord: source.map { (text: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
            case .sayChunk: phrase.map { (text: $0.text, zhuyin: Optional($0.zhuyin), pinyin: $0.pinyin) }
            case .listen: nil
            }
        }
    }

    /// The order of the kinds in a session of eight: mostly words, a formula after every two words, a listening
    /// question in between. A formula slot falls back to a word when the word has none.
    static let pattern: [Kind] = [.sayWord, .sayWord, .sayChunk, .listen, .sayWord, .sayChunk, .sayWord, .listen]

    /// A formula the learner can say and be judged on: every block has a reading, nothing is a 〜 slot, and the whole
    /// is Han characters with one reading per character (so `WordTones.make` can cut it).
    static func speakable(_ chunk: UsageChunk) -> Phrase? {
        guard !chunk.parts.isEmpty, chunk.parts.allSatisfy({ $0.slot != true }) else { return nil }
        let text = chunk.parts.map(\.text).joined()
        guard text.count >= 2, text.count <= 6, text.allSatisfy({ WordTones.isHan(String($0)) }) else { return nil }
        let readings = chunk.parts.map(\.zhuyin)
        guard readings.allSatisfy({ ($0 ?? "").isEmpty == false }) else { return nil }
        let zhuyin = readings.compactMap { $0 }.joined(separator: " ")
        let pinyins = chunk.parts.map(\.pinyin)
        let pinyin = pinyins.allSatisfy { ($0 ?? "").isEmpty == false } ? pinyins.compactMap { $0 }.joined(separator: " ") : nil
        guard WordTones.make(headword: text, zhuyin: zhuyin, pinyin: pinyin) != nil else { return nil }
        return Phrase(text: text, zhuyin: zhuyin, pinyin: pinyin, meaning: chunk.ja)
    }

    /// Words due first (the most overdue first), then the rest newest-first as given; one item per word at most.
    static func session<G: RandomNumberGenerator>(_ words: [Source], now: Date = Date(), natives: [LabTake] = [],
                                                 stats: ListeningStats = ListeningStats(), using rng: inout G) -> [Item] {
        let due = words.filter { ($0.dueAt ?? .distantFuture) <= now }.sorted { ($0.dueAt ?? now) < ($1.dueAt ?? now) }
        let rest = words.filter { ($0.dueAt ?? .distantFuture) > now }
        var queue = due + rest
        var listening = ListeningDrill.session(count: 2, natives: natives, stats: stats, using: &rng)
        var out: [Item] = []
        for kind in pattern {
            switch kind {
            case .listen:
                guard !listening.isEmpty else { continue }
                let q = listening.removeFirst()
                out.append(Item(id: "listen-\(q.id)", kind: .listen, source: nil, phrase: nil, listening: q))
            case .sayChunk:
                if let i = queue.firstIndex(where: { !$0.chunks.isEmpty }) {
                    let w = queue.remove(at: i)
                    out.append(Item(id: "chunk-\(w.stickerId)", kind: .sayChunk, source: w, phrase: w.chunks.first, listening: nil))
                } else if !queue.isEmpty {
                    let w = queue.removeFirst()
                    out.append(Item(id: "word-\(w.stickerId)", kind: .sayWord, source: w, phrase: nil, listening: nil))
                }
            case .sayWord:
                guard !queue.isEmpty else { continue }
                let w = queue.removeFirst()
                out.append(Item(id: "word-\(w.stickerId)", kind: .sayWord, source: w, phrase: nil, listening: nil))
            }
        }
        return out
    }
}
