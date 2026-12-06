import SwiftUI

// 単語帳の語の詳しい解説 (owner 2026-11-30, server `book-deep.ts`; the model: the Gemini notes the owner studies MTC
// with — コアとなる意味・ニュアンス / よく使う基本の形 / 台湾人が最も使う状況と感情 / 知っておきたい似た単語との違い, and a new 由来).
// The cards sit inside the word page's `SectionCard`, in its grey-box style.

/// A chunk's formula over the chunk (非 ＋ [名詞], 除非 ＋ [条件] ＋ 否則 ＋ [結果]): the fixed words in the learning language
/// (the headword blue), each slot a small tinted capsule naming what goes there in the reader's language, and ＋ between the
/// parts like the chunk under it (owner 2026-12-01: 「青い文字の公式の部分 ＋とか使って公式として書いて。また点線ではなく、線で
/// 囲って」 — the slots had a dashed edge, which on this page means a word that can be swapped). One line; it shrinks to fit
/// rather than wrap.
struct ChunkFormulaLine: View {
    let formula: [FormulaPart]
    let headword: String
    @Environment(\.pageTextScale) private var pageTextScale

    /// The parts as the formula shows them: a fixed part loses the comma it carried (「，否則」 → 否則 — the ＋ joins them now).
    static func shownParts(_ formula: [FormulaPart]) -> [FormulaPart] {
        let edge = CharacterSet(charactersIn: "，,、。；;：:").union(.whitespaces)
        return formula.compactMap { p in
            let text = p.slot ? p.text.trimmingCharacters(in: .whitespaces) : p.text.trimmingCharacters(in: edge)
            return text.isEmpty ? nil : FormulaPart(text: text, slot: p.slot)
        }
    }

    var body: some View {
        let scale = CGFloat(pageTextScale)
        let parts = Self.shownParts(formula)
        ViewThatFits(in: .horizontal) {
            line(parts, size: 17 * scale)
            line(parts, size: 15 * scale)
            line(parts, size: 13 * scale)
            line(parts, size: 11 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map(\.text).joined(separator: " + "))
    }

    private func line(_ parts: [FormulaPart], size: CGFloat) -> some View {
        HStack(spacing: size * 0.22) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 {
                    Text(verbatim: "＋")
                        .font(.system(size: size * 0.78, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .accessibilityHidden(true)
                }
                if p.slot {
                    Text(p.text)  // lang-ok: the reader's language (server formula slot label)
                        .font(.system(size: size * 0.82, weight: .semibold))
                        .foregroundStyle(Theme.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, size * 0.5)
                        .padding(.vertical, size * 0.16)
                        .background(Theme.primary.opacity(0.1), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.primary.opacity(0.55), lineWidth: 1))
                } else {
                    Text(p.text)
                        .font(.system(size: size, weight: .bold))
                        .foregroundStyle(p.text.contains(headword) || headword.contains(p.text) ? Theme.primary : Theme.foreground)
                        .lineLimit(1)
                        .fixedSize()
                        .taiwanGlyphs(for: p.text)
                }
            }
        }
        .fixedSize()
    }
}

/// 「ニュアンス」: what the one-word meaning does not carry (owner 2026-12-01: 「意味だけでは伝わらない細かいニュアンス」). The
/// scenes are their own section now (`UsageScenesBody`); the 11-30 cards' scenes inside the nuance are not drawn.
struct CoreNuanceBody: View {
    let nuance: CoreNuance

    /// Written as 台湾メモ is (owner 2026-12-02: 「台湾メモのようにすべての文の下に下線を引いて。いま真ん中しか線引かれてない」):
    /// a rule under every line, the marked words in blue.
    var body: some View {
        RuledMemo(text: nuance.core)
    }
}

/// 「使う場面」 (owner 2026-12-01: 「ネイティブが日常生活でこの単語を最も使う場面、状況、感情を一般化して」): a few short lines,
/// the most common first, in the grey box of the page's other lists.
struct UsageScenesBody: View {
    let scenes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.primary.opacity(0.75))
                        .accessibilityHidden(true)
                    Text(scene)  // lang-ok: reader-language prose (server usage_scenes)
                        .scaledFont(size: 16, weight: .medium)
                        .foregroundStyle(Theme.foreground)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.secondary, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// 「似た語との違い」: the word itself first, tinted (owner 2026-12-01: 「一番上に該当の単語を配置して」 — the 11-30 cards have
/// it last), then each word learners mix it up with — its reading, short meaning and how it differs.
struct WordContrastBody: View {
    let items: [WordContrast]
    @Environment(\.pageTextScale) private var pageTextScale

    /// The headword's row first, the others in the server's order.
    static func ordered(_ items: [WordContrast]) -> [WordContrast] {
        items.filter(\.isSelf) + items.filter { !$0.isSelf }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.ordered(items).enumerated()), id: \.offset) { _, c in
                row(c)
            }
        }
    }

    private func row(_ c: WordContrast) -> some View {
        let size = 22 * CGFloat(pageTextScale)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .hanCenter, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    word(c, size: size)
                    word(c, size: size * 0.85)
                    word(c, size: size * 0.7)
                }
                .layoutPriority(1)
                if !c.gloss.isEmpty {
                    Text(c.gloss)  // lang-ok: reader-language gloss (server word_contrasts)
                        .scaledFont(size: 15, weight: .medium)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                DetailSpeakButton(text: c.word, style: .small)
            }
            Text(c.note)  // lang-ok: reader-language prose (server word_contrasts)
                .scaledFont(size: 14.5)
                .foregroundStyle(c.isSelf ? Theme.foreground : Theme.muted)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.isSelf ? Theme.primary.opacity(0.08) : Theme.secondary, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            if c.isSelf {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.primary.opacity(0.35), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func word(_ c: WordContrast, size: CGFloat) -> some View {
        RubyWord(text: c.word, zhuyin: c.zhuyin.isEmpty ? nil : c.zhuyin, pinyin: c.pinyin.isEmpty ? nil : c.pinyin,
                 size: size, weight: .bold, color: c.isSelf ? Theme.primary : Theme.foreground)
    }
}

/// 「由来」: each character large, with its original meaning and how it was made; then why together they mean this, written
/// like 台湾メモ — a ruled line under every line and the words to remember marked (owner 2026-12-01).
struct CharOriginBody: View {
    let origin: CharOrigin
    @Environment(\.pageTextScale) private var pageTextScale

    var body: some View {
        let scale = CGFloat(pageTextScale)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(origin.chars.enumerated()), id: \.offset) { _, c in
                HStack(alignment: .top, spacing: 14) {
                    Text(c.char)
                        .font(.system(size: 34 * scale, weight: .bold))
                        .foregroundStyle(Theme.foreground)
                        .taiwanGlyphs()
                        .frame(width: 58 * scale, height: 58 * scale)
                        .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 4) {
                        if !c.meaning.isEmpty {
                            Text(c.meaning)  // lang-ok: reader-language prose (server char_origin)
                                .scaledFont(size: 16, weight: .bold)
                                .foregroundStyle(Theme.foreground)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !c.story.isEmpty {
                            Text(c.story)  // lang-ok: reader-language prose (server char_origin)
                                .scaledFont(size: 14.5)
                                .foregroundStyle(Theme.muted)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.secondary, in: .rect(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
            }
            if !origin.why.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("なぜこの意味になるか"), systemImage: "arrow.triangle.merge")
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.primary)
                    RuledMemo(text: origin.why)
                }
                .padding(.top, 2)
            }
        }
    }
}
