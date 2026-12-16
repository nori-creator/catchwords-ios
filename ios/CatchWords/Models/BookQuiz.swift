import NaturalLanguage
import SwiftUI

/// The wordbook review's stages (owner 2026-11-29: 段で自動で変わる出し方と段の色). A word climbs as its review interval
/// grows (the app's spaced repetition as it is): 段1 見て分かる the day it was added, 段2 聞いて分かる from a day, 段3 言える
/// from 3 days, 段4 書ける from a week, 段5 使える from 3 weeks.
nonisolated enum BookStage: Int, CaseIterable, Sendable, Comparable {
    case see = 1, hear, say, write, use

    static func < (a: BookStage, b: BookStage) -> Bool { a.rawValue < b.rawValue }

    /// The stage of a word: from its interval, one easier when it is half forgotten (memory under 70 %: a question it
    /// cannot recall teaches nothing).
    static func of(intervalDays: Int, reviewed: Bool, memory: Int?) -> BookStage {
        guard reviewed else { return .see }
        let base: BookStage = switch intervalDays {
        case ..<1: .see
        case 1..<3: .hear
        case 3..<7: .say
        case 7..<21: .write
        default: .use
        }
        if let memory, memory < 70 { return base.easier }
        return base
    }

    var easier: BookStage { BookStage(rawValue: max(1, rawValue - 1)) ?? .see }

    var name: String {
        switch self {
        case .see: L("見て分かる")
        case .hear: L("聞いて分かる")
        case .say: L("言える")
        case .write: L("書ける")
        case .use: L("使える")
        }
    }

    /// The stage's colour (drawn on the main actor, like every colour of the app).
    @MainActor var color: Color {
        switch self {
        case .see: Color(hex: 0x1F6FEB)
        case .hear: Color(hex: 0x6E56CF)
        case .say: Color(hex: 0xD9572B)
        case .write: Color(hex: 0x12875B)
        case .use: Color(hex: 0xB23C74)
        }
    }
}

/// The question's form.
nonisolated enum BookQuizKind: String, Sendable, Equatable {
    /// 段1: the meaning → four words.
    case meaningToWord
    /// 段2: hear the word → four meanings.
    case listenMeaning
    /// 段2: each syllable's tone.
    case tone
    /// 段3: the meaning → say the word (on-device speech recognition).
    case say
    /// 段3 when speaking is off (今は話せない) or its share is used: say it in the head, then turn the card and mark it.
    case sayInHead
    /// 段3: a sentence with the word missing → four words.
    case cloze
    /// 段4: write the word by finger (④), each character at its own level, or in 聽寫 once every character is.
    case write
    /// 段4 when writing is off (今は書けない) or its share is used: hear the word → four words of the same length.
    case listenWord
    /// 段5: the example sentence's pieces put back in order.
    case order

    /// Spoken questions: at most 3 in a round; written ones at most 2; never two heavy ones in a row.
    var isSpoken: Bool { self == .say }
    var isWritten: Bool { self == .write }
    var isHeavy: Bool { self == .say || self == .order || self == .write }
    /// Answered by producing the word (said, written, put in order, said in the head): graded as recall, which lengthens
    /// the next interval more than a choice does (srs.ts: 難しい形で正解した時ほど間隔を長く).
    var isRecall: Bool { self == .say || self == .sayInHead || self == .write || self == .order }

    var ask: String {
        switch self {
        case .meaningToWord: L("意味から字を選ぶ")
        case .listenMeaning: L("聞いて、意味を選ぶ")
        case .tone: L("声調を選ぶ")
        case .say: L("中国語で言ってみよう")
        case .sayInHead: L("心の中で言ってから、めくる")
        case .cloze: L("空いている所に入る語は？")
        case .write: L("書いてみよう")
        case .listenWord: L("聞いて、字を選ぶ")
        case .order: L("並べて文にする")
        }
    }
}

/// A word the round may ask, with what the planner needs to know about it.
nonisolated struct BookQuizWord: Sendable, Equatable {
    let stickerId: String
    let headword: String
    let zhuyin: String
    let meaning: String
    /// An example sentence with the word in it (the cloze and the order questions), when its explanation is written.
    let sentence: String?
    let intervalDays: Int
    /// Reviewed at least once (else a new word).
    let reviewed: Bool
    let memory: Int?
    let dueAt: Date?
    /// Its place in its book (new words come in the book's order: the textbook's).
    let order: Int
}

nonisolated struct BookQuizItem: Sendable, Equatable, Identifiable {
    let id: String
    let word: BookQuizWord
    let stage: BookStage
    let kind: BookQuizKind
    /// Asked again in this round after a wrong answer.
    var again = false
}

nonisolated enum BookQuizPlan {
    static let roundSize = 10
    static let maxSpoken = 3
    static let maxWritten = 2

    /// New words a day for a day's study time (owner's first question): about 0.6 a minute — the reviews they bring come
    /// to about ten times as many questions a day (Anki's manual), about 10 s each.
    static func newPerDay(minutes: Int) -> Int { max(1, Int((Double(max(1, minutes)) * 0.6).rounded())) }

    /// New words today with a 聽寫 day coming: enough to meet every word once by two days before it, at most twice the
    /// usual number.
    static func newToday(minutes: Int, unseen: Int, daysToExam: Int?) -> Int {
        let usual = newPerDay(minutes: minutes)
        guard let days = daysToExam, unseen > 0 else { return usual }
        let room = max(1, days - 2)
        let needed = Int((Double(unseen) / Double(room)).rounded(.up))
        return min(usual * 2, max(usual, needed))
    }

    /// The round: words due first (the most overdue first), then new words in their book's order, at most `limit`.
    static func pick(_ words: [BookQuizWord], newLeft: Int, limit: Int = roundSize, now: Date = Date()) -> [BookQuizWord] {
        let due = words.filter { $0.reviewed && ($0.dueAt ?? .distantPast) <= now }
            .sorted { ($0.dueAt ?? .distantPast) < ($1.dueAt ?? .distantPast) }
        let fresh = words.filter { !$0.reviewed }.sorted { $0.order < $1.order }.prefix(max(0, newLeft))
        return Array((due + fresh).prefix(limit))
    }

    /// Each word's question: its stage's form, kept light — at most three spoken, no two heavy ones in a row — and the
    /// form the learner can do now (`canSpeak`: not 今は話せない and the phone can recognise speech).
    static func items(_ words: [BookQuizWord], canSpeak: Bool, canWrite: Bool = true, seed: Int) -> [BookQuizItem] {
        var out: [BookQuizItem] = []
        var spoken = 0
        var written = 0
        for (i, w) in words.enumerated() {
            let stage = BookStage.of(intervalDays: w.intervalDays, reviewed: w.reviewed, memory: w.memory)
            let lastHeavy = out.last?.kind.isHeavy ?? false
            let kind = kindFor(w, stage: stage, canSpeak: canSpeak && spoken < maxSpoken && !lastHeavy,
                               canWrite: canWrite && written < maxWritten && !lastHeavy,
                               heavyOK: !lastHeavy, flip: (seed &+ i) % 2 == 0)
            if kind.isSpoken { spoken += 1 }
            if kind.isWritten { written += 1 }
            out.append(BookQuizItem(id: "\(w.stickerId)-\(i)", word: w, stage: stage, kind: kind))
        }
        return out
    }

    static func kindFor(_ w: BookQuizWord, stage: BookStage, canSpeak: Bool, canWrite: Bool = false, heavyOK: Bool,
                        flip: Bool) -> BookQuizKind {
        let hasSentence = sentenceHolds(w)
        let tones = !Tones.of(zhuyin: w.zhuyin).isEmpty
        switch stage {
        case .see:
            return .meaningToWord
        case .hear:
            return flip && tones ? .tone : .listenMeaning
        case .say:
            if canSpeak && (!flip || !hasSentence) { return .say }
            if hasSentence { return .cloze }
            return .sayInHead
        case .write:
            return canWrite ? .write : .listenWord
        case .use:
            if heavyOK, hasSentence, OrderPieces.split(w.sentence ?? "", keeping: w.headword).count >= 3 { return .order }
            if hasSentence { return .cloze }
            return canSpeak ? .say : .sayInHead
        }
    }

    static func sentenceHolds(_ w: BookQuizWord) -> Bool {
        guard let s = w.sentence, !s.isEmpty else { return false }
        return s.contains(w.headword)
    }

    /// The same word asked again three questions later, one stage easier, after a wrong answer.
    static func again(_ item: BookQuizItem, canSpeak: Bool, at index: Int) -> BookQuizItem {
        let stage = item.stage.easier
        let kind = kindFor(item.word, stage: stage, canSpeak: canSpeak && !item.kind.isSpoken, canWrite: false, heavyOK: false,
                           flip: index % 2 == 0)
        return BookQuizItem(id: item.word.stickerId + "-again-\(index)", word: item.word, stage: stage, kind: kind, again: true)
    }

    /// Three wrong choices from `pool`, nearest first: the same length, then any. Never the answer itself.
    static func distractors(answer: String, pool: [String], count: Int = 3, seed: Int) -> [String] {
        var seen: Set<String> = [answer]
        let clean = pool.filter { !$0.isEmpty && seen.insert($0).inserted }
        let same = clean.filter { $0.count == answer.count }
        let other = clean.filter { $0.count != answer.count }
        let shuffled = rotate(same, by: seed) + rotate(other, by: seed)
        return Array(shuffled.prefix(count))
    }

    /// A stable shuffle for a seed (the same round draws the same choices if the screen is drawn again).
    static func rotate<T>(_ a: [T], by seed: Int) -> [T] {
        guard !a.isEmpty else { return a }
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed))
        return a.shuffled(using: &rng)
    }
}

/// Tones read from zhuyin: ˊ 2, ˇ 3, ˋ 4, ˙ light (0), none 1.
nonisolated enum Tones {
    static func of(zhuyin: String) -> [Int] {
        let syllables = (ZhuyinLayout.normalized(zhuyin) ?? zhuyin).split(whereSeparator: { $0 == " " || $0 == "\u{3000}" })
        return syllables.compactMap { s -> Int? in
            guard s.unicodeScalars.contains(where: { (0x3105...0x312F).contains($0.value) || (0x31A0...0x31BF).contains($0.value) })
            else { return nil }
            if s.contains("˙") { return 0 }
            if s.contains("ˊ") { return 2 }
            if s.contains("ˇ") { return 3 }
            if s.contains("ˋ") { return 4 }
            return 1
        }
    }

    static let marks = ["˙", "ˉ", "ˊ", "ˇ", "ˋ"]
}

/// The example sentence cut into pieces for the order question: the word itself stays one piece, the rest is cut into
/// words (the system's Chinese word breaker); punctuation is dropped.
nonisolated enum OrderPieces {
    /// The sentence with only its letters and numbers (every punctuation mark, symbol and space out: 《》 …… “” — ‧ %
    /// too). The pieces and the answer are both compared in this form, so a mark the word splitter drops never makes a
    /// right order wrong.
    static func bare(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber, .nonspacingMark, .spacingMark, .enclosingMark:
                return true
            default:
                return false
            }
        }))
    }

    static func split(_ sentence: String, keeping word: String) -> [String] {
        let s = bare(sentence)
        guard !s.isEmpty else { return [] }
        var pieces: [String] = []
        var rest = Substring(s)
        while !rest.isEmpty {
            if let r = rest.range(of: word) {
                pieces += words(String(rest[rest.startIndex..<r.lowerBound]))
                pieces.append(word)
                rest = rest[r.upperBound...]
            } else {
                pieces += words(String(rest))
                rest = ""
            }
        }
        // Too many pieces is a puzzle, not a review: neighbours are joined until there are six at most.
        while pieces.count > 6 {
            // The shortest pair of neighbours, neither of them the word itself.
            var best: Int?
            var bestLength = Int.max
            for i in 0..<(pieces.count - 1) where pieces[i] != word && pieces[i + 1] != word {
                let length: Int = pieces[i].count + pieces[i + 1].count
                if length < bestLength {
                    bestLength = length
                    best = i
                }
            }
            guard let i = best else { break }
            pieces[i] += pieces[i + 1]
            pieces.remove(at: i + 1)
        }
        return pieces
    }

    static func words(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let tok = NLTokenizerBox(text)
        return tok.tokens.map(bare).filter { !$0.isEmpty }
    }
}

/// A seeded generator (choices and forms stay the same for a round).
nonisolated struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// The system's word breaker for Traditional Chinese.
nonisolated struct NLTokenizerBox {
    let tokens: [String]

    init(_ text: String) {
        let t = NLTokenizer(unit: .word)
        t.setLanguage(.traditionalChinese)
        t.string = text
        var out: [String] = []
        t.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            out.append(String(text[r]))
            return true
        }
        tokens = out.isEmpty ? [text] : out
    }
}
