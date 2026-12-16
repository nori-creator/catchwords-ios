import Foundation

/// 発音の成長の六角形 — オーナーが 2026-11-29 に選んだ案 A（模型 https://claude.ai/artifact/K71FBP8rEkXsvEoPPdyAJE）: the six
/// elements of Taiwan Mandarin pronunciation, from the learner's own judged tries on this phone (no voice kept). The split
/// follows the national Mandarin test (聲母・韻母・聲調・語流音變) and research's sound / tone / intensity / rhythm:
/// 声調 = 1–4声 said with their own tone (pitch height and movement against the natives' band), 変調・軽声 = the syllables
/// whose tone changes (3声＋3声・一・不, `ToneSandhi`) or is light, 子音 = the stops' breath (`ConsonantScore`), 母音 = not
/// shown until a judge passes on natives (準備中), 強弱 = each syllable's loudness shape, リズム = its length and the word's
/// speed. The middle number, ネイティブ度, totals the measured elements: how close to a native's pronunciation. 通じる度
/// (the phone's recognition) is a separate number, not a corner.
nonisolated enum PronunciationSkill: String, CaseIterable, Sendable, Identifiable {
    /// Clockwise from the top.
    case tone, sandhi, consonant, vowel, stress, rhythm

    var id: String { rawValue }
}

nonisolated struct SkillReport: Sendable, Equatable {
    /// Each element this period (nil: not measured, or fewer than `PronunciationSkills.minSyllables` syllables).
    var values: [PronunciationSkill: Int]
    /// The same, the period before (the dashed outline, 「先週より +n」).
    var before: [PronunciationSkill: Int]
    /// Syllables each element was worked out from this period (for 「あと n 音節」).
    var counts: [PronunciationSkill: Int]
    /// ネイティブ度 now and the period before.
    var overall: Int?
    var overallBefore: Int?
    /// Judged tries this period.
    var tries: Int

    /// The element that rose most since the period before (by `improvedBy` or more).
    var mostImproved: PronunciationSkill? {
        values.compactMap { s, v -> (PronunciationSkill, Int)? in
            guard let b = before[s], v - b >= PronunciationSkills.improvedBy else { return nil }
            return (s, v - b)
        }.max { $0.1 < $1.1 }?.0
    }

    /// Where practice gains most: the measured element whose distance to the natives, times its weight, is largest.
    var focus: PronunciationSkill? {
        values.compactMap { s, v -> (PronunciationSkill, Double)? in
            let gap = Double(PronunciationSkills.nativeLine - v) * (PronunciationSkills.weights[s] ?? 0)
            return gap > 0 ? (s, gap) : nil
        }.max { $0.1 < $1.1 }?.0
    }

    /// Syllables still needed before the element shows (0 when it shows or is not measured at all).
    func missing(_ s: PronunciationSkill) -> Int {
        guard values[s] == nil, PronunciationSkills.measured.contains(s) else { return 0 }
        return max(0, PronunciationSkills.minSyllables - (counts[s] ?? 0))
    }
}

nonisolated enum PronunciationSkills {
    /// The elements that have a measurement good enough to show. 母音 waits for a vowel judge that passes on natives
    /// (the formant estimate gave 68 % of native syllables a tongue fix on real voices — AISHELL-3, 2026-11-29).
    /// With the AI ear shown to learners (`PhoneEar.forLearners`), 母音 is measured too.
    static var measured: Set<PronunciationSkill> {
        PhoneEar.forLearners ? Set(PronunciationSkill.allCases) : [.tone, .sandhi, .consonant, .stress, .rhythm]
    }
    /// How much each element counts in ネイティブ度: tones first (they carry the meaning and are what listeners hear
    /// most as a foreign accent), consonants and vowels next, loudness and rhythm least. Only measured elements count,
    /// their weights scaled to add up to 1. Provisional until the lab's native listeners.
    static let weights: [PronunciationSkill: Double] = [
        .tone: 0.25, .sandhi: 0.15, .consonant: 0.20, .vowel: 0.20, .stress: 0.10, .rhythm: 0.10,
    ]
    /// Syllables an element needs in a period before it shows a number.
    static let minSyllables = 8
    /// Elements (声調 among them) ネイティブ度 needs.
    static let minElements = 3
    /// About where natives' own tries land (the trend chart's line).
    static let nativeLine = 97
    /// A change smaller than this is not called 「伸びた」.
    static let improvedBy = 3

    /// Every syllable's numbers said in [from, to), by element. Older tries without syllable parts give their word-level
    /// numbers (声調 then holds the whole word, 変調・軽声 nothing).
    ///
    /// `sentences`: the sentences said in the learning mode (`SentenceHistory`) — each syllable's tone, consonant and
    /// vowel as judged inside the sentence, and the sentence's speed and pauses (their mean, once per syllable) under
    /// リズム.
    static func samples(_ history: [String: [PronunciationHistory.Attempt]], sentences: [SentenceHistory.Entry] = [],
                        from: Date, to: Date) -> [PronunciationSkill: [Int]] {
        var out: [PronunciationSkill: [Int]] = [:]
        for e in sentences where e.at >= from && e.at < to {
            let flow = Int((Double(e.speed + e.pauses) / 2).rounded())
            for p in e.parts {
                if let v = p.tone { out[.tone, default: []].append(v) }
                if let v = p.sandhi { out[.sandhi, default: []].append(v) }
                if let v = p.consonant { out[.consonant, default: []].append(v) }
                if let v = p.vowel { out[.vowel, default: []].append(v) }
                out[.rhythm, default: []].append(flow)
            }
        }
        for (headword, list) in history {
            for a in list where a.at >= from && a.at < to {
                if let parts = a.parts, let written = a.tones, parts.count == written.count, headword.count == written.count {
                    let surface = ToneSandhi.surface(Array(headword), tones: written)
                    for (skill, values) in sort(parts: parts, surface: surface) {
                        out[skill, default: []].append(contentsOf: values)
                    }
                } else {
                    if let v = a.pitch { out[.tone, default: []].append(v) }
                    if let v = a.consonant { out[.consonant, default: []].append(v) }
                    if let v = a.loudness { out[.stress, default: []].append(v) }
                    if let v = a.length { out[.rhythm, default: []].append(v) }
                }
            }
        }
        return out
    }

    /// One try's syllables, by element: a light syllable or one whose tone changes (変調) counts under 変調・軽声, the
    /// others under 声調; every syllable's loudness under 強弱 and its length under リズム; a stop's breath under 子音.
    static func sort(parts: [PronunciationHistory.Part], surface: [ToneSandhi.Syllable]) -> [PronunciationSkill: [Int]] {
        var out: [PronunciationSkill: [Int]] = [:]
        for (k, p) in parts.enumerated() where surface.indices.contains(k) {
            let s = surface[k]
            if s.written == 5 || s.change != nil {
                out[.sandhi, default: []].append(p.pitch)
            } else if (1...4).contains(s.said) {
                out[.tone, default: []].append(p.pitch)
            }
            if let c = p.consonant { out[.consonant, default: []].append(c) }
            if let v = p.vowel { out[.vowel, default: []].append(v) }
            out[.stress, default: []].append(p.loudness)
            out[.rhythm, default: []].append(p.length)
        }
        return out
    }

    /// The elements of one try (the feedback's bars): each element's mean over the word's syllables, with no minimum.
    static func elements(parts: [PronunciationHistory.Part], surface: [ToneSandhi.Syllable]) -> [PronunciationSkill: Int] {
        sort(parts: parts, surface: surface).compactMapValues { v in
            v.isEmpty ? nil : Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
        }
    }

    /// Each measured element's mean, when it has `minSyllables` or more.
    static func summary(_ samples: [PronunciationSkill: [Int]]) -> [PronunciationSkill: Int] {
        var out: [PronunciationSkill: Int] = [:]
        for s in PronunciationSkill.allCases where measured.contains(s) {
            guard let v = samples[s], v.count >= minSyllables else { continue }
            out[s] = Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
        }
        return out
    }

    /// ネイティブ度: the measured elements' weighted average; nil without 声調 or with fewer than `minElements`.
    static func native(_ values: [PronunciationSkill: Int]) -> Int? {
        guard values[.tone] != nil, values.count >= minElements else { return nil }
        var sum = 0.0, weight = 0.0
        for (s, v) in values {
            let w = weights[s] ?? 0
            sum += w * Double(v)
            weight += w
        }
        return weight > 0 ? Int((sum / weight).rounded()) : nil
    }

    /// The `days` up to `now` (this week), against the `days` before them (last week).
    static func report(_ history: [String: [PronunciationHistory.Attempt]], sentences: [SentenceHistory.Entry] = [],
                       days: Int = 7, now: Date = Date()) -> SkillReport {
        let span = Double(days) * 86_400
        let current = samples(history, sentences: sentences, from: now.addingTimeInterval(-span),
                              to: now.addingTimeInterval(1))
        let previous = samples(history, sentences: sentences, from: now.addingTimeInterval(-2 * span),
                               to: now.addingTimeInterval(-span))
        let values = summary(current), before = summary(previous)
        let tries = history.values.flatMap { $0 }.filter { $0.at >= now.addingTimeInterval(-span) && $0.at <= now }.count
            + sentences.filter { $0.at >= now.addingTimeInterval(-span) && $0.at <= now }.count
        return SkillReport(values: values, before: before, counts: current.mapValues(\.count),
                           overall: native(values), overallBefore: native(before), tries: tries)
    }

    /// One point per week for the last `weeks` weeks with enough syllables: ネイティブ度, or one element's mean.
    static func trend(_ history: [String: [PronunciationHistory.Attempt]], sentences: [SentenceHistory.Entry] = [],
                      skill: PronunciationSkill? = nil, weeks: Int = 8, now: Date = Date()) -> [(day: Date, value: Int)] {
        var out: [(day: Date, value: Int)] = []
        for back in stride(from: weeks - 1, through: 0, by: -1) {
            let end = now.addingTimeInterval(-Double(back) * 7 * 86_400)
            let values = summary(samples(history, sentences: sentences, from: end.addingTimeInterval(-7 * 86_400),
                                         to: end.addingTimeInterval(1)))
            let v = skill.map { values[$0] } ?? native(values)
            if let v { out.append((end, v)) }
        }
        return out
    }
}
