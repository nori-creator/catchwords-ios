import Foundation

/// The review's pass line (`SpeakGate`) measured on the lab's recordings — the same decision a learner gets, on real
/// voices and this phone's own recognition (2026-12-06, owner: 「予習や復習問題の発音機能の精度を極限まで高めることだけに集中して」).
///
/// The tone judge was measured on Common Voice (325 Taiwanese speakers, made-up tries on real voices); what only this
/// phone can tell is how its recognition takes a word said alone. A native reads a word right, with a tone changed, or
/// with a consonant or vowel changed (the 録音 tab); this table counts what the review would have said:
/// - **With recognition**: what the phone heard, as the review uses it. A recording the recognition found nothing in is
///   judged the way the review does then (by the tone judge alone). Recordings not run through recognition yet are left
///   out of this column.
/// - **Without recognition**: every recording as a phone without Taiwan Mandarin recognition would judge it (the tone
///   judge alone; it cannot hear a changed consonant or vowel, so those are not counted there).
nonisolated enum GateLab {
    nonisolated struct Count: Sendable, Equatable {
        var hit = 0
        var all = 0
        var rate: Double? { all > 0 ? Double(hit) / Double(all) : nil }
    }

    nonisolated struct Column: Sendable, Equatable {
        /// A right reading passed.
        var right = Count()
        /// A changed tone stopped (もう一度).
        var tone = Count()
        /// A changed consonant or vowel stopped.
        var sound = Count()
    }

    /// One recording the gate got wrong: a right reading stopped, or a changed one passed.
    nonisolated struct Miss: Sendable, Identifiable, Equatable {
        var take: LabTake
        var recognition: Bool
        /// What the gate decided.
        var reason: SpeakGate.Reason
        /// The tone judge's chance of the tone natives say on each syllable (empty without the judge).
        var chances: [Double]
        var id: String { "\(take.id)-\(recognition)" }
    }

    /// How the recognition takes a tone said as another (2026-12-06): a recognizer reads a word with its language model,
    /// so it may write the right word for a tone said wrong (a public recognizer, Whisper, on Taiwanese voices with one
    /// whole tone changed: about half of the words it heard right). The review checks such a word with the tone judge's
    /// strict line (`SpeakGate.heardWordLine`); these rows show what that adds on this phone.
    nonisolated struct Leniency: Sendable, Equatable {
        /// A changed tone the recognition still took for the word.
        var toneTakenAsWord = Count()
        /// Of those, the ones the tone judge stops at `SpeakGate.heardWordLine`.
        var judgeStops = Count()
        /// A right reading the recognition took for the word that the tone judge also passes.
        var rightKept = Count()
    }

    /// What the recognition's other candidates change (2026-12-07, `SpeakGate.rescued`): among the recordings whose
    /// first text alone did not pass, the right readings they take back, and the changed tones and sounds they let
    /// through (the tone judge cannot hear a changed consonant or vowel).
    nonisolated struct Rescue: Sendable, Equatable {
        var right = Count()
        var tone = Count()
        var sound = Count()
    }

    nonisolated struct Report: Sendable, Equatable {
        var withRecognition = Column()
        var without = Column()
        /// The tone judge alone again, with each speaker's range taken from their other right readings
        /// (`SpeakerRange.fromWords`, as the review does once a learner has said enough words) instead of their glide.
        var wordsRange = Column()
        /// Per speaker with enough right readings: the width of the range from their words ÷ the width of their glide.
        var widthRatios: [Double] = []
        var leniency = Leniency()
        var rescue = Rescue()
        /// The same two columns with the AI ear's tones taken in (`ToneJudge.withEar`), as a test build's review judges;
        /// empty when the AI's model is not on this phone.
        var earWithRecognition = Column()
        var earWithout = Column()
        var misses: [Miss] = []
        /// Recordings whose word could not be read (no reading in the dictionary) — left out.
        var unread = 0
    }

    /// What the review would have had from the recognition for this recording; nil: not run through it yet.
    static func heard(_ take: LabTake) -> PronunciationCatch.Heard? {
        guard let engine = take.heardBy else { return nil }
        guard engine != "—", let text = take.heard, !text.isEmpty else { return .unavailable }
        return WordRecognizer.matches(text, headword: take.headword) ? .word : .other(text)
    }

    /// Each recording's speaker range from that speaker's other right readings (never the recording itself), keyed by
    /// the recording; none for a speaker with fewer than `LearnerVoiceRange.wordsAtLeast` of them.
    static func wordsRanges(_ takes: [LabTake]) -> [UUID: SpeakerRange] {
        var moments: [UUID: [Double]] = [:]
        for t in takes where t.isCorrect {
            if let m = LearnerVoiceRange.moments(of: t.take) { moments[t.id] = m }
        }
        let bySpeaker = Dictionary(grouping: takes.filter { moments[$0.id] != nil }, by: \.speaker)
        var out: [UUID: SpeakerRange] = [:]
        for take in takes {
            let words = (bySpeaker[take.speaker] ?? []).filter { $0.id != take.id }.compactMap { moments[$0.id] }
            guard words.count >= LearnerVoiceRange.wordsAtLeast, let r = SpeakerRange.fromWords(words) else { continue }
            out[take.id] = r
        }
        return out
    }

    /// Per speaker: the range from all their right readings against their glide (width ÷ width).
    static func widthRatios(_ takes: [LabTake]) -> [Double] {
        Dictionary(grouping: takes.filter(\.isCorrect), by: \.speaker).values.compactMap { mine in
            let words = mine.compactMap { LearnerVoiceRange.moments(of: $0.take) }
            guard words.count >= LearnerVoiceRange.wordsAtLeast, let glide = mine.last?.range,
                  let r = SpeakerRange.fromWords(words) else { return nil }
            return (r.high - r.low) / max(glide.high - glide.low, SpeakerRange.minimumSpan)
        }.sorted()
    }

    /// The AI ear's tones for each recording (`PhoneEar.tones`, from its audio); empty without the AI's model.
    static func earTones(_ takes: [LabTake], ear: PhoneEar? = PhoneEar.shared,
                         hubert: HubertEar? = HubertEar.shared) -> [UUID: [[Int: Double]?]] {
        guard let ear, ear.toneHead != nil, let hubert else { return [:] }
        var out: [UUID: [[Int: Double]?]] = [:]
        for take in takes {
            guard let data = try? Data(contentsOf: LabStore.audioURL(take.id)), let samples = AudioSamples.decode(data),
                  let tones = ear.tones(samples: samples, take: take.take, ear: hubert) else { continue }
            out[take.id] = tones
        }
        return out
    }

    /// `ears`: the AI ear's tones per recording (`earTones`), for the two columns with the AI ear.
    static func evaluate(_ takes: [LabTake], judge: ToneJudge? = ToneJudge.shared,
                         ears: [UUID: [[Int: Double]?]] = [:]) -> Report {
        var report = Report()
        let fromWords = wordsRanges(takes)
        report.widthRatios = widthRatios(takes)
        for take in takes {
            guard let word = WordTones.make(headword: take.headword, zhuyin: take.zhuyin, pinyin: nil),
                  word.syllables.count == take.take.syllables.count else {
                report.unread += 1
                continue
            }
            if !take.isSoundChange, let range = fromWords[take.id] {
                let passed = SpeakGate.decide(heard: .unavailable, take: NormalizedSyllable.make(take.take, range: range),
                                              word: word, score: nil, judge: judge).reason == .passed
                if take.isCorrect {
                    report.wordsRange.right.all += 1
                    if passed { report.wordsRange.right.hit += 1 }
                } else {
                    report.wordsRange.tone.all += 1
                    if !passed { report.wordsRange.tone.hit += 1 }
                }
            }
            let measured = NormalizedSyllable.make(take.take, range: take.range)
            for recognition in [true, false] {
                let heard: PronunciationCatch.Heard
                if recognition {
                    guard let h = Self.heard(take) else { continue }
                    heard = h
                } else {
                    if take.isSoundChange { continue }
                    heard = .unavailable
                }
                let alternatives = recognition ? (take.heardAlternatives ?? []) : []
                let (reason, tones) = SpeakGate.decide(heard: heard, alternatives: alternatives, take: measured,
                                                       word: word, score: nil, judge: judge)
                let passed = reason == .passed
                if recognition, case .other = heard,
                   SpeakGate.decide(heard: heard, take: measured, word: word, score: nil, judge: judge).reason != .passed {
                    // The first text alone did not pass: what the other candidates did.
                    if take.isCorrect {
                        report.rescue.right.all += 1
                        if passed { report.rescue.right.hit += 1 }
                    } else if take.isSoundChange {
                        report.rescue.sound.all += 1
                        if passed { report.rescue.sound.hit += 1 }
                    } else {
                        report.rescue.tone.all += 1
                        if passed { report.rescue.tone.hit += 1 }
                    }
                }
                var column = recognition ? report.withRecognition : report.without
                let right: Bool
                if take.isCorrect {
                    right = passed
                    column.right.all += 1
                    if passed { column.right.hit += 1 }
                } else if take.isSoundChange {
                    right = !passed
                    column.sound.all += 1
                    if !passed { column.sound.hit += 1 }
                } else {
                    right = !passed
                    column.tone.all += 1
                    if !passed { column.tone.hit += 1 }
                }
                if recognition { report.withRecognition = column } else { report.without = column }
                if let ear = ears[take.id] {
                    let passedWithEar = SpeakGate.decide(heard: heard, alternatives: alternatives, take: measured, word: word,
                                                         score: nil, ear: ear, judge: judge).reason == .passed
                    var c = recognition ? report.earWithRecognition : report.earWithout
                    if take.isCorrect {
                        c.right.all += 1
                        if passedWithEar { c.right.hit += 1 }
                    } else if take.isSoundChange {
                        c.sound.all += 1
                        if !passedWithEar { c.sound.hit += 1 }
                    } else {
                        c.tone.all += 1
                        if !passedWithEar { c.tone.hit += 1 }
                    }
                    if recognition { report.earWithRecognition = c } else { report.earWithout = c }
                }
                if recognition, heard == .word, !take.isSoundChange {
                    // Heard as the word: only the tone judge's strict line can have stopped it.
                    let stops = !passed
                    if take.isCorrect {
                        report.leniency.rightKept.all += 1
                        if !stops { report.leniency.rightKept.hit += 1 }
                    } else {
                        report.leniency.judgeStops.all += 1
                        if stops { report.leniency.judgeStops.hit += 1 }
                    }
                }
                if recognition, !take.isCorrect, !take.isSoundChange, heard != .unavailable {
                    report.leniency.toneTakenAsWord.all += 1
                    if heard == .word { report.leniency.toneTakenAsWord.hit += 1 }
                }
                if !right {
                    report.misses.append(Miss(take: take, recognition: recognition, reason: reason,
                                              chances: tones.map(\.wanted)))
                }
            }
        }
        return report
    }
}
