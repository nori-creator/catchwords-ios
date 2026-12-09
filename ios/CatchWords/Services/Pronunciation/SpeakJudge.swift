import Foundation

/// One spoken try, judged the same way wherever the learner speaks (発音チェック, 発音でキャッチ, 復習で発音): the
/// height / movement / length / loudness score against the native band (`ProsodyScore`), and the phone's own recognition
/// of the word (`WordRecognizer`, never sent anywhere). Keeping it in one place keeps every entry on 段0's accuracy.
nonisolated struct SpeakVerdict: Sendable, Equatable {
    /// nil: no word was heard in the try (too quiet, cut off).
    var score: ProsodyScore?
    var heard: PronunciationCatch.Heard
    var take: [NormalizedSyllable]
    /// The recognition's other candidates, most likely first (`WordRecognizer.Heard.alternatives`). The pass line reads
    /// them when the first text is another word (`SpeakGate.rescued`).
    var alternatives: [String] = []
    /// The pitch every 10 ms from the first voice, as levels (the chart's line).
    var trace: [Double?]
    /// The try as measured, seconds from the start of the recording (to cut it into syllables for 聞き比べ).
    var raw: ProsodyTake? = nil
    /// 子音: how right the breath of the word's stops and affricates was (0–100; nil: the word has none).
    var consonant: Int? = nil
    /// The same per syllable (nil for a syllable without a stop or affricate), for the hexagon.
    var consonants: [Int?] = []
    /// 母音: the AI ear's vowel parts on average (0–100; nil: not measured — the ear is not on for learners yet).
    var vowel: Int? = nil
    /// Each syllable's stop or affricate as measured (the breath in ms for the feedback).
    var breaths: [ConsonantScore.Breath] = []
    /// Each syllable's vowel part by the AI ear (0–100, `PhoneEar.score`; empty without it).
    var vowels: [Int?] = []
    /// What to fix, with the numbers (`SpeakDiagnosis`); nil when the try could not be scored.
    var diagnosis: SpeakDiagnosis? = nil
    /// The AI ear's chance of each tone per syllable (`PhoneEar.tones`); nil without the AI's model (it is only in test
    /// builds). The pass line reads it next to the pitch judge (`ToneJudge.withEar`).
    var earTones: [[Int: Double]?]? = nil

    /// 通じる度 for this try: true = the phone heard the word, false = another word, nil = no recognition here.
    var understood: Bool? {
        switch heard {
        case .word: true
        case .other: false
        case .unavailable: nil
        }
    }

    /// Said the word, at the catch line or above (`PronunciationCatch`).
    var outcome: PronunciationCatch.Outcome? {
        guard let score else { return nil }
        return PronunciationCatch.outcome(score: score.total, heard: heard)
    }
}

enum SpeakJudge {
    /// Scores the try and asks the phone's recognition at the same time.
    static func judge(_ samples: [Float], word: WordTones, range: SpeakerRange, band: ProsodyBand) async -> SpeakVerdict {
        let n = word.syllables.count
        async let measuredTry = Task.detached(priority: .userInitiated) {
            ProsodyAnalyzer.analyzeWithTrace(samples, syllables: n)
        }.value
        async let heardTry = listen(samples, headword: word.headword)
        // The AI ear's frames for the tones, while the recognition listens (test builds only: the model is not in the
        // others, and then this is nil at once).
        async let framesTry = Task.detached(priority: .userInitiated) { () -> [[Float]]? in
            guard PhoneEar.shared?.toneHead != nil || PhoneEar.forLearners, let ear = HubertEar.shared else { return nil }
            return ear.frames(samples)
        }.value
        let measured = await measuredTry
        let (heard, alternatives) = await heardTry
        guard let measured else {
            return SpeakVerdict(score: nil, heard: heard, take: [], alternatives: alternatives, trace: [])
        }
        let take = NormalizedSyllable.make(measured.take, range: range)
        let raw = measured.take
        // Its pitch, for the learner's own speech range from the next word on (`LearnerVoiceRange`; numbers only).
        LearnerVoiceRange.heard(raw)
        let breaths = await Task.detached(priority: .userInitiated) {
            ConsonantScore.breaths(samples, take: raw, word: word)
        }.value
        let frames = await framesTry
        let earTones = frames.flatMap { PhoneEar.shared?.tones(frames: $0, take: raw) }
        // The AI ear for consonants and vowels, in the builds that have its model (`PhoneEar.forLearners`), on the same
        // frames as the tones.
        let syllables = word.syllables.map { PhoneEar.toneless($0.pinyin) }
        var phones: [[PhoneEar.Verdict]?] = []
        if PhoneEar.forLearners, let frames {
            phones = await Task.detached(priority: .userInitiated) {
                PhoneEar.shared?.judge(frames: frames, take: raw, syllables: syllables) ?? []
            }.value
        }
        let sounds = PhoneEar.syllableScores(phones, breaths: breaths.map(\.score))
        let consonants = sounds.consonants
        // 母音 only from the AI ear: the estimate from the voice's resonances told natives to move their tongue too often
        // (68 % on AISHELL-3) and was taken out with the 3D mouth (owner 2026-12-06).
        let vowel: Int? = phones.isEmpty ? nil : ConsonantScore.average(sounds.vowels)
        // The pitch part of each syllable by what a Taiwanese ear hears (`ProsodyScore.heard`): the band says where in
        // the range, the judge whether it is the tone at all.
        let tones = ToneJudge.shared?.judge(take, word: word, ear: earTones) ?? []
        let surface = ToneSandhi.surface(word)
        let score = ProsodyScore.score(take, against: band).map {
            ProsodyScore.heard($0, tones: tones, surface: surface, nativeSeconds: band.wordDuration)
        }
        let diagnosis = score.map {
            SpeakDiagnosis.make(take: take, band: band, score: $0, word: word, breaths: breaths, phones: phones)
        }
        return SpeakVerdict(score: score, heard: heard, take: take, alternatives: alternatives,
                            trace: ProsodyChartView.trace(measured.pitch, range: range, from: 0), raw: raw,
                            consonant: ConsonantScore.average(consonants), consonants: consonants, vowel: vowel,
                            breaths: breaths, vowels: sounds.vowels, diagnosis: diagnosis, earTones: earTones)
    }

    /// The phone's own recognition of the try: the word, another word, or not available on this phone.
    static func recognize(_ samples: [Float], headword: String) async -> PronunciationCatch.Heard {
        await listen(samples, headword: headword).heard
    }

    /// The same with the recognition's other candidates, most likely first.
    static func listen(_ samples: [Float], headword: String) async
        -> (heard: PronunciationCatch.Heard, alternatives: [String]) {
        guard await WordRecognizer.authorize() else { return (.unavailable, []) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speak-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? AudioSamples.wav(samples).write(to: url)) != nil else { return (.unavailable, []) }
        guard let heard = await WordRecognizer.recognize(url) else { return (.unavailable, []) }
        let first: PronunciationCatch.Heard = WordRecognizer.matches(heard.text, headword: headword) ? .word : .other(heard.text)
        return (first, heard.alternatives)
    }
}
