import Foundation

/// Each character's writing level for this account (④, owner 2026-11-29: 覚え具合は字ごと): a character written well
/// moves from なぞる to 始点だけ to 何も無し to 聽寫, one written badly moves back. Kept on this phone.
enum WritingLevels {
    private static func key() -> String { "writing.levels.\(SupabaseClient.shared.userId ?? "-")" }

    static func level(_ ch: Character) -> WritingLevel {
        let all = UserDefaults.standard.dictionary(forKey: key()) as? [String: Int] ?? [:]
        return all[String(ch)].flatMap(WritingLevel.init(rawValue:)) ?? .trace
    }

    /// The word's level: its least practised character (the word is written in dictation only when every character is).
    static func level(word: String) -> WritingLevel {
        word.map(level).min { $0.rawValue < $1.rawValue } ?? .trace
    }

    @discardableResult
    static func record(_ ch: Character, stars: Int) -> WritingLevel {
        var all = UserDefaults.standard.dictionary(forKey: key()) as? [String: Int] ?? [:]
        let next = level(ch).after(stars: stars)
        all[String(ch)] = next.rawValue
        UserDefaults.standard.set(all, forKey: key())
        return next
    }

    #if DEBUG
    static func set(_ ch: Character, _ level: WritingLevel) {
        var all = UserDefaults.standard.dictionary(forKey: key()) as? [String: Int] ?? [:]
        all[String(ch)] = level.rawValue
        UserDefaults.standard.set(all, forKey: key())
    }
    #endif
}
