import Foundation

/// One syllable put on its speaker's own scale: pitch as levels 1…5, its share of the word's length, loudness relative
/// to the word's loudest moment. Two speakers' syllables compare directly in this form.
nonisolated struct NormalizedSyllable: Codable, Sendable, Equatable {
    var levels: [Double]
    var loudness: [Double]
    /// Its part of the word's voiced length (1 for a word of one syllable).
    var share: Double
    var duration: Double
    var meanLoudness: Double
    /// Where its voice starts and ends, seconds from the start of the word's first syllable (the chart's real time axis).
    var start: Double
    var end: Double

    /// Rise (+) or fall (−) from its start to its end, levels (the mean of the first two and last two moments).
    var slope: Double {
        guard levels.count >= 4 else { return 0 }
        return (levels[levels.count - 2] + levels[levels.count - 1]) / 2 - (levels[0] + levels[1]) / 2
    }

    static func make(_ take: ProsodyTake, range: SpeakerRange) -> [NormalizedSyllable] {
        let total = max(take.syllables.reduce(0) { $0 + $1.duration }, 1e-6)
        let onset = take.syllables.first?.start ?? 0
        return take.syllables.map { s in
            NormalizedSyllable(levels: s.pitch.map(range.level), loudness: s.loudness,
                               share: s.duration / total, duration: s.duration, meanLoudness: s.meanLoudness,
                               start: s.start - onset, end: s.end - onset)
        }
    }

    /// How long the whole word lasts, first voice to last, seconds.
    static func wordDuration(_ take: [NormalizedSyllable]) -> Double {
        max(0, (take.last?.end ?? 0) - (take.first?.start ?? 0))
    }
}

/// What natives do with each syllable of a word: the mean and the spread of each measure across their recordings.
/// Inside mean ± spread is 「ネイティブの範囲」. With few recordings the spread has a floor, so one voice is never
/// taken as the only right way.
nonisolated struct ProsodyBand: Sendable, Equatable {
    nonisolated struct Syllable: Sendable, Equatable {
        var levels: [Double]
        var levelSD: [Double]
        var loudness: [Double]
        var loudnessSD: [Double]
        var share: Double
        var shareSD: Double
        var duration: Double
        var meanLoudness: Double
        var meanLoudnessSD: Double
        var slope: Double
        var slopeSD: Double
        /// Where the natives' voice for it starts and ends on average, seconds from the word's first voice.
        var start: Double
        var end: Double

        /// The band drawn on the chart: mean ± this, never thinner than half a level.
        func halfWidth(_ k: Int) -> Double { max(0.5, 1.5 * levelSD[k]) }
    }

    var syllables: [Syllable]
    /// How many recordings it was made from.
    var takes: Int
    /// The whole word's length (first voice to last, seconds): its mean, and the spread of log₂ of it across the
    /// recordings (natives speak a little faster or slower; 0 for one recording).
    var wordDuration: Double
    var wordDurationLog2SD: Double

    static let levelSDFloor = 0.35
    static let levelSDSingle = 0.5
    static let shareSDFloor = 0.06
    static let loudnessSDFloor = 3.0

    /// nil when there is no recording, or the recordings have different numbers of syllables.
    init?(_ takes: [[NormalizedSyllable]]) {
        guard let first = takes.first, !first.isEmpty, takes.allSatisfy({ $0.count == first.count }) else { return nil }
        let n = takes.count
        let pitchFloor = n == 1 ? Self.levelSDSingle : Self.levelSDFloor
        syllables = first.indices.map { i in
            let col = takes.map { $0[i] }
            let points = col[0].levels.count
            func pointwise(_ pick: (NormalizedSyllable) -> [Double], floor: Double) -> ([Double], [Double]) {
                let rows = col.map(pick)
                let mean = (0..<points).map { k in rows.map { $0[k] }.reduce(0, +) / Double(n) }
                let sd = (0..<points).map { k in max(floor, Self.sd(rows.map { $0[k] }, mean: mean[k])) }
                return (mean, sd)
            }
            let (lv, lvSD) = pointwise(\.levels, floor: pitchFloor)
            let (ld, ldSD) = pointwise(\.loudness, floor: Self.loudnessSDFloor)
            let shares = col.map(\.share), slopes = col.map(\.slope), means = col.map(\.meanLoudness)
            let share = shares.reduce(0, +) / Double(n)
            let slope = slopes.reduce(0, +) / Double(n)
            let meanLoud = means.reduce(0, +) / Double(n)
            let start: Double = col.map(\.start).reduce(0, +) / Double(n)
            let end: Double = col.map(\.end).reduce(0, +) / Double(n)
            return Syllable(
                levels: lv, levelSD: lvSD, loudness: ld, loudnessSD: ldSD,
                share: share, shareSD: max(Self.shareSDFloor, Self.sd(shares, mean: share)),
                duration: col.map(\.duration).reduce(0, +) / Double(n),
                meanLoudness: meanLoud, meanLoudnessSD: max(Self.loudnessSDFloor + 1, Self.sd(means, mean: meanLoud)),
                slope: slope, slopeSD: max(pitchFloor, Self.sd(slopes, mean: slope)),
                start: start, end: end
            )
        }
        self.takes = n
        let words = takes.map { log2(max(NormalizedSyllable.wordDuration($0), 0.05)) }
        let meanLog = words.reduce(0, +) / Double(n)
        wordDuration = pow(2, meanLog)
        wordDurationLog2SD = Self.sd(words, mean: meanLog)
    }

    static func sd(_ v: [Double], mean: Double) -> Double {
        guard v.count > 1 else { return 0 }
        return (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count - 1)).squareRoot()
    }
}

/// How a learner's recording compares with the natives': pitch (height and movement), length and loudness each scored
/// 0…1 against the band, weighted into one score. Pitch weighs most: listeners rely on it first, height and movement
/// about equally; length and loudness help (the 3rd tone is the longest and softest, the 4th the shortest and loudest)
/// — Tseng et al. 1986, Massaro et al. 1985, Kuo et al. 2008 (docs/pronunciation-coach.md §2).
nonisolated struct ProsodyScore: Sendable, Equatable {
    static let weights = (height: 0.35, movement: 0.35, length: 0.15, loudness: 0.15)
    /// A syllable at or above this is 「ネイティブの範囲」; at or above `close`, 「あと少し」.
    static let good = 85
    static let close = 65

    nonisolated struct Syllable: Sendable, Equatable {
        var total: Int
        var height: Double
        var movement: Double
        var length: Double
        var loudness: Double
        /// Learner − natives, for the advice: mean level, rise/fall, share of the word (or log₂ of the length ratio for a
        /// word of one syllable), mean loudness in dB.
        var heightDiff: Double
        var slope: Double
        var refSlope: Double
        var lengthDiff: Double
        var loudnessDiff: Double
        /// Words of more than one syllable: how well its share of the word fits (0…1), and how well the whole word's
        /// speed does (`tempo`, 0…1; `tempoDiff` = log₂ of learner ÷ natives). Its `length` is the mean of the two.
        var shareFit: Double = 1
        var tempo: Double = 1
        var tempoDiff: Double = 0
    }

    nonisolated enum Advice: Equatable, Sendable {
        case great
        case higher(Int), lower(Int)
        case riseMore(Int), fallMore(Int), keepLevel(Int), followMovement(Int)
        case longer(Int), shorter(Int)
        case stronger(Int), softer(Int), followStress(Int)
        /// The whole word, said much slower or faster than natives (the natives' length in seconds).
        case faster(Double), slower(Double)

        var syllable: Int? {
            switch self {
            case .great, .faster, .slower: nil
            case .higher(let i), .lower(let i), .riseMore(let i), .fallMore(let i), .keepLevel(let i),
                 .followMovement(let i), .longer(let i), .shorter(let i), .stronger(let i), .softer(let i),
                 .followStress(let i): i
            }
        }
    }

    var syllables: [Syllable]
    var total: Int
    /// 高さ (height and movement), 長さ, 強さ — 0…100.
    var pitch: Int
    var length: Int
    var loudness: Int
    var advice: Advice

    /// How far the whole word's speed may be from the natives' before it costs (log₂: ±37 %), unless the natives
    /// themselves spread wider.
    static let tempoTolerance = 0.45

    /// 1 inside the tolerance, falling to 0 at three times it.
    static func soft(_ d: Double, _ tol: Double) -> Double {
        let d = abs(d)
        guard d > tol else { return 1 }
        return max(0, 1 - (d - tol) / (2 * tol))
    }

    /// nil when the syllable counts differ.
    static func score(_ take: [NormalizedSyllable], against band: ProsodyBand) -> ProsodyScore? {
        guard !take.isEmpty, take.count == band.syllables.count else { return nil }
        let many = take.count > 1
        // The whole word's speed against the natives' (only for words of more than one syllable: a single syllable's
        // length is already compared in seconds below).
        let tempoDiff = log2(max(NormalizedSyllable.wordDuration(take), 0.05) / max(band.wordDuration, 0.05))
        let tempo = soft(tempoDiff, max(tempoTolerance, 1.5 * band.wordDurationLog2SD))
        var rows: [Syllable] = []
        for (t, r) in zip(take, band.syllables) {
            let mean = t.levels.reduce(0, +) / Double(t.levels.count)
            let refMean = r.levels.reduce(0, +) / Double(r.levels.count)
            let meanSD = r.levelSD.reduce(0, +) / Double(r.levelSD.count)
            let heightDiff = mean - refMean
            let height = soft(heightDiff, max(0.5, meanSD))

            // Movement: the shape once both are moved to the same height, and the rise or fall from start to end.
            let shapeError = (zip(t.levels, r.levels).map { pair -> Double in
                let d = (pair.0 - mean) - (pair.1 - refMean)
                return d * d
            }.reduce(0, +) / Double(t.levels.count)).squareRoot()
            let slopeDiff = t.slope - r.slope
            let movement = min(soft(shapeError, max(0.45, meanSD)),
                               soft(slopeDiff, max(0.45, min(0.8, 1.2 * r.slopeSD))))

            let lengthDiff = many ? t.share - r.share : log2(max(t.duration, 0.01) / max(r.duration, 0.01))
            let shareFit = many ? soft(lengthDiff, max(ProsodyBand.shareSDFloor, r.shareSD)) : soft(lengthDiff, 0.6)
            let length = many ? (shareFit + tempo) / 2 : shareFit

            let tMeanDb = t.loudness.reduce(0, +) / Double(t.loudness.count)
            let rMeanDb = r.loudness.reduce(0, +) / Double(r.loudness.count)
            let envelope = (zip(t.loudness, r.loudness).map { pair -> Double in
                let d = (pair.0 - tMeanDb) - (pair.1 - rMeanDb)
                return d * d
            }.reduce(0, +) / Double(t.loudness.count)).squareRoot()
            let loudSD = r.loudnessSD.reduce(0, +) / Double(r.loudnessSD.count)
            let loudnessDiff = t.meanLoudness - r.meanLoudness
            var loud = soft(envelope, max(ProsodyBand.loudnessSDFloor, loudSD))
            if many { loud = 0.5 * loud + 0.5 * soft(loudnessDiff, r.meanLoudnessSD) }

            rows.append(Syllable(total: syllableTotal(height: height, movement: movement, length: length, loudness: loud),
                                 height: height, movement: movement, length: length,
                                 loudness: loud, heightDiff: heightDiff, slope: t.slope, refSlope: r.slope,
                                 lengthDiff: lengthDiff, loudnessDiff: loudnessDiff,
                                 shareFit: shareFit, tempo: many ? tempo : 1, tempoDiff: many ? tempoDiff : 0))
        }
        return summed(rows, nativeSeconds: band.wordDuration)
    }

    /// One syllable's 0…100 from its four parts.
    static func syllableTotal(height: Double, movement: Double, length: Double, loudness: Double) -> Int {
        let w = weights
        var total = 100 * (w.height * height + w.movement * movement + w.length * length + w.loudness * loudness)
        // A syllable whose pitch is clearly another tone is heard as another word, however right its length and
        // loudness: it never reaches 「あと少し」.
        let pitchFloor = min(height, movement)
        if pitchFloor < 0.5 { total = min(total, 60 + 50 * pitchFloor) }
        return Int(total.rounded())
    }

    /// The word's score from its syllables.
    static func summed(_ rows: [Syllable], nativeSeconds: Double) -> ProsodyScore {
        func average(_ v: [Double]) -> Int { Int((100 * v.reduce(0, +) / Double(max(v.count, 1))).rounded()) }
        return ProsodyScore(
            syllables: rows,
            total: Int((Double(rows.map(\.total).reduce(0, +)) / Double(max(rows.count, 1))).rounded()),
            pitch: average(rows.map { ($0.height + $0.movement) / 2 }),
            length: average(rows.map(\.length)),
            loudness: average(rows.map(\.loudness)),
            advice: advice(rows, nativeSeconds: nativeSeconds)
        )
    }

    /// The tone judge's chance of the tone natives say there (`ToneJudge`) under which a syllable's pitch is a fix.
    /// Whether a tone is heard as that tone decides the fix, not the distance from one band: natives say each tone in
    /// many ways, and a band of one take — or even of hundreds — calls many of them off (`native_bands.py`, Taiwanese
    /// speakers left out of the judge's learning, 2026-12-09):
    ///
    /// | fix on … | band of one careful take (before) | this rule, line 0.2 |
    /// |---|---|---|
    /// | a word said alone, right | 42.4 % | 5.9 % |
    /// | the same with one tone a near miss (at it) | 60.9 % | 15.9 % |
    /// | the same with one tone another (at it) | 94.1 % | 96.9 % |
    /// | 全字庫 syllables said alone, right / re-said as another tone | 45.5 / 96.2 % | 3.3 / 98.1 % |
    ///
    /// The word's score (right / near miss / another tone, mean): 83.7 / 76.3 / 63.9 → 89.4 / 85.8 / 65.5. On real
    /// learners (OMPAL, three teachers' marks per syllable) fixes on syllables the teachers marked right fall 53 → 27 %,
    /// on those they marked wrong 81 → 78 %. Bands made from the natives instead were not bundled: their takes at a
    /// sentence's end are lowered by the end (a 1st tone at 2.5 of 5, a 2nd that falls), and widening the AI voice's
    /// band by their spread let more wrong tones reach 85.
    static let heardLine = 0.2
    /// A syllable heard as the tone wanted keeps its order from the band but on `SpeakDiagnosis.pitchOK`…1 (`lift`):
    /// what the band calls off climbs slowly from 0.8 to this, what the band takes goes on from this to 1.
    static let heardFloor = 0.85

    /// The band's height or movement of a syllable heard as the tone wanted: the whole 0…1 onto `pitchOK`…1, in order.
    /// Never a fix, and a learner who gets closer to the natives always sees the number go up — the first version put
    /// everything under the line at 0.82, so 0.5 … 0.79 showed the same and 0.80 showed less (`native_bands.py progress`:
    /// 學校's 2nd said like a 3rd moved to the native shape in 6 steps, the same learner the same from one step to the
    /// next 51 % → 32 %).
    static func lift(_ x: Double) -> Double {
        let ok = SpeakDiagnosis.pitchOK
        if x < ok { return ok + (heardFloor - ok) * max(0, x) / ok }
        return heardFloor + (1 - heardFloor) * (min(1, x) - ok) / (1 - ok)
    }

    /// The score with each syllable's pitch set by what a Taiwanese ear hears (`ToneJudge.judge`): a syllable heard as
    /// the tone wanted (chance ≥ `heardLine`) is never a pitch fix (`lift`), one that is not always is (its pitch part at
    /// most 0.5 … 0.78 as the chance goes 0 … the line). Both keep the order of height and movement, so the bigger of
    /// their two losses still says which way to fix. Syllables natives change (3 + 3, 一, 不) and light ones keep the band's word: the
    /// judge is not sure enough of them (`SpeakGate` leaves them out too).
    static func heard(_ score: ProsodyScore, tones: [ToneJudge.Syllable], surface: [ToneSandhi.Syllable],
                      nativeSeconds: Double) -> ProsodyScore {
        guard !tones.isEmpty, tones.count == score.syllables.count, surface.count == score.syllables.count else { return score }
        let w = weights
        var rows = score.syllables
        for k in rows.indices {
            let said = surface[k]
            guard said.change == nil, said.said != 5, said.written != 5 else { continue }
            let h = rows[k].height, m = rows[k].movement
            let part = (w.height * h + w.movement * m) / (w.height + w.movement)
            let p = tones[k].wanted
            if p >= heardLine {
                rows[k].height = lift(h)
                rows[k].movement = lift(m)
            } else {
                let cap = 0.5 + 0.28 * max(0, p) / heardLine
                guard part > cap else { continue }
                rows[k].height = h * cap / part
                rows[k].movement = m * cap / part
            }
            rows[k].total = syllableTotal(height: rows[k].height, movement: rows[k].movement,
                                          length: rows[k].length, loudness: rows[k].loudness)
        }
        return summed(rows, nativeSeconds: nativeSeconds)
    }

    /// One thing to fix: the biggest loss of the weakest syllable (none when every syllable is in the natives' range).
    /// When every syllable is in range but the word is much slower or faster than natives, that is the one thing to say.
    static func advice(_ rows: [Syllable], nativeSeconds: Double = 0) -> Advice {
        func speed(_ s: Syllable) -> Advice { s.tempoDiff > 0 ? .faster(nativeSeconds) : .slower(nativeSeconds) }
        guard let i = rows.indices.min(by: { rows[$0].total < rows[$1].total }) else { return .great }
        guard rows[i].total < good else {
            if let first = rows.first, rows.count > 1, first.tempo < 0.6 { return speed(first) }
            return .great
        }
        return syllableAdvice(rows, i, nativeSeconds: nativeSeconds)
    }

    /// The one thing to fix in syllable `i` (the word's advice for its weakest syllable; each syllable's card for its own).
    /// `.great` when that syllable is already in the natives' range.
    static func advice(forSyllable i: Int, in rows: [Syllable], nativeSeconds: Double = 0) -> Advice {
        guard rows.indices.contains(i), rows[i].total < good else { return .great }
        return syllableAdvice(rows, i, nativeSeconds: nativeSeconds)
    }

    private static func syllableAdvice(_ rows: [Syllable], _ i: Int, nativeSeconds: Double) -> Advice {
        func speed(_ s: Syllable) -> Advice { s.tempoDiff > 0 ? .faster(nativeSeconds) : .slower(nativeSeconds) }
        let s = rows[i]
        let w = weights
        let losses: [(Double, Int)] = [
            (w.height * (1 - s.height), 0), (w.movement * (1 - s.movement), 1),
            (w.length * (1 - s.length), 2), (w.loudness * (1 - s.loudness), 3),
        ]
        let worst = losses.max(by: { $0.0 < $1.0 })?.1 ?? 0
        switch worst {
        case 0:
            return s.heightDiff < 0 ? .higher(i) : .lower(i)
        case 1:
            if s.refSlope >= 0.8, s.slope < s.refSlope { return .riseMore(i) }
            if s.refSlope <= -0.8, s.slope > s.refSlope { return .fallMore(i) }
            if abs(s.refSlope) < 0.6 { return .keepLevel(i) }
            return .followMovement(i)
        case 2:
            if rows.count > 1, s.tempo < s.shareFit { return speed(s) }
            return s.lengthDiff < 0 ? .longer(i) : .shorter(i)
        default:
            if rows.count > 1, abs(s.loudnessDiff) >= 4 { return s.loudnessDiff < 0 ? .stronger(i) : .softer(i) }
            return .followStress(i)
        }
    }
}
