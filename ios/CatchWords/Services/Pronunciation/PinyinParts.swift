import Foundation

/// A pinyin syllable cut into its initial (聲母) and final (韻母), tone marks removed: 「zhuāng」→ zh + uang. The
/// articulation pages read what the mouth should do from these (the consonant's breath, the vowel's tongue and lips).
nonisolated struct PinyinParts: Sendable, Equatable {
    var initial: String
    var final: String

    /// How the initial is made (the breath the learner can see and hear).
    var kind: ConsonantMeasure.Kind {
        switch initial {
        case "p", "t", "k", "q", "ch", "c": .aspirated
        case "b", "d", "g", "j", "zh", "z": .unaspirated
        case "f", "s", "sh", "x", "h": .fricative
        case "m", "n", "l", "r": .sonorant
        default: .noInitial
        }
    }

    private static let initials = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x",
                                   "r", "z", "c", "s", "y", "w"]

    /// nil for an empty string. y and w are spelling, not consonants: 「yuè」 is the final üe, 「wǒ」 uo.
    static func parse(_ pinyin: String) -> PinyinParts? {
        var s = pinyin.lowercased().trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: "u:", with: "ü").replacingOccurrences(of: "v", with: "ü")
        let bare = String(s.map { plain($0) }).filter { $0.isLetter }
        guard !bare.isEmpty else { return nil }
        let initial = initials.first { bare.hasPrefix($0) } ?? ""
        var final = String(bare.dropFirst(initial.count))
        switch initial {
        case "y":
            if final.hasPrefix("u") { final = "ü" + final.dropFirst() } // yu, yue, yuan, yun
            else if final == "i" || final.hasPrefix("in") || final.hasPrefix("ing") { /* yi, yin, ying */ }
            else { final = "i" + final } // ya → ia, ye → ie, you → iou
            return PinyinParts(initial: "", final: final == "iou" ? "iu" : final)
        case "w":
            if final != "u" { final = "u" + final } // wo → uo, wai → uai
            return PinyinParts(initial: "", final: final)
        case "j", "q", "x":
            if final.hasPrefix("u") { final = "ü" + final.dropFirst() } // ju, que, xun: written u, said ü
        default:
            break
        }
        return PinyinParts(initial: initial, final: final)
    }

    /// The vowel whose mouth shape the final is held in longest (its nucleus): 「uang」→ a, 「iu」→ o, 「ü」→ ü.
    var nucleus: MouthVowel? {
        switch final {
        case "a", "ia", "ua", "ai", "uai", "ao", "iao", "an", "ian", "uan", "ang", "iang", "uang": return .a
        case "o", "uo", "ou", "iu", "ong", "iong": return .o
        case "e", "ie", "üe", "ei", "ui", "en", "eng", "uen", "un": return .e
        case "i", "in", "ing": return ["zh", "ch", "sh", "r", "z", "c", "s"].contains(initial) ? nil : .i
        case "u": return .u
        case "ü", "ün", "üan": return .ü
        default: return nil
        }
    }

    /// Tone marks off: ā → a, ǖ → ü.
    private static func plain(_ c: Character) -> Character {
        switch c {
        case "ā", "á", "ǎ", "à": "a"
        case "ē", "é", "ě", "è": "e"
        case "ī", "í", "ǐ", "ì": "i"
        case "ō", "ó", "ǒ", "ò": "o"
        case "ū", "ú", "ǔ", "ù": "u"
        case "ǖ", "ǘ", "ǚ", "ǜ", "ü": "ü"
        default: c
        }
    }
}
