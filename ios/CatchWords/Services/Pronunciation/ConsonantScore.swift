import Foundation

/// 子音（息）: the stops' and affricates' breath against what each initial needs (`ConsonantMeasure`).
nonisolated enum ConsonantScore {
    /// 0–100 over the word's stops and affricates (right 100, close 70, wrong 35); nil when it has none.
    static func score(_ samples: [Float], take: ProsodyTake, word: WordTones) -> Int? {
        average(perSyllable(samples, take: take, word: word))
    }

    /// Each syllable's breath score (nil for a syllable without a stop or affricate, or when the syllables don't match).
    static func perSyllable(_ samples: [Float], take: ProsodyTake, word: WordTones) -> [Int?] {
        breaths(samples, take: take, word: word).map(\.score)
    }

    /// One syllable's stop or affricate: what it should be, the breath measured, and the judgement (the feedback's
    /// 「息 18 ms・目安 50〜90 ms」).
    nonisolated struct Breath: Sendable, Equatable {
        var kind: ConsonantMeasure.Kind
        /// The initial as pinyin spells it (t, ch…).
        var initial: String
        /// Burst → voice, seconds (nil: no burst heard).
        var vot: Double?
        /// nil for a syllable without a stop or affricate.
        var judged: ConsonantMeasure.Aspiration?

        var score: Int? {
            switch judged {
            case .right: 100
            case .close: 70
            case .tooShort, .tooLong: 35
            case nil: nil
            }
        }
    }

    /// Every syllable's breath (empty when the syllables don't match).
    static func breaths(_ samples: [Float], take: ProsodyTake, word: WordTones) -> [Breath] {
        guard take.syllables.count == word.syllables.count else { return [] }
        let parts = word.syllables.map { PinyinParts.parse($0.pinyin) }
        let kinds = parts.map { $0?.kind ?? .noInitial }
        guard kinds.contains(where: { $0 == .aspirated || $0 == .unaspirated }) else {
            return kinds.indices.map { Breath(kind: kinds[$0], initial: parts[$0]?.initial ?? "", vot: nil, judged: nil) }
        }
        let onsets = ConsonantMeasure.onsets(samples, take: take)
        return kinds.indices.map { k -> Breath in
            let vot = onsets.indices.contains(k) ? onsets[k].vot : nil
            let judged = onsets.indices.contains(k) ? ConsonantMeasure.judge(kinds[k], vot: vot) : nil
            return Breath(kind: kinds[k], initial: parts[k]?.initial ?? "", vot: vot, judged: judged)
        }
    }

    static func average(_ scores: [Int?]) -> Int? {
        let v = scores.compactMap { $0 }
        guard !v.isEmpty else { return nil }
        return Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
    }
}
