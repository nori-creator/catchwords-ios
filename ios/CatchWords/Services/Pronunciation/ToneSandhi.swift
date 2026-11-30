import Foundation

/// 変調: how a word's tones are said, from the tones the Taiwan dictionary writes (教育部 writes each character's own
/// tone: 水餃 ㄕㄨㄟˇ ㄐㄧㄠˇ, 一樣 ㄧ ㄧㄤˋ, 不要 ㄅㄨˋ ㄧㄠˋ). Natives say:
/// - **3声＋3声**: every third tone but the last of a run is said as a second (水餃 → 2-3, 展覽館 → 2-2-3).
/// - **一**: before a 4th (or a neutral) tone it is said 2nd (一樣 yíyàng, 一個), before 1st/2nd/3rd it is said 4th
///   (一天 yìtiān, 一起 yìqǐ); at the end of the word, after 第 or a number, and in dates it keeps the 1st (統一, 第一,
///   十一, 一月).
/// - **不**: before a 4th tone it is said 2nd (不要 búyào); otherwise 4th.
/// The native recordings and the AI voice already say it this way — the rule is what the screen tells the learner when
/// the band rises where the dictionary says 3 (or 一 is not level), so the number on the card and the shape of the band
/// agree.
nonisolated enum ToneSandhi {
    nonisolated enum Change: String, Sendable, Equatable {
        case thirdBeforeThird
        case yi
        case bu
    }

    nonisolated struct Syllable: Sendable, Equatable {
        /// The dictionary's tone.
        var written: Int
        /// The tone as natives say it in this word.
        var said: Int
        /// Why they differ (nil when they don't).
        var change: Change?
    }

    static let yi: Character = "一" // l10n-ignore
    static let bu: Character = "不" // l10n-ignore
    static let numberChars: Set<Character> = ["零", "〇", "二", "兩", "三", "四", "五", "六", "七", "八", "九", "十", "百", "千", "萬", "億", "第"] // l10n-ignore
    /// After 一, these make a date or an ordinal reading where 一 keeps its own tone (一月 yīyuè, 一號 yīhào).
    static let dateChars: Set<Character> = ["月", "號", "日"] // l10n-ignore

    static func surface(_ chars: [Character], tones: [Int]) -> [Syllable] {
        guard chars.count == tones.count else { return tones.map { Syllable(written: $0, said: $0, change: nil) } }
        var out = tones.map { Syllable(written: $0, said: $0, change: nil) }
        // 一 and 不 first: they depend on the written tone after them.
        for i in chars.indices {
            let next = i + 1 < tones.count ? tones[i + 1] : nil
            if chars[i] == yi {
                guard let next else { continue }
                if i > 0, numberChars.contains(chars[i - 1]) { continue }
                if dateChars.contains(chars[i + 1]) { continue }
                let said = (next == 4 || next == 5) ? 2 : 4
                if said != tones[i] { out[i] = Syllable(written: tones[i], said: said, change: .yi) }
            } else if chars[i] == bu, tones[i] == 4, next == 4 {
                out[i] = Syllable(written: 4, said: 2, change: .bu)
            }
        }
        // 3-3: on the tones as said so far, every third but the last of a run.
        let base = out.map(\.said)
        for i in base.indices.dropLast() where base[i] == 3 && base[i + 1] == 3 {
            out[i] = Syllable(written: out[i].written, said: 2, change: .thirdBeforeThird)
        }
        return out
    }

    static func surface(_ word: WordTones) -> [Syllable] {
        surface(word.syllables.map { $0.char.first ?? " " }, tones: word.syllables.map(\.tone))
    }

    /// Only the tones as said.
    static func saidTones(_ headword: String, tones: [Int]) -> [Int] {
        surface(Array(headword), tones: tones).map(\.said)
    }
}
