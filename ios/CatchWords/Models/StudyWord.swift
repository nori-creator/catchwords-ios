import SwiftUI
import UIKit

// 単語帳の予習・復習 (owner 2026-12-06: 「まず単語帳の予習、復習機能を仕上げたい」). What the study screens need of one word of
// a wordbook, read once from the card the word page draws (the explanation in the reader's language, its band's chunks).

/// One wordbook word as the study screens see it.
struct StudyWord: Identifiable, Equatable {
    let id: String
    let headword: String
    let zhuyin: String
    let pinyin: String
    /// The meaning in the reader's language (`ReaderLanguage.shown`).
    let meaning: String
    let kinds: [EverydayPOS]
    /// The part of speech as the card stores it (the word page's tags read it).
    let partOfSpeech: String?
    /// 書き言葉 / 話し言葉 (`register`), nil when it leans to neither.
    let register: String?
    /// The nuance (`core_nuance.core`), its key words between `**`.
    let nuance: String?
    /// The way natives use it most (the first usage pattern's chunk, else the first chunk).
    let chunk: UsageChunk?
    /// The chunks with a formula (the drills and the review are built on them), most used first.
    let formulaChunks: [UsageChunk]
    /// Each formula chunk's example sentence, when the card has one that says it (`usage_patterns[].example`).
    let examples: [String: PatternExample]
    let contrasts: [WordContrast]
    let extras: WordExtras?
    /// Its place in its book (the textbook's order).
    let order: Int

    /// The words of these books in the textbook's order (each word once), skipping those not loaded or deleted.
    @MainActor
    static func words(_ books: [Book], dex: DexStore) -> [StudyWord] {
        var seen: Set<String> = []
        var out: [StudyWord] = []
        for (b, book) in books.enumerated() {
            for (i, e) in book.ordered.enumerated() where seen.insert(e.stickerId).inserted {
                guard let s = dex.current(e.stickerId), let w = s.word, !dex.bookWordsDeleted.contains(s.id) else { continue }
                out.append(make(id: s.id, word: w, order: b * 100_000 + i))
            }
        }
        return out
    }

    static func make(id: String, word w: Word, order: Int) -> StudyWord {
        let x = w.extras
        let patterns = (x?.usagePatterns ?? []).filter(\.hasContent)
        let chunks = patterns.map(\.chunk).filter { !$0.parts.isEmpty } + (x?.usageChunks ?? [])
        var formula: [UsageChunk] = []
        var examples: [String: PatternExample] = [:]
        for c in chunks where c.formula != nil && !formula.contains(where: { $0.text == c.text }) {
            formula.append(c)
        }
        for p in patterns where !p.example.zh.isEmpty && examples[p.chunk.text] == nil {
            examples[p.chunk.text] = p.example
        }
        let register: String? = switch x?.wordRegister {
        case "written", "spoken": x?.wordRegister
        default: nil
        }
        let nuance = x?.coreNuance?.core.trimmingCharacters(in: .whitespacesAndNewlines)
        return StudyWord(
            id: id, headword: w.headword, zhuyin: w.readingZhuyin ?? "", pinyin: w.pinyin ?? "",
            meaning: ReaderLanguage.shown(w.meaningJa), kinds: EverydayPOS.parse(w.partOfSpeech), partOfSpeech: w.partOfSpeech,
            register: register,
            nuance: (nuance?.isEmpty ?? true) ? nil : nuance,
            chunk: chunks.first, formulaChunks: formula, examples: examples,
            contrasts: (x?.wordContrasts ?? []).filter { !$0.word.isEmpty },
            extras: x, order: order)
    }

    static func == (a: StudyWord, b: StudyWord) -> Bool { a.id == b.id && a.headword == b.headword && a.meaning == b.meaning }
}

// MARK: - The ground under a word

/// The colour a word stands on in the fast preview (第8版): the picture's own colour, deepened until white on it is 7:1
/// or more (WCAG's AAA for any size); a word with no picture takes the colour of its part of speech, deepened the same way.
nonisolated enum StudyGround {
    /// White's contrast on a colour (WCAG 2): 1.05 / (L + 0.05).
    static func contrastWithWhite(_ c: (r: Double, g: Double, b: Double)) -> Double {
        1.05 / (luminance(c) + 0.05)
    }

    static func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    /// Darker in steps until white on it reaches `ratio`.
    static func deepened(_ c: (r: Double, g: Double, b: Double), ratio: Double = 7) -> (r: Double, g: Double, b: Double) {
        var x = c
        var n = 0
        while contrastWithWhite(x) < ratio && n < 60 {
            x = (x.r * 0.94, x.g * 0.94, x.b * 0.94)
            n += 1
        }
        return x
    }

    /// The picture's colour: the average of its pixels weighted to the colourful ones (a grey wall does not win over the
    /// red cup in front of it), taken from a 24 × 24 copy.
    static func colour(of image: UIImage) -> (r: Double, g: Double, b: Double)? {
        guard let cg = image.cgImage else { return nil }
        let side = 24
        var px = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &px, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        var sum = (r: 0.0, g: 0.0, b: 0.0)
        var weight = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.5 else { continue }
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            let mx = max(r, g, b), mn = min(r, g, b)
            let w = 0.15 + (mx == 0 ? 0 : (mx - mn) / mx)
            sum = (sum.r + r * w, sum.g + g * w, sum.b + b * w)
            weight += w
        }
        guard weight > 0 else { return nil }
        return (sum.r / weight, sum.g / weight, sum.b / weight)
    }

    static func ground(of image: UIImage) -> UIColor? {
        guard let c = colour(of: image) else { return nil }
        let d = deepened(c)
        return UIColor(red: d.r, green: d.g, blue: d.b, alpha: 1)
    }

    /// The colour of a word with no picture: its part of speech's colour, deep enough for white.
    static func ground(for kind: EverydayPOS?) -> UIColor {
        let base: (r: Double, g: Double, b: Double) = switch kind {
        case .verb, .auxiliary: (0.80, 0.20, 0.16)
        case .adjective: (0.16, 0.55, 0.30)
        case .adverb: (0.55, 0.47, 0.16)
        case .preposition, .conjunction, .particle, .determiner, .interjection: (0.36, 0.42, 0.50)
        default: (0.0, 0.34, 0.66)
        }
        let d = deepened(base)
        return UIColor(red: d.r, green: d.g, blue: d.b, alpha: 1)
    }
}
