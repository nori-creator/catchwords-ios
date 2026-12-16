import Foundation

// MARK: - The learning mode's grammar (2026-12-06)
//
// Owner, 2026-12-06: 「学習モードで文法の勉強をレベル1からそのレベルごとに、勉強できるようにしたい。その例として今私が
// 勉強している文法の解説を詳しく図解とかで、MTC の授業のように詳しく解説して、アウトプットは今作っている、この単語の
// アウトプット方法、その型を使って、真似てアウトプットするっていうのを文法でもやりたい」.
//
// A grammar point is one page (ひとことで → 図で見る → 形 → 例文 → 使い方のポイント → 似た型との違い → 間違えやすい所)
// and one drill (the word drill's ① 改: わかる → まねる → 型で言う → 言い直す → 質問だけ). The shape is the server's
// (`server/src/lib/grammar-points.ts`) — the AI writes the other points in the reader's language. The five bundled points
// (`grammar-ja.json`) were written for this app: no sentence, explanation or exercise is taken from a textbook (the
// owner's textbook stays on the owner's phone — CLAUDE.md 11-27).

/// One grammar point: the page and the drill.
nonisolated struct GrammarPoint: Codable, Identifiable, Hashable, Sendable {
    let id: String
    /// The pattern as it is named (自…至今).
    let pattern: String
    let pinyin: String
    /// About which TOCFL level (an estimate).
    let level: Int
    /// "written" / "spoken" / "none".
    let register: String
    let formula: [GrammarPart]
    /// ひとことで (the reader's language, one `**…**` mark).
    let gist: String
    let diagram: GrammarDiagram?
    let diagramNote: String
    let forms: [GrammarForm]
    let examples: [GrammarExample]
    /// 使い方のポイント (`**…**` marks, one sentence each).
    let points: [String]
    let contrasts: [GrammarContrast]
    let mistakes: [GrammarMistake]
    let drill: GrammarDrill

    /// The pattern's own words (the formula's keys), in order: what a sentence must say to use the pattern.
    var keys: [String] { formula.filter { $0.kind == .key }.map(\.text) }
}

/// A piece of a formula: the pattern's word (blue), a box for what goes in, another fixed word, or a plain mark.
nonisolated struct GrammarPart: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case key, slot, word, plain }
    let text: String
    let kind: Kind
}

/// The diagram drawn by the app (not an image AI — an AI miscounts and turns arrows round). The Chinese is in `zh`, the
/// reader's language in `note` / `caption`.
nonisolated struct GrammarDiagram: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case timeline, lanes, scale, fork, becomes }

    nonisolated struct Point: Codable, Hashable, Sendable {
        let zh: String
        let note: String?
    }

    nonisolated struct Tagged: Codable, Hashable, Sendable {
        let tag: String
        let zh: String
    }

    nonisolated struct Step: Codable, Hashable, Sendable {
        let zh: String
        let note: String?
        let on: Bool
    }

    let kind: Kind
    let caption: String
    /// timeline: the start · fork: the premise · becomes: A.
    let start: Point?
    /// timeline: now · becomes: B.
    let end: Point?
    /// timeline: what goes on.
    let span: String?
    /// lanes: who.
    let who: String?
    /// lanes: the two things done at once.
    let rows: [Tagged]?
    /// scale: weakest → strongest.
    let steps: [Step]?
    /// fork: what was expected, and what happened instead.
    let expected: Tagged?
    let actual: Tagged?
}

nonisolated struct GrammarForm: Codable, Hashable, Sendable {
    let label: String
    let parts: [GrammarPart]
    let example: String
}

nonisolated struct GrammarExample: Codable, Hashable, Sendable {
    let zh: String
    /// The pattern's words in the order they stand in `zh` (drawn in the blue).
    let marks: [String]
    /// The reader's language.
    let meaning: String
}

nonisolated struct GrammarContrast: Codable, Hashable, Sendable {
    let pattern: String
    let main: Bool
    let note: String
    let example: String
}

nonisolated struct GrammarMistake: Codable, Hashable, Sendable {
    let wrong: String
    let right: String
    let why: String
}

nonisolated struct GrammarDrill: Codable, Hashable, Sendable {
    nonisolated struct Item: Codable, Hashable, Sendable {
        let zh: String
        /// 2–3 Chinese words that say what to put in (型で言う's cue).
        let cue: String
        /// The pattern's words this sentence says (the formula's keys when absent: 被列為 says 列為, not 將).
        let keys: [String]?
    }

    nonisolated struct Rephrase: Codable, Hashable, Sendable {
        /// A natural spoken sentence without the pattern.
        let from: String
        /// The same with the pattern.
        let to: String
        let keys: [String]?
    }

    nonisolated struct Question: Codable, Hashable, Sendable {
        let ask: String
        /// A model answer with the pattern.
        let answer: String
        let keys: [String]?
    }

    let items: [Item]
    let rephrase: [Rephrase]
    let questions: [Question]
}

/// The bundled points, by the reader's language. Only Japanese is written so far (the owner's): another display
/// language gets nothing rather than Japanese on its screen (docs/language-rules.md — never mix languages).
nonisolated enum GrammarBook {
    nonisolated private struct File: Decodable {
        let language: String
        let points: [GrammarPoint]
    }

    /// The points for this display language, easiest level first (empty when none are written in it).
    static func points(lang: String) -> [GrammarPoint] {
        guard let url = Bundle.main.url(forResource: "grammar-\(lang)", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }

    static func decode(_ data: Data) -> [GrammarPoint] {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.points.sorted { ($0.level, $0.pattern) < ($1.level, $1.pattern) }
    }
}

// MARK: - Did the learner say it?

/// Whether what the phone heard says the sentence (the drill's 言えた). Compared by syllables without tones — the
/// recogniser may write a homophone, and the sound was right — on the device's own transliteration
/// (`.mandarinToLatin`), so the same character always gives the same syllable on both sides.
///
/// - a sentence to repeat: the pattern's words in order, and 70% of the sentence's syllables in order (a word dropped or
///   misheard still passes; a different sentence does not);
/// - a free answer (質問だけ): the pattern's words in order, and at least 3 more syllables.
nonisolated enum DrillJudge {
    static let share = 0.7

    static func said(_ heard: String, expected: String, keys: [String]) -> Bool {
        let want = syllables(expected)
        let got = syllables(heard)
        guard !want.isEmpty, !got.isEmpty, hasKeys(got, keys) else { return false }
        return Double(commonRun(want, got)) >= Double(want.count) * share
    }

    static func answered(_ heard: String, keys: [String]) -> Bool {
        let got = syllables(heard)
        let keyCount = keys.reduce(0) { $0 + syllables($1).count }
        return hasKeys(got, keys) && got.count >= keyCount + 3
    }

    /// The pattern's words, each found after the one before.
    static func hasKeys(_ got: [String], _ keys: [String]) -> Bool {
        var from = 0
        for key in keys {
            let k = syllables(key)
            guard !k.isEmpty else { continue }
            guard let at = find(k, in: got, from: from) else { return false }
            from = at + k.count
        }
        return true
    }

    /// One toneless syllable per Han character (digits read as the Chinese digit); everything else is left out.
    static func syllables(_ text: String) -> [String] {
        var out: [String] = []
        for ch in text {
            let c: Character = digits[ch] ?? ch
            guard c.unicodeScalars.allSatisfy({ (0x3400...0x9FFF).contains($0.value) }) else { continue }
            let latin = String(c).applyingTransform(.mandarinToLatin, reverse: false) ?? String(c)
            let plain = (latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin).lowercased().filter(\.isLetter)
            if !plain.isEmpty { out.append(plain) }
        }
        return out
    }

    private static let digits: [Character: Character] = [
        "0": "零", "1": "一", "2": "二", "3": "三", "4": "四", "5": "五", "6": "六", "7": "七", "8": "八", "9": "九",  // l10n-ignore
        "０": "零", "１": "一", "２": "二", "３": "三", "４": "四", "５": "五", "６": "六", "７": "七", "８": "八", "９": "九",  // l10n-ignore
    ]

    static func find(_ needle: [String], in hay: [String], from: Int) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count, from <= hay.count - needle.count else { return nil }
        for i in from...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle { return i }
        return nil
    }

    /// The longest run of `a`'s syllables found in `b` in the same order (not necessarily side by side).
    static func commonRun(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var cur = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() {
                cur[j + 1] = x == y ? prev[j] + 1 : max(prev[j + 1], cur[j])
            }
            prev = cur
        }
        return prev[b.count]
    }
}

// MARK: - The formula over the sentence

/// Where a sentence's pieces stand under the formula's parts (the lesson's first screen, 第16版): the pattern's words
/// (from the example's `marks`, in order), what lies between them under the slot there, and the rest.
nonisolated enum GrammarAlign {
    enum Kind: Equatable {
        /// Under one of the pattern's words (its name in the formula).
        case key(String)
        /// Under a slot (its name).
        case slot(String)
        /// Not under any part (the subject before the pattern).
        case bare
    }

    struct Column: Equatable {
        let range: Range<Int>
        let kind: Kind
    }

    /// The columns, and the rest of the sentence when no slot is left for it (its own line under them). Ranges are in
    /// characters. Punctuation stays with the piece before it.
    static func cut(formula: [GrammarPart], example: GrammarExample) -> (columns: [Column], tail: Range<Int>?) {
        let chars = example.zh.map(String.init)
        let parts = formula.filter { $0.kind == .key || $0.kind == .slot }
        // The slot that stands before key i (index i) and after the last key (index keys.count).
        var slots: [Int: String] = [:]
        var k = 0
        for p in parts {
            if p.kind == .key { k += 1 } else if slots[k] == nil { slots[k] = p.text }
        }
        var places: [Range<Int>] = []
        var from = 0
        for m in example.marks {
            let word = m.map(String.init)
            guard !word.isEmpty, chars.count >= word.count, from <= chars.count - word.count,
                  let at = (from...(chars.count - word.count)).first(where: { Array(chars[$0..<($0 + word.count)]) == word })
            else { continue }
            places.append(at..<(at + word.count))
            from = at + word.count
        }
        var columns: [Column] = []
        var last = 0
        for (i, place) in places.enumerated() {
            if place.lowerBound > last {
                columns.append(Column(range: last..<place.lowerBound, kind: slots[i].map { .slot($0) } ?? .bare))
            }
            var end = place.upperBound
            while end < chars.count, isMark(chars[end]) { end += 1 }
            // The cap names the words as the sentence says them (被列為 under 將…列為, 不但沒有 under 不但不).
            columns.append(Column(range: place.lowerBound..<end, kind: .key(chars[place].joined())))
            last = end
        }
        guard last < chars.count else { return (columns, nil) }
        if let slot = slots[places.count], !places.isEmpty {
            columns.append(Column(range: last..<chars.count, kind: .slot(slot)))
            return (columns, nil)
        }
        if places.isEmpty { return ([], 0..<chars.count) }
        return (columns, last..<chars.count)
    }

    static func isMark(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
    }

    /// The part of `a` that differs from `b` (after their common start, before their common end), in characters.
    static func differing(_ a: String, _ b: String) -> (Int, Int) {
        let x = Array(a), y = Array(b)
        var p = 0
        while p < x.count, p < y.count, x[p] == y[p] { p += 1 }
        var s = 0
        while s < x.count - p, s < y.count - p, x[x.count - 1 - s] == y[y.count - 1 - s] { s += 1 }
        return (p, x.count - s)
    }
}

/// A slot's name as the learner reads it (owner 2026-12-10: 「VP A Bのデザインが分かりづらい…Vpは動詞や A Bにはもの
/// や動作…特にない場合はA Bでもいい」): grammar's short marks become the everyday word in the reader's language — VP and
/// V a 動詞, NP and N a 名詞, Adj a 形容詞 … — a number after the mark kept (VP1 → 動詞1). A name already in words, and
/// a letter alone (A, B, where the pattern names no kind for it), stays as written.
nonisolated enum SlotName {
    static func everyday(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        let mark = String(t.prefix { $0.isASCII && $0.isLetter })
        let rest = String(t.dropFirst(mark.count))
        guard !mark.isEmpty, rest.allSatisfy({ $0.isNumber }), let word = words[mark.uppercased()] else { return text }
        return word + rest
    }

    private static var words: [String: String] {
        [
            "VP": L("動詞"), "V": L("動詞"), "VO": L("動詞"), "VERB": L("動詞"),
            "NP": L("名詞"), "N": L("名詞"), "NOUN": L("名詞"),
            "ADJ": L("形容詞"), "ADJP": L("形容詞"), "VS": L("形容詞"), "SV": L("形容詞"),
            "ADV": L("副詞"), "ADVP": L("副詞"),
            "S": L("文"), "CLAUSE": L("文"),
            "NUM": L("数"), "NU": L("数"),
            "PW": L("場所"), "PLACE": L("場所"),
            "TW": L("時"), "TIME": L("時"),
        ]
    }
}

extension GrammarPart {
    /// The text drawn: a slot's everyday name (`SlotName`), anything else as written.
    var shown: String { kind == .slot ? SlotName.everyday(text) : text }
}
