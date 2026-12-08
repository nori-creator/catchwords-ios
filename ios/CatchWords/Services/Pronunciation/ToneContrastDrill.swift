import Foundation

/// 「言い分け」 (the redesign's pillar 3, 2026-12-08): two real words that differ only in tone (買 mǎi / 賣 mài, 汽車 /
/// 騎車), the learner says the one asked, and the tone judge says which of the two it heard — the learner sees at once
/// whether a Taiwanese listener would take it for the other word.
///
/// - Choosing between two words is what the judge does best: on real Taiwanese voices with a clear tone put in, it
///   picked the right one of two 92–100 % of the time for every pair of tones but the 2nd and the 3rd, where it was
///   right only 13–43 % (lab README, 2026-12-07 「2 つの声調のどちらを言ったか」) — so the 2nd–3rd pairs are left out
///   until a Taiwanese helper's recordings decide them.
/// - Both words of a pair one after the other, in a random order: the practice is to make the difference, and a
///   learner who says both the same way gets one of them wrong whichever way they lean.
/// - Real words with their meanings, so a slip shows what it costs (水餃 said as 睡覺 is "sleep", not "dumplings").
///
/// Four pairs (eight words) a session, three tries per word, the first try counting; the twelve latest first tries kept
/// per pair of tones and the 85 % from which a pair counts as said apart are this app's choice. Readings follow the
/// Ministry of Education's dictionary (Taiwan); the list is the app's own, not yet checked by a Taiwanese speaker.
///
/// Pure: the pairs, the session and what a try shows. Recording and the records are the screen's job
/// (`ToneContrastView`, `ToneContrastRecords`).
nonisolated enum ToneContrastDrill {
    static let pairsPerSession = 4
    static let triesPerWord = 3
    static let recentKept = 12
    static let knownAsked = 6
    static let knownRight = 0.85
    /// A slip's pair of tones is preferred for this long.
    static let window: TimeInterval = 28 * 86_400
    /// Under this share for the word asked (of the two), the try is shown as "in between" rather than as the other
    /// word — still not right, but said less clearly wrong (the bar's middle third).
    static let clearShare = 0.67

    /// One word of a pair: its characters, readings, the tones written, and its meaning's id (`ToneContrastView.meaning`).
    nonisolated struct Word: Sendable, Equatable, Hashable {
        var text: String
        var zhuyin: String
        var pinyin: String
        var meaning: String

        var tones: WordTones? { WordTones.make(headword: text, zhuyin: zhuyin, pinyin: pinyin) }
    }

    nonisolated struct Pair: Sendable, Equatable, Identifiable {
        var id: String
        var a: Word
        var b: Word
    }

    static func w(_ text: String, _ zhuyin: String, _ pinyin: String, _ meaning: String) -> Word {
        Word(text: text, zhuyin: zhuyin, pinyin: pinyin, meaning: meaning)
    }

    /// The pairs, each word with its meaning's id.
    static let pairs: [Pair] = [
        Pair(id: "mai", a: w("買", "ㄇㄞˇ", "mǎi", "buy"), b: w("賣", "ㄇㄞˋ", "mài", "sell")), // l10n-ignore
        Pair(id: "tang", a: w("湯", "ㄊㄤ", "tāng", "soup"), b: w("糖", "ㄊㄤˊ", "táng", "sugar")), // l10n-ignore
        Pair(id: "tang4", a: w("糖", "ㄊㄤˊ", "táng", "sugar"), b: w("燙", "ㄊㄤˋ", "tàng", "scalding")), // l10n-ignore
        Pair(id: "ma", a: w("媽", "ㄇㄚ", "mā", "mom"), b: w("罵", "ㄇㄚˋ", "mà", "scold")), // l10n-ignore
        Pair(id: "ba", a: w("八", "ㄅㄚ", "bā", "eight"), b: w("爸", "ㄅㄚˋ", "bà", "dad")), // l10n-ignore
        Pair(id: "qi", a: w("七", "ㄑㄧ", "qī", "seven"), b: w("騎", "ㄑㄧˊ", "qí", "ride")), // l10n-ignore
        Pair(id: "ji", a: w("雞", "ㄐㄧ", "jī", "chicken"), b: w("寄", "ㄐㄧˋ", "jì", "mail")), // l10n-ignore
        Pair(id: "yan", a: w("煙", "ㄧㄢ", "yān", "smoke"), b: w("眼", "ㄧㄢˇ", "yǎn", "eye")), // l10n-ignore
        Pair(id: "yan4", a: w("鹽", "ㄧㄢˊ", "yán", "salt"), b: w("驗", "ㄧㄢˋ", "yàn", "test")), // l10n-ignore
        Pair(id: "wen", a: w("溫", "ㄨㄣ", "wēn", "warm"), b: w("問", "ㄨㄣˋ", "wèn", "ask")), // l10n-ignore
        Pair(id: "qiche", a: w("汽車", "ㄑㄧˋ ㄔㄜ", "qìchē", "car"), b: w("騎車", "ㄑㄧˊ ㄔㄜ", "qíchē", "rideBike")), // l10n-ignore
        Pair(id: "jiaoshi", a: w("教室", "ㄐㄧㄠˋ ㄕˋ", "jiàoshì", "classroom"), b: w("教師", "ㄐㄧㄠˋ ㄕ", "jiàoshī", "teacher")), // l10n-ignore
        Pair(id: "zhuren", a: w("主人", "ㄓㄨˇ ㄖㄣˊ", "zhǔrén", "owner"), b: w("主任", "ㄓㄨˇ ㄖㄣˋ", "zhǔrèn", "chief")), // l10n-ignore
        Pair(id: "laoshi", a: w("老師", "ㄌㄠˇ ㄕ", "lǎoshī", "sensei"), b: w("老是", "ㄌㄠˇ ㄕˋ", "lǎoshì", "always")), // l10n-ignore
        Pair(id: "shuijiao", a: w("水餃", "ㄕㄨㄟˇ ㄐㄧㄠˇ", "shuǐjiǎo", "dumplings"), b: w("睡覺", "ㄕㄨㄟˋ ㄐㄧㄠˋ", "shuìjiào", "sleep")), // l10n-ignore
    ]

    /// The syllables where the two words differ, with the tone natives say in each (after 3 + 3).
    static func differing(_ pair: Pair) -> [(syllable: Int, a: Int, b: Int)] {
        guard let ta = pair.a.tones, let tb = pair.b.tones, ta.syllables.count == tb.syllables.count else { return [] }
        let sa = ToneSandhi.surface(ta).map(\.said), sb = ToneSandhi.surface(tb).map(\.said)
        return sa.indices.compactMap { k in sa[k] == sb[k] ? nil : (k, sa[k], sb[k]) }
    }

    /// The pair's tone contrasts as keys, lower tone first ("1-4"); a two-syllable pair can have two.
    static func contrasts(_ pair: Pair) -> [String] {
        differing(pair).map { "\(min($0.a, $0.b))-\(max($0.a, $0.b))" }
    }

    /// A pair the judge can tell apart: no 2nd–3rd contrast (see above).
    static func usable(_ pair: Pair) -> Bool {
        let c = contrasts(pair)
        return !c.isEmpty && !c.contains("2-3")
    }

    static var usablePairs: [Pair] { pairs.filter(usable) }

    /// One word to say.
    nonisolated struct Item: Sendable, Equatable, Identifiable {
        var id: String
        var pair: Pair
        /// The word asked: true for `pair.a`.
        var saysA: Bool
        var word: Word { saysA ? pair.a : pair.b }
        var other: Word { saysA ? pair.b : pair.a }
    }

    /// A session: `pairsPerSession` pairs, each word once and the two in a row (random which first). Pairs with a tone
    /// contrast the learner slipped on lately come first, then those whose recent tries were weakest, then the rest at
    /// random; never a pair whose contrast is already in the session.
    static func session<G: RandomNumberGenerator>(slipped: Set<String>, recent: [String: [Bool]],
                                                  using rng: inout G) -> [Item] {
        func weakness(_ p: Pair) -> Double {
            let shares = contrasts(p).compactMap { key -> Double? in
                guard let r = recent[key], !r.isEmpty else { return nil }
                return Double(r.filter { $0 }.count) / Double(r.count)
            }
            return shares.min() ?? 0.5
        }
        var pool = usablePairs.shuffled(using: &rng)
        pool.sort { x, y in
            let sx = contrasts(x).contains(where: slipped.contains), sy = contrasts(y).contains(where: slipped.contains)
            if sx != sy { return sx }
            return weakness(x) < weakness(y)
        }
        var chosen: [Pair] = []
        var seen: Set<String> = []
        for p in pool where chosen.count < pairsPerSession {
            let c = Set(contrasts(p))
            guard c.isDisjoint(with: seen) else { continue }
            chosen.append(p)
            seen.formUnion(c)
        }
        if chosen.count < pairsPerSession {
            for p in pool where chosen.count < pairsPerSession && !chosen.contains(p) { chosen.append(p) }
        }
        return chosen.flatMap { p -> [Item] in
            let aFirst = Bool.random(using: &rng)
            return [Item(id: "\(p.id)-\(aFirst ? "a" : "b")", pair: p, saysA: aFirst),
                    Item(id: "\(p.id)-\(aFirst ? "b" : "a")", pair: p, saysA: !aFirst)]
        }
    }

    /// The tone contrasts the learner slipped on in the last four weeks (a word's tone heard as another), 2nd–3rd left
    /// out.
    static func slipped(_ findings: [ToneTriage.Finding], now: Date = Date()) -> Set<String> {
        Set(findings.filter { now.timeIntervalSince($0.at) <= window }.compactMap { f -> String? in
            let a = f.slip.wanted, b = f.slip.heard
            guard a != b, (1...4).contains(a), (1...4).contains(b) else { return nil }
            let key = "\(min(a, b))-\(max(a, b))"
            return key == "2-3" ? nil : key
        })
    }

    /// What a try showed: the share of the word asked against the other (0…1, from the judge's chances of each
    /// word's tones on the syllables where they differ), and which one it was taken for.
    nonisolated struct Heard: Sendable, Equatable {
        /// The asked word's share: over 0.5 it was taken for the word asked.
        var share: Double
        var right: Bool { share > 0.5 }
        /// Clearly one or the other (outside the bar's middle third).
        var clear: Bool { share >= ToneContrastDrill.clearShare || share <= 1 - ToneContrastDrill.clearShare }
    }

    /// The asked word's share from the judge's reading of the try against each word (`ToneJudge.judge` with each word,
    /// the same take): the product of the chances on the differing syllables, normalised over the two words.
    static func heard(asked: [ToneJudge.Syllable], other: [ToneJudge.Syllable], differing: [Int]) -> Heard? {
        guard !differing.isEmpty, differing.allSatisfy({ asked.indices.contains($0) && other.indices.contains($0) })
        else { return nil }
        let floor = 1e-4
        let la = differing.map { log(max(asked[$0].wanted, floor)) }.reduce(0, +)
        let lb = differing.map { log(max(other[$0].wanted, floor)) }.reduce(0, +)
        let share = 1 / (1 + exp(lb - la))
        return Heard(share: share)
    }

    static func adding(_ right: Bool, to recent: [Bool]) -> [Bool] {
        Array((recent + [right]).suffix(recentKept))
    }

    /// Whether a contrast is said apart, from its latest first tries (nil: too few).
    static func knows(_ recent: [Bool]) -> Bool? {
        guard recent.count >= knownAsked else { return nil }
        return Double(recent.filter { $0 }.count) / Double(recent.count) >= knownRight
    }
}

/// The latest first tries of 言い分け per tone contrast ("1-4"), per account, on this phone only.
@MainActor
enum ToneContrastRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.toneContrast.\(userId ?? "-")" }

    static var all: [String: [Bool]] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([String: [Bool]].self, from: data) else { return [:] }
        return raw
    }

    /// A first try on a pair: counted for each of its contrasts.
    static func add(_ right: Bool, pair: ToneContrastDrill.Pair) {
        var raw = all
        for key in ToneContrastDrill.contrasts(pair) {
            raw[key] = ToneContrastDrill.adding(right, to: raw[key] ?? [])
        }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
