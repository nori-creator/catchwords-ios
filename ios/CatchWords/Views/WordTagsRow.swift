import SwiftUI

/// The part of speech in everyday names (owner 2026-12-01: 「すべての単語の詳細に単語の品詞を書いて。品詞の区分は一般的な、
/// 名詞、動詞、形容詞、副詞、接続詞、助詞などでいい」「教科書の品詞の区別は使わないで、一般的な品詞の分け方して」).
///
/// Cards carry the part of speech in several spellings: the textbook's codes the server asks the AI for (N・V・Vi・V-sep・
/// Vs・Vst・Vp・Vaux・Adv・Conj・Prep・M・Ptc・Det), Japanese words (名詞・自動詞・名詞/動詞 from a page read, 状態動詞（形容詞）
/// on old cards) and English ones (noun, n.). Each is read as one everyday kind: a stative verb that describes (Vs 漂亮)
/// is an adjective, one that takes an object (Vst 喜歡), a separable verb (V-sep 睡覺) and a change verb (Vp 死) are verbs.
nonisolated enum EverydayPOS: String, CaseIterable, Sendable {
    case noun, pronoun, numeral, measure, verb, auxiliary, adjective, adverb, preposition, conjunction, particle, determiner,
         interjection

    /// Every kind named in `raw`, in its order, once each ("名詞/動詞" → noun, verb). Unknown spellings are skipped.
    static func parse(_ raw: String?) -> [EverydayPOS] {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let separators = CharacterSet(charactersIn: "/／・,、，;；|｜&＆+＋").union(.whitespacesAndNewlines)
        var out: [EverydayPOS] = []
        for piece in raw.components(separatedBy: separators) where !piece.isEmpty {
            if let kind = kind(of: piece), !out.contains(kind) { out.append(kind) }
        }
        return out
    }

    /// One spelling → its kind. The Japanese names are matched longest first (代名詞 before 名詞, 助動詞 before 動詞・助詞,
    /// 状態動詞（形容詞）/ 形容動詞 as adjectives).
    static func kind(of piece: String) -> EverydayPOS? {
        let p = piece.trimmingCharacters(in: CharacterSet(charactersIn: "()（）[]【】.。").union(.whitespaces))
        guard !p.isEmpty else { return nil }
        // Japanese and Chinese names (l10n-ignore: matching card data, not shown).
        let names: [(String, EverydayPOS)] = [
            ("代名詞", .pronoun), ("代詞", .pronoun), ("助動詞", .auxiliary), ("能願動詞", .auxiliary),  // l10n-ignore
            ("形容動詞", .adjective), ("形容詞", .adjective), ("状態動詞", .adjective), ("狀態動詞", .adjective),  // l10n-ignore
            ("数詞", .numeral), ("數詞", .numeral), ("量詞", .measure), ("助数詞", .measure),  // l10n-ignore
            ("副詞", .adverb), ("接続詞", .conjunction), ("連接詞", .conjunction), ("連詞", .conjunction),  // l10n-ignore
            ("前置詞", .preposition), ("介詞", .preposition), ("感嘆詞", .interjection), ("間投詞", .interjection),  // l10n-ignore
            ("嘆詞", .interjection), ("限定詞", .determiner), ("離合詞", .verb), ("助詞", .particle), ("動詞", .verb),  // l10n-ignore
            ("名詞", .noun),  // l10n-ignore
        ]
        // 状態動詞（形容詞） names both: the bracket says which (an adjective).
        if p.contains("形容") { return .adjective }  // l10n-ignore
        for (name, kind) in names where p.contains(name) { return kind }
        let u = p.uppercased()
        // The textbook's codes (TBCL / MTC 詞類表) and the CKIP letters some older cards used.
        switch u {
        case "N", "NA", "NB", "NC", "ND", "NG", "NOUN", "N.", "NN", "NP": return .noun
        case "NH", "PRON", "PRONOUN", "PN": return .pronoun
        case "NEU", "NUM", "NUMERAL", "NUMBER": return .numeral
        case "M", "NF", "MEASURE", "CL", "CLASSIFIER": return .measure
        case "VAUX", "AUX", "MODAL", "AUXILIARY": return .auxiliary
        case "ADV", "D", "DFA", "DFB", "ADVERB": return .adverb
        case "CONJ", "C", "CAA", "CAB", "CBA", "CBB", "CONJUNCTION": return .conjunction
        case "PREP", "P", "PREPOSITION": return .preposition
        case "PTC", "PART", "PARTICLE", "T": return .particle
        case "DET", "NEP", "NES", "DETERMINER": return .determiner
        case "I", "INTJ", "INTERJ", "INTERJECTION": return .interjection
        case "A", "ADJ", "ADJECTIVE", "VH": return .adjective
        default: break
        }
        // Vs, Vs-attr, Vs-pred, Vs-sep describe (adjectives); Vst takes an object (a verb).
        if u.hasPrefix("VST") { return .verb }
        if u.hasPrefix("VS") { return .adjective }
        if u.hasPrefix("V") { return .verb }  // V, Vi, V-sep, Vp, Vpt, Vp-sep, VERB, VA, VC…
        return nil
    }

    /// The everyday name, in the reader's language.
    var label: String {
        switch self {
        case .noun: L("名詞")
        case .pronoun: L("代名詞")
        case .numeral: L("数詞")
        case .measure: L("品詞：量詞")
        case .verb: L("動詞")
        case .auxiliary: L("助動詞")
        case .adjective: L("形容詞")
        case .adverb: L("副詞")
        case .preposition: L("前置詞")
        case .conjunction: L("接続詞")
        case .particle: L("助詞")
        case .determiner: L("限定詞")
        case .interjection: L("感嘆詞")
        }
    }

    /// The colour of the same kind in the chunks under it (名詞 blue, 動詞 red, 形容詞 green, 副詞 gold, the glue grey).
    @MainActor var ink: Color {
        switch self {
        case .noun, .pronoun, .numeral, .measure: ChunkKind.noun.ink
        case .verb, .auxiliary: ChunkKind.verb.ink
        case .adjective: ChunkKind.stative.ink
        case .adverb: ChunkKind.adverb.ink
        case .preposition, .conjunction, .particle, .determiner, .interjection: ChunkKind.particle.ink
        }
    }
}

/// Under the headword: its part of speech in everyday names, and 書き言葉 / 話し言葉 when the word leans to one (owner
/// 2026-12-01: 「どちらでもない場合は書かなくていい」 — `register` "none", or nothing yet on an older card, shows nothing).
struct WordTagsRow: View {
    let partOfSpeech: String?
    let register: String?

    private var kinds: [EverydayPOS] { EverydayPOS.parse(partOfSpeech) }

    private var registerLabel: String? {
        switch register {
        case "written": L("書き言葉")
        case "spoken": L("話し言葉")
        default: nil
        }
    }

    var body: some View {
        if !kinds.isEmpty || registerLabel != nil {
            HStack(spacing: 6) {
                ForEach(kinds, id: \.self) { k in
                    Text(k.label)
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(k.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(k.ink.opacity(0.12), in: Capsule())
                }
                if let registerLabel {
                    Text(registerLabel)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.foreground.opacity(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Theme.secondary, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("detail.tags")
        }
    }
}
