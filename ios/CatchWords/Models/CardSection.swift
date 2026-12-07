import Foundation
import Observation
import SwiftUI

/// Sections of the word card (target-profile.ts `sections`). Which ones exist
/// depends on the learning language — measure words only in Mandarin, articles only in English,
/// kanji and keigo only in Japanese — so a card never shows a heading that is wrong for its language.
nonisolated enum CardSection: String, CaseIterable, Codable, Identifiable, Sendable {
    case meaning
    case webImages = "web_images"
    case example
    case examplesExtra = "examples_extra"
    case usageChunks = "usage_chunks"
    case measureWords = "measure_words"
    // English
    case forms
    case countability
    case phrasalVerbs = "phrasal_verbs"
    // Japanese
    case kanjiBreakdown = "kanji_breakdown"
    case conjugation
    case politeness
    case counters
    case relatedWords = "related_words"
    case stress
    case pitchAccent = "pitch_accent"
    case pronunciationTips = "pronunciation_tips"
    case wordOrigin = "word_origin"
    case etymology
    case mnemonic
    case taiwanNote = "taiwan_note"
    case cultureNote = "culture_note"
    case japanNote = "japan_note"
    case realUsage = "real_usage"
    // 単語帳の語の詳しい解説 (owner 2026-11-30, server `book-deep.ts`): words read from a page only — a photo word never
    // has them, and an empty section is not drawn.
    case coreNuance = "core_nuance"
    // 使う場面 (owner 2026-12-01): the scenes split from ニュアンス into a section of their own, generalized and short.
    case usageScenes = "usage_scenes"
    case wordContrast = "word_contrast"
    case charOrigin = "char_origin"

    var id: String { rawValue }

    /// Sections that only look outside (links, internet pictures): nothing for the AI to write or fix.
    var isExternal: Bool { self == .realUsage || self == .webImages }

    /// The server can write this section again (`regenerateCardSection`, web card-sections.ts REGEN_SECTIONS): not
    /// 語形 (`forms`, read from the dictionary, not written by the AI), not the links and pictures from outside, and not
    /// the sections the word page no longer shows (`isRemoved`: the server writes nothing for them any more).
    var isRegenerable: Bool { !isExternal && !isRemoved && self != .forms }

    /// The sections a card in `target` can have, in the web's order (target-profile.ts).
    /// ネットの画像・追加の例文・発音のコツ・覚え方 are gone from the word page (owner 2026-10-15): the extra examples are
    /// in 「例文」 with the main one, and the page never asks the server for the others. 語源・部首 is gone too (owner
    /// 2026-10-15; the server stops writing it): no diagram, no prose. Their cases stay so a saved order or a report
    /// naming them still reads.
    static func sections(for target: String) -> [CardSection] {
        switch target {
        case "en":
            [.meaning, .example, .usageChunks, .forms, .countability, .phrasalVerbs, .relatedWords,
             .stress, .cultureNote, .realUsage]
        case "ja":
            [.meaning, .example, .usageChunks, .kanjiBreakdown, .conjugation, .politeness, .counters,
             .relatedWords, .pitchAccent, .wordOrigin, .japanNote, .realUsage]
        default:
            // 版25 (owner 2026-10-24/25, docs/word-detail-design.md §0): 「使い方チャンク」 and 「例文」 are two cards again —
            // the examples carry the number of the chunk they use.
            // 単語帳の語の詳しい解説 (2026-11-30): ニュアンス under 意味 (and 使う場面 under it, 12-01), 似た語との違い and
            // 由来 after 例文.
            [.meaning, .coreNuance, .usageScenes, .usageChunks, .example, .wordContrast, .charOrigin, .measureWords,
             .relatedWords, .taiwanNote, .realUsage]
        }
    }

    /// The textbook word's own sections (server `book-deep.ts`): written only for words read from a page.
    var isBookDeep: Bool { self == .coreNuance || self == .usageScenes || self == .wordContrast || self == .charOrigin }

    /// The short name on the page's jump chips (§0): 意味・チャンク・例文・量詞・関連語・台湾メモ・使われ方.
    func shortTitle(for target: String) -> String {
        switch self {
        case .usageChunks: L("使い方")  // the jump chip names the section it jumps to (heading 「使い方」 since 2026-11-16)
        case .relatedWords: L("関連語")
        case .realUsage: L("使われ方")
        default: title(for: target)
        }
    }

    /// No longer on the word page (`sections(for:)`).
    var isRemoved: Bool { [.webImages, .examplesExtra, .pronunciationTips, .mnemonic, .etymology].contains(self) }

    /// The title in a card of `target`'s language.
    func title(for target: String) -> String { title }

    var title: String {
        switch self {
        case .meaning: L("意味")
        case .webImages: L("ネットの画像")
        case .example: L("例文")
        case .examplesExtra: L("追加の例文")
        case .usageChunks: L("使い方")  // owner 2026-11-16 「使い方チャンクという項目の名前を 使い方に変更して」 (版25 had 「使い方チャンク」)
        case .measureWords: L("量詞")
        case .forms: L("活用")
        case .countability: L("数え方と冠詞")
        case .phrasalVerbs: L("句動詞")
        case .kanjiBreakdown: L("漢字の内訳")
        case .conjugation: L("活用（動詞・形容詞）")
        case .politeness: L("丁寧さ・敬語")
        case .counters: L("助数詞")
        case .relatedWords: L("類義語・反義語・関連語")
        case .stress: L("強く読む所")
        case .pitchAccent: L("高低アクセント")
        case .pronunciationTips: L("発音のコツ")
        case .wordOrigin: L("語種")
        case .etymology: L("語源・部首")
        case .mnemonic: L("覚え方")
        case .taiwanNote: L("台湾メモ")
        case .cultureNote: L("文化の一言")
        case .japanNote: L("日本メモ")
        case .realUsage: L("実際の使われ方")
        case .coreNuance: L("ニュアンス")
        case .usageScenes: L("使う場面")
        case .wordContrast: L("似た語との違い")
        case .charOrigin: L("由来")
        }
    }

    /// section-icon.ts, one distinct glyph per section.
    var icon: String {
        switch self {
        case .meaning: "book"
        case .example: "text.quote"
        case .examplesExtra: "text.badge.plus"
        case .usageChunks: "square.grid.2x2"
        case .measureWords: "number"
        case .forms: "arrow.triangle.branch"
        case .countability: "a.circle"
        case .phrasalVerbs: "arrow.up.right"
        case .kanjiBreakdown: "character.ja"
        case .conjugation: "arrow.triangle.branch"
        case .politeness: "hands.sparkles"
        case .counters: "number"
        case .relatedWords: "point.3.connected.trianglepath.dotted"
        case .stress: "speaker.wave.3"
        case .pitchAccent: "waveform.path"
        case .pronunciationTips: "waveform"
        case .wordOrigin: "tag"
        case .etymology: "building.columns"
        case .mnemonic: "lightbulb"
        case .taiwanNote, .cultureNote, .japanNote: "mappin"
        case .realUsage: "film"
        case .webImages: "photo.on.rectangle.angled"
        case .coreNuance: "scope"
        case .usageScenes: "bubble.left.and.bubble.right"
        case .wordContrast: "arrow.left.arrow.right"
        case .charOrigin: "scroll"
        }
    }

    /// card-prefs.ts DEFAULT_VISIBLE (2026-09-23), within the language's sections. 台湾メモ is shown, right above
    /// 実際の使われ方 (owner 2026-10-16).
    static let defaultVisibleAll: [CardSection] = [.meaning, .coreNuance, .usageScenes, .usageChunks, .example, .wordContrast,
                                                   .charOrigin, .measureWords, .relatedWords, .taiwanNote, .realUsage]

    /// Each language shows its own grammar section by default where Mandarin shows measure words:
    /// English word forms and articles, Japanese kanji, conjugation and counters.
    static func defaultVisible(for target: String) -> [CardSection] {
        switch target {
        case "en": [.meaning, .example, .usageChunks, .forms, .countability, .relatedWords, .realUsage]
        case "ja": [.meaning, .example, .usageChunks, .kanjiBreakdown, .conjugation, .counters, .relatedWords, .realUsage]
        default: defaultVisibleAll
        }
    }

    static func defaultOrder(for target: String) -> [CardSection] {
        let shown = defaultVisible(for: target)
        return shown + sections(for: target).filter { !shown.contains($0) }
    }
}

/// Per-device order + hidden set for the word card (card-prefs.ts), kept per learning language so a
/// Mandarin card's choices never hide or show sections on an English or Japanese card.
@Observable
final class CardPrefsStore {
    static let shared = CardPrefsStore()

    private(set) var order: [CardSection] = []
    private(set) var hidden: Set<CardSection> = []
    private(set) var target: String = ""

    private nonisolated struct Stored: Codable {
        var order: [String]
        var hidden: [String]
    }

    /// v6 for Taiwan Mandarin (what the app always used), its own key for the other languages.
    private var key: String { target == "zh-TW" ? "wordcard-prefs-v6" : "wordcard-prefs-v6-\(target)" }

    init() { use(NativeAPI.targetLanguage) }

    /// Switches to the sections of `target` (called whenever the card's language is known).
    func use(_ target: String) {
        guard target != self.target else { return }
        self.target = target
        let all = CardSection.sections(for: target)
        order = CardSection.defaultOrder(for: target)
        hidden = Set(all.filter { !CardSection.defaultVisible(for: target).contains($0) })
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else {
            // Nothing saved: the defaults already show 台湾メモ above 実際の使われ方, so the move is done — marked so
            // that hiding it later is not undone by the move on the next launch.
            if target == "zh-TW" { UserDefaults.standard.set(true, forKey: Self.taiwanNoteMovedKey) }
            return
        }
        let known = s.order.compactMap(CardSection.init(rawValue:)).filter { all.contains($0) }
        order = known + CardSection.defaultOrder(for: target).filter { !known.contains($0) }
        if target == "zh-TW" { order = Self.withExampleAfterChunks(order, saved: known) }
        hidden = Set(s.hidden.compactMap(CardSection.init(rawValue:)).filter { all.contains($0) })
        // A section added after the choice was saved (ネットの画像) starts the way a new card would show
        // it, not shown just because it was missing from the saved hidden list.
        let defaults = CardSection.defaultVisible(for: target)
        hidden.formUnion(all.filter { !known.contains($0) && !defaults.contains($0) })
        if target == "zh-TW", !known.contains(.coreNuance) {
            order = Self.withBookDeepPlaced(order)
            save()
        } else if target == "zh-TW", !known.contains(.usageScenes) {
            order = Self.withUsageScenesPlaced(order)
            save()
        }
        if target == "zh-TW", !UserDefaults.standard.bool(forKey: Self.taiwanNoteMovedKey) {
            UserDefaults.standard.set(true, forKey: Self.taiwanNoteMovedKey)
            (order, hidden) = Self.taiwanNoteAboveRealUsage(order: order, hidden: hidden)
            save()
        }
    }

    /// 「例文」 came back as a card of its own in 版25 (it was inside 「使い方」 from 2026-10-23): an order saved without it gets
    /// it right under 「使い方チャンク」, not at the bottom. An order that already has it keeps it where it was put.
    static func withExampleAfterChunks(_ order: [CardSection], saved: [CardSection]) -> [CardSection] {
        guard !saved.contains(.example), order.contains(.example), let chunks = order.firstIndex(of: .usageChunks) else { return order }
        var out = order.filter { $0 != .example }
        let at = out.firstIndex(of: .usageChunks).map { $0 + 1 } ?? min(chunks + 1, out.count)
        out.insert(.example, at: at)
        return out
    }

    /// The textbook word's sections (2026-11-30) in an order saved before them: ニュアンス right under 意味, 似た語との違い and
    /// 由来 right after 例文 (not at the bottom where a new section would land). Shown, like on a new card.
    static func withBookDeepPlaced(_ order: [CardSection]) -> [CardSection] {
        var out = order.filter { !$0.isBookDeep }
        let afterMeaning = out.firstIndex(of: .meaning).map { $0 + 1 } ?? 0
        out.insert(contentsOf: [.coreNuance, .usageScenes], at: min(afterMeaning, out.count))
        let anchor = out.firstIndex(of: .example) ?? out.firstIndex(of: .usageChunks) ?? out.firstIndex(of: .coreNuance) ?? 0
        out.insert(contentsOf: [.wordContrast, .charOrigin], at: min(anchor + 1, out.count))
        return out
    }

    /// 使う場面 (2026-12-01) in an order saved with the 11-30 sections: right under ニュアンス (wherever the learner put it),
    /// not at the bottom. Shown, like on a new card.
    static func withUsageScenesPlaced(_ order: [CardSection]) -> [CardSection] {
        var out = order.filter { $0 != .usageScenes }
        let at = out.firstIndex(of: .coreNuance).map { $0 + 1 } ?? out.firstIndex(of: .meaning).map { $0 + 1 } ?? 0
        out.insert(.usageScenes, at: min(at, out.count))
        return out
    }

    /// Set once the saved Mandarin choices have had 台湾メモ moved (1.0.1).
    static let taiwanNoteMovedKey = "wordcard-prefs-taiwan-note-moved"

    /// 台湾メモ shown, right above 実際の使われ方 (owner 2026-10-16): done once to a card order saved before 1.0.1 —
    /// the rest of the order and what else is hidden stay as chosen; hiding it again later is kept.
    static func taiwanNoteAboveRealUsage(order: [CardSection], hidden: Set<CardSection>) -> ([CardSection], Set<CardSection>) {
        var order = order.filter { $0 != .taiwanNote }
        let at = order.firstIndex(of: .realUsage) ?? order.endIndex
        order.insert(.taiwanNote, at: at)
        var hidden = hidden
        hidden.remove(.taiwanNote)
        return (order, hidden)
    }

    var visible: [CardSection] { order.filter { !hidden.contains($0) } }

    func isVisible(_ s: CardSection) -> Bool { !hidden.contains(s) }

    func setVisible(_ s: CardSection, _ on: Bool) {
        if on { hidden.remove(s) } else { hidden.insert(s) }
        save()
    }

    func move(from: IndexSet, to: Int) {
        order.move(fromOffsets: from, toOffset: to)
        save()
    }

    func reset() {
        order = CardSection.defaultOrder(for: target)
        hidden = Set(CardSection.sections(for: target).filter { !CardSection.defaultVisible(for: target).contains($0) })
        save()
    }

    private func save() {
        let s = Stored(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue))
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
    }
}

extension String {
    /// Written in the learning language at all (an example sentence): Han for
    /// Taiwan Mandarin, kana or kanji for Japanese, Latin letters for English.
    nonisolated func isIn(target: String) -> Bool { LanguageRules.isIn(self, target: target) }
}
