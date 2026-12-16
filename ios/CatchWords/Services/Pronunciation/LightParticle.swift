import Foundation

/// 得 after a verb (跑得很快 pǎo de, 看得見, 看得到) and 地 after a manner word (高興地笑, 慢慢地走) are said light — the
/// Taiwan dictionary writes ˙ㄉㄜ. The dictionary the server read sentences with wrote dé / dì there until 2026-12-08
/// (about half of Common Voice's 得 read dé), and readings kept on the phone (`SentenceReadings`' cache) or written on a
/// card can still say so. A spoken answer up to 6 syllables has every tone checked (`SpeakGate`): with dé it asked for a
/// 2nd where the learner rightly said a light de. `WordTones.make` makes these light.
///
/// The same characters as `fixContext` in server/src/lib/sentence-readings.server.ts — change both together. A 得 that
/// is part of a word (取得, 值得, 不得, 不可多得), after a subject, adverb or modal (他得到, 會得到), or before a character
/// that makes a word with it (得到, 得獎, 得知, 得失) keeps dé — except 「看得到」「看得出來」 after a verb. A 地 keeps dì
/// unless the two characters before it are a listed manner word or a doubled one (土地, 地方, 草地, 一般地鐵 keep it).
nonisolated enum LightParticle {
    static let de: Character = "得" // l10n-ignore
    static let di: Character = "地" // l10n-ignore

    private static func set(_ s: String) -> Set<Character> { Set(s) }
    /// 「得」 after these is děi (我得走了) — the server's DEI_BEFORE.
    static let deiBefore = set("我你他她它們也就還都那") // l10n-ignore
    static let wordBefore = set("取獲值値難心贏使免只不所既求習覓奪博搏自深") // l10n-ignore
    static let wordAfter = set("到了過分獎病意出知罪福失志寵逞助票標勝救益手體當宜力以悉主") // l10n-ignore
    static let modalBefore = set("會能可要將才已曾沒但應該") // l10n-ignore
    static let potentialVerb = set("看做用查收找聽買拿吃喝辦想猜等借租碰遇見感摸趕賺搶寫說讀學考打接拍認分笑哭走跑跳飛") // l10n-ignore
    static let adverbBefore: Set<String> = Set((
        "高興 開心 認真 努力 仔細 小心 大聲 小聲 輕聲 低聲 安靜 冷靜 平靜 勇敢 誠懇 熱烈 熱情 沉默 不斷 不停 有效 直接 " + // l10n-ignore
        "間接 簡單 簡要 清楚 明顯 突然 一步 一點 主動 積極 耐心 細心 專心 用心 盡情 拼命 拚命 很快 飛快 迅速 快速 順利 " + // l10n-ignore
        "成功 正確 準確 適當 充分 逐漸 逐步 不覺 意外 驚訝 生氣 難過 興奮 緊張 激動 溫柔 輕鬆 隨意 隨便 一樣 同樣 特別 " + // l10n-ignore
        "公開 完全 徹底 及時 盡快 微微 稍微 一再 反覆 重複 詳細 具體 客觀 主觀 合理 有意 無意 意識 堅定 堅決 果斷 傷心 " + // l10n-ignore
        "難受 害羞 好奇 滿意 失望 熱心 痛快 準時 自動 細緻 了然 止盡 思索 拘束 經意 一昧 一味 默默 悄悄 偷偷 漸漸 緩緩" // l10n-ignore
    ).split(separator: " ").map(String.init))

    /// The places of a light 得 / 地 written with a full tone (2 / 4): these should be read light.
    static func places(_ chars: [Character], tones: [Int]) -> [Int] {
        guard chars.count == tones.count else { return [] }
        let isHan = { (i: Int) in chars.indices.contains(i) && WordTones.isHan(String(chars[i])) }
        return chars.indices.filter { i in
            guard i > 0, isHan(i - 1) else { return false }
            let prev = chars[i - 1]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if chars[i] == de, tones[i] == 2 {
                if deiBefore.contains(prev) || wordBefore.contains(prev) || modalBefore.contains(prev) { return false }
                if i >= 2, chars[i - 2] == "可", prev == "多" { return false } // l10n-ignore — 不可多得
                guard let next, wordAfter.contains(next) else { return true }
                return (next == "到" || next == "出") && potentialVerb.contains(prev) // l10n-ignore
            }
            if chars[i] == di, tones[i] == 4, i >= 2 {
                return chars[i - 2] == prev || adverbBefore.contains(String([chars[i - 2], prev]))
            }
            return false
        }
    }
}
