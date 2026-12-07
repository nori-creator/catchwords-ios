import Foundation

/// One consonant (声母) or vowel part (韻母) of a word said on purpose as another, for the lab (段0): the same word, the
/// same tones, one sound changed — the mistake a learner makes. Natives record these so the consonant and vowel judges
/// are measured on Taiwanese voices and on the same word, not on another word that happens to have the other sound.
nonisolated struct SoundChange: Codable, Sendable, Hashable {
    enum Part: String, Codable, Sendable { case initial, final }
    /// Which syllable of the word (0-based).
    var syllable: Int
    var part: Part
    /// The part as pinyin spells it in a dictionary of parts: 「zh」→「z」, 「ü」→「u」, 「eng」→「en」.
    var from: String
    var to: String
}

nonisolated enum SoundChangePlan {
    /// The consonant swaps learners from Japan make most, in the order to ask them: the breath pairs first (Japanese
    /// tells p/b apart by voicing, Mandarin by breath), then the curled tongue, then r/l, n/l and f/h.
    static let initials: [(String, [String])] = [
        ("p", ["b"]), ("t", ["d"]), ("k", ["g"]), ("q", ["j"]), ("ch", ["zh", "c"]), ("c", ["z", "ch"]),
        ("b", ["p"]), ("d", ["t"]), ("g", ["k"]), ("j", ["q"]), ("zh", ["z", "ch"]), ("z", ["zh", "c"]),
        ("sh", ["s"]), ("s", ["sh"]), ("r", ["l"]), ("l", ["r", "n"]), ("n", ["l"]), ("f", ["h"]), ("h", ["f"]),
    ]
    /// The vowel swaps: ü said as u or i, e [ɤ] as o, -n and -ng mixed, ou and uo mixed.
    static let finals: [(String, [String])] = [
        ("ü", ["u", "i"]), ("üe", ["ie"]), ("üan", ["ian"]), ("ün", ["in"]), ("e", ["o"]),
        ("eng", ["en"]), ("en", ["eng"]), ("ing", ["in"]), ("in", ["ing"]), ("ang", ["an"]), ("an", ["ang"]),
        ("iang", ["ian"]), ("ian", ["iang"]), ("uang", ["uan"]), ("uan", ["uang"]), ("ou", ["uo"]), ("uo", ["ou"]),
        ("ong", ["eng"]),
    ]

    private static let initialList = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q",
                                      "x", "r", "z", "c", "s"]
    private static let buzz: Set<String> = ["zh", "ch", "sh", "r", "z", "c", "s"]
    private static let palatal: Set<String> = ["j", "q", "x"]
    /// y / w spellings → the final they write.
    private static let glide: [String: String] = [
        "yi": "i", "ya": "ia", "ye": "ie", "yao": "iao", "you": "iu", "yan": "ian", "yin": "in", "yang": "iang",
        "ying": "ing", "yong": "iong", "yu": "ü", "yue": "üe", "yuan": "üan", "yun": "ün",
        "wu": "u", "wa": "ua", "wo": "uo", "wai": "uai", "wei": "ui", "wan": "uan", "wen": "un", "wang": "uang",
        "weng": "ueng",
    ]
    private static let unglide: [String: String] = Dictionary(glide.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

    /// A toneless pinyin syllable → (initial, final): nil initial for none, 「-i」 for the buzzed i of zhi/si, ü for
    /// the u written after j/q/x.
    static func split(_ base: String) -> (initial: String?, final: String) {
        if let f = glide[base] { return (nil, f) }
        guard let ini = initialList.first(where: { base.hasPrefix($0) }) else { return (nil, base) }
        var fin = String(base.dropFirst(ini.count))
        if palatal.contains(ini), fin.hasPrefix("u") { fin = "ü" + fin.dropFirst() }
        if fin == "i", buzz.contains(ini) { fin = "-i" }
        return (ini, fin)
    }

    /// (initial, final) → the pinyin spelling, nil when Mandarin has no such syllable.
    static func compose(_ initial: String?, _ final: String) -> String? {
        let base: String
        if let ini = initial {
            if final == "-i" {
                guard buzz.contains(ini) else { return nil }
                base = ini + "i"
            } else if palatal.contains(ini) {
                guard final.hasPrefix("ü") || final.hasPrefix("i") else { return nil }
                base = ini + final.replacingOccurrences(of: "ü", with: "u")
            } else {
                if final == "i", buzz.contains(ini) { return nil }
                base = ini + final
            }
        } else {
            guard final != "-i" else { return nil }
            base = unglide[final] ?? final
        }
        return PinyinZhuyin.zhuyin(base: base, tone: 1) == nil ? nil : base
    }

    /// The word's syllables from its zhuyin (nil when it does not give `count` syllables).
    static func syllables(_ zhuyin: String?, count: Int) -> [PinyinZhuyin.Syllable]? {
        guard let zhuyin, let s = PinyinZhuyin.parseZhuyin(zhuyin, want: count), s.count == count else { return nil }
        return s
    }

    /// Every change worth recording, consonants first, each syllable in turn, in the order of the tables.
    static func variants(zhuyin: String?, count: Int) -> [SoundChange] {
        guard let syl = syllables(zhuyin, count: count) else { return [] }
        var out: [SoundChange] = []
        for (from, tos) in initials {
            for (i, s) in syl.enumerated() {
                let (ini, fin) = split(s.base)
                guard ini == from else { continue }
                for to in tos where compose(to, fin) != nil {
                    // The buzzed i stays a buzzed i (zhi → zi), never another vowel.
                    if fin == "-i", !buzz.contains(to) { continue }
                    out.append(SoundChange(syllable: i, part: .initial, from: from, to: to))
                }
            }
        }
        for (from, tos) in finals {
            for (i, s) in syl.enumerated() {
                let (ini, fin) = split(s.base)
                guard fin == from else { continue }
                for to in tos where compose(ini, to) != nil {
                    out.append(SoundChange(syllable: i, part: .final, from: from, to: to))
                }
            }
        }
        return out
    }

    /// The next change this speaker has not recorded for the word (round-robin once all are done).
    static func next(zhuyin: String?, count: Int, recorded: [SoundChange], skipping: SoundChange? = nil) -> SoundChange? {
        let all = variants(zhuyin: zhuyin, count: count)
        guard !all.isEmpty else { return nil }
        let done = recorded + (skipping.map { [$0] } ?? [])
        if let fresh = all.first(where: { !done.contains($0) }) { return fresh }
        let counts = all.map { v in done.filter { $0 == v }.count }
        return all[counts.indices.min(by: { counts[$0] < counts[$1] }) ?? 0]
    }

    /// The changed syllable's spelling, before and after (no tone mark), nil when it cannot be built.
    static func bases(zhuyin: String?, count: Int, change: SoundChange) -> (from: String, to: String, tone: Int)? {
        guard let syl = syllables(zhuyin, count: count), syl.indices.contains(change.syllable) else { return nil }
        let s = syl[change.syllable]
        let (ini, fin) = split(s.base)
        let to: String?
        switch change.part {
        case .initial: to = ini == change.from ? compose(change.to, fin) : nil
        case .final: to = fin == change.from ? compose(ini, change.to) : nil
        }
        guard let to else { return nil }
        return (s.base, to, s.tone)
    }

    /// 「知」を zī で（正しくは zhī）: the changed syllable as pinyin, before and after.
    static func line(_ headword: String, zhuyin: String?, count: Int, change: SoundChange) -> String? {
        guard let b = bases(zhuyin: zhuyin, count: count, change: change) else { return nil }
        let chars = headword.map(String.init)
        let char = chars.indices.contains(change.syllable) ? chars[change.syllable] : headword
        let to = PinyinZhuyin.marked(base: b.to, tone: b.tone), from = PinyinZhuyin.marked(base: b.from, tone: b.tone)
        return L("「\(char)」を \(to) で（正しくは \(from)）")
    }

    /// The word's zhuyin with the change made: 「ㄓ ㄉㄠˋ」 + zh→z on 知 → 「ㄗ ㄉㄠˋ」.
    static func zhuyin(_ zhuyin: String?, count: Int, change: SoundChange) -> String? {
        guard let syl = syllables(zhuyin, count: count),
              let b = bases(zhuyin: zhuyin, count: count, change: change) else { return nil }
        let parts = syl.enumerated().map { i, s in
            PinyinZhuyin.zhuyin(base: i == change.syllable ? b.to : s.base, tone: s.tone)
        }
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }.joined(separator: " ")
    }
}

nonisolated extension LabTake {
    /// What the speaker was asked to say: the word's own zhuyin, with the changed tones, or with the changed sound.
    var saidZhuyin: String? {
        if let sound { return SoundChangePlan.zhuyin(zhuyin, count: correctTones.count, change: sound) }
        return WrongTonePlan.zhuyin(zhuyin, tones: saidTones)
    }
}
