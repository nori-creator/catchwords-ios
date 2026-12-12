import Foundation

/// Taiwan readings the server's tables gained on 2026-12-08 (`TW_CHARS` / `TW_WORDS` / `TW_INSTEAD` / `OWN_READINGS` in
/// server/src/lib/tw-reading.server.ts — change both together), for readings saved before: a card's own zhuyin and the
/// sentences kept on the phone (`SentenceReadings`). The mainland readings there made the gate ask for the wrong tone:
/// on Common Voice's Taiwanese speakers the tone judge heard 共識's 識 as a 4th 77 % of the time and 物質's 質 as a 2nd
/// 60 % (the readings said 2nd / 4th), and the gate stopped 69 % / 58 % of those natives (`reading_audit.py`). Checked
/// in the MOE 《重編國語辭典修訂本》: 建築 ㄐㄧㄢˋ ㄓㄨˊ, 木柵 ㄇㄨˋ ㄓㄚˋ, 共識 ㄍㄨㄥˋ ㄕˋ (no ㄕˊ; 標識 ㄅㄧㄠ ㄓˋ),
/// 物質 ㄨˋ ㄓˊ (人質 ㄖㄣˊ ㄓˋ, 質押 ㄓˋ ㄧㄚ), 價差 ㄐㄧㄚˋ ㄔㄚ, 只 ㄓˇ.
nonisolated enum TaiwanReading {
    /// Each place whose tone (and pinyin) a saved mainland reading got wrong: (place, Taiwan tone, Taiwan pinyin).
    static func fixes(_ chars: [Character], tones: [Int]) -> [(Int, Int, String)] {
        guard chars.count == tones.count else { return [] }
        var out: [(Int, Int, String)] = []
        for (i, c) in chars.enumerated() {
            let prev: Character? = i > 0 ? chars[i - 1] : nil
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            switch (c, tones[i]) {
            case ("築", 4): out.append((i, 2, "zhú")) // l10n-ignore
            case ("柵", 1): out.append((i, 4, "zhà")) // l10n-ignore
            case ("識", 2): // l10n-ignore
                out.append(prev == "標" ? (i, 4, "zhì") : (i, 4, "shì")) // l10n-ignore
            case ("質", 4) where prev != "人" && next != "押": out.append((i, 2, "zhí")) // l10n-ignore
            case ("差", 4) where prev == "價": out.append((i, 1, "chā")) // l10n-ignore
            // 只 (only) is ㄓˇ; the measure word is 隻. Simplified text has one 只 for both, and the dictionary read
            // 他只接受・只剩下 as zhī.
            case ("只", 1): out.append((i, 3, "zhǐ")) // l10n-ignore
            default: break
            }
        }
        return out
    }

    /// The other tone many Taiwanese say for a character the reading writes with `tone`, which the pass line also
    /// takes: 下載 zǎi, 直播・廣播 bō, 突然・衝突 tū. The MOE dictionary writes zài / bò / tú, and natives say both — the
    /// gate stopped 43.5 % / 39.6 % / 26.5 % of Common Voice's Taiwanese speakers on these (23 / 48 / 49 syllables,
    /// 9 / 20 / 16 speakers) and 0 / 12.5 / 4.1 % when it takes either tone (`reading_variants.py`). The readings
    /// shown stay the dictionary's.
    static func otherTone(_ char: String, tone: Int) -> Int? {
        switch (char, tone) {
        case ("載", 4): 3 // l10n-ignore
        case ("播", 4): 1 // l10n-ignore
        case ("突", 2): 1 // l10n-ignore
        default: nil
        }
    }
}
