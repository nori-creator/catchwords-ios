import Foundation

// 単語帳の語の詳しい解説 (owner 2026-11-30, server `book-deep.ts`): the core nuance and the scenes Taiwanese use the word
// in, the words it is mixed up with, and where its characters come from. Written only for words read from a page (a
// textbook's vocabulary): words caught in a photo never have them, so their sections stay off the page.

/// extras.core_nuance: what the word essentially says (beyond the one-word meaning) and when Taiwanese say it.
nonisolated struct CoreNuance: Codable, Sendable, Hashable {
    var core: String
    var scenes: [String]

    init(core: String, scenes: [String] = []) {
        self.core = core
        self.scenes = scenes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        core = ((try? c.decode(String.self, forKey: .core)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        scenes = ((try? c.decode([String].self, forKey: .scenes)) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var hasContent: Bool { !core.isEmpty }
}

/// One row of extras.word_contrasts: a word learners mix up with this one, and how they differ. The last row is the
/// headword itself (`self`), placed against the others.
nonisolated struct WordContrast: Codable, Sendable, Hashable {
    var word: String
    var pinyin: String
    var zhuyin: String
    var gloss: String
    var note: String
    var isSelf: Bool

    private enum CodingKeys: String, CodingKey {
        case word, pinyin, zhuyin, gloss, note
        case isSelf = "self"
    }

    init(word: String, pinyin: String = "", zhuyin: String = "", gloss: String = "", note: String, isSelf: Bool = false) {
        self.word = word
        self.pinyin = pinyin
        self.zhuyin = zhuyin
        self.gloss = gloss
        self.note = note
        self.isSelf = isSelf
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ k: CodingKeys) -> String {
            ((try? c.decode(String.self, forKey: k)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        word = text(.word)
        pinyin = text(.pinyin)
        zhuyin = text(.zhuyin)
        gloss = text(.gloss)
        note = text(.note)
        isSelf = (try? c.decode(Bool.self, forKey: .isSelf)) ?? false
    }
}

/// extras.char_origin: each character's original meaning and how it was made, and why together they mean this.
nonisolated struct CharOrigin: Codable, Sendable, Hashable {
    nonisolated struct Char: Codable, Sendable, Hashable {
        var char: String
        var meaning: String
        var story: String

        init(char: String, meaning: String, story: String = "") {
            self.char = char
            self.meaning = meaning
            self.story = story
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            char = ((try? c.decode(String.self, forKey: .char)) ?? "").trimmingCharacters(in: .whitespaces)
            meaning = ((try? c.decode(String.self, forKey: .meaning)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            story = ((try? c.decode(String.self, forKey: .story)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var chars: [Char]
    var why: String

    init(chars: [Char], why: String) {
        self.chars = chars
        self.why = why
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chars = ((try? c.decode([Char].self, forKey: .chars)) ?? []).filter { !$0.char.isEmpty }
        why = ((try? c.decode(String.self, forKey: .why)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool { !chars.isEmpty || !why.isEmpty }
}
