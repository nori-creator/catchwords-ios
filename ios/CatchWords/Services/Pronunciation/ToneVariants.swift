import Foundation

/// 「聞いてから言う」: before saying one of their own words, the learner hears it twice — once right, once with one
/// syllable's tone changed — and picks the right one. Perception first: after perceptual training alone, learners'
/// Mandarin tone production improved too, judged by natives and in the pitch tracks (Wang, Jongman & Sereno 2003,
/// JASA 113), and training with the learner's own vocabulary keeps it tied to words they need.
///
/// The changed reading is made on the phone from the same model recording (a native's from 発音ラボ, else the AI voice):
/// only that syllable's melody is moved, with the same TD-PSOLA as ゴールデンボイス, so the two versions differ in the
/// tone and nothing else (the same voice, sounds and length) — a minimal pair for any word, not only for the few real
/// words that happen to differ by one tone.
nonisolated enum ToneVariants {
    /// Each tone's melody in levels 1–5 (five points through the syllable), as Taiwan Mandarin says them: the second a
    /// slight dip and a late rise ("mid dipping"), the third low and falling, its usual Taiwan form, without the
    /// textbook rise (Fon, Chiang & Cheung 2004, J. Chinese Linguistics; Fon 2025 shows both the low fall and the dip).
    static let templates: [Int: [Double]] = [
        1: [4.5, 4.5, 4.5, 4.5, 4.5],
        2: [2.9, 2.7, 3.0, 3.8, 4.6],
        3: [2.3, 1.8, 1.4, 1.2, 1.2],
        4: [4.8, 4.4, 3.5, 2.5, 1.6],
    ]

    nonisolated struct Change: Sendable, Equatable {
        /// Which syllable, the tone it really has (as said), and the tone it gets in the changed version.
        var syllable: Int
        var from: Int
        var to: Int
    }

    /// The change to play: one the learner has confused when listening (their worst pair) if the word allows it,
    /// else the confusion learners make most for this word (`WrongTonePlan`). Only syllables with tones 1–4 change; words
    /// with 一 or 不 are left out (their tone moves with the next syllable's, so "the right one" would depend on it).
    static func pick(_ headword: String, tones: [Int], worstPair: (Int, Int)?) -> Change? {
        guard !headword.contains(ToneSandhi.yi), !headword.contains(ToneSandhi.bu) else { return nil }
        let said = WrongTonePlan.surface(tones)
        let variants = WrongTonePlan.variants(of: tones).compactMap { v -> Change? in
            let s = WrongTonePlan.surface(v)
            guard let k = s.indices.first(where: { s[$0] != said[$0] }), (1...4).contains(said[k]), (1...4).contains(s[k])
            else { return nil }
            return Change(syllable: k, from: said[k], to: s[k])
        }
        if let (a, b) = worstPair, let hit = variants.first(where: { Set([$0.from, $0.to]) == Set([a, b]) }) {
            return hit
        }
        return variants.first
    }

    /// The model recording in the learner's own pitch range (the redesign's own-voice option A, 2026-12-08): every
    /// syllable's melody moved level for level from the model's range (`from`) to the learner's (`to`), with the same
    /// TD-PSOLA as `GoldenVoice` — the model's timbre, its tones at the height the learner speaks. Lab:
    /// `tools/pronunciation-lab/own_range_model.py` (全字庫's woman moved into the man's range and back, 200 syllables
    /// each way, 2026-12-08): the pitch lands where it is sent (median 0.2 semitones off, 90 % within 0.7); moved up
    /// about 10 semitones the judge's line still passes 99.5 % (100 % before), moved down about 10 semitones 92.5 %
    /// (98.5 % before) — so the screen offers a moved model only after `checkedInRange` hears every syllable in its
    /// tone. nil when the syllables were not measured.
    static func inRange(_ samples: [Float], take: ProsodyTake, from: SpeakerRange, to: SpeakerRange,
                        sampleRate: Double = PitchTracker.sampleRate) -> [Float]? {
        guard !take.syllables.isEmpty else { return nil }
        let frames = PitchTracker.frames(samples)
        let pitch = ProsodyAnalyzer.track(frames)
        guard let firstTime = frames.first?.time else { return nil }
        let targets: [[Double]] = take.syllables.map { s in
            let own = s.pitch.map { from.level($0) }
            return own.isEmpty ? [3] : own
        }
        return GoldenVoice.remake(samples, pitch: pitch, firstFrameTime: firstTime, frameStep: ProsodyAnalyzer.frameSeconds,
                                  syllables: take.syllables.map { (start: $0.start, end: $0.end) }, targets: targets,
                                  range: to, ratios: Array(repeating: 1, count: take.syllables.count),
                                  sampleRate: sampleRate)
    }

    /// `inRange`, kept only when the tone judge still hears every syllable as the tone natives say there (its chance at
    /// least the review's line, measured again on the learner's range). nil when it does not: the model then stays as
    /// it is (a move far down blurs a tone now and then — see `inRange`).
    static func checkedInRange(_ samples: [Float], take: ProsodyTake, word: WordTones, from: SpeakerRange,
                               to: SpeakerRange, judge: ToneJudge?) -> [Float]? {
        guard let moved = inRange(samples, take: take, from: from, to: to) else { return nil }
        guard let judge else { return moved }
        let count = word.syllables.count
        guard let measured = ProsodyAnalyzer.analyzeWithTrace(moved, syllables: count) else { return nil }
        let judged = judge.judge(NormalizedSyllable.make(measured.take, range: to), word: word)
        guard judged.count == count, judged.allSatisfy({ $0.wanted >= judge.weights.line }) else { return nil }
        return moved
    }

    /// The model recording with one syllable's melody moved to `change.to`, the others kept as they are; nil when the
    /// syllables were not measured. `widen`: that syllable's new melody widened too (聞き分け 2.0, `ToneFading`).
    static func make(_ samples: [Float], take: ProsodyTake, range: SpeakerRange, change: Change, widen: Double = 1,
                     sampleRate: Double = PitchTracker.sampleRate) -> [Float]? {
        guard let target = templates[change.to] else { return nil }
        return remade(samples, take: take, range: range, syllable: change.syllable,
                      melody: ToneFading.widen(target, by: widen), sampleRate: sampleRate)
    }

    /// The model recording with one syllable's own melody widened by `factor` (聞き分け 2.0, `ToneFading.widen`), the
    /// others kept as they are; nil when the syllables were not measured or that syllable has no pitch.
    static func widened(_ samples: [Float], take: ProsodyTake, range: SpeakerRange, syllable k: Int, factor: Double,
                        sampleRate: Double = PitchTracker.sampleRate) -> [Float]? {
        guard take.syllables.indices.contains(k), !take.syllables[k].pitch.isEmpty else { return nil }
        let own = take.syllables[k].pitch.map { range.level($0) }
        return remade(samples, take: take, range: range, syllable: k, melody: ToneFading.widen(own, by: factor),
                      sampleRate: sampleRate)
    }

    /// TD-PSOLA with syllable `k` on `melody` (levels) and every other syllable on its own.
    private static func remade(_ samples: [Float], take: ProsodyTake, range: SpeakerRange, syllable k: Int,
                               melody: [Double], sampleRate: Double) -> [Float]? {
        guard take.syllables.indices.contains(k) else { return nil }
        let frames = PitchTracker.frames(samples)
        let pitch = ProsodyAnalyzer.track(frames)
        guard let firstTime = frames.first?.time else { return nil }
        let targets: [[Double]] = take.syllables.enumerated().map { i, s in
            if i == k { return melody }
            let own = s.pitch.map { range.level($0) }
            return own.isEmpty ? [3] : own
        }
        return GoldenVoice.remake(samples, pitch: pitch, firstFrameTime: firstTime, frameStep: ProsodyAnalyzer.frameSeconds,
                                  syllables: take.syllables.map { (start: $0.start, end: $0.end) }, targets: targets,
                                  range: range, ratios: Array(repeating: 1, count: take.syllables.count),
                                  sampleRate: sampleRate)
    }

    /// The model voice's own scale: from its pitch percentiles, widened a little (as for the AI voice's band).
    static func range(of take: ProsodyTake) -> SpeakerRange? {
        guard take.pitchPercentiles.count == 3 else { return nil }
        return SpeakerRange.fromSpeech(p05: take.pitchPercentiles[0] - 3, p95: take.pitchPercentiles[2] + 3)
    }
}
