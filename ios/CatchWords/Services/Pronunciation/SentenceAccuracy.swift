import Foundation

/// One syllable of a spoken sentence as the phone heard it (`SentenceEar`).
nonisolated struct SentenceSyllable: Sendable, Equatable {
    var char: String
    /// Its pinyin with the tone mark.
    var pinyin: String
    /// The dictionary's tone (1–4, 5 = neutral) and the tone natives say here (3 + 3 → 2 + 3).
    var tone: Int
    var said: Int
    /// Where it is, seconds from the start of the recording.
    var start: Double
    var end: Double
    /// The chance that this was the tone natives say here (`said`: for a 3rd before a 3rd, the 2nd); nil when it is
    /// not judged (a neutral tone, a stretch with 一 or 不, a stretch the analyzer could not cut).
    var toneChance: Double? = nil
    /// The tone it sounded most like (with `toneChance`).
    var toneHeard: Int? = nil
    /// Its consonant and its vowel part by the AI ear.
    var sounds: [PhoneEar.Verdict] = []

    /// 「〜に聞こえたかも」: under the sentence judge's line.
    var toneOff: Bool { toneChance.map { $0 < SentenceEar.toneLine } ?? false }
    var initial: PhoneEar.Verdict? { sounds.first { $0.part == .initial } }
    var final: PhoneEar.Verdict? { sounds.first { $0.part == .final } }
    /// A sound worth naming (`PhoneEar.Verdict.named`).
    var soundOff: PhoneEar.Verdict? { sounds.first { $0.named } }
}

/// The tones, consonants and vowels inside one spoken sentence.
///
/// The three means are what followed the teachers on real learners (OMPAL, French speakers, three teachers'
/// accuracy rating per sentence): the mean log chance of the right tone, of the wanted consonant and of the wanted vowel
/// over the sentence (`tools/pronunciation-lab/ompal_sentence_accuracy.py`, and with the phone's own syllable times
/// `ompal_app_sentence.py`).
nonisolated struct SentenceAccuracy: Sendable, Equatable {
    var syllables: [SentenceSyllable]
    var toneMean: Double?
    var initialMean: Double?
    var finalMean: Double?

    /// 0–100 next to Taiwanese natives' own sentences (`SentenceAccuracyNorms`); nil when nothing was judged.
    var tone: Int? { toneMean.map { SentenceAccuracyNorms.score($0, SentenceAccuracyNorms.tone) } }
    var consonant: Int? { initialMean.map { SentenceAccuracyNorms.score($0, SentenceAccuracyNorms.initial) } }
    var vowel: Int? { finalMean.map { SentenceAccuracyNorms.score($0, SentenceAccuracyNorms.final) } }
    /// 子音と母音 as one number.
    var sound: Int? {
        let parts = [consonant, vowel].compactMap { $0 }
        return parts.isEmpty ? nil : Int((Double(parts.reduce(0, +)) / Double(parts.count)).rounded())
    }

    /// The syllables to point at, the surest first: a consonant or vowel heard as another sound, then a tone under the
    /// line (the lowest chance first).
    var marked: [Int] {
        let sounds = syllables.indices.filter { syllables[$0].soundOff != nil }
        let tones = syllables.indices.filter { syllables[$0].toneOff && !sounds.contains($0) }
            .sorted { (syllables[$0].toneChance ?? 1) < (syllables[$1].toneChance ?? 1) }
        return sounds + tones
    }
}

/// A learner's 0–100 on each of the three means: 100 is 「ほぼネイティブ」 (owner 2026-12-09: 「100点というのはネイティブ、
/// ほぼネイティブの発音に近い」), and the steps below it are real learners' sentences as three teachers rated them.
///
/// The scale is straight lines between these points, read through the phone's own chain on OMPAL (1,754 sentences;
/// `tools/pronunciation-lab/ompal_align_lab.py rescore`, `ompal_app_sentence.py score`):
/// - 100: the natives' 25th percentile — three in four natives' own sentences are at or above it;
/// - 80 / 60 / 40: the medians of the learners' sentences whose accuracy the teachers rated about 4, 3 and 2 of 5
///   (the tones of the 3s and the 2s are too close to tell apart, so the tone scale has no 40 of its own);
/// - 0: the same slope carried on down.
/// The natives' 10th percentile comes out 73 (tones), 91 (consonants) and 85 (vowels). The learners are French
/// speakers and the natives are OMPAL's; which percentile and which medians stand for which score is Claude's choice,
/// to be checked against a Taiwanese listener's ratings of Japanese speakers.
nonisolated enum SentenceAccuracyNorms {
    struct Step: Sendable, Equatable {
        var value: Double
        var score: Double
    }

    static let tone = [Step(value: -3.06, score: 0), Step(value: -1.86, score: 60), Step(value: -1.46, score: 80),
                       Step(value: -1.20, score: 100)]
    static let initial = [Step(value: -2.31, score: 0), Step(value: -1.10, score: 40), Step(value: -0.49, score: 60),
                          Step(value: -0.33, score: 80), Step(value: -0.019, score: 100)]
    static let final = [Step(value: -1.96, score: 0), Step(value: -1.13, score: 40), Step(value: -0.71, score: 60),
                        Step(value: -0.42, score: 80), Step(value: -0.038, score: 100)]

    /// `value` on a scale (its steps from the lowest value up): flat below the first and above the last.
    static func score(_ value: Double, _ scale: [Step]) -> Int {
        guard let low = scale.first, let high = scale.last else { return 0 }
        if value <= low.value { return Int(low.score.rounded()) }
        if value >= high.value { return Int(high.score.rounded()) }
        for k in 1..<scale.count where value < scale[k].value {
            let a = scale[k - 1], b = scale[k]
            return Int((a.score + (b.score - a.score) * (value - a.value) / (b.value - a.value)).rounded())
        }
        return Int(high.score.rounded())
    }
}

/// A spoken sentence judged syllable by syllable, on the phone (owner 2026-12-09: 「毎回のアウトプットで…スコアを出したい」
/// 「文章とか長い文を言った時にどうすればネイティブっぽく聞こえるか」「一つ一つの母音子音の発音と…声調が合ってるかどうか」):
///
/// 1. the AI ear's frames of the whole recording (`HubertEar.framesLong`);
/// 2. each syllable's place from those frames and from what it should sound like (`SentenceAligner`);
/// 3. each syllable's consonant and vowel part by the AI ear's heads on its own frames (`PhoneEar`);
/// 4. each syllable's tone: every run of speech (a silence of 0.1 s or more between two syllables ends one) cut into
///    stretches of three syllables at those places, each stretch measured by the app's own analyzer as a short word
///    and judged by the tone judge learned from Taiwanese natives' mid-sentence stretches (`SentenceToneJudge.json`,
///    `tools/pronunciation-lab/sentence_judge.py`). A 3rd before a 3rd is judged as the 2nd natives say there
///    (2026-12-09, `ompal_sentence_sandhi.py`: on real learners the judge hears a changed 3rd as it hears any other
///    syllable — natives and the learners teachers marked right mostly as a 2nd, none of 22 natives' under 0.05).
///    Stretches with 一 or 不 and neutral tones are not judged: for a neutral syllable neither the judge's own
///    chance nor its length, loudness or pitch told teachers' right from wrong, or natives from either.
///
/// Against three teachers' accuracy rating of real learners' sentences (OMPAL, 1,754 sentences, French speakers), the
/// three means together follow it +0.50 (sentences of the same text +0.57; a learner's mean +0.68). With the syllables
/// placed by counting their starts alone it was +0.33 and +0.49: a learner's stops and repeats moved every later
/// syllable off its place.
///
/// Only in builds with the AI's model. The voice stays on the phone.
nonisolated enum SentenceEar {
    static let stretch = 3
    /// Silence put around a stretch before the analyzer (as a word said alone has), and the fade at its two ends.
    static let pad = 0.3
    static let fade = 0.01
    /// The sentence judge's line: a tone under it is marked 「〜に聞こえたかも」 (60 % of tones said as another; one mark in
    /// 18 % of natives' own sentences — a weak mark, never a stop).
    static let toneLine = 0.02
    static let rate = 16_000.0
    /// A silence this long between two syllables ends a run of speech: a stretch of three is not cut across it.
    static let runGap = 0.1

    /// The tone judge for stretches inside a sentence.
    static let tones: ToneJudge? = {
        guard let url = Bundle.main.url(forResource: "SentenceToneJudge", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let w = try? JSONDecoder().decode(ToneJudge.Weights.self, from: data) else { return nil }
        return ToneJudge(weights: w)
    }()

    /// The whole chain is on this phone (the AI's model is in the build). Only file checks — it is asked on the main
    /// thread, where loading the model stopped the app (`HubertEar.shared`). Asking it also starts loading the chain in
    /// the background (`HubertEar.warmUp`), so the judging that follows does not wait.
    static var isAvailable: Bool {
        guard installed else { return false }
        HubertEar.warmUp()
        return true
    }

    private static let installed: Bool = HubertEar.isInstalled
        && Bundle.main.url(forResource: "SentenceAligner", withExtension: "json") != nil
        && Bundle.main.url(forResource: "PhoneEar", withExtension: "json") != nil

    /// The sentence's syllables judged; nil without the AI's model, or when the syllables could not be placed (too
    /// short a recording for that many).
    static func judge(samples: [Float], word: WordTones, range: SpeakerRange?) -> SentenceAccuracy? {
        guard let ear = HubertEar.shared, let aligner = SentenceAligner.shared,
              let frames = ear.framesLong(samples),
              let times = aligner.times(frames: frames,
                                        syllables: word.syllables.map { PhoneEar.toneless($0.pinyin) })
        else { return nil }
        return judge(samples: samples, frames: frames, times: times, word: word, range: range)
    }

    /// The same from the frames and each syllable's place (its start and end, seconds).
    static func judge(samples: [Float], frames: [[Float]], times: [(start: Double, end: Double)], word: WordTones,
                      range: SpeakerRange?, phone: PhoneEar? = PhoneEar.shared,
                      toneJudge: ToneJudge? = SentenceEar.tones) -> SentenceAccuracy? {
        let n = word.syllables.count
        guard n > 0, times.count == n else { return nil }
        var out = word.syllables.indices.map { k in
            SentenceSyllable(char: word.syllables[k].char, pinyin: word.syllables[k].pinyin,
                             tone: word.syllables[k].tone, said: word.syllables[k].tone,
                             start: times[k].start, end: times[k].end)
        }
        // Consonants and vowels.
        if let phone {
            for k in 0..<n {
                guard let input = phone.thirds(frames, from: times[k].start, to: times[k].end) else { continue }
                out[k].sounds = phone.judge(input: input, syllable: PhoneEar.toneless(word.syllables[k].pinyin))
                    .filter { $0.line != nil }
            }
        }
        // Tones, in stretches of three inside each run of speech.
        if let toneJudge, let range = range ?? ownRange(samples) {
            let seconds = Double(samples.count) / rate
            for (from, to, last) in stretches(runs(times)) {
                let part = Array(word.syllables[from..<to])
                let chars = part.map { $0.char.first ?? " " }
                let written = part.map(\.tone)
                let surface = ToneSandhi.surface(chars, tones: written)
                for (k, s) in surface.enumerated() { out[from + k].said = s.said }
                guard !chars.contains(where: { $0 == "一" || $0 == "不" }) else { continue } // l10n-ignore
                let a = max(0, times[from].start), b = min(seconds, times[to - 1].end)
                guard b - a >= 0.06 * Double(to - from),
                      let take = ProsodyAnalyzer.analyze(cut(samples, from: a, to: b), syllables: to - from),
                      take.syllables.count == to - from else { continue }
                let norm = NormalizedSyllable.make(take, range: range)
                let said = surface.map(\.said)
                // The tone that follows in the same run (none across a silence).
                let after = last ? 0 : word.syllables[to].tone
                for k in said.indices where said[k] != 5 {
                    // The tone natives say here: the syllable's own, or — a 3rd before a 3rd, in this stretch or
                    // the next one — a 2nd (the only change left: a stretch with 一 or 不 is not judged at all).
                    var want = said[k]
                    if k == said.count - 1, said[k] == 3, after == 3 {
                        want = 2
                        out[from + k].said = 2
                    }
                    guard want == written[k] || (written[k] == 3 && want == 2) else { continue }
                    let p = toneJudge.chances(ToneJudge.features(norm, said: said, at: k))
                    guard let at = toneJudge.weights.tones.firstIndex(of: want), p.indices.contains(at) else { continue }
                    let top = p.indices.max { p[$0] < p[$1] } ?? at
                    out[from + k].toneChance = p[at]
                    out[from + k].toneHeard = toneJudge.weights.tones[top]
                }
            }
        }
        func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return SentenceAccuracy(
            syllables: out,
            toneMean: mean(out.compactMap { $0.toneChance.map { log(max($0, 1e-6)) } }),
            initialMean: mean(out.compactMap { $0.initial?.logP }),
            finalMean: mean(out.compactMap { $0.final?.logP }))
    }

    /// Syllable index ranges of three (the last one 1–3): 8 → 0..<3, 3..<6, 6..<8.
    static func stretches(_ n: Int) -> [(from: Int, to: Int)] {
        stride(from: 0, to: n, by: stretch).map { (from: $0, to: min(n, $0 + stretch)) }
    }

    /// The runs of speech: syllable index ranges with no silence of `runGap` or more inside.
    static func runs(_ times: [(start: Double, end: Double)]) -> [(from: Int, to: Int)] {
        guard !times.isEmpty else { return [] }
        var out: [(from: Int, to: Int)] = []
        var first = 0
        for k in 0..<(times.count - 1) where times[k + 1].start - times[k].end >= runGap - 1e-9 {
            out.append((from: first, to: k + 1))
            first = k + 1
        }
        out.append((from: first, to: times.count))
        return out
    }

    /// Each run in stretches of three; `last`: the stretch ends its run.
    static func stretches(_ runs: [(from: Int, to: Int)]) -> [(from: Int, to: Int, last: Bool)] {
        runs.flatMap { run in
            stretches(run.to - run.from).map {
                (from: run.from + $0.from, to: run.from + $0.to, last: run.from + $0.to == run.to)
            }
        }
    }

    /// A stretch of the recording as a word said alone: faded in and out over 10 ms, 0.3 s of silence around it
    /// (`cv_gate_eval.cut`).
    static func cut(_ samples: [Float], from a: Double, to b: Double) -> [Float] {
        let lo = max(0, Int(a * rate)), hi = min(samples.count, Int(b * rate))
        guard hi > lo else { return [] }
        var part = Array(samples[lo..<hi])
        let f = Int(fade * rate)
        if part.count > 2 * f, f > 1 {
            for i in 0..<f {
                let ramp = Float(i) / Float(f - 1)
                part[i] *= ramp
                part[part.count - 1 - i] *= ramp
            }
        }
        let silence = [Float](repeating: 0, count: Int(pad * rate))
        return silence + part + silence
    }

    /// The voice's own range from this recording (when the learner's range from their spoken words is not known yet).
    static func ownRange(_ samples: [Float]) -> SpeakerRange? {
        SentenceReading.ownRange(ProsodyAnalyzer.track(PitchTracker.frames(samples)))
    }
}
