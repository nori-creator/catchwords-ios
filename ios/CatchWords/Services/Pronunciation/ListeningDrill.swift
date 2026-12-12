import Foundation

/// 段2「聞き分け」(owner 2026-11-29: 復習で…聞き分ける). Hear a word, pick which of the readings that differ only in
/// tone it was — perception first, because learners who cannot hear a tone contrast cannot aim at it. Built on high
/// variability phonetic training (HVPT): natural words, several voices, immediate feedback. Trained this way, American
/// learners identified Mandarin tones 21 % better and the gain carried over to new words and new voices (Wang, Spence,
/// Jongman & Sereno 1999); across 32 studies, several talkers trained best (JSLHR 2025 network meta-analysis). The
/// voices here: for the fixed sets of real words, the app's AI voice and two real Taiwanese voices in turn
/// (`ReferenceVoices`, 全字庫); and every native recorded in 発音ラボ (their right and changed readings of one word are
/// exactly such a set).
///
/// Pure: the sets, the questions and the learner's confusion counts. Playing is the screen's job.
nonisolated enum ListeningDrill {
    /// One reading to choose: the characters (what the AI voice reads), its readings and tones.
    nonisolated struct Choice: Sendable, Equatable, Hashable {
        var text: String
        var zhuyin: String
        var pinyin: String
        var tones: [Int]
    }

    /// Real words that differ only in tone, readings from the Ministry of Education's dictionary (Taiwan). Characters
    /// with another common reading are left out (燕 can be yān, 熟 is shóu in Taiwan), so the AI voice says what is
    /// written.
    nonisolated struct ToneSet: Sendable, Equatable {
        var id: String
        var choices: [Choice]
    }

    nonisolated enum Voice: Sendable, Equatable, Hashable {
        case ai
        /// A native's lab recording (its id and the speaker's code).
        case native(UUID, String)
        /// 全字庫's recording of a one-syllable word (`ReferenceVoices`: "F" the woman, "M" the man).
        case reference(String)
    }

    nonisolated struct Question: Sendable, Equatable, Identifiable {
        var id: String
        var setId: String
        var choices: [Choice]
        var answer: Int
        var voice: Voice
        var correct: Choice { choices[answer] }
    }

    static func choice(_ text: String, _ zhuyin: String, _ pinyin: String) -> Choice {
        let n = text.count
        let tones = PinyinZhuyin.parseZhuyin(zhuyin, want: n)?.map(\.tone) ?? []
        return Choice(text: text, zhuyin: zhuyin, pinyin: pinyin, tones: tones)
    }

    static let sets: [ToneSet] = [
        ToneSet(id: "ma", choices: [choice("媽", "ㄇㄚ", "mā"), choice("麻", "ㄇㄚˊ", "má"), // l10n-ignore
                                    choice("馬", "ㄇㄚˇ", "mǎ"), choice("罵", "ㄇㄚˋ", "mà")]), // l10n-ignore
        ToneSet(id: "ba", choices: [choice("八", "ㄅㄚ", "bā"), choice("拔", "ㄅㄚˊ", "bá"), // l10n-ignore
                                    choice("把", "ㄅㄚˇ", "bǎ"), choice("爸", "ㄅㄚˋ", "bà")]), // l10n-ignore
        ToneSet(id: "tang", choices: [choice("湯", "ㄊㄤ", "tāng"), choice("糖", "ㄊㄤˊ", "táng"), // l10n-ignore
                                      choice("躺", "ㄊㄤˇ", "tǎng"), choice("燙", "ㄊㄤˋ", "tàng")]), // l10n-ignore
        ToneSet(id: "yi", choices: [choice("衣", "ㄧ", "yī"), choice("姨", "ㄧˊ", "yí"), // l10n-ignore
                                    choice("椅", "ㄧˇ", "yǐ"), choice("意", "ㄧˋ", "yì")]), // l10n-ignore
        ToneSet(id: "yan", choices: [choice("煙", "ㄧㄢ", "yān"), choice("鹽", "ㄧㄢˊ", "yán"), // l10n-ignore
                                     choice("眼", "ㄧㄢˇ", "yǎn"), choice("驗", "ㄧㄢˋ", "yàn")]), // l10n-ignore
        ToneSet(id: "wen", choices: [choice("溫", "ㄨㄣ", "wēn"), choice("文", "ㄨㄣˊ", "wén"), // l10n-ignore
                                     choice("吻", "ㄨㄣˇ", "wěn"), choice("問", "ㄨㄣˋ", "wèn")]), // l10n-ignore
        ToneSet(id: "fei", choices: [choice("飛", "ㄈㄟ", "fēi"), choice("肥", "ㄈㄟˊ", "féi"), // l10n-ignore
                                     choice("匪", "ㄈㄟˇ", "fěi"), choice("費", "ㄈㄟˋ", "fèi")]), // l10n-ignore
        ToneSet(id: "qi", choices: [choice("七", "ㄑㄧ", "qī"), choice("騎", "ㄑㄧˊ", "qí"), // l10n-ignore
                                    choice("起", "ㄑㄧˇ", "qǐ"), choice("氣", "ㄑㄧˋ", "qì")]), // l10n-ignore
        ToneSet(id: "ji", choices: [choice("雞", "ㄐㄧ", "jī"), choice("急", "ㄐㄧˊ", "jí"), // l10n-ignore
                                    choice("擠", "ㄐㄧˇ", "jǐ"), choice("寄", "ㄐㄧˋ", "jì")]), // l10n-ignore
        ToneSet(id: "mai", choices: [choice("埋", "ㄇㄞˊ", "mái"), choice("買", "ㄇㄞˇ", "mǎi"), // l10n-ignore
                                     choice("賣", "ㄇㄞˋ", "mài")]), // l10n-ignore
        ToneSet(id: "zhuren", choices: [choice("主人", "ㄓㄨˇ ㄖㄣˊ", "zhǔrén"), // l10n-ignore
                                        choice("主任", "ㄓㄨˇ ㄖㄣˋ", "zhǔrèn")]), // l10n-ignore
        ToneSet(id: "shuijiao", choices: [choice("水餃", "ㄕㄨㄟˇ ㄐㄧㄠˇ", "shuǐjiǎo"), // l10n-ignore
                                          choice("睡覺", "ㄕㄨㄟˋ ㄐㄧㄠˋ", "shuìjiào")]), // l10n-ignore
        ToneSet(id: "laoshi", choices: [choice("老師", "ㄌㄠˇ ㄕ", "lǎoshī"), // l10n-ignore
                                        choice("老是", "ㄌㄠˇ ㄕˋ", "lǎoshì")]), // l10n-ignore
    ]

    /// The natives' lab recordings as sets: one per word with at least two different readings recorded (its right
    /// reading and the changed ones), each recording a possible question in that voice.
    static func nativeSets(_ takes: [LabTake]) -> [(set: ToneSet, takes: [LabTake])] {
        let byWord = Dictionary(grouping: takes, by: \.headword)
        return byWord.keys.sorted().compactMap { word in
            let recorded = byWord[word] ?? []
            var readings: [[Int]] = []
            for t in recorded where !readings.contains(WrongTonePlan.surface(t.saidTones)) {
                readings.append(WrongTonePlan.surface(t.saidTones))
            }
            guard readings.count >= 2, let sample = recorded.first else { return nil }
            let choices: [Choice] = readings.prefix(4).compactMap { tones in
                guard let z = WrongTonePlan.zhuyin(sample.zhuyin, tones: tones) else { return nil }
                return Choice(text: word, zhuyin: z, pinyin: PinyinZhuyin.pinyin(fromZhuyin: z, want: tones.count) ?? "",
                              tones: tones)
            }
            guard choices.count >= 2 else { return nil }
            let usable = recorded.filter { t in choices.contains { $0.tones == WrongTonePlan.surface(t.saidTones) } }
            return (ToneSet(id: "native:\(word)", choices: choices), usable)
        }
    }

    /// A session: `count` questions, half in natives' voices when there are any (several voices train best), the
    /// rest the fixed sets in the AI voice and 全字庫's two voices in turn; the readings the learner gets wrong more
    /// often asked more often, never the same set twice in a row.
    static func session<G: RandomNumberGenerator>(count: Int, natives: [LabTake], stats: ListeningStats,
                                                  using rng: inout G,
                                                  recorded: (Choice, String) -> Bool = { ReferenceVoices.url($0, speaker: $1) != nil })
        -> [Question] {
        let native = nativeSets(natives)
        var out: [Question] = []
        var lastSet = ""
        var fixedAsked = 0
        for k in 0..<count {
            let useNative = !native.isEmpty && k % 2 == 1
            var candidates: [(Question, Double)] = []
            if useNative {
                for entry in native where entry.set.id != lastSet {
                    for take in entry.takes {
                        let heard = WrongTonePlan.surface(take.saidTones)
                        guard let answer = entry.set.choices.firstIndex(where: { $0.tones == heard }) else { continue }
                        let q = Question(id: "\(take.id.uuidString)-\(k)", setId: entry.set.id, choices: entry.set.choices,
                                         answer: answer, voice: .native(take.id, take.speaker))
                        candidates.append((q, stats.weight(for: heard)))
                    }
                }
            }
            if candidates.isEmpty {
                for set in sets where set.id != lastSet {
                    for (i, c) in set.choices.enumerated() {
                        let q = Question(id: "\(set.id)-\(i)-\(k)", setId: set.id, choices: set.choices, answer: i, voice: .ai)
                        candidates.append((q, stats.weight(for: c.tones)))
                    }
                }
            }
            guard var picked = pick(candidates, using: &rng) else { break }
            if picked.voice == .ai {
                // The fixed sets in the AI voice, the woman's and the man's in turn (several talkers train best).
                picked.voice = ReferenceVoices.turn(fixedAsked, for: picked.correct, has: recorded)
                fixedAsked += 1
            }
            out.append(picked)
            lastSet = picked.setId
        }
        return out
    }

    static func pick<G: RandomNumberGenerator>(_ weighted: [(Question, Double)], using rng: inout G) -> Question? {
        let total = weighted.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return weighted.first?.0 }
        var r = Double.random(in: 0..<total, using: &rng)
        for (q, w) in weighted {
            if r < w { return q }
            r -= w
        }
        return weighted.last?.0
    }
}

/// What the learner hears wrong, on this phone: per reading heard, how often asked and missed, and which reading they
/// chose instead (`"2>3"`: heard the 2nd tone, chose the 3rd; `"2-4>4-4"` for words).
nonisolated struct ListeningStats: Codable, Sendable, Equatable {
    var asked: [String: Int] = [:]
    var missed: [String: Int] = [:]
    var confusions: [String: Int] = [:]
    /// The tones chosen for the last `recentKept` single-tone questions of each tone heard (`"2": [2, 3, 2]`, newest
    /// last). Whether a pair is heard now is read from these, not from the lifetime counts: a pair missed at first and
    /// trained since must not stay "not heard" (`ToneTriage.hearsPair`). nil in counts saved before 2026-12-07.
    var recent: [String: [Int]]? = nil

    static let recentKept = 12

    static func key(_ tones: [Int]) -> String { tones.map(String.init).joined(separator: "-") }

    mutating func record(heard: [Int], chose: [Int]) {
        let h = Self.key(heard)
        asked[h, default: 0] += 1
        if heard.count == 1, chose.count == 1 {
            var all = recent ?? [:]
            var list = all[h] ?? []
            list.append(chose[0])
            if list.count > Self.recentKept { list.removeFirst(list.count - Self.recentKept) }
            all[h] = list
            recent = all
        }
        guard heard != chose else { return }
        missed[h, default: 0] += 1
        confusions["\(h)>\(Self.key(chose))", default: 0] += 1
    }

    /// How often to ask a reading: 1, up to 5 for one always missed (two imagined right answers keep a new reading
    /// from looking hard after one miss).
    func weight(for tones: [Int]) -> Double {
        let h = Self.key(tones)
        let rate = Double(missed[h] ?? 0) / Double((asked[h] ?? 0) + 2)
        return 1 + 4 * rate
    }

    /// The single-tone pair confused most, both directions together (e.g. 2 and 3), with how many times.
    var worstPair: (Int, Int, Int)? {
        var pairs: [String: Int] = [:]
        for (k, n) in confusions {
            let parts = k.split(separator: ">").map(String.init)
            guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) else { continue }
            pairs["\(min(a, b))-\(max(a, b))", default: 0] += n
        }
        guard let (k, n) = pairs.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
              n > 0 else { return nil }
        let t = k.split(separator: "-").compactMap { Int($0) }
        return t.count == 2 ? (t[0], t[1], n) : nil
    }
}

/// The learner's counts, per account, on this phone only.
@MainActor
enum ListeningRecords {
    nonisolated private static func key(_ userId: String?) -> String { "pron.listen.\(userId ?? "-")" }

    static var current: ListeningStats {
        guard let data = UserDefaults.standard.data(forKey: key(SupabaseClient.shared.userId)),
              let stats = try? JSONDecoder().decode(ListeningStats.self, from: data) else { return ListeningStats() }
        return stats
    }

    static func save(_ stats: ListeningStats) {
        guard let data = try? JSONEncoder().encode(stats) else { return }
        UserDefaults.standard.set(data, forKey: key(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId))
    }
}

/// The names of the tones, said the way learners are taught them.
enum ToneLabel {
    static func name(_ tone: Int) -> String {
        switch tone {
        case 1: L("第1声")
        case 2: L("第2声")
        case 3: L("第3声")
        case 4: L("第4声")
        default: L("軽声")
        }
    }

    static func names(_ tones: [Int]) -> String { tones.map(name).joined(separator: " + ") }
}
