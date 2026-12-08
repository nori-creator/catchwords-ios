import Foundation

/// Two real Taiwanese voices, a woman's and a man's, for the one-syllable words of the listening sets
/// (`ListeningDrill.sets`): 全字庫's careful syllable recordings (數位發展部，CNS11643中文標準交換碼全字庫網站,
/// 政府資料開放授權條款－第1版 — named under the listening screens, as the licence asks). Bundled as
/// `Resources/Pronunciation/ReferenceVoices/<F|M>_<syllable>.mp3`, 77 files, about 1.2 MB.
///
/// Hearing several talkers is what made tone training work and carry over to new voices (Wang, Spence, Jongman &
/// Sereno 1999; across 32 studies, several talkers trained best — JSLHR 2025 network meta-analysis). Until 2026-12-08
/// the sets had only the AI voice. The woman's 溫 (wēn) is left out: the tone judge hears its end rise as a 2nd
/// (`tools/pronunciation-lab`, 2026-12-08); the other 77 are as labelled (some 2nds dip first and some 3rds stay low —
/// the variety of Taiwanese speech the training is for).
nonisolated enum ReferenceVoices {
    /// 全字庫's speakers: the file names' first letter.
    static let speakers = ["F", "M"]

    /// 全字庫's file name for a one-syllable choice: its pinyin without tone marks (ü as v), then the tone's digit
    /// (none for the 1st tone). nil for words of more than one syllable.
    static func syllable(_ c: ListeningDrill.Choice) -> String? {
        guard c.tones.count == 1, let tone = c.tones.first, (1...5).contains(tone) else { return nil }
        let base = plain(c.pinyin)
        guard !base.isEmpty, base.unicodeScalars.allSatisfy({ (97...122).contains($0.value) }) else { return nil }
        return base + (tone == 1 ? "" : String(tone))
    }

    static func url(_ c: ListeningDrill.Choice, speaker: String, bundle: Bundle = .main) -> URL? {
        guard let s = syllable(c) else { return nil }
        return bundle.url(forResource: "\(speaker)_\(s)", withExtension: "mp3")
    }

    /// Pinyin as 全字庫 names it: lower case, ü as v, tone marks taken off.
    static func plain(_ pinyin: String) -> String {
        var s = pinyin.lowercased()
        for u in ["ǖ", "ǘ", "ǚ", "ǜ", "ü"] { s = s.replacingOccurrences(of: u, with: "v") }
        return s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .filter { !$0.isWhitespace }
    }

    /// The voice for the n-th question that can be in any voice: the AI voice, the woman, the man, in turn — the
    /// AI voice where that recording is not bundled.
    static func turn(_ n: Int, for c: ListeningDrill.Choice,
                     has: (ListeningDrill.Choice, String) -> Bool = { ReferenceVoices.url($0, speaker: $1) != nil })
        -> ListeningDrill.Voice {
        let k = n % (speakers.count + 1)
        guard k > 0 else { return .ai }
        let speaker = speakers[k - 1]
        return has(c, speaker) ? .reference(speaker) : .ai
    }
}
