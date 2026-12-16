import Foundation

/// 「声の動かし方の練習」: the practice for a tone slip whose cause is the voice (`ToneCause.saying`) — the learner
/// remembers the tone and hears it, but the try still sounded like another one. Six words with the slipped syllable's
/// tone next to the same tone as in the slip's word; each is played and the learner says it right after the model,
/// then hears at once what the try sounded like.
///
/// - Learners' tone errors depend on the tone next to the syllable and are more frequent in two-syllable words than in
///   single syllables (Hao 2018, known here only through later papers that cite it), so the practice keeps the slip's
///   pair of tones (the tone before, else the tone after) rather than the syllable alone.
/// - In Mandarin the previous tone shapes the next one more than the reverse (carry-over coarticulation is the larger:
///   Xu 1997, J. Phonetics 25), so the neighbour taken first is the one before.
/// - Several different words with the same tones rather than one word over and over: a study that only repeated words
///   with a pitch display found no gain (a Boston University thesis). Learners in other studies said seeing their pitch
///   curve next to the model's helped, but the evidence for visual pitch feedback is mixed — the curves here are small
///   and come after the try, with the words of what it sounded like first.
/// - Feedback right after each try: what the syllable sounded like (`ToneJudge`), and one line on how to move the voice.
///
/// Read from search summaries and abstracts, not the full papers. Six items, three tries per item, the 0.2 line, the
/// 85 % from which a pair counts as said well and the twelve answers kept are this app's choice.
///
/// Pure: the items and what a try shows. Playing, recording and the learner's records are the screen's job
/// (`ToneSayDrillView`, `ToneSayRecords`).
nonisolated enum ToneSayDrill {
    static let length = 6
    /// At most this many of a session's items are the learner's own words (besides the slip's word).
    static let ownMost = 3
    /// Tries on one item before the screen moves on.
    static let triesPerItem = 3
    /// The chance of the target tone from which a try heard as another tone still passes (`Outcome.close`). In the
    /// lab, on words said whole with the judge as shipped: right readings pass 96.0 %, a reading with one tone changed
    /// is stopped 95.5 %, near-misses pass 82.3 %.
    static let line = 0.2
    /// A finding of the voice brings its pair into the practice list for this long.
    static let window: TimeInterval = 28 * 86_400
    /// The latest first tries kept per pair, how many it takes to say anything, and the share passed from which the
    /// pair counts as said well (one miss in seven still passes; two in eight do not).
    static let recentKept = 12
    static let knownAsked = 6
    static let knownRight = 0.85

    /// The ids of the slip's word as the session's first and last item.
    static let firstId = "slip-first"
    static let lastId = "slip-last"

    /// What is practised: the slipped syllable's tone as natives say it, next to the tone natives say beside it.
    nonisolated struct Target: Codable, Sendable, Hashable {
        /// The tone of the syllable to say (1–4).
        var tone: Int
        /// The tone said next to it (nil: the word is one syllable, said alone).
        var neighbour: Int?
        /// The neighbour comes before the syllable (else after it).
        var before: Bool

        /// The records' key: the two tones in the order said, the mark on the side of the syllable to say —
        /// "1-2>" (a 2nd after a 1st), "<2-1" (a 2nd before a 1st), "2" (a 2nd alone).
        var key: String {
            guard let neighbour else { return "\(tone)" }
            return before ? "\(neighbour)-\(tone)>" : "<\(tone)-\(neighbour)"
        }

        /// The tones in the order said, with the one to say marked.
        var order: [(tone: Int, isTarget: Bool)] {
            guard let neighbour else { return [(tone: tone, isTarget: true)] }
            return before ? [(tone: neighbour, isTarget: false), (tone: tone, isTarget: true)]
                          : [(tone: tone, isTarget: true), (tone: neighbour, isTarget: false)]
        }
    }

    nonisolated struct Item: Identifiable, Sendable, Equatable {
        var id: String
        var word: WordTones
        /// The syllable to say in the target tone.
        var syllable: Int
        /// One of the learner's own words (the slip's word too).
        var own: Bool
    }

    /// What a try shows about the syllable.
    nonisolated enum Outcome: String, Codable, Sendable {
        /// Heard as the target tone.
        case clean
        /// Heard as another tone, but the target tone is still likely: a pass, leaning to the tone heard.
        case close
        /// Not a pass.
        case miss

        var passes: Bool { self != .miss }
    }

    /// The practice's target for a slip: the syllable's tone as natives say it and the tone said before it (else after
    /// it). nil when that tone is not 1–4 or the syllable's tone is changed by a rule (that slip is the rule practice's).
    static func target(_ slip: ToneSlip, word: WordTones) -> Target? {
        let said = ToneSandhi.surface(word)
        let k = slip.syllable
        guard said.count == word.syllables.count, said.indices.contains(k), (1...4).contains(said[k].said),
              said[k].change == nil else { return nil }
        if k > 0 { return Target(tone: said[k].said, neighbour: said[k - 1].said, before: true) }
        if k + 1 < said.count { return Target(tone: said[k].said, neighbour: said[k + 1].said, before: false) }
        return Target(tone: said[k].said, neighbour: nil, before: false)
    }

    /// The syllables of a word that fit the target: said in its tone with no rule changing it, with the neighbour's
    /// tone on the same side (a target alone: a word of one syllable). Words of one to four syllables, without 一 or 不
    /// (their tone moves with the next one).
    static func places(_ word: WordTones, _ t: Target) -> [Int] {
        let n = word.syllables.count
        guard (1...4).contains(n), !word.headword.contains(ToneSandhi.yi), !word.headword.contains(ToneSandhi.bu) else {
            return []
        }
        let said = ToneSandhi.surface(word)
        guard said.count == n else { return [] }
        guard let neighbour = t.neighbour else {
            return n == 1 && said[0].said == t.tone && said[0].change == nil ? [0] : []
        }
        return (0..<n).filter { k in
            guard said[k].said == t.tone, said[k].change == nil else { return false }
            let j = t.before ? k - 1 : k + 1
            return said.indices.contains(j) && said[j].said == neighbour
        }
    }

    // MARK: - The fixed words

    /// Common two-syllable words for each pair of tones (none for 3 + 3: its first syllable changes), Taiwan readings.
    /// Written for the app, not yet checked by a Taiwanese speaker.
    static let fixed: [(text: String, pinyin: String)] = [
        ("咖啡", "kā fēi"), ("今天", "jīn tiān"), ("飛機", "fēi jī"), // l10n-ignore
        ("中文", "zhōng wén"), ("歡迎", "huān yíng"), ("家人", "jiā rén"), // l10n-ignore
        ("鉛筆", "qiān bǐ"), ("開始", "kāi shǐ"), ("身體", "shēn tǐ"), // l10n-ignore
        ("天氣", "tiān qì"), ("商店", "shāng diàn"), ("音樂", "yīn yuè"), // l10n-ignore
        ("房間", "fáng jiān"), ("時間", "shí jiān"), ("明天", "míng tiān"), // l10n-ignore
        ("學習", "xué xí"), ("銀行", "yín háng"), ("同學", "tóng xué"), // l10n-ignore
        ("蘋果", "píng guǒ"), ("牛奶", "niú nǎi"), ("游泳", "yóu yǒng"), // l10n-ignore
        ("學校", "xué xiào"), ("文化", "wén huà"), // l10n-ignore
        ("老師", "lǎo shī"), ("每天", "měi tiān"), ("手機", "shǒu jī"), // l10n-ignore
        ("旅行", "lǚ xíng"), ("美國", "měi guó"), ("小時", "xiǎo shí"), // l10n-ignore
        ("考試", "kǎo shì"), ("比賽", "bǐ sài"), ("好看", "hǎo kàn"), // l10n-ignore
        ("麵包", "miàn bāo"), ("汽車", "qì chē"), ("唱歌", "chàng gē"), // l10n-ignore
        ("問題", "wèn tí"), ("練習", "liàn xí"), ("去年", "qù nián"), // l10n-ignore
        ("電腦", "diàn nǎo"), ("報紙", "bào zhǐ"), ("字典", "zì diǎn"), // l10n-ignore
        ("上課", "shàng kè"), ("電視", "diàn shì"), ("介紹", "jiè shào"), // l10n-ignore
    ]

    /// The fixed words that fit a target: the two-syllable list, or for a target alone the one-syllable words of the
    /// listening sets (`ListeningDrill.sets`) in its tone.
    static func fixedWords(_ t: Target) -> [WordTones] {
        let words: [WordTones]
        if t.neighbour == nil {
            words = ListeningDrill.sets.flatMap { $0.choices }.filter { $0.tones == [t.tone] }
                .compactMap { WordTones.make(headword: $0.text, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
        } else {
            words = fixed.compactMap { WordTones.make(headword: $0.text, zhuyin: nil, pinyin: $0.pinyin) }
        }
        return words.filter { !places($0, t).isEmpty }
    }

    // MARK: - A session

    /// A session on one target: `count` items. The slip's word (`first`) is the first and again the last item; up to
    /// `ownMost` of the learner's other words that fit come between, then the fixed words. Each word once between the
    /// two (so never the same word twice in a row), the order mixed; shorter when there are not enough words.
    static func session<G: RandomNumberGenerator>(target: Target, first: (word: WordTones, syllable: Int)? = nil,
                                                  words: [WordTones], count: Int = length,
                                                  using rng: inout G) -> [Item] {
        guard count > 0 else { return [] }
        let lead = first.map { Item(id: firstId, word: $0.word, syllable: $0.syllable, own: true) }
        let room = lead == nil ? count : max(0, count - 2)
        var used: Set<String> = []
        if let lead { used.insert(lead.word.headword) }
        var middle: [Item] = []

        func pick(_ word: WordTones, own: Bool, using rng: inout G) -> Item? {
            guard !used.contains(word.headword), let k = places(word, target).randomElement(using: &rng) else { return nil }
            used.insert(word.headword)
            return Item(id: "\(own ? "own" : "fixed")-\(word.headword)-\(k)", word: word, syllable: k, own: own)
        }

        var ownCount = 0
        for w in words.shuffled(using: &rng) where middle.count < room && ownCount < ownMost {
            if let item = pick(w, own: true, using: &rng) {
                middle.append(item)
                ownCount += 1
            }
        }
        for w in fixedWords(target).shuffled(using: &rng) where middle.count < room {
            if let item = pick(w, own: false, using: &rng) { middle.append(item) }
        }
        middle.shuffle(using: &rng)

        guard let lead else { return middle }
        guard !middle.isEmpty else { return [lead] }
        var last = lead
        last.id = lastId
        return [lead] + middle + [last]
    }

    // MARK: - What a try shows

    /// A try's syllable against the target tone (`ToneJudge.Syllable.wanted` is the chance of the tone natives say
    /// there, which is the target tone at every item's syllable).
    static func outcome(_ s: ToneJudge.Syllable, tone: Int) -> Outcome {
        if s.heard == tone { return .clean }
        return s.wanted >= line ? .close : .miss
    }

    /// Whether the pair is said well, from its latest first tries (`ToneSayRecords`): nil while there are too few.
    static func knows(_ recent: [Bool]) -> Bool? {
        guard recent.count >= knownAsked else { return nil }
        return Double(recent.filter { $0 }.count) / Double(recent.count) >= knownRight
    }

    /// `recent` with one more first try, the oldest dropped past `recentKept`.
    static func adding(_ passed: Bool, to recent: [Bool]) -> [Bool] {
        Array((recent + [passed]).suffix(recentKept))
    }

    /// A target to practise, with the slip's word and syllable (the session's first and last item).
    nonisolated struct Pick: Sendable, Equatable {
        var target: Target
        var word: WordTones
        var syllable: Int
    }

    /// The targets to practise, the latest finding first: from the tone slips of the last four weeks put down to the
    /// voice, each pair once, only while its latest first tries do not show it as said well. A finding whose word is
    /// not among `words` (the learner's words, to rebuild its tones) is left out.
    static func targetsToTrain(findings: [ToneTriage.Finding], words: [WordTones], recent: [String: [Bool]],
                               now: Date = Date()) -> [Pick] {
        var out: [Pick] = []
        let mine = findings.filter {
            ($0.cause == .saying || $0.also == .saying) && $0.at <= now && now.timeIntervalSince($0.at) < window
        }
        for f in mine.sorted(by: { $0.at > $1.at }) {
            guard let word = words.first(where: { $0.headword == f.slip.headword }),
                  let t = target(f.slip, word: word), !out.contains(where: { $0.target.key == t.key }),
                  knows(recent[t.key] ?? []) != true else { continue }
            out.append(Pick(target: t, word: word, syllable: f.slip.syllable))
        }
        return out
    }
}

/// The latest first tries of the voice practice, per pair of tones (`ToneSayDrill.Target.key`), per account, on this
/// phone only.
@MainActor
enum ToneSayRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.toneSay.\(userId ?? "-")" }

    static var all: [String: [Bool]] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([String: [Bool]].self, from: data) else { return [:] }
        return raw
    }

    static func add(_ passed: Bool, target: ToneSayDrill.Target) {
        var raw = all
        raw[target.key] = ToneSayDrill.adding(passed, to: raw[target.key] ?? [])
        guard let data = try? JSONEncoder().encode(raw) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
