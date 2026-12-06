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
    /// whole tone changed: about 6 in 10 of the words it heard right). What the tone judge would add with a strict line.
    nonisolated struct Leniency: Sendable, Equatable {
        /// A changed tone the recognition still took for the word.
        var toneTakenAsWord = Count()
        /// Of those, the ones the tone judge would stop at `strictLine`.
        var judgeStops = Count()
        /// A right reading the recognition took for the word that the tone judge also passes at `strictLine`.
        var rightKept = Count()
    }

    /// The judge's line for a word the recognition took as right, if the review checked it too (not decided yet).
    static let strictLine = 0.02

    nonisolated struct Report: Sendable, Equatable {
        var withRecognition = Column()
        var without = Column()
        var leniency = Leniency()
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

    static func evaluate(_ takes: [LabTake], judge: ToneJudge? = ToneJudge.shared) -> Report {
        var report = Report()
        for take in takes {
            guard let word = WordTones.make(headword: take.headword, zhuyin: take.zhuyin, pinyin: nil),
                  word.syllables.count == take.take.syllables.count else {
                report.unread += 1
                continue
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
                let (reason, tones) = SpeakGate.decide(heard: heard, take: measured, word: word, score: nil, judge: judge)
                let passed = reason == .passed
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
                if recognition, heard == .word, !take.isSoundChange {
                    let stops = SpeakGate.toneMiss(tones, surface: ToneSandhi.surface(word), line: Self.strictLine) != nil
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
