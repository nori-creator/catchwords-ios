import SwiftUI

// 単語帳の語の詳しい解説 (owner 2026-11-30, server `book-deep.ts`; the model: the Gemini notes the owner studies MTC
// with — コアとなる意味・ニュアンス / よく使う基本の形 / 台湾人が最も使う状況と感情 / 知っておきたい似た単語との違い, and a new 由来).
// The cards sit inside the word page's `SectionCard`, in its grey-box style.

/// A chunk's formula over the chunk (非 [名詞], 除非 [条件]，否則 [結果]): the fixed words in the learning language (the
/// headword blue), each slot a small tinted capsule naming what goes there in the reader's language. One line; it
/// shrinks to fit rather than wrap.
struct ChunkFormulaLine: View {
    let formula: [FormulaPart]
    let headword: String
    @Environment(\.pageTextScale) private var pageTextScale

    var body: some View {
        let scale = CGFloat(pageTextScale)
        ViewThatFits(in: .horizontal) {
            line(size: 17 * scale)
            line(size: 15 * scale)
            line(size: 13 * scale)
            line(size: 11 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(formula.map(\.text).joined(separator: " "))
    }

    private func line(size: CGFloat) -> some View {
        HStack(spacing: size * 0.3) {
            ForEach(Array(formula.enumerated()), id: \.offset) { _, p in
                if p.slot {
                    Text(p.text)  // lang-ok: the reader's language (server formula slot label)
                        .font(.system(size: size * 0.82, weight: .semibold))
                        .foregroundStyle(Theme.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, size * 0.5)
                        .padding(.vertical, size * 0.16)
                        .background(Theme.primary.opacity(0.1), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])))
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

/// 「ニュアンス」: the core meaning and nuance, then the scenes Taiwanese say it in (each with who, where, and the feeling).
struct CoreNuanceBody: View {
    let nuance: CoreNuance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SentenceRows(text: nuance.core)
            if !nuance.scenes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("台湾の人が使う場面"))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.muted)
                    ForEach(Array(nuance.scenes.enumerated()), id: \.offset) { _, scene in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "bubble.left.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.primary.opacity(0.7))
                                .accessibilityHidden(true)
                            Text(scene)  // lang-ok: reader-language prose (server core_nuance.scenes)
                                .scaledFont(size: 15)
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
    }
}

/// 「似た語との違い」: each word learners mix this one up with — its reading, short meaning and the difference — and last
/// the word itself, tinted, set against them.
struct WordContrastBody: View {
    let items: [WordContrast]
    @Environment(\.pageTextScale) private var pageTextScale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, c in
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

/// 「由来」: each character large, with its original meaning and how it was made; then why together they mean this.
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
                    SentenceRows(text: origin.why)
                }
                .padding(.top, 2)
            }
        }
    }
}
