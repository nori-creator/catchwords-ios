import Foundation

/// One sentence said in the learning mode, scored (owner 2026-12-09: 「毎回のアウトプットで、ユーザーの発音をスコアを出したい。
/// 通じるか通じないか、またタップしたら詳しい発音の要素の分析…スコアはネイティブの度合い」「最低のレベルは…ネイティブに通じるか
/// どうか…100点というのはネイティブ、ほぼネイティブの発音に近い」):
///
/// - what the phone's own recognition wrote, and how much of the model sentence it heard in order (通じる度);
/// - the speed and the pauses next to Taiwanese natives' (`SentenceNorms`);
/// - with the AI's model in the build, each syllable's tone, consonant and vowel (`SentenceEar`);
/// - one number from those (`SentenceResultPlan.total`): ネイティブ度 when the tones and sounds are measured.
///
/// A free answer has no model sentence: it is scored against what the phone heard (how those words sounded, the speed,
/// the pauses) — whether it was understood as meant is the screen's reading of the text, and whether the sentence itself
/// is right is the grammar check's. Nothing leaves the phone.
nonisolated struct SpokenSentence: Sendable, Equatable {
    /// The sentence it is scored against: the model sentence, or for a free answer what the phone heard.
    var text: String
    var free: Bool
    /// What the phone's recognition wrote (nil: it could not).
    var heard: String?
    /// The share of the model sentence's syllables heard in order (nil: a free answer, or no recognition).
    var share: Double?
    var understood: SentenceReading.Understood?
    var prosody: SentenceProsody
    /// The learner's melody for the chart (`SentenceReading.line`).
    var mine: [Double?] = []
    /// 「直したあなた」 (`SentenceGoldenVoice`).
    var fixed: [Float]? = nil
    var words: [SentenceResultPlan.Word] = []
    var accuracy: SentenceAccuracy? = nil

    var elements: SentenceResultPlan.Elements {
        SentenceResultPlan.elements(prosody, share: share, accuracy: accuracy)
    }

    var total: Int { SentenceResultPlan.total(elements) }
    /// The number is ネイティブ度 (the tones and sounds were measured); else 総合.
    var isNative: Bool { elements.hasAccuracy }

    /// Measures a try. `word`: the sentence as the pronunciation work cuts it (its characters with their readings), for
    /// the tones and sounds; nil scores what the recording alone gives. nil when no speech was found in the recording.
    static func measure(_ samples: [Float], text: String, free: Bool, heard: String?, word: WordTones?,
                        range: SpeakerRange?, known: [String]) async -> SpokenSentence? {
        let count = DrillJudge.syllables(text).count
        guard count > 0 else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> SpokenSentence? in
            let frames = PitchTracker.frames(samples)
            let pitch = ProsodyAnalyzer.track(frames)
            guard let prosody = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: count),
                  let scale = range ?? SentenceReading.ownRange(pitch) else { return nil }
            let mine = SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: prosody.start,
                                            end: prosody.end, range: scale)
            let check = free ? nil : heard.map { SentenceReading.understood(heard: $0, sentence: text) }
            return SpokenSentence(text: text, free: free, heard: heard, share: check?.share, understood: check?.0,
                                  prosody: prosody, mine: mine,
                                  fixed: SentenceGoldenVoice.make(samples, syllables: count),
                                  words: free ? [] : SentenceResultPlan.words(sentence: text, heard: heard, known: known),
                                  accuracy: word.flatMap { SentenceEar.judge(samples: samples, word: $0, range: scale) })
        }.value
    }

    /// What it leaves on the phone (numbers only — no text, no voice), so the daily practice's hexagon counts the
    /// sentences said in the learning mode too: per syllable, the tone's part (100 right, 70 between the sentence
    /// judge's line and a coin's toss, 35 under the line — under 変調 for a 3rd said as a 2nd before a 3rd, under
    /// 声調 otherwise) and the AI ear's consonant and vowel; and the sentence's
    /// speed and pauses. nil without the tones and sounds (a build without the AI's model).
    func entry(source: PronunciationHistory.Source, at date: Date = Date()) -> SentenceHistory.Entry? {
        guard let accuracy, isNative else { return nil }
        let parts = accuracy.syllables.map { s -> SentenceHistory.Part in
            let mark = s.toneChance.map { $0 >= 0.5 ? 100 : ($0 >= SentenceEar.toneLine ? 70 : 35) }
            // A syllable natives say in another tone than the dictionary's (a 3rd before a 3rd) counts for 変調.
            let changed = s.said != s.tone
            return SentenceHistory.Part(tone: changed ? nil : mark, sandhi: changed ? mark : nil,
                                        consonant: s.initial.flatMap { PhoneEar.score($0) },
                                        vowel: s.final.flatMap { PhoneEar.score($0) })
        }
        let e = elements
        return SentenceHistory.Entry(at: date, source: source.rawValue, total: total, speed: e.speed, pauses: e.pauses,
                                     parts: parts)
    }
}

/// The sentences said in the learning mode, scored, on the phone only: numbers and dates — never the text or the
/// voice. Per account; removed with the account (`AccountCleanup`).
enum SentenceHistory {
    nonisolated struct Part: Codable, Sendable, Equatable {
        /// 声調: a syllable said with its own tone (nil: not judged).
        var tone: Int?
        /// 変調・軽声: a syllable whose tone natives change — in a sentence, a 3rd before a 3rd (nil: not judged; a
        /// neutral syllable inside a sentence is not).
        var sandhi: Int? = nil
        var consonant: Int?
        var vowel: Int?
    }

    nonisolated struct Entry: Codable, Sendable, Equatable {
        var at: Date
        /// `PronunciationHistory.Source`'s raw value.
        var source: String
        var total: Int
        /// The sentence's speed and pauses next to Taiwanese natives' (0–100 each).
        var speed: Int
        var pauses: Int
        var parts: [Part]
    }

    static let kept = 200
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.sentences.\(userId ?? "-")" }

    static var all: [Entry] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return raw
    }

    static func add(_ entry: Entry) {
        let list = Array((all + [entry]).suffix(kept))
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
