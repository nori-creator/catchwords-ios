import Foundation

/// 「音節ごとに聞き比べる」(design 案 D, owner 2026-11-29 「D の聞き比べを B のカードに」): the model and the learner,
/// one syllable at a time — 學 (model), 學 (you), 校 (model), 校 (you) — cut from the same syllables the score measured.
/// A syllable's clip runs from just after the previous syllable's voice (so its consonant is in) to just after its own
/// voice, with short fades so the cuts do not click.
nonisolated enum SyllableClips {
    /// How far before the voice a first syllable's clip starts (its consonant), seconds.
    static let lead = 0.12
    /// How far after the voice a clip runs, seconds (less when the next syllable's consonant starts sooner).
    static let tail = 0.06
    static let fade = 0.006

    /// One clip per syllable of `take`, cut from `samples` (16 kHz mono, as measured).
    static func slices(_ samples: [Float], take: ProsodyTake, sampleRate: Double = PitchTracker.sampleRate) -> [[Float]] {
        let syllables = take.syllables
        return syllables.indices.map { i -> [Float] in
            let s = syllables[i]
            var from = s.start - lead
            if i > 0 { from = max(from, syllables[i - 1].end + 0.01) }
            var to = s.end + tail
            if i + 1 < syllables.count { to = min(to, max(s.end, syllables[i + 1].start - 0.05)) }
            let lo = max(0, Int((from * sampleRate).rounded()))
            let hi = min(samples.count, Int((to * sampleRate).rounded()))
            guard hi > lo else { return [] }
            return faded(Array(samples[lo..<hi]), sampleRate: sampleRate)
        }
    }

    /// Model, then learner, syllable by syllable (a syllable either side lacks is skipped).
    static func interleave(model: [[Float]], mine: [[Float]]) -> [[Float]] {
        var out: [[Float]] = []
        for i in 0..<max(model.count, mine.count) {
            if i < model.count, !model[i].isEmpty { out.append(model[i]) }
            if i < mine.count, !mine[i].isEmpty { out.append(mine[i]) }
        }
        return out
    }

    static func faded(_ clip: [Float], sampleRate: Double) -> [Float] {
        var out = clip
        let n = min(out.count / 2, Int(fade * sampleRate))
        guard n > 0 else { return out }
        for k in 0..<n {
            let g = Float(k) / Float(n)
            out[k] *= g
            out[out.count - 1 - k] *= g
        }
        return out
    }
}

/// The model's voice for a word, with its syllables measured: a native's recording in 発音ラボ when there is one
/// (developers), else the AI voice. Kept while the app runs.
@MainActor
enum ModelVoice {
    nonisolated struct Clip: Sendable {
        var samples: [Float]
        var take: ProsodyTake
        var isNative: Bool
    }

    private static var cache: [String: Clip] = [:]

    static func load(_ word: WordTones) async -> Clip? {
        if let hit = cache[word.headword] { return hit }
        let n = word.syllables.count
        var found: Clip?
        if let native = LabStore.shared.correctTakes().first(where: { $0.headword == word.headword }),
           let data = try? Data(contentsOf: LabStore.audioURL(native.id)) {
            let take = native.take
            found = await Task.detached(priority: .userInitiated) { () -> Clip? in
                guard let samples = AudioSamples.decode(data) else { return nil }
                return Clip(samples: samples, take: take, isNative: true)
            }.value
        }
        if found == nil, let data = await SoundService.shared.pronunciationAudio(for: word.headword) {
            found = await Task.detached(priority: .userInitiated) { () -> Clip? in
                guard let samples = AudioSamples.decode(data), let take = ProsodyAnalyzer.analyze(samples, syllables: n) else { return nil }
                return Clip(samples: samples, take: take, isNative: false)
            }.value
        }
        if let found { cache[word.headword] = found }
        return found
    }
}
