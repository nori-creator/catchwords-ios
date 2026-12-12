import Foundation

/// 「2つの声調の聞き分け」: the practice for a tone slip whose cause is the ear (`ToneCause.hearing`). Ten questions on
/// just the two tones the learner mixes up: one item is played, the learner says which of the two tones it was, and is
/// told at once.
///
/// - Identifying with feedback is the training that worked: Americans trained this way on Mandarin tones identified
///   21 % more, kept it six months, and it carried over to new words and voices (Wang, Spence, Jongman & Sereno 1999,
///   JASA 106); their own tones got better too, without any speaking practice (Wang, Jongman & Sereno 2003, JASA 113).
/// - Learners hear tones in single syllables far better than in words (Pelzl, Lau, Guo & DeKeyser 2019), so the
///   questions are not only one-syllable words: up to four are the learner's own words, with one syllable either as
///   natives say it or moved to the other tone (`ToneVariants` — the same recording, only that syllable's melody).
///
/// Read from abstracts and reviews. Ten questions, the four own words and where they come in the session are this
/// app's choice. The voices: the fixed words in the app's AI voice and 全字庫's woman and man in turn (`ReferenceVoices`,
/// real Taiwanese voices, 2026-12-08), the learner's own words in the model recording.
///
/// Pure: the questions. Playing and the learner's counts are the screen's job (`TonePairDrillView`).
nonisolated enum TonePairDrill {
    static let length = 10
    /// At most this many of a session's questions are the learner's own words.
    static let ownMost = 4
    /// A finding of the ear brings its pair into the practice list for this long.
    static let window: TimeInterval = 28 * 86_400

    nonisolated struct Question: Sendable, Equatable, Identifiable {
        nonisolated enum Kind: Sendable, Equatable {
            /// A real one-syllable word (in `Question.voice`); `other` is the same set's word in the pair's other tone.
            case set(id: String, played: ListeningDrill.Choice, other: ListeningDrill.Choice)
            /// One of the learner's words in the model voice: `syllable` as natives say it, or (`moved`) moved to the
            /// pair's other tone.
            case own(WordTones, syllable: Int, moved: Bool)
        }

        var id: String
        var kind: Kind
        /// The tone played (the answer) and the pair's other tone.
        var tone: Int
        var other: Int
        /// A fixed word's voice: the AI voice, or 全字庫's woman or man (`ReferenceVoices`), in turn.
        var voice: ListeningDrill.Voice = .ai
    }

    /// The fixed sets with a one-syllable word in each of the two tones.
    static func sets(_ a: Int, _ b: Int) -> [(id: String, a: ListeningDrill.Choice, b: ListeningDrill.Choice)] {
        ListeningDrill.sets.compactMap { set in
            guard let ca = set.choices.first(where: { $0.tones == [a] }),
                  let cb = set.choices.first(where: { $0.tones == [b] }) else { return nil }
            return (id: set.id, a: ca, b: cb)
        }
    }

    /// The syllables of a word that can be asked for the pair: said in one of the two tones, and said as written (at a
    /// change of 3 + 3 the tone heard is not the one the learner reads). Words of two to four syllables without 一 or
    /// 不 (their tone moves with the next syllable's).
    static func ownSyllables(_ word: WordTones, _ a: Int, _ b: Int) -> [Int] {
        guard (2...4).contains(word.syllables.count),
              !word.headword.contains(ToneSandhi.yi), !word.headword.contains(ToneSandhi.bu) else { return [] }
        let said = ToneSandhi.surface(word)
        guard said.count == word.syllables.count else { return [] }
        return said.indices.filter { said[$0].change == nil && (said[$0].said == a || said[$0].said == b) }
    }

    /// A session on the pair: each tone the answer half the time, in a mixed order. Own words (the slip's word `first`,
    /// then the others, each once) come second, fourth, seventh and ninth of ten; the rest are the fixed sets' words,
    /// never the same set twice in a row.
    static func session<G: RandomNumberGenerator>(pair: (Int, Int), first: WordTones? = nil, words: [WordTones],
                                                  count: Int = length, using rng: inout G,
                                                  recorded: (ListeningDrill.Choice, String) -> Bool = {
                                                      ReferenceVoices.url($0, speaker: $1) != nil
                                                  }) -> [Question] {
        let (a, b) = pair
        guard a != b, (1...4).contains(a), (1...4).contains(b), count > 0 else { return [] }
        let fixed = sets(a, b)
        guard !fixed.isEmpty else { return [] }
        var answers = (0..<count).map { $0 % 2 == 0 ? a : b }
        answers.shuffle(using: &rng)

        // The own words in the order they are used: the slip's word, then the rest shuffled.
        var seen: Set<String> = []
        var own: [(word: WordTones, syllable: Int)] = []
        let rest = words.shuffled(using: &rng)
        for w in (first.map { [$0] } ?? []) + rest where !seen.contains(w.headword) {
            guard let k = ownSyllables(w, a, b).randomElement(using: &rng) else { continue }
            seen.insert(w.headword)
            own.append((word: w, syllable: k))
        }
        let ownCount = min(ownMost, own.count, count)
        let ownAt = Set((0..<ownCount).map { $0 * count / ownCount + 1 }.filter { $0 < count })

        var out: [Question] = []
        var lastSet = ""
        var nextOwn = 0
        var fixedAsked = 0
        for (i, tone) in answers.enumerated() {
            let other = tone == a ? b : a
            if ownAt.contains(i), nextOwn < own.count {
                let pick = own[nextOwn]
                nextOwn += 1
                let natural = ToneSandhi.surface(pick.word)[pick.syllable].said
                out.append(Question(id: "own-\(i)-\(pick.word.headword)",
                                    kind: .own(pick.word, syllable: pick.syllable, moved: natural != tone),
                                    tone: tone, other: other))
                continue
            }
            let fresh = fixed.filter { $0.id != lastSet }
            guard let set = (fresh.isEmpty ? fixed : fresh).randomElement(using: &rng) else { continue }
            lastSet = set.id
            let played = tone == a ? set.a : set.b
            out.append(Question(id: "set-\(i)-\(set.id)",
                                kind: .set(id: set.id, played: played, other: tone == a ? set.b : set.a),
                                tone: tone, other: other,
                                voice: ReferenceVoices.turn(fixedAsked, for: played, has: recorded)))
            fixedAsked += 1
        }
        return out
    }

    /// The pairs to practise, the latest finding first: pairs a cause check found not heard in the last four weeks,
    /// then the pair the listening counts show as mixed up most — each only while the latest answers do not show it as
    /// heard (`ToneTriage.hearsPair`). Lower tone first; each pair once.
    static func pairsToTrain(findings: [ToneTriage.Finding], stats: ListeningStats, now: Date = Date()) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        func add(_ x: Int, _ y: Int) {
            let (a, b) = (min(x, y), max(x, y))
            guard a != b, (1...4).contains(a), (1...4).contains(b), !out.contains(where: { $0 == (a, b) }),
                  ToneTriage.hearsPair(stats, a, b) != true else { return }
            out.append((a, b))
        }
        let ear = findings.filter { ($0.cause == .hearing || $0.also == .hearing) && $0.at <= now && now.timeIntervalSince($0.at) < window }
        for f in ear.sorted(by: { $0.at > $1.at }) { add(f.slip.wanted, f.slip.heard) }
        if let worst = stats.worstPair { add(worst.0, worst.1) }
        return out
    }
}
