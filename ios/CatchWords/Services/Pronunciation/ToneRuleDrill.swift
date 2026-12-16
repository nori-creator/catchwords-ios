import Foundation

/// 「変調の練習」: the practice for a tone slip whose cause is the rule (`ToneCause.rule`) — the learner knows the word's
/// tones and says a syllable in its own tone where natives change it (3 + 3, 一, 不). Eight questions on one rule: a
/// word is shown with each character's own tone, one character in blue, and the learner says which tone that one is
/// really said in. The answer comes at once, with the rule in one line and the word in the model voice.
///
/// - Learners leave the change out and also make it where it does not belong: with the third tone, Vietnamese
///   learners under-applied it and American learners over-applied it; Japanese and Korean learners were sure in
///   two-syllable words and unsure in three (Tu & Cha 2022). So some questions are syllables that keep their tone:
///   the last of a run of third tones, a third tone before another tone, 一 at the end of a word, 不 before a tone
///   other than the fourth.
/// - The third-tone change was less reliable in words the learners had not met before (Qin 2022; Chen et al. 2019 found
///   no such gap), so the questions are not a fixed handful of textbook words: up to four are the learner's own.
///
/// Read from abstracts and search summaries. Eight questions, three of them keeping their tone, the four own words and
/// the line from which a rule counts as known are this app's choice.
///
/// Pure: the questions. Playing and the learner's answers are the screen's job (`ToneRuleDrillView`).
nonisolated enum ToneRuleDrill {
    static let length = 8
    /// Of a session of `length`, this many questions are syllables that keep their tone.
    static let keeps = 3
    /// At most this many of a session's questions are the learner's own words.
    static let ownMost = 4
    /// A finding of the rule brings it into the practice list for this long.
    static let window: TimeInterval = 28 * 86_400
    /// The latest answers kept per rule, how many it takes to say anything, and the share right from which the rule
    /// counts as known (one miss in eight still passes; two do not).
    static let recentKept = 12
    static let knownAsked = 6
    static let knownRight = 0.85

    nonisolated enum Rule: String, Codable, Sendable, Equatable, CaseIterable {
        /// 3 + 3: every third tone of a run but the last is said as a second.
        case third
        /// 一: second before a fourth, fourth before the others, its own first at the end, after a number, in dates.
        case yi
        /// 不: second before a fourth.
        case bu

        /// The tones to choose from, lowest first.
        var choices: [Int] {
            switch self {
            case .third: [2, 3]
            case .yi: [1, 2, 4]
            case .bu: [2, 4]
            }
        }
    }

    /// Why the syllable is said the way it is: the one line under the answer.
    nonisolated enum Reason: String, Sendable, Equatable {
        case thirdBeforeThird, thirdLast, thirdBeforeOther
        case yiBeforeFourth, yiBeforeOther, yiKeeps
        case buBeforeFourth, buKeeps
    }

    /// One syllable of a word that can be asked.
    nonisolated struct Ask: Sendable, Equatable {
        var syllable: Int
        /// The tone natives say there (the answer), and whether it differs from the character's own tone.
        var said: Int
        var changes: Bool
        var reason: Reason
    }

    nonisolated struct Question: Sendable, Equatable, Identifiable {
        var id: String
        var rule: Rule
        var word: WordTones
        var ask: Ask
        /// One of the learner's own words.
        var own: Bool
    }

    /// The rule a slip belongs to (a syllable said as written where natives change it): by its character.
    static func rule(of slip: ToneSlip) -> Rule? {
        guard slip.isChanged else { return nil }
        let chars = Array(slip.headword.filter { !$0.isWhitespace })
        guard chars.indices.contains(slip.syllable) else { return nil }
        let char = chars[slip.syllable]
        if char == ToneSandhi.yi { return .yi }
        if char == ToneSandhi.bu { return .bu }
        return slip.written == 3 ? .third : nil
    }

    /// The character's own tone, shown under it: 一 is a first tone and 不 a fourth whatever the word's reading writes
    /// (some readings write the tone already changed).
    static func ownTone(_ word: WordTones, _ k: Int) -> Int {
        guard word.syllables.indices.contains(k) else { return 5 }
        let char = word.syllables[k].char.first ?? " "
        if char == ToneSandhi.yi { return 1 }
        if char == ToneSandhi.bu { return 4 }
        return word.syllables[k].tone
    }

    /// The syllables of a word that can be asked for the rule, with the tone natives say. Words of two to four
    /// syllables.
    /// - 3 + 3: words without a neutral tone, 一 or 不. A third tone that changes; and of those that keep their tone,
    ///   the last of the run and a third tone before a first, second or fourth.
    /// - 一, 不: the character itself, when the word writes it with a full tone and a full tone follows it or it ends
    ///   the word.
    static func asks(_ word: WordTones, rule: Rule) -> [Ask] {
        let n = word.syllables.count
        guard (2...4).contains(n) else { return [] }
        let said = ToneSandhi.surface(word)
        guard said.count == n else { return [] }
        let tones = word.syllables.map(\.tone)
        let chars = word.syllables.map { $0.char.first ?? " " }
        var out: [Ask] = []
        switch rule {
        case .third:
            guard !tones.contains(5), !chars.contains(ToneSandhi.yi), !chars.contains(ToneSandhi.bu) else { return [] }
            for k in 0..<n where tones[k] == 3 {
                if said[k].change == .thirdBeforeThird {
                    out.append(Ask(syllable: k, said: 2, changes: true, reason: .thirdBeforeThird))
                } else if said[k].said == 3 {
                    if k > 0, said[k - 1].change == .thirdBeforeThird {
                        out.append(Ask(syllable: k, said: 3, changes: false, reason: .thirdLast))
                    } else if k + 1 < n, tones[k + 1] != 3 {
                        out.append(Ask(syllable: k, said: 3, changes: false, reason: .thirdBeforeOther))
                    }
                }
            }
        case .yi:
            for k in 0..<n where chars[k] == ToneSandhi.yi && tones[k] != 5 {
                let next = k + 1 < n ? tones[k + 1] : nil
                guard next != 5, (1...4).contains(said[k].said) else { continue }
                let tone = said[k].said
                let reason: Reason = tone == 1 ? .yiKeeps : tone == 2 ? .yiBeforeFourth : .yiBeforeOther
                // A reading that writes 一 already changed gives the same answer; one that fits no rule is left out.
                guard tone == 1 || (tone == 2 && next == 4) || (tone == 4 && next != nil && next != 4) else { continue }
                out.append(Ask(syllable: k, said: tone, changes: tone != 1, reason: reason))
            }
        case .bu:
            for k in 0..<n where chars[k] == ToneSandhi.bu && tones[k] != 5 {
                guard k + 1 < n, tones[k + 1] != 5 else { continue }
                let tone = said[k].said
                guard (tone == 2 && tones[k + 1] == 4) || (tone == 4 && tones[k + 1] != 4) else { continue }
                out.append(Ask(syllable: k, said: tone, changes: tone != 4,
                               reason: tone == 2 ? .buBeforeFourth : .buKeeps))
            }
        }
        return out
    }

    // MARK: - The fixed words

    /// Common words for each rule, readings as the Ministry of Education's dictionary (Taiwan) writes each character:
    /// 一 as a first tone and 不 as a fourth — `ToneSandhi` gives the tone said.
    static let fixed: [Rule: [ListeningDrill.Choice]] = [
        .third: [
            ListeningDrill.choice("你好", "ㄋㄧˇ ㄏㄠˇ", "nǐhǎo"), // l10n-ignore
            ListeningDrill.choice("水果", "ㄕㄨㄟˇ ㄍㄨㄛˇ", "shuǐguǒ"), // l10n-ignore
            ListeningDrill.choice("手錶", "ㄕㄡˇ ㄅㄧㄠˇ", "shǒubiǎo"), // l10n-ignore
            ListeningDrill.choice("可以", "ㄎㄜˇ ㄧˇ", "kěyǐ"), // l10n-ignore
            ListeningDrill.choice("老闆", "ㄌㄠˇ ㄅㄢˇ", "lǎobǎn"), // l10n-ignore
            ListeningDrill.choice("雨傘", "ㄩˇ ㄙㄢˇ", "yǔsǎn"), // l10n-ignore
            ListeningDrill.choice("洗澡", "ㄒㄧˇ ㄗㄠˇ", "xǐzǎo"), // l10n-ignore
            ListeningDrill.choice("所以", "ㄙㄨㄛˇ ㄧˇ", "suǒyǐ"), // l10n-ignore
            ListeningDrill.choice("表演", "ㄅㄧㄠˇ ㄧㄢˇ", "biǎoyǎn"), // l10n-ignore
            ListeningDrill.choice("水餃", "ㄕㄨㄟˇ ㄐㄧㄠˇ", "shuǐjiǎo"), // l10n-ignore
            ListeningDrill.choice("了解", "ㄌㄧㄠˇ ㄐㄧㄝˇ", "liǎojiě"), // l10n-ignore
            ListeningDrill.choice("手指", "ㄕㄡˇ ㄓˇ", "shǒuzhǐ"), // l10n-ignore
            ListeningDrill.choice("展覽館", "ㄓㄢˇ ㄌㄢˇ ㄍㄨㄢˇ", "zhǎnlǎnguǎn"), // l10n-ignore
            ListeningDrill.choice("老師", "ㄌㄠˇ ㄕ", "lǎoshī"), // l10n-ignore
            ListeningDrill.choice("好吃", "ㄏㄠˇ ㄔ", "hǎochī"), // l10n-ignore
            ListeningDrill.choice("美國", "ㄇㄟˇ ㄍㄨㄛˊ", "měiguó"), // l10n-ignore
            ListeningDrill.choice("好看", "ㄏㄠˇ ㄎㄢˋ", "hǎokàn"), // l10n-ignore
            ListeningDrill.choice("手機", "ㄕㄡˇ ㄐㄧ", "shǒujī"), // l10n-ignore
            ListeningDrill.choice("小孩", "ㄒㄧㄠˇ ㄏㄞˊ", "xiǎohái"), // l10n-ignore
            ListeningDrill.choice("打開", "ㄉㄚˇ ㄎㄞ", "dǎkāi"), // l10n-ignore
            ListeningDrill.choice("請問", "ㄑㄧㄥˇ ㄨㄣˋ", "qǐngwèn"), // l10n-ignore
        ],
        .yi: [
            ListeningDrill.choice("一樣", "ㄧ ㄧㄤˋ", "yīyàng"), // l10n-ignore
            ListeningDrill.choice("一定", "ㄧ ㄉㄧㄥˋ", "yīdìng"), // l10n-ignore
            ListeningDrill.choice("一共", "ㄧ ㄍㄨㄥˋ", "yīgòng"), // l10n-ignore
            ListeningDrill.choice("一下", "ㄧ ㄒㄧㄚˋ", "yīxià"), // l10n-ignore
            ListeningDrill.choice("一半", "ㄧ ㄅㄢˋ", "yībàn"), // l10n-ignore
            ListeningDrill.choice("一天", "ㄧ ㄊㄧㄢ", "yītiān"), // l10n-ignore
            ListeningDrill.choice("一些", "ㄧ ㄒㄧㄝ", "yīxiē"), // l10n-ignore
            ListeningDrill.choice("一起", "ㄧ ㄑㄧˇ", "yīqǐ"), // l10n-ignore
            ListeningDrill.choice("一直", "ㄧ ㄓˊ", "yīzhí"), // l10n-ignore
            ListeningDrill.choice("一年", "ㄧ ㄋㄧㄢˊ", "yīnián"), // l10n-ignore
            ListeningDrill.choice("一百", "ㄧ ㄅㄞˇ", "yībǎi"), // l10n-ignore
            ListeningDrill.choice("一般", "ㄧ ㄅㄢ", "yībān"), // l10n-ignore
            ListeningDrill.choice("第一", "ㄉㄧˋ ㄧ", "dìyī"), // l10n-ignore
            ListeningDrill.choice("十一", "ㄕˊ ㄧ", "shíyī"), // l10n-ignore
            ListeningDrill.choice("唯一", "ㄨㄟˊ ㄧ", "wéiyī"), // l10n-ignore
            ListeningDrill.choice("一月", "ㄧ ㄩㄝˋ", "yīyuè"), // l10n-ignore
            ListeningDrill.choice("星期一", "ㄒㄧㄥ ㄑㄧˊ ㄧ", "xīngqíyī"), // l10n-ignore
        ],
        .bu: [
            ListeningDrill.choice("不要", "ㄅㄨˋ ㄧㄠˋ", "bùyào"), // l10n-ignore
            ListeningDrill.choice("不對", "ㄅㄨˋ ㄉㄨㄟˋ", "bùduì"), // l10n-ignore
            ListeningDrill.choice("不是", "ㄅㄨˋ ㄕˋ", "bùshì"), // l10n-ignore
            ListeningDrill.choice("不會", "ㄅㄨˋ ㄏㄨㄟˋ", "bùhuì"), // l10n-ignore
            ListeningDrill.choice("不用", "ㄅㄨˋ ㄩㄥˋ", "bùyòng"), // l10n-ignore
            ListeningDrill.choice("不錯", "ㄅㄨˋ ㄘㄨㄛˋ", "bùcuò"), // l10n-ignore
            ListeningDrill.choice("不夠", "ㄅㄨˋ ㄍㄡˋ", "bùgòu"), // l10n-ignore
            ListeningDrill.choice("不但", "ㄅㄨˋ ㄉㄢˋ", "bùdàn"), // l10n-ignore
            ListeningDrill.choice("不好", "ㄅㄨˋ ㄏㄠˇ", "bùhǎo"), // l10n-ignore
            ListeningDrill.choice("不行", "ㄅㄨˋ ㄒㄧㄥˊ", "bùxíng"), // l10n-ignore
            ListeningDrill.choice("不同", "ㄅㄨˋ ㄊㄨㄥˊ", "bùtóng"), // l10n-ignore
            ListeningDrill.choice("不吃", "ㄅㄨˋ ㄔ", "bùchī"), // l10n-ignore
            ListeningDrill.choice("不能", "ㄅㄨˋ ㄋㄥˊ", "bùnéng"), // l10n-ignore
            ListeningDrill.choice("不多", "ㄅㄨˋ ㄉㄨㄛ", "bùduō"), // l10n-ignore
            ListeningDrill.choice("不久", "ㄅㄨˋ ㄐㄧㄡˇ", "bùjiǔ"), // l10n-ignore
        ],
    ]

    static func fixedWords(_ rule: Rule) -> [WordTones] {
        (fixed[rule] ?? []).compactMap { WordTones.make(headword: $0.text, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
    }

    // MARK: - A session

    /// A session on one rule: `count` questions, `keeps` in eight of them syllables that keep their tone, no word
    /// twice. The slip's word (`first`) is the first question; up to `ownMost` are the learner's own words (a syllable
    /// that changes when the word has one); the rest are the fixed words. The order is mixed after the first.
    static func session<G: RandomNumberGenerator>(rule: Rule, first: WordTones? = nil, words: [WordTones],
                                                  count: Int = length, using rng: inout G) -> [Question] {
        guard count > 0 else { return [] }
        let keepWanted = count * keeps / length
        var used: Set<String> = []
        var changing: [Question] = []
        var keeping: [Question] = []

        func pick(_ word: WordTones, own: Bool, wantKeep: Bool?, using rng: inout G) -> Question? {
            guard !used.contains(word.headword) else { return nil }
            let all = asks(word, rule: rule)
            let pool = wantKeep.map { keep in all.filter { $0.changes != keep } } ?? all
            guard let ask = pool.randomElement(using: &rng) else { return nil }
            used.insert(word.headword)
            return Question(id: "\(own ? "own" : "fixed")-\(word.headword)-\(ask.syllable)", rule: rule, word: word,
                            ask: ask, own: own)
        }

        // The slip's word: the syllable that changes.
        var lead: Question?
        if let first {
            lead = pick(first, own: true, wantKeep: false, using: &rng)
            if lead == nil { lead = pick(first, own: true, wantKeep: nil, using: &rng) }
            if let lead {
                if lead.ask.changes { changing.append(lead) } else { keeping.append(lead) }
            }
        }
        // The learner's other words, a change first.
        for w in words.shuffled(using: &rng) where changing.count + keeping.count < min(ownMost, count) {
            if changing.count < count - keepWanted, let q = pick(w, own: true, wantKeep: false, using: &rng) {
                changing.append(q)
            } else if keeping.count < keepWanted, let q = pick(w, own: true, wantKeep: true, using: &rng) {
                keeping.append(q)
            }
        }
        // The fixed words fill the rest: first what each side still needs, then whatever is left.
        let rest = fixedWords(rule).shuffled(using: &rng)
        for w in rest where keeping.count < keepWanted {
            if let q = pick(w, own: false, wantKeep: true, using: &rng) { keeping.append(q) }
        }
        for w in rest where changing.count + keeping.count < count {
            if let q = pick(w, own: false, wantKeep: false, using: &rng) { changing.append(q) }
        }
        for w in rest where changing.count + keeping.count < count {
            if let q = pick(w, own: false, wantKeep: nil, using: &rng) {
                if q.ask.changes { changing.append(q) } else { keeping.append(q) }
            }
        }

        var others = (changing + keeping).filter { $0.id != lead?.id }
        others.shuffle(using: &rng)
        return Array(((lead.map { [$0] } ?? []) + others).prefix(count))
    }

    // MARK: - What the answers say

    /// Whether the rule is known, from its latest answers (`ToneRuleRecords`): nil while there are too few.
    static func knows(_ recent: [Bool]) -> Bool? {
        guard recent.count >= knownAsked else { return nil }
        return Double(recent.filter { $0 }.count) / Double(recent.count) >= knownRight
    }

    /// The rules to practise, the latest finding first: the rules a tone slip of the last four weeks was put down to,
    /// each only while its latest answers do not show it as known.
    static func rulesToTrain(findings: [ToneTriage.Finding], recent: [Rule: [Bool]], now: Date = Date()) -> [Rule] {
        var out: [Rule] = []
        let mine = findings.filter { ($0.cause == .rule || $0.also == .rule) && $0.at <= now && now.timeIntervalSince($0.at) < window }
        for f in mine.sorted(by: { $0.at > $1.at }) {
            guard let r = rule(of: f.slip), !out.contains(r), knows(recent[r] ?? []) != true else { continue }
            out.append(r)
        }
        return out
    }

    /// `recent` with one more answer, the oldest dropped past `recentKept`.
    // MARK: - Saying it

    /// What a spoken try shows about the asked syllable's change.
    nonisolated enum Spoken: String, Sendable, Equatable {
        /// Heard as the tone natives say.
        case made
        /// Heard as the character's own tone: the change was not made.
        case notMade
        /// Neither clearly: ask again.
        case unclear
    }

    /// The chance of the tone natives say under which a syllable heard as its own tone counts as "not changed" (3 + 3).
    static let spokenLine = 0.2
    /// The same for 一 and 不 said as a 2nd: stricter, because natives' 一 / 不 in running speech often rise only a
    /// little — at 0.2 their own syllables were told "not changed" in 11–13 %, at 0.03 in about 3 % (lab README,
    /// 「一・不」, 2026-12-07).
    static let yiBuSpokenLine = 0.03

    static func notMadeLine(_ rule: Rule) -> Double {
        rule == .third ? spokenLine : yiBuSpokenLine
    }

    /// A spoken step is offered where the tone judge can hear the change not made (lab README, 2026-12-07): a 3rd tone
    /// that becomes a 2nd, and 一 or 不 said as a 2nd (before a 4th). Not 一 said as a 4th (before a 1st, 2nd or 3rd):
    /// natives' 一 there falls only a little (−0.3 to −0.6 on the 1–5 scale, an ordinary 4th −1.1 to −1.3), and a line
    /// that keeps natives from being told "not changed" catches only half of a 一 kept level.
    static func canSpeak(_ q: Question) -> Bool {
        guard q.ask.changes else { return false }
        switch q.rule {
        case .third: return true
        case .yi, .bu: return q.ask.said == 2
        }
    }

    /// Whether the change was heard in a try, from the tone judge's reading of the asked syllable. On Taiwanese voices
    /// the judge never learned from (3 + 3: speakers it never heard; 一, 不: syllables it was never taught), the word
    /// said alone with the syllable kept in its own tone was told "not changed" in 81 % (3 + 3), 72 % (一) and 86 %
    /// (不), and the word said alone with the change in 0.2–1.8 %; natives' own syllables were told "not changed" in
    /// 2.9 % (3 + 3, the first or last words of sentences) and about 3 % (一, 不, anywhere in a sentence). Synthetic
    /// voices for the change not made — a guide inside the practice, never a right or wrong answer.
    static func spoken(_ heard: ToneJudge.Syllable, ask: Ask, own: Int, rule: Rule = .third) -> Spoken {
        if heard.heard == ask.said { return .made }
        if heard.heard == own, heard.wanted < notMadeLine(rule) { return .notMade }
        return .unclear
    }

    static func adding(_ right: Bool, to recent: [Bool]) -> [Bool] {
        Array((recent + [right]).suffix(recentKept))
    }
}

/// The latest answers of the rule practice, per account, on this phone only.
@MainActor
enum ToneRuleRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.toneRule.\(userId ?? "-")" }

    static var all: [ToneRuleDrill.Rule: [Bool]] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([String: [Bool]].self, from: data) else { return [:] }
        var out: [ToneRuleDrill.Rule: [Bool]] = [:]
        for (key, value) in raw {
            if let rule = ToneRuleDrill.Rule(rawValue: key) { out[rule] = value }
        }
        return out
    }

    static func add(_ right: Bool, rule: ToneRuleDrill.Rule) {
        var raw: [String: [Bool]] = [:]
        for (rule, value) in all { raw[rule.rawValue] = value }
        raw[rule.rawValue] = ToneRuleDrill.adding(right, to: raw[rule.rawValue] ?? [])
        guard let data = try? JSONEncoder().encode(raw) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
