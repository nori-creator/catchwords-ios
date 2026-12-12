import Foundation

/// Why a tone came out wrong. The same wrong tone has different causes, and each needs its own practice — saying a word
/// again and again does not help a learner who remembers it with the wrong tone, or who cannot hear the two tones apart:
///
/// - Learners of Mandarin can tell tones apart in single syllables almost as natives do and still fail to use them in
///   words: what is weak is the tone stored with each word (Pelzl, Lau, Guo & DeKeyser 2019, Studies in Second Language
///   Acquisition 41; Pelzl 2019, a review of the psycholinguistic evidence).
/// - Training the ear with many voices improves the tones a learner says as well (Wang, Jongman & Sereno 2003, JASA 113),
///   so a pair that is not heard is trained by listening first.
///
/// Read from abstracts and reviews; the split into causes and the two quick checks below are this app's own design.
nonisolated enum ToneCause: String, Codable, Sendable, Equatable, CaseIterable {
    /// 覚え違い: the learner does not know which tone the word has.
    case memory
    /// 変調: the learner said the tone as the dictionary writes it, where natives change it (3 + 3, 一, 不).
    case rule
    /// 聞こえていない: the learner cannot tell the right tone from the one they said.
    case hearing
    /// 言えない: knows the tone and hears it, and the voice still does something else.
    case saying
}

/// One syllable said in another tone: what the check works on. Numbers only.
nonisolated struct ToneSlip: Codable, Sendable, Equatable {
    var headword: String
    var syllable: Int
    /// The tone the dictionary writes (what the learner has to remember), the tone natives say there (after the
    /// changes of `ToneSandhi`), and the tone the try sounded like. All 1–4.
    var written: Int
    var wanted: Int
    var heard: Int

    /// Natives say another tone here than the dictionary writes.
    var isChanged: Bool { written != wanted }
    /// The try had the dictionary's tone where natives change it.
    var saidAsWritten: Bool { isChanged && heard == written }

    /// nil unless the three tones are 1–4 and the try's differs from the natives'.
    static func make(word: WordTones, syllable k: Int, heard: Int) -> ToneSlip? {
        guard word.syllables.indices.contains(k) else { return nil }
        let written = word.syllables[k].tone
        // No `[safe:]`: it is the app's (main actor) subscript, and this runs anywhere.
        let surface = ToneSandhi.surface(word)
        let wanted = surface.indices.contains(k) ? surface[k].said : written
        guard (1...4).contains(written), (1...4).contains(wanted), (1...4).contains(heard), heard != wanted else { return nil }
        return ToneSlip(headword: word.headword, syllable: k, written: written, wanted: wanted, heard: heard)
    }
}

nonisolated enum ToneTriage {
    /// What the check found.
    nonisolated struct Finding: Codable, Sendable, Equatable {
        var slip: ToneSlip
        var cause: ToneCause
        /// A second cause to work on after the first (e.g. not heard, and not known either).
        var also: ToneCause?
        /// From the two quick checks (true), or read from the learner's records without asking (false).
        var asked: Bool
        var at: Date
    }

    /// How many times the two versions are played for 「どちらが第n声？」. Both must be right: one lucky guess in two
    /// would pass half the learners who cannot hear the pair; two in a row pass a quarter.
    static let hearingTrials = 2
    /// From the listening records: at least this many questions on the pair before they say anything, and the share
    /// missed from which the pair counts as not heard. A learner guessing between two misses half; natives miss almost
    /// none; a quarter is halfway.
    static let recordsAsked = 4
    static let recordsMissed = 0.25
    /// A finding is used again for the same syllable of the same word this long (then the check is offered again).
    static let fresh: TimeInterval = 14 * 86_400

    /// The cause, from the two quick checks. `knewTone`: the learner picked the dictionary's tone for the syllable.
    /// `heard`: each 「どちらが第n声？」 answer (empty when the two versions could not be made: then hearing is not judged).
    ///
    /// The order is the order practice has to go in. A tone said as written at a change the learner did not make is the
    /// rule (the tone itself was known). A pair that is not heard comes before everything else: neither remembering
    /// nor saying a difference works while it cannot be heard. Then the tone not known. Only when it is known and
    /// heard is the saying itself the cause.
    static func decide(_ slip: ToneSlip, knewTone: Bool, heard: [Bool]) -> (cause: ToneCause, also: ToneCause?) {
        let hears = heard.allSatisfy { $0 }
        if slip.saidAsWritten, knewTone { return (.rule, hears ? nil : .hearing) }
        if !hears { return (.hearing, knewTone ? nil : .memory) }
        if !knewTone { return (.memory, nil) }
        return (.saying, nil)
    }

    /// Whether the learner hears the two tones apart, from the listening counts (聞き分け, 聞いてから言う, the pair's own
    /// practice): nil while there are too few questions on the pair. From the latest answers when there are enough of
    /// them (what the ear does now, after practice), else from the lifetime counts (records saved before the latest
    /// answers were kept).
    static func hearsPair(_ stats: ListeningStats, _ a: Int, _ b: Int) -> Bool? {
        let recent = stats.recentPair(a, b)
        let (asked, missed) = recent.asked >= recordsAsked ? recent : stats.pair(a, b)
        guard asked >= recordsAsked else { return nil }
        return Double(missed) / Double(asked) < recordsMissed
    }

    /// The cause as far as the records give it, without asking; nil when they do not (the screen then offers the
    /// check). In this order: the same syllable's finding from the last two weeks; a tone said as written at a change
    /// (the rule — the likeliest reading of it; the check tells it from a tone not known); a pair the listening counts
    /// show as not heard.
    static func guess(_ slip: ToneSlip, last: Finding?, listening: ListeningStats, now: Date = Date()) -> Finding? {
        if let last, last.slip.headword == slip.headword, last.slip.syllable == slip.syllable,
           now.timeIntervalSince(last.at) < fresh, last.at <= now {
            // The same cause only while it still fits this slip: a rule finding needs the tone said as written again.
            if last.cause != .rule || slip.saidAsWritten {
                return Finding(slip: slip, cause: last.cause, also: last.also, asked: false, at: now)
            }
        }
        if slip.saidAsWritten { return Finding(slip: slip, cause: .rule, also: nil, asked: false, at: now) }
        if hearsPair(listening, slip.wanted, slip.heard) == false {
            return Finding(slip: slip, cause: .hearing, also: nil, asked: false, at: now)
        }
        return nil
    }

    /// The slip a check stopped on, when it was one syllable's tone.
    static func slip(_ check: SpeakGate.Check) -> ToneSlip? { check.slip }

    /// How the findings of the last `window` split by cause (the daily page's 「間違いの原因」), each word's syllable once
    /// (its latest finding).
    static func causes(_ findings: [Finding], now: Date = Date(), window: TimeInterval = 28 * 86_400) -> [ToneCause: Int] {
        var latest: [String: Finding] = [:]
        for f in findings where now.timeIntervalSince(f.at) < window {
            let key = ToneTriageRecords.key(f.slip)
            if let old = latest[key], old.at >= f.at { continue }
            latest[key] = f
        }
        return latest.values.reduce(into: [:]) { $0[$1.cause, default: 0] += 1 }
    }
}

nonisolated extension ListeningStats {
    /// The single-tone questions on either tone of a pair, and how many of them were answered with the other one.
    func pair(_ a: Int, _ b: Int) -> (asked: Int, missed: Int) {
        let ka = Self.key([a]), kb = Self.key([b])
        let asked = (self.asked[ka] ?? 0) + (self.asked[kb] ?? 0)
        let missed = (confusions["\(ka)>\(kb)"] ?? 0) + (confusions["\(kb)>\(ka)"] ?? 0)
        return (asked, missed)
    }
    /// The same over the latest answers kept for each of the two tones (`recent`).
    func recentPair(_ a: Int, _ b: Int) -> (asked: Int, missed: Int) {
        let heardA = recent?[Self.key([a])] ?? [], heardB = recent?[Self.key([b])] ?? []
        return (heardA.count + heardB.count, heardA.filter { $0 == b }.count + heardB.filter { $0 == a }.count)
    }
}

/// The findings, per account, on this phone only (numbers and the words; never a voice).
@MainActor
enum ToneTriageRecords {
    private static let kept = 300

    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.triage.\(userId ?? "-")" }
    nonisolated static func key(_ slip: ToneSlip) -> String { "\(slip.headword)#\(slip.syllable)" }

    static var all: [ToneTriage.Finding] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let list = try? JSONDecoder().decode([ToneTriage.Finding].self, from: data) else { return [] }
        return list
    }

    /// The latest finding for this syllable of this word.
    static func last(_ slip: ToneSlip) -> ToneTriage.Finding? {
        all.last { $0.slip.headword == slip.headword && $0.slip.syllable == slip.syllable }
    }

    static func add(_ finding: ToneTriage.Finding) {
        var list = all
        list.append(finding)
        if list.count > kept { list.removeFirst(list.count - kept) }
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}

/// Pinyin said in another tone, for 「こう聞こえました」: 「xué」 heard as the 3rd → 「xuě」.
nonisolated enum PinyinTone {
    /// The combining mark of each tone (macron, acute, caron, grave); the neutral tone has none.
    private static let marks: [Int: String] = [1: "\u{0304}", 2: "\u{0301}", 3: "\u{030C}", 4: "\u{0300}"]

    /// The syllable with `tone`'s mark on the vowel pinyin puts it on: a or e when there is one, the o of ou, else
    /// the last vowel (so iu marks the u and ui the i).
    static func retone(_ pinyin: String, to tone: Int) -> String {
        let plain = Array(PhoneEar.toneless(pinyin))
        guard let mark = marks[tone] else { return String(plain) }
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "ü"]
        let at: Int? = plain.firstIndex { $0 == "a" || $0 == "e" }
            ?? plain.indices.first { plain[$0] == "o" && $0 + 1 < plain.count && plain[$0 + 1] == "u" }
            ?? plain.lastIndex { vowels.contains($0) }
        guard let at else { return String(plain) }
        let out = String(plain[...at]) + mark + String(plain[(at + 1)...])
        return out.precomposedStringWithCanonicalMapping
    }
}
