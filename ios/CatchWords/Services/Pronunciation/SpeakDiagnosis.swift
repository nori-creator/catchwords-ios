import Foundation

/// One thing to fix in a spoken try, with the learner's number and the natives' (復習で発音の結果, 2026-12-05 — オーナー
/// 「どこが足りないとか、科学的な解説…発音アプリとして一流のもの」).
nonisolated struct SpeakIssue: Sendable, Equatable, Identifiable {
    nonisolated enum Kind: String, Sendable, Equatable, CaseIterable {
        /// The syllable's pitch sits too low / too high on the learner's scale (levels).
        case pitchLow, pitchHigh
        /// A rising tone (2nd, or a 3rd said 2nd) that rises too little / falls instead (rise in levels).
        case riseShort, riseWrongWay
        /// A 4th tone that falls too little (fall in levels), or starts too low (level).
        case fallShort, startLow
        /// A 3rd tone that does not go low enough (its lowest level), or rises at its end (rise in levels).
        case notLowEnough, tailRise
        /// A 1st tone that moves (rise or fall in levels).
        case notLevel
        /// 3+3 said without its change: the first still a low 3rd (rise in levels).
        case sandhi33
        /// The movement differs from the band in a way none of the above names (rise in levels).
        case followShape
        /// A light (neutral) syllable said as long as a full one (its share of the word).
        case neutralLong
        /// A syllable's share of the word (or, for one syllable, its seconds).
        case syllableLong, syllableShort
        /// The whole word (seconds).
        case tempoSlow, tempoFast
        /// Loudness (dB).
        case louder, softer
        /// The breath of a stop or affricate (ms).
        case breathShort, breathLong
        /// The AI ear (`PhoneEar`) hears another consonant / another vowel part than the word's (how likely the
        /// wanted sound is, against the natives' line).
        case consonantSound, vowelSound
    }

    var kind: Kind
    /// nil for the whole word.
    var syllable: Int?
    /// The learner's number and the natives', in the kind's unit.
    var mine: Double
    var model: Double
    /// How much it matters (the order of the list).
    var cost: Double
    /// Which corner of the hexagon it belongs to.
    var skill: PronunciationSkill
    /// For a sound the AI ear heard as another: the sound the word wants and the one it heard (`PhoneEar` names).
    var wanted: String? = nil
    var heard: String? = nil

    var id: String { "\(kind.rawValue)-\(syllable ?? -1)" }

    nonisolated enum Unit: Sendable, Equatable { case level, movement, share, seconds, decibels, milliseconds, chance }

    var unit: Unit {
        switch kind {
        case .pitchLow, .pitchHigh, .startLow, .notLowEnough: .level
        case .riseShort, .riseWrongWay, .fallShort, .tailRise, .notLevel, .sandhi33, .followShape: .movement
        case .neutralLong: .share
        case .syllableLong, .syllableShort: .share
        case .tempoSlow, .tempoFast: .seconds
        case .louder, .softer: .decibels
        case .breathShort, .breathLong: .milliseconds
        case .consonantSound, .vowelSound: .chance
        }
    }
}

/// What a judged try says, for the feedback: each element of the hexagon for this try (声調・変調軽声・子音・強弱・
/// リズム; 母音 stays 準備中), and up to three things to fix, most important first — each on a syllable, of a kind that
/// follows the tone as natives say it in the word (`ToneSandhi`), with the learner's number and the natives'.
/// When every syllable is already in range, `polish` is the one gap still worth a word (the score saturates long before a
/// near miss is gone), on lines natives themselves cross 2 % of the time.
///
/// Measured in the lab (tools/pronunciation-lab/diagnosis.py is the same rules; diagnosis_eval.py, README
/// 「直す所を言い当てるか」): on synthetic learners with one planted mistake, the first issue is the right syllable and
/// kind 100 % of the time for a swapped tone (the one line before: 72 %), 100 % for a 3+3 said without its change,
/// 95 % for a medial aspirated stop said without its breath, 100 % for a light syllable said full, 82 % for a Japanese
/// speaker's near miss; natives' own tries get an issue 1.7 % of the time.
nonisolated struct SpeakDiagnosis: Sendable, Equatable {
    var elements: [PronunciationSkill: Int]
    var issues: [SpeakIssue]
    var polish: SpeakIssue?

    // A domain is an issue when its part of the syllable's score is under these.
    static let pitchOK = 0.80
    static let lengthOK = 0.80
    static let loudnessOK = 0.70
    static let loudnessDb = 4.0
    static let tempoOK = 0.80
    /// How much each domain matters to being understood (tones and the stops' breath change the word; length and
    /// loudness help). Only the order of the list.
    static let importance = (pitch: 1.0, breath: 0.9, length: 0.45, loudness: 0.3)
    static let maxIssues = 3
    // 「さらに近づけるなら」, set on natives (diagnosis_eval.py): natives get one on 2.1 % of their tries.
    static let polishRatio = 0.60
    static let polishLow = 0.60
    static let polishHigh = 0.70
    static let minMove = 0.4

    /// The breath the natives' stops have, ms: aspirated about 50–90 (Lee 2015), unaspirated under 30.
    static let aspiratedTarget = 70.0
    static let unaspiratedTarget = 15.0
    /// A consonant or vowel heard as another changes the word, as a tone does.
    static let phoneImportance = 0.95

    static func make(take: [NormalizedSyllable], band: ProsodyBand, score: ProsodyScore, word: WordTones,
                     breaths: [ConsonantScore.Breath] = [], phones: [[PhoneEar.Verdict]?] = []) -> SpeakDiagnosis {
        let surface = ToneSandhi.surface(word)
        let sounds = PhoneEar.syllableScores(phones, breaths: breaths.map(\.score))
        let parts = PronunciationHistory.parts(score, consonants: sounds.consonants, vowels: sounds.vowels)
        let elements = PronunciationSkills.elements(parts: parts, surface: surface)
        guard take.count == band.syllables.count, take.count == score.syllables.count, take.count == surface.count else {
            return SpeakDiagnosis(elements: elements, issues: [], polish: nil)
        }
        let many = take.count > 1
        let w = ProsodyScore.weights
        var found: [SpeakIssue] = []
        var tempoSaid = false
        for k in take.indices {
            let t = take[k], r = band.syllables[k], s = score.syllables[k], said = surface[k]
            let pitch = (w.height * s.height + w.movement * s.movement) / (w.height + w.movement)
            if pitch < pitchOK, said.said != 5, said.written != 5 {
                found.append(pitchIssue(k, t: t, r: r, s: s, said: said))
            }
            if many {
                let tempo = s.tempo
                if tempo < tempoOK, !tempoSaid, tempo <= s.shareFit {
                    tempoSaid = true
                    found.append(SpeakIssue(kind: s.tempoDiff > 0 ? .tempoSlow : .tempoFast, syllable: nil,
                                            mine: NormalizedSyllable.wordDuration(take), model: band.wordDuration,
                                            cost: importance.length * (1 - tempo), skill: .rhythm))
                } else if s.shareFit < lengthOK {
                    let light = said.written == 5 && t.share > r.share
                    let kind: SpeakIssue.Kind = light ? .neutralLong : (t.share > r.share ? .syllableLong : .syllableShort)
                    let weight = light ? importance.pitch * 0.6 : importance.length
                    found.append(SpeakIssue(kind: kind, syllable: k, mine: t.share, model: r.share,
                                            cost: weight * (1 - s.shareFit), skill: light ? .sandhi : .rhythm))
                }
            } else if s.length < lengthOK {
                found.append(SpeakIssue(kind: t.duration > r.duration ? .syllableLong : .syllableShort, syllable: k,
                                        mine: t.duration, model: r.duration, cost: importance.length * (1 - s.length),
                                        skill: .rhythm))
            }
            if many, s.loudness < loudnessOK, abs(s.loudnessDiff) >= loudnessDb, said.written != 5 {
                found.append(SpeakIssue(kind: s.loudnessDiff < 0 ? .louder : .softer, syllable: k,
                                        mine: t.meanLoudness, model: r.meanLoudness,
                                        cost: importance.loudness * (1 - s.loudness), skill: .stress))
            }
            var breathSaid = false
            // With the AI ear's verdict on this consonant, the ear says whether it is off and the breath's length how
            // (the ear told aspirated from unaspirated far better on real learners — `PhoneEar.syllableScores`): a
            // breath out of range on a consonant the ear heard right is not an issue.
            let earInitial = phones.indices.contains(k) ? phones[k]?.first { $0.part == .initial } : nil
            if breaths.indices.contains(k), let judged = breaths[k].judged, judged == .tooShort || judged == .tooLong,
               earInitial?.wrong != false {
                let aspirated = breaths[k].kind == .aspirated
                breathSaid = true
                found.append(SpeakIssue(kind: judged == .tooShort ? .breathShort : .breathLong, syllable: k,
                                        mine: (breaths[k].vot ?? 0) * 1000,
                                        model: aspirated ? aspiratedTarget : unaspiratedTarget,
                                        cost: importance.breath * 0.65, skill: .consonant))
            }
            // The AI ear: a consonant or vowel part heard as another worth naming (`PhoneEar.Verdict.named`; the breath,
            // when measured, says it with numbers).
            if phones.indices.contains(k), let verdicts = phones[k] {
                for v in verdicts where v.named {
                    if v.part == .initial, breathSaid { continue }
                    let p = exp(v.logP)
                    found.append(SpeakIssue(kind: v.part == .initial ? .consonantSound : .vowelSound, syllable: k,
                                            mine: p, model: v.line.map { exp($0) } ?? 0, cost: phoneImportance * (1 - p),
                                            skill: v.part == .initial ? .consonant : .vowel, wanted: v.wanted,
                                            heard: v.heard))
                }
            }
        }
        // Most important first; equal ones keep the word's order.
        let issues = found.enumerated()
            .sorted { $0.element.cost != $1.element.cost ? $0.element.cost > $1.element.cost : $0.offset < $1.offset }
            .prefix(maxIssues).map(\.element)
        return SpeakDiagnosis(elements: elements, issues: Array(issues),
                              polish: issues.isEmpty ? polish(take: take, band: band, surface: surface) : nil)
    }

    static func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

    static func startLevel(_ v: [Double]) -> Double { v.count >= 2 ? (v[0] + v[1]) / 2 : (v.first ?? 0) }

    /// The pitch issue of syllable `k`, by the tone said there.
    static func pitchIssue(_ k: Int, t: NormalizedSyllable, r: ProsodyBand.Syllable, s: ProsodyScore.Syllable,
                           said: ToneSandhi.Syllable) -> SpeakIssue {
        let w = ProsodyScore.weights
        let hLoss = w.height * (1 - s.height), mLoss = w.movement * (1 - s.movement)
        let part = (w.height * s.height + w.movement * s.movement) / (w.height + w.movement)
        let cost = importance.pitch * (1 - part)
        let dMean = mean(t.levels) - mean(r.levels)
        let movementFirst = mLoss >= hLoss
        let skill: PronunciationSkill = said.change == nil ? .tone : .sandhi
        func issue(_ kind: SpeakIssue.Kind, _ mine: Double, _ model: Double) -> SpeakIssue {
            SpeakIssue(kind: kind, syllable: k, mine: mine, model: model, cost: cost, skill: kind == .sandhi33 ? .sandhi : skill)
        }
        let tMin = t.levels.min() ?? 0, rMin = r.levels.min() ?? 0
        if said.change == .thirdBeforeThird {
            if t.slope < min(0.15, 0.4 * r.slope) || tMin < rMin - 0.6 { return issue(.sandhi33, t.slope, r.slope) }
            return issue(.riseShort, t.slope, r.slope)
        }
        switch said.said {
        case 2:
            if r.slope > 0.3, t.slope < 0.1 { return issue(t.slope < -0.3 ? .riseWrongWay : .riseShort, t.slope, r.slope) }
            if movementFirst { return issue(t.slope < r.slope ? .riseShort : .followShape, t.slope, r.slope) }
            return issue(dMean < 0 ? .pitchLow : .pitchHigh, mean(t.levels), mean(r.levels))
        case 4:
            if movementFirst { return t.slope > r.slope ? issue(.fallShort, -t.slope, -r.slope) : issue(.followShape, t.slope, r.slope) }
            if startLevel(t.levels) < startLevel(r.levels) { return issue(.startLow, startLevel(t.levels), startLevel(r.levels)) }
            return issue(dMean < 0 ? .pitchLow : .pitchHigh, mean(t.levels), mean(r.levels))
        case 3:
            if dMean > 0, !movementFirst || t.slope <= r.slope + 0.5 { return issue(.notLowEnough, tMin, rMin) }
            if t.slope > r.slope + 0.5 { return issue(.tailRise, t.slope, r.slope) }
            return issue(.followShape, t.slope, r.slope)
        case 1:
            if !movementFirst { return issue(dMean < 0 ? .pitchLow : .pitchHigh, mean(t.levels), mean(r.levels)) }
            return issue(.notLevel, t.slope, r.slope)
        default:
            return issue(.followShape, t.slope, r.slope)
        }
    }

    /// The biggest gap left when every syllable is in range, when it is past a line natives rarely cross.
    static func polish(take: [NormalizedSyllable], band: ProsodyBand, surface: [ToneSandhi.Syllable]) -> SpeakIssue? {
        var best: SpeakIssue?
        for k in take.indices {
            let t = take[k], r = band.syllables[k], said = surface[k]
            let skill: PronunciationSkill = said.change == nil ? .tone : .sandhi
            var cand: SpeakIssue?
            switch said.said {
            case 2 where r.slope >= minMove:
                let ratio = t.slope / r.slope
                if ratio < polishRatio { cand = SpeakIssue(kind: .riseShort, syllable: k, mine: t.slope, model: r.slope, cost: 1 - ratio, skill: skill) }
            case 4 where r.slope <= -minMove:
                let ratio = t.slope / r.slope
                if ratio < polishRatio { cand = SpeakIssue(kind: .fallShort, syllable: k, mine: -t.slope, model: -r.slope, cost: 1 - ratio, skill: skill) }
            case 3:
                let tMin = t.levels.min() ?? 0, rMin = r.levels.min() ?? 0
                if tMin - rMin > polishLow { cand = SpeakIssue(kind: .notLowEnough, syllable: k, mine: tMin, model: rMin, cost: (tMin - rMin) / 2, skill: skill) }
            case 1:
                let gap = mean(r.levels) - mean(t.levels)
                if gap > polishHigh { cand = SpeakIssue(kind: .pitchLow, syllable: k, mine: mean(t.levels), model: mean(r.levels), cost: gap / 2, skill: skill) }
            default:
                break
            }
            if let cand, cand.cost > (best?.cost ?? -1) { best = cand }
        }
        return best
    }

    /// Where the movement is as a share of the natives' (riseShort 0.3 → 「手本の 30%」); nil when the natives barely move
    /// or the learner goes the other way.
    static func movementShare(_ issue: SpeakIssue) -> Double? {
        guard issue.unit == .movement || issue.kind == .fallShort, abs(issue.model) >= minMove else { return nil }
        let ratio = issue.mine / issue.model
        return ratio >= 0 ? ratio : nil
    }
}
