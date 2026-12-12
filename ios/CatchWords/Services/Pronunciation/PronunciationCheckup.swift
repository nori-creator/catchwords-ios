import Foundation

/// 発音の健康診断 (the redesign's 4th feature, 2026-12-08): about three minutes, the first time and then once a month,
/// that looks at each tone three ways —
/// - 聞く: can the learner tell it from the other three (a one-syllable word in the AI voice, its tone picked from four),
/// - 言う: does it come out right when a word is read without hearing it first (eight two-syllable words, each tone
///   twice as the first syllable and twice as the second, judged by the tone judge),
/// - 覚えている: do they know which tone their own words have (a few of their words without the reading) —
/// and at the two changes learners skip most (3 + 3 and 不 before a 4th), and colours a map: 言える・もう少し・苦手.
///
/// The weakest cell decides the first practice, so the learner does not have to know where their trouble is: a tone
/// neither heard nor said → 聞き分けの練習; heard but not said → 声の動かし方の練習; a change not made → 変調の練習;
/// tones of their words not known → 声調の記憶 (the causes of `ToneTriage`, measured for every tone at once).
///
/// The 言う lines come from the lab (`tools/pronunciation-lab/checkup_lines.py`, Common Voice Taiwanese natives): a
/// tone's cell, four syllables, is 苦手 for 0–1 % of natives and for 98–99 % of learners who say that tone wrong every
/// time; 「もう少し」 is only that — natives reading naturally get it for the 3rd tone 40–48 % of the time, learners
/// reading carefully and right 1 %. Three questions per tone, five own words and once a month are this app's choice.
///
/// Pure: the plan, the result and its map. Playing, recording and the records are the screen's job.
nonisolated enum PronunciationCheckup {
    /// Once a month.
    static let interval: TimeInterval = 30 * 86_400
    /// 聞く questions per tone.
    static let listenEach = 3
    /// 覚えている: at most this many of the learner's words.
    static let recallMost = 5
    /// 言う: a syllable counts 1 at the judge's sure line, ½ at the review's line, 0 under it.
    static let sureLine = 0.5
    static let passLine = 0.05
    /// 言う: a cell's mean credit at or over `goodAt` is 言える, under `weakUnder` 苦手 (lab, checkup_lines.py).
    static let goodAt = 0.7
    static let weakUnder = 0.35
    /// A cell needs this many answers to be coloured.
    static let sayLeast = 3
    static let listenLeast = 2
    static let recallLeast = 2

    /// Common words, each tone twice first and twice second, none with 3 + 3, 一 or 不; Taiwan readings. Written for
    /// the app, not yet checked by a Taiwanese speaker.
    static let sayList: [(text: String, pinyin: String)] = [
        ("中文", "zhōng wén"), ("音樂", "yīn yuè"), ("時間", "shí jiān"), ("蘋果", "píng guǒ"), // l10n-ignore
        ("老師", "lǎo shī"), ("考試", "kǎo shì"), ("問題", "wèn tí"), ("電腦", "diàn nǎo"), // l10n-ignore
    ]
    /// The two changes, one word each whose changed syllable the tone judge can hear (`ToneRuleDrill.canSpeak`).
    static let changeList: [(text: String, pinyin: String, rule: ToneRuleDrill.Rule)] = [
        ("水果", "shuǐ guǒ", .third), ("不是", "bù shì", .bu), // l10n-ignore
    ]

    static var sayWords: [WordTones] {
        sayList.compactMap { WordTones.make(headword: $0.text, zhuyin: nil, pinyin: $0.pinyin) }
    }

    nonisolated enum Facet: String, Codable, Sendable, CaseIterable {
        case listen, say, recall
    }

    /// A cell's colour, from worst to best.
    nonisolated enum Grade: Int, Codable, Sendable, Comparable {
        case weak, almost, good
        static func < (a: Grade, b: Grade) -> Bool { a.rawValue < b.rawValue }
    }

    nonisolated struct Item: Identifiable, Sendable, Equatable {
        nonisolated enum Kind: Sendable, Equatable {
            /// A one-syllable word of a listening set, in the AI voice; the learner picks its tone from the four.
            case listen(setId: String, played: ListeningDrill.Choice, choices: [ListeningDrill.Choice])
            /// Read aloud without a model first.
            case say(WordTones)
            /// Read aloud; whether the change at `syllable` was made.
            case change(WordTones, rule: ToneRuleDrill.Rule, syllable: Int)
            /// One of the learner's words without its reading: a tone for every syllable.
            case recall(WordTones)
        }

        var id: String
        var kind: Kind

        var facet: Facet {
            switch kind {
            case .listen: return .listen
            case .say, .change: return .say
            case .recall: return .recall
            }
        }
    }

    // MARK: - The plan

    /// The listening sets with a one-syllable word in every tone.
    static var fullSets: [ListeningDrill.ToneSet] {
        ListeningDrill.sets.filter { set in (1...4).allSatisfy { t in set.choices.contains { $0.tones == [t] } } }
    }

    /// The learner's words that can be asked for 覚えている: two to four syllables, a reading for each, not a word read
    /// aloud in this check (its reading is shown there), each once.
    static func recallable(_ words: [WordTones]) -> [WordTones] {
        let shown = Set(sayList.map(\.text) + changeList.map(\.text))
        var seen: Set<String> = []
        return words.filter { w in
            guard (2...4).contains(w.syllables.count), w.syllables.allSatisfy({ (1...5).contains($0.tone) }),
                  !shown.contains(w.headword), !seen.contains(w.headword) else { return false }
            seen.insert(w.headword)
            return true
        }
    }

    /// The check: 聞く (every tone `listenEach` times, in mixed order, never the same set twice in a row and no set more
    /// than twice), then 言う (the eight words in mixed order, the two changes fourth and eighth), then 覚えている (up to
    /// `recallMost` of the learner's words, none when they have no word to ask).
    static func plan<G: RandomNumberGenerator>(ownWords: [WordTones], using rng: inout G) -> [Item] {
        var out: [Item] = []
        let sets = fullSets
        var tones = (1...4).flatMap { Array(repeating: $0, count: listenEach) }
        tones.shuffle(using: &rng)
        var used: [String: Int] = [:]
        var last = ""
        for (i, tone) in tones.enumerated() {
            let fresh = sets.filter { $0.id != last && used[$0.id, default: 0] < 2 }
            guard let set = (fresh.isEmpty ? sets.filter { $0.id != last } : fresh).randomElement(using: &rng),
                  let played = set.choices.first(where: { $0.tones == [tone] }) else { continue }
            used[set.id, default: 0] += 1
            last = set.id
            let choices = set.choices.filter { $0.tones.count == 1 }.sorted { $0.tones[0] < $1.tones[0] }
            out.append(Item(id: "listen-\(i)-\(set.id)", kind: .listen(setId: set.id, played: played, choices: choices)))
        }

        var say = sayWords.map { Item(id: "say-\($0.headword)", kind: .say($0)) }
        say.shuffle(using: &rng)
        let changes: [Item] = changeList.compactMap { c in
            guard let w = WordTones.make(headword: c.text, zhuyin: nil, pinyin: c.pinyin),
                  let k = ToneSandhi.surface(w).firstIndex(where: { $0.change != nil }) else { return nil }
            return Item(id: "change-\(c.rule.rawValue)", kind: .change(w, rule: c.rule, syllable: k))
        }
        for (n, item) in changes.enumerated() {
            say.insert(item, at: min(say.count, 3 + 4 * n))
        }
        out += say

        out += recallable(ownWords).shuffled(using: &rng).prefix(recallMost)
            .map { Item(id: "recall-\($0.headword)", kind: .recall($0)) }
        return out
    }

    // MARK: - The result

    nonisolated struct Result: Codable, Sendable, Equatable {
        /// One syllable read aloud and judged.
        nonisolated struct Spoken: Codable, Sendable, Equatable {
            var headword: String
            /// The tone natives say there (1–4).
            var tone: Int
            /// The other syllable's tone as natives say it, and whether it comes first.
            var neighbour: Int?
            var before: Bool
            /// The judge's chance of `tone`, and the tone it sounds most like.
            var wanted: Double
            var heard: Int
        }

        var at: Date
        /// 聞く: the tone played ("1"…"4") → the tones picked.
        var heard: [String: [Int]] = [:]
        /// 言う: every judged syllable.
        var said: [Spoken] = []
        /// The changes: rule → made (true) or not (false); an unclear try is not kept.
        var changes: [String: Bool] = [:]
        /// 覚えている: the dictionary's tone ("1"…"4") → the tones picked for syllables of that tone.
        var recalled: [String: [Int]] = [:]

        init(at: Date) { self.at = at }

        mutating func listened(played: Int, picked: Int) {
            heard["\(played)", default: []].append(picked)
        }

        /// A word read aloud: every syllable natives say as written in a tone 1–4 (not a changed or neutral one).
        mutating func read(_ word: WordTones, judged: [ToneJudge.Syllable]) {
            let surface = ToneSandhi.surface(word)
            guard judged.count == surface.count else { return }
            for k in surface.indices where surface[k].change == nil && (1...4).contains(surface[k].said) {
                let other = surface.count == 2 ? (k == 0 ? 1 : 0) : nil
                said.append(Spoken(headword: word.headword, tone: surface[k].said,
                                   neighbour: other.map { surface[$0].said }, before: (other ?? k) < k,
                                   wanted: judged[k].wanted, heard: judged[k].heard))
            }
        }

        mutating func changed(_ rule: ToneRuleDrill.Rule, _ spoken: ToneRuleDrill.Spoken) {
            switch spoken {
            case .made: changes[rule.rawValue] = true
            case .notMade: changes[rule.rawValue] = false
            case .unclear: break
            }
        }

        /// A word's tones picked from memory (the dictionary's tones; neutral syllables are not counted per tone).
        mutating func recalled(_ word: WordTones, picked: [Int]) {
            guard picked.count == word.syllables.count else { return }
            for (s, p) in zip(word.syllables, picked) where (1...4).contains(s.tone) {
                recalled["\(s.tone)", default: []].append(p)
            }
        }

        /// A read syllable's credit: 1 at the sure line, ½ at the review's line, 0 under it.
        static func credit(_ wanted: Double) -> Double {
            wanted >= PronunciationCheckup.sureLine ? 1 : wanted >= PronunciationCheckup.passLine ? 0.5 : 0
        }

        /// The mean credit of a tone's read syllables (nil under `sayLeast`).
        func sayScore(_ tone: Int) -> Double? {
            let mine = said.filter { $0.tone == tone }
            guard mine.count >= PronunciationCheckup.sayLeast else { return nil }
            return mine.map { Self.credit($0.wanted) }.reduce(0, +) / Double(mine.count)
        }

        /// The share right of a tone's listening or recall answers (nil under the least).
        func share(_ facet: Facet, _ tone: Int) -> (right: Int, all: Int)? {
            let picks: [Int]
            let least: Int
            switch facet {
            case .listen: picks = heard["\(tone)"] ?? []; least = PronunciationCheckup.listenLeast
            case .recall: picks = recalled["\(tone)"] ?? []; least = PronunciationCheckup.recallLeast
            case .say: return nil
            }
            guard picks.count >= least else { return nil }
            return (picks.filter { $0 == tone }.count, picks.count)
        }

        /// A cell's colour (nil: not measured).
        func grade(_ facet: Facet, _ tone: Int) -> Grade? {
            switch facet {
            case .say:
                guard let s = sayScore(tone) else { return nil }
                return s >= PronunciationCheckup.goodAt ? .good : s < PronunciationCheckup.weakUnder ? .weak : .almost
            case .listen, .recall:
                guard let s = share(facet, tone) else { return nil }
                return s.right == s.all ? .good : Double(s.right) / Double(s.all) >= 0.5 ? .almost : .weak
            }
        }

        /// A change's colour (nil: no clear try).
        func grade(_ rule: ToneRuleDrill.Rule) -> Grade? {
            changes[rule.rawValue].map { $0 ? .good : .weak }
        }

        /// The tone most often picked or heard in place of `tone`: in listening first, then in reading.
        func mixedWith(_ tone: Int) -> Int {
            var count: [Int: Int] = [:]
            for p in heard["\(tone)"] ?? [] where p != tone { count[p, default: 0] += 2 }
            for s in said where s.tone == tone && s.heard != tone && (1...4).contains(s.heard) { count[s.heard, default: 0] += 1 }
            if let best = count.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }) { return best.key }
            // nothing picked or heard instead: the tone learners mix it with most
            return [1: 4, 2: 3, 3: 2, 4: 1][tone] ?? 1
        }

        /// The read syllable of `tone` that came out worst, as a target for 声の動かし方の練習.
        func sayTarget(_ tone: Int) -> ToneSayDrill.Target? {
            guard let worst = said.filter({ $0.tone == tone }).min(by: { $0.wanted < $1.wanted }) else { return nil }
            return ToneSayDrill.Target(tone: tone, neighbour: worst.neighbour, before: worst.before)
        }
    }

    // MARK: - The first practice

    nonisolated enum Step: Sendable, Equatable {
        /// 聞き分けの練習 on the pair (lower tone first).
        case listening(Int, Int)
        /// 声の動かし方の練習 on the target.
        case saying(ToneSayDrill.Target)
        /// 変調の練習 on the rule.
        case rule(ToneRuleDrill.Rule)
        /// 声調の記憶.
        case memory
        /// Everything 言える: keep going with the daily practice.
        case keepGoing
    }

    /// What to practise first. Being understood comes first, so a tone 苦手 to say leads (the lowest first): its ear when
    /// it is not clearly heard either, else its voice. Then a change not made, a tone 苦手 to hear, the tones of the
    /// learner's own words, and last the 「もう少し」 cells.
    static func firstStep(_ r: Result) -> Step {
        func pair(_ a: Int, _ b: Int) -> Step { .listening(min(a, b), max(a, b)) }
        let tones = Array(1...4)
        let saidWeak = tones.filter { r.grade(.say, $0) == .weak }.sorted { (r.sayScore($0) ?? 0) < (r.sayScore($1) ?? 0) }
        if let t = saidWeak.first {
            if let ear = r.grade(.listen, t), ear < .good { return pair(t, r.mixedWith(t)) }
            if let target = r.sayTarget(t) { return .saying(target) }
        }
        for c in changeList where r.grade(c.rule) == .weak { return .rule(c.rule) }
        if let t = tones.first(where: { r.grade(.listen, $0) == .weak }) { return pair(t, r.mixedWith(t)) }
        if tones.contains(where: { (r.grade(.recall, $0) ?? .good) < .good }) { return .memory }
        let saidAlmost = tones.filter { r.grade(.say, $0) == .almost }.sorted { (r.sayScore($0) ?? 0) < (r.sayScore($1) ?? 0) }
        if let t = saidAlmost.first, let target = r.sayTarget(t) { return .saying(target) }
        if let t = tones.first(where: { r.grade(.listen, $0) == .almost }) { return pair(t, r.mixedWith(t)) }
        return .keepGoing
    }

    /// Per cell, how the colour moved since the last check (+1 better, −1 worse; cells measured both times only).
    static func change(from old: Result, to new: Result) -> [String: Int] {
        var out: [String: Int] = [:]
        for facet in Facet.allCases {
            for t in 1...4 {
                guard let a = old.grade(facet, t), let b = new.grade(facet, t), a != b else { continue }
                out["\(facet.rawValue)-\(t)"] = b > a ? 1 : -1
            }
        }
        for c in changeList {
            guard let a = old.grade(c.rule), let b = new.grade(c.rule), a != b else { continue }
            out["change-\(c.rule.rawValue)"] = b > a ? 1 : -1
        }
        return out
    }
}

/// The checks done, per account, on this phone only (the last 12, oldest first).
@MainActor
enum CheckupRecords {
    static let kept = 12
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.checkup.\(userId ?? "-")" }

    static var all: [PronunciationCheckup.Result] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let results = try? JSONDecoder().decode([PronunciationCheckup.Result].self, from: data) else { return [] }
        return results
    }

    static var latest: PronunciationCheckup.Result? { all.last }

    /// Never checked, or the last check is a month old.
    static func isDue(now: Date = Date()) -> Bool {
        guard let last = latest else { return true }
        return now.timeIntervalSince(last.at) >= PronunciationCheckup.interval
    }

    static func add(_ result: PronunciationCheckup.Result) {
        var results = all
        results.append(result)
        if results.count > kept { results.removeFirst(results.count - kept) }
        guard let data = try? JSONEncoder().encode(results) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
