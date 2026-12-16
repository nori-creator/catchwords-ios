import Foundation

/// A speaker's own pitch range, so every voice is compared on its own scale (話者正規化): the lowest comfortable pitch
/// is level 1 and the highest is level 5, the five levels tones are written in (Chao's 五度). A low male voice and a high
/// female voice saying the same tone then draw the same curve.
nonisolated struct SpeakerRange: Codable, Sendable, Equatable {
    /// Semitones above 100 Hz.
    var low: Double
    var high: Double

    /// A range is never narrower than this many semitones (a flat glide would make every wobble look like a tone).
    static let minimumSpan: Double = 6

    /// The 1…5 level of a pitch (may fall outside 1…5).
    func level(_ semitones: Double) -> Double {
        1 + 4 * (semitones - low) / max(high - low, Self.minimumSpan)
    }

    /// The pitch (semitones) at a level.
    func semitones(atLevel level: Double) -> Double {
        low + (level - 1) / 4 * max(high - low, Self.minimumSpan)
    }

    var lowHz: Double { ProsodyAnalyzer.hertz(low) }
    var highHz: Double { ProsodyAnalyzer.hertz(high) }

    /// From a glide from the lowest to the highest comfortable 「あー」: its 5th and 95th percentile. nil when too little
    /// voice was heard (under 0.6 s) or it hardly moved (under `minimumSpan`).
    static func fromGlide(_ pitch: [Double]) -> SpeakerRange? {
        let sorted = pitch.sorted()
        guard sorted.count >= 60 else { return nil }
        let low = ProsodyAnalyzer.percentile(sorted, 0.05)
        let high = ProsodyAnalyzer.percentile(sorted, 0.95)
        guard high - low >= minimumSpan else { return nil }
        return SpeakerRange(low: low, high: high)
    }

    /// A voice heard only speaking (the AI voice cannot glide): the spread of its speech (5th…95th percentile) widened by
    /// `speechToGlide` around its middle, to the size a glide gives. 1.25 is a first estimate; the natives' recordings
    /// keep both their glide and their speech, so the real ratio replaces it once they are in (docs/pronunciation-coach.md §4).
    static let speechToGlide: Double = 1.25

    static func fromSpeech(p05: Double, p95: Double, widen: Double = speechToGlide) -> SpeakerRange? {
        guard p95 > p05 else { return nil }
        let middle = (p05 + p95) / 2
        let half = max((p95 - p05) / 2 * widen, minimumSpan / 2)
        return SpeakerRange(low: middle - half, high: middle + half)
    }

    /// Words said one by one spread a little wider than read sentences (5th…95th percentile ×1.06 on 210 Taiwanese
    /// speakers), so a range from words is widened ×1.18 instead of ×1.25 to land on the judge's scale
    /// (`tools/pronunciation-lab/range_sensitivity.py --words`, 2026-12-08).
    static let wordsWiden: Double = 1.18

    /// The range from the voiced pitch of words someone said (each syllable's moments, semitones), the way the tone
    /// judge measured every native it learned (their speech's 5th…95th percentile, widened). nil under 60 moments.
    static func fromWords(_ pitches: [[Double]]) -> SpeakerRange? {
        let sorted = pitches.joined().filter(\.isFinite).sorted()
        guard sorted.count >= 60 else { return nil }
        return fromSpeech(p05: ProsodyAnalyzer.percentile(sorted, 0.05), p95: ProsodyAnalyzer.percentile(sorted, 0.95),
                          widen: wordsWiden)
    }
}

/// The learner's range on this device, per account: from the words they have said (once there are enough), else from the
/// glide 「あー」 they measured.
///
/// Why words first (2026-12-08, `tools/pronunciation-lab/range_sensitivity.py`): the tone judge learned every native on
/// their speech range, and the pass line moves a lot when the range is measured differently — a range twice as wide
/// lets 40 % of tone-changed words through instead of 11 %, one 3 semitones off lets 26–32 % through. A glide is a
/// different measure (how high and low the voice can go, not how it moves when speaking). A range from 10 of a speaker's
/// own words stopped 85 % of tone-changed words (the speech range 88.5 %; 20 words 86.7 %), and it held for a learner
/// who speaks flatter than natives (pitch movements ×0.5: 84 % stopped; with the speaker's natural range, as a perfect
/// glide would give, 60 %). Only the pitch numbers are kept — no voice — and only on this device.
@MainActor
enum LearnerVoiceRange {
    nonisolated private static func key(_ userId: String?) -> String { "pron.range.\(userId ?? "-")" }
    nonisolated private static func wordsKey(_ userId: String?) -> String { "pron.range.words.\(userId ?? "-")" }

    /// Words kept (the newest), and how many make the words' range the one used.
    static let keep = 40
    nonisolated static let wordsNeeded = 10
    /// Without a glide, a range from this many words is still better than none (5 words: 84 % stopped, 90 % of
    /// natives passed).
    nonisolated static let wordsAtLeast = 5
    /// Moments kept per word (evenly thinned): enough for the percentiles, small to store.
    nonisolated static let momentsPerWord = 80

    static var current: SpeakerRange? {
        let words = spokenWords
        if words.count >= wordsNeeded, let r = SpeakerRange.fromWords(words) { return r }
        if let glide { return glide }
        return words.count >= wordsAtLeast ? SpeakerRange.fromWords(words) : nil
    }

    /// The glide the learner measured (nil if never).
    static var glide: SpeakerRange? {
        guard let data = UserDefaults.standard.data(forKey: key(SupabaseClient.shared.userId)) else { return nil }
        return try? JSONDecoder().decode(SpeakerRange.self, from: data)
    }

    static func save(_ range: SpeakerRange) {
        guard let data = try? JSONEncoder().encode(range) else { return }
        UserDefaults.standard.set(data, forKey: key(SupabaseClient.shared.userId))
    }

    /// Each kept word's voiced pitch moments (semitones), oldest first.
    static var spokenWords: [[Double]] {
        guard let data = UserDefaults.standard.data(forKey: wordsKey(SupabaseClient.shared.userId)) else { return [] }
        return (try? JSONDecoder().decode([[Double]].self, from: data)) ?? []
    }

    /// A word the learner just said (after it was judged): its syllables' pitch, for the next words' range.
    static func heard(_ take: ProsodyTake) {
        guard let moments = moments(of: take) else { return }
        var words = spokenWords
        words.append(moments)
        if words.count > keep { words.removeFirst(words.count - keep) }
        guard let data = try? JSONEncoder().encode(words) else { return }
        UserDefaults.standard.set(data, forKey: wordsKey(SupabaseClient.shared.userId))
    }

    /// The take's voiced moments, thinned evenly to `momentsPerWord` and rounded to 0.01 semitone; nil when it has
    /// almost no voice (under 10 moments).
    nonisolated static func moments(of take: ProsodyTake) -> [Double]? {
        let all = take.syllables.flatMap(\.pitch).filter(\.isFinite)
        guard all.count >= 10 else { return nil }
        let step = max(1, Int((Double(all.count) / Double(momentsPerWord)).rounded(.up)))
        return stride(from: 0, to: all.count, by: step).map { (all[$0] * 100).rounded() / 100 }
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId))
        UserDefaults.standard.removeObject(forKey: wordsKey(userId))
    }
}
