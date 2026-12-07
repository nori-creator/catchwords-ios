import Foundation

/// What each lab recording is compared with, to measure the engine three ways.
nonisolated enum LabReference: String, CaseIterable, Sendable, Identifiable {
    /// Other natives' right readings (of the word, or of words with the same tones) — what a learner gets. The honest
    /// test: the speaker being judged is never in their own band.
    case otherSpeakers
    /// The same speaker's other right readings of the word — a check of the steps themselves (one voice, one scale).
    case sameSpeaker
    /// The app's AI voice — what a learner gets for a word no native has recorded yet.
    case aiVoice

    var id: String { rawValue }
}

/// One recording judged against one reference.
nonisolated struct LabVerdict: Sendable, Equatable {
    var score: ProsodyScore
    /// Right reading: the whole word is in the natives' range (score ≥ 85).
    var inRange: Bool
    /// Right reading: every syllable is.
    var everySyllable: Bool
    /// Changed reading: a changed syllable falls outside the range (< 85) — the learner would not be told 「ネイティブの範囲」.
    var detected: Bool
    /// Changed reading: the weakest syllable (the one the advice is about) is a changed one, and outside the range.
    var located: Bool
    /// Changed reading: a changed syllable is under 65 (「違う」, not 「あと少し」).
    var strong: Bool
    /// How many natives' recordings the band came from (1 for the AI voice).
    var bandTakes: Int
}

nonisolated struct LabResult: Sendable, Identifiable {
    var take: LabTake
    var verdicts: [LabReference: LabVerdict]
    var id: UUID { take.id }

    /// Wrong for this reference: a right reading outside the range, or a changed one not detected.
    func missed(_ ref: LabReference) -> Bool {
        guard let v = verdicts[ref] else { return false }
        return take.isCorrect ? !v.inRange : !v.detected
    }
}

nonisolated struct LabSummary: Sendable, Equatable {
    var correct = 0
    var correctInRange = 0
    var correctEverySyllable = 0
    var wrong = 0
    var wrongDetected = 0
    var wrongLocated = 0
    var wrongStrong = 0
    /// Right and changed readings with no band to compare with (no other natives yet, no AI voice).
    var unjudged = 0

    var correctRate: Double? { correct > 0 ? Double(correctInRange) / Double(correct) : nil }
    var detectRate: Double? { wrong > 0 ? Double(wrongDetected) / Double(wrong) : nil }

    /// nil until there are enough recordings to say (`LabEvaluation.minimumEach` of each kind).
    var passes: Bool? {
        guard correct >= LabEvaluation.minimumEach, wrong >= LabEvaluation.minimumEach,
              let c = correctRate, let d = detectRate else { return nil }
        return c >= LabEvaluation.correctPass && d >= LabEvaluation.detectPass
    }
}

/// The accuracy table of 段0. Pass lines (decided 2026-11-29 with the owner): right readings in the natives' range
/// ≥ 95 %, changed tones caught ≥ 90 %, with at least 20 of each.
nonisolated enum LabEvaluation {
    static let correctPass = 0.95
    static let detectPass = 0.90
    static let minimumEach = 20

    /// `aiBands`: the AI voice's band for each headword measured so far.
    static func evaluate(_ takes: [LabTake], aiBands: [String: ProsodyBand]) -> (results: [LabResult],
                                                                                 summaries: [LabReference: LabSummary]) {
        let rights = takes.filter(\.isCorrect)
        var results: [LabResult] = []
        var summaries = Dictionary(uniqueKeysWithValues: LabReference.allCases.map { ($0, LabSummary()) })
        // A changed consonant or vowel has the word's tones: it belongs to the consonant and vowel tables, not this one.
        for take in takes where !take.isSoundChange {
            var verdicts: [LabReference: LabVerdict] = [:]
            for ref in LabReference.allCases {
                let reference: (ProsodyBand, Int)?
                switch ref {
                case .otherSpeakers:
                    let pool = rights.filter { $0.speaker != take.speaker }
                    reference = band(for: take, own: pool.filter { $0.headword == take.headword },
                                     pattern: pool.filter { $0.headword != take.headword && $0.pattern != nil && $0.pattern == take.pattern })
                case .sameSpeaker:
                    let own = rights.filter { $0.speaker == take.speaker && $0.headword == take.headword && $0.id != take.id }
                    reference = band(for: take, own: own, pattern: [])
                case .aiVoice:
                    reference = aiBands[take.headword].map { ($0, 1) }
                }
                var summary = summaries[ref] ?? LabSummary()
                guard let (band, count) = reference,
                      let score = ProsodyScore.score(NormalizedSyllable.make(take.take, range: take.range), against: band)
                else {
                    summary.unjudged += 1
                    summaries[ref] = summary
                    continue
                }
                let verdict = judge(score, take: take, bandTakes: count)
                verdicts[ref] = verdict
                if take.isCorrect {
                    summary.correct += 1
                    if verdict.inRange { summary.correctInRange += 1 }
                    if verdict.everySyllable { summary.correctEverySyllable += 1 }
                } else {
                    summary.wrong += 1
                    if verdict.detected { summary.wrongDetected += 1 }
                    if verdict.located { summary.wrongLocated += 1 }
                    if verdict.strong { summary.wrongStrong += 1 }
                }
                summaries[ref] = summary
            }
            results.append(LabResult(take: take, verdicts: verdicts))
        }
        return (results, summaries)
    }

    static func judge(_ score: ProsodyScore, take: LabTake, bandTakes: Int) -> LabVerdict {
        let rows = score.syllables
        let changed = take.changed.filter { rows.indices.contains($0) }
        let weakest = rows.indices.min(by: { rows[$0].total < rows[$1].total })
        let detected = changed.contains { rows[$0].total < ProsodyScore.good }
        return LabVerdict(
            score: score,
            inRange: score.total >= ProsodyScore.good,
            everySyllable: rows.allSatisfy { $0.total >= ProsodyScore.good },
            detected: detected,
            located: detected && weakest.map { changed.contains($0) } == true,
            strong: changed.contains { rows[$0].total < ProsodyScore.close },
            bandTakes: bandTakes
        )
    }

    /// The band by the learner's own rule (`NativeBandRule`), and how many recordings it holds.
    private static func band(for take: LabTake, own: [LabTake], pattern: [LabTake]) -> (ProsodyBand, Int)? {
        func recording(_ t: LabTake) -> NativeProsodyRecording {
            NativeProsodyRecording(speaker: t.speaker, range: t.range, take: t.take, headword: t.headword)
        }
        guard let ref = NativeBandRule.build(headword: take.headword, syllables: take.take.syllables.count,
                                             own: own.map(recording), pattern: pattern.map(recording)) else { return nil }
        return (ref.band, ref.band.takes)
    }
}
