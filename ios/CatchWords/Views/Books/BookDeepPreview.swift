#if DEBUG
import SwiftUI

/// 単語帳の語の詳しい解説 for the UI previews on CI (`book-deep`): a textbook word's (刪減) chunk formulas, ニュアンス,
/// 似た語との違い and 由来, drawn with the word page's own cards — no AI, no network.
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
        core: "「削る、削減する」。決まった量や範囲（予算・人員・文字数・内容）から一部を取り除いて減らす動詞で、ニュース・公文書・学校の課題でよく使う、やや書き言葉寄りの語。",
        scenes: ["政府が来年度の予算を減らすと発表したニュースを、家族が不満そうに話す場面。",
                 "レポートが字数を超え、先生に「至少要刪減一千字」と言われて困っている学生。"])

    private static let contrasts: [WordContrast] = [
        WordContrast(word: "減少", pinyin: "jiǎn shǎo", zhuyin: "ㄐㄧㄢˇ ㄕㄠˇ", gloss: "減る・減らす",
                     note: "数や量が少なくなること全般。自然に減る時にも使う（人口減少）。"),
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
        why: "「刪」（削り取る）と「減」（量を少なくする）を重ねて、「削って量を減らす」。要らない部分を選んで取り除く感じが残っている。")

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                SectionCard(title: CardSection.coreNuance.title, icon: CardSection.coreNuance.icon) {
                    CoreNuanceBody(nuance: Self.nuance)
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
                SectionCard(title: CardSection.charOrigin.title, icon: CardSection.charOrigin.icon) {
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
