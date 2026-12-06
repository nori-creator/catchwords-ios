#if DEBUG
import SwiftUI

/// 単語帳の語の詳しい解説 for the UI previews on CI (`book-deep`): a textbook word's (刪減) part of speech and 書き言葉 under
/// the word, ニュアンス, 使う場面, chunk formulas, 似た語との違い and 由来, drawn with the word page's own cards — no AI, no network
/// (the 12-01 layout: everyday part-of-speech names, scenes split from the nuance, the word itself first, the why ruled).
struct BookDeepPreview: View {
    /// `book-deep-lower`: the page scrolled to its end (似た語との違い・由来).
    var lower = false

    private static let chunks: [UsageChunk] = [
        UsageChunk(parts: [ChunkPart(text: "刪減", pos: "V", pinyin: "shān jiǎn", zhuyin: "ㄕㄢ ㄐㄧㄢˇ"),
                           ChunkPart(text: "預算", pos: "N", slot: true, ja: "予算",
                                     alts: [ChunkAlt(text: "人員", ja: "人員"), ChunkAlt(text: "經費", ja: "経費")],
                                     pinyin: "yù suàn", zhuyin: "ㄩˋ ㄙㄨㄢˋ")],
                   ja: "予算を削減する", note: "後ろに減らす物を置く。公的な文で多い。",
                   formula: [FormulaPart(text: "刪減"), FormulaPart(text: "名詞（予算・人員）", slot: true)]),
        UsageChunk(parts: [ChunkPart(text: "經費", pos: "N", slot: true, ja: "経費", pinyin: "jīng fèi", zhuyin: "ㄐㄧㄥ ㄈㄟˋ"),
                           ChunkPart(text: "被", pos: "P", pinyin: "bèi", zhuyin: "ㄅㄟˋ"),
                           ChunkPart(text: "刪減", pos: "V", pinyin: "shān jiǎn", zhuyin: "ㄕㄢ ㄐㄧㄢˇ")],
                   ja: "経費が削減される", note: "減らされた側から言う時。",
                   formula: [FormulaPart(text: "名詞", slot: true), FormulaPart(text: "被刪減")]),
    ]

    private static let nuance = CoreNuance(
        core: "全体から要らない所を選んで削り取る感じがあり、自然に減るのではなく、誰かが意図して減らす時に使う。減らされる側には不満が残ることが多い。")

    private static let scenes = ["予算や人を減らす話をする時", "長すぎる文章を短くしたい時", "計画や中身を見直して小さくする時"]

    private static let contrasts: [WordContrast] = [
        WordContrast(word: "減少", pinyin: "jiǎn shǎo", zhuyin: "ㄐㄧㄢˇ ㄕㄠˇ", gloss: "減る・減らす",
                     note: "数や量が少なくなること全般で、自然に減る時にも使う（人口減少）。刪減より口語でも使う。"),
        WordContrast(word: "削減", pinyin: "xuē jiǎn", zhuyin: "ㄒㄩㄝ ㄐㄧㄢˇ", gloss: "削減する",
                     note: "ほぼ同じ。予算・費用を大きく切り詰める時に多く、少し書き言葉。"),
        WordContrast(word: "刪除", pinyin: "shān chú", zhuyin: "ㄕㄢ ㄔㄨˊ", gloss: "削除する",
                     note: "データ・文字・項目を丸ごと消すこと。一部を減らすのではなく、なくしてしまう。"),
        WordContrast(word: "刪減", pinyin: "shān jiǎn", zhuyin: "ㄕㄢ ㄐㄧㄢˇ", gloss: "削減する",
                     note: "予算・人員・文章などから、一部を意図して削って量を減らすこと。削る側（人・組織）が主語になる。",
                     isSelf: true),
    ]

    private static let origin = CharOrigin(
        chars: [CharOrigin.Char(char: "刪", meaning: "削り取る",
                                story: "冊（竹の札を綴った書物）と刂（刀）。竹の札に書いた字を刀で削って直すことから。"),
                CharOrigin.Char(char: "減", meaning: "少なくなる",
                                story: "形声文字。氵（水）が意味を、咸が音を表す。もとは水が減ることを表したとされる。")],
        why: "「刪」（削り取る）と「減」（量を少なくする）を重ねて、**削って量を減らす**という意味になった。竹の札の字を刀で削った刪の名残で、**要らない部分を選んで取り除く**感じが今も残っている。")

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    RubyWord(text: "刪減", zhuyin: "ㄕㄢ ㄐㄧㄢˇ", pinyin: "shān jiǎn", size: 38, weight: .heavy)
                    WordTagsRow(partOfSpeech: "V", register: "written")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.border, lineWidth: 1))
                SectionCard(title: CardSection.coreNuance.title, icon: CardSection.coreNuance.icon) {
                    CoreNuanceBody(nuance: Self.nuance)
                }
                SectionCard(title: CardSection.usageScenes.title, icon: CardSection.usageScenes.icon) {
                    UsageScenesBody(scenes: Self.scenes)
                }
                SectionCard(title: CardSection.usageChunks.title, icon: CardSection.usageChunks.icon, supportsLayerEffects: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(Self.chunks.enumerated()), id: \.offset) { i, c in
                            VStack(alignment: .leading, spacing: 6) {
                                if let f = c.formula {
                                    ChunkFormulaLine(formula: f, headword: "刪減").padding(.leading, 34).padding(.top, 2)
                                }
                                ChunkLineView(chunk: c, headword: "刪減", target: "zh-TW", number: i + 1)
                            }
                            .padding(.vertical, 10)
                            .padding(.leading, 8)
                            .padding(.trailing, 12)
                            .background(Theme.secondary, in: .rect(cornerRadius: 18, style: .continuous))
                        }
                    }
                }
                SectionCard(title: CardSection.wordContrast.title, icon: CardSection.wordContrast.icon) {
                    WordContrastBody(items: Self.contrasts)
                }
                SectionCard(title: CardSection.charOrigin.title, icon: CardSection.charOrigin.icon, supportsLayerEffects: false) {
                    CharOriginBody(origin: Self.origin)
                }
            }
            .padding(16)
            .environment(\.pageTextScale, 1)
        }
        .defaultScrollAnchor(lower ? .bottom : .top)
        .background(Theme.background.ignoresSafeArea())
    }
}
#endif
