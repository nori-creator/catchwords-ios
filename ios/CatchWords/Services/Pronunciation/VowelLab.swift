import Foundation

/// Is the tongue estimate (`VowelPlace`, from the voice's resonances) good enough to coach with? Measured on the lab's
/// right native readings, the same way the tone engine is (段6 の精度): the advice 「舌をあと n% 上げて」 may only appear
/// if natives themselves almost never get it, and the six vowels must be told apart across speakers.
///
/// Two numbers, both leave-one-speaker-out (the speaker being judged is never in their own model):
/// - **ネイティブ → 直しが出ない**: each native syllable against the other speakers' middle (median) for that vowel, with the coach's
///   own tolerance (`VowelGap.fix == .none`). Like 「正しい読み → 範囲内」 for tones.
/// - **母音の聞き分け**: the nearest of the other speakers' six vowel middles is the right vowel.
nonisolated enum VowelLab {
    nonisolated struct Sample: Sendable, Equatable {
        let speaker: String
        let vowel: MouthVowel
        let place: VowelPlace
    }

    nonisolated struct Confusion: Sendable, Equatable {
        let said: MouthVowel
        let heard: MouthVowel
        let count: Int
    }

    nonisolated struct Report: Sendable, Equatable {
        var samples = 0
        var speakers = 0
        /// Native syllables judged against the other speakers' middles, and those that got no tongue fix.
        var judged = 0
        var noFix = 0
        /// Syllables classified by the nearest vowel middle, and those classified right.
        var classified = 0
        var classifiedRight = 0
        /// Per vowel: [right, all].
        var perVowel: [MouthVowel: [Int]] = [:]
        /// The commonest mix-ups, most first.
        var confusions: [Confusion] = []
    }

    /// Every right native reading's syllables that have a vowel shape, measured over the middle 40 % of their voice
    /// (as the coach measures the learner, `VowelScore.compare`).
    static func samples(_ takes: [LabTake], audio: (UUID) -> [Float]?) -> [Sample] {
        var out: [Sample] = []
        for take in takes where take.isCorrect {
            let n = take.take.syllables.count
            let spelled = PinyinZhuyin.pinyin(fromZhuyin: take.zhuyin, want: n)?.split(separator: " ").map(String.init) ?? []
            guard spelled.count == n, let samples = audio(take.id) else { continue }
            for (k, s) in take.take.syllables.enumerated() {
                guard let vowel = PinyinParts.parse(spelled[k])?.nucleus else { continue }
                let d = s.end - s.start
                guard let f = FormantTracker.formants(samples, from: s.start + 0.3 * d, to: s.end - 0.3 * d) else { continue }
                out.append(Sample(speaker: take.speaker, vowel: vowel, place: VowelPlace(f)))
            }
        }
        return out
    }

    static func evaluate(_ samples: [Sample]) -> Report {
        var r = Report()
        r.samples = samples.count
        let speakers = Set(samples.map(\.speaker))
        r.speakers = speakers.count
        var mixups: [String: Int] = [:]
        for s in samples {
            let others = samples.filter { $0.speaker != s.speaker }
            let centers = Self.centers(others)
            if let model = centers[s.vowel] {
                r.judged += 1
                if VowelGap(learner: s.place, model: model).fix == .none { r.noFix += 1 }
            }
            // Classified only when the other speakers have this vowel and at least one other to mix it up with.
            guard centers.count >= 2, centers[s.vowel] != nil else { continue }
            let nearest = centers.min { distance(s.place, $0.value) < distance(s.place, $1.value) }!.key
            r.classified += 1
            var cell = r.perVowel[s.vowel] ?? [0, 0]
            cell[1] += 1
            if nearest == s.vowel {
                r.classifiedRight += 1
                cell[0] += 1
            } else {
                mixups["\(s.vowel.rawValue)>\(nearest.rawValue)", default: 0] += 1
            }
            r.perVowel[s.vowel] = cell
        }
        r.confusions = mixups.compactMap { key, count -> Confusion? in
            let p = key.split(separator: ">").map(String.init)
            guard p.count == 2, let a = MouthVowel(rawValue: p[0]), let b = MouthVowel(rawValue: p[1]) else { return nil }
            return Confusion(said: a, heard: b, count: count)
        }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.said.rawValue < $1.said.rawValue }
        return r
    }

    /// Each vowel's middle place: the median of each dimension (one odd reading among a few natives must not move the
    /// model, as a mean would).
    static func centers(_ samples: [Sample]) -> [MouthVowel: VowelPlace] {
        func median(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return Dictionary(grouping: samples, by: \.vowel).mapValues { group in
            VowelPlace(closeness: median(group.map(\.place.closeness)), backness: median(group.map(\.place.backness)))
        }
    }

    /// Distance in tolerances (each dimension counted in the coach's own steps).
    static func distance(_ a: VowelPlace, _ b: VowelPlace) -> Double {
        let t = VowelGap.tolerance
        let dc = (a.closeness - b.closeness) / t.closeness, db = (a.backness - b.backness) / t.backness
        return dc * dc + db * db
    }
}
