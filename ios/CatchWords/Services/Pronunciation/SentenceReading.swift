import Foundation

/// 「文を読む」 (2026-12-08; the owner's goal, 12-07: 「最低目標は通じることで…最終目標は文を読んだとき、会話でネイティブと
/// 同じようなリズム、発音で」): the learner reads the example sentences of their own words aloud, and sees — from the
/// recording alone, nothing leaving the phone —
///
/// - whether it was understood: the share of the sentence's syllables the phone's speech recognition heard, in order
///   (`DrillJudge.commonRun`). A recognizer guesses from context and lets tone slips through, so this is the minimum
///   (「通じる」), not a tone check;
/// - its speed and its pauses next to Taiwanese natives' (`SentenceNorms`, 200 speakers born in Taiwan). On real
///   learners rated by teachers (OMPAL, French speakers) these two followed the teachers' fluency marks (speed +0.57,
///   pauses −0.54, `tools/pronunciation-lab/ompal_sentences.py`);
/// - the melody, the learner's next to the model's, both stretched to the same length (a picture, not a score: the
///   melody's width did not follow the teachers' marks in the direction the natives' table expects, so it is not scored
///   until it is checked with Japanese speakers);
/// - 「直したあなた」: the learner's own reading with only its speed, pauses and melody width moved toward the natives'
///   (`SentenceGoldenVoice`).
///
/// Tones inside a sentence are not marked here: they need each syllable's time, and the phone's cut of a sentence
/// agrees with the natives' syllable times for only about half of them (the lab, 2026-12-07). Words are where tones
/// are judged (the review's pass line, the daily practice).
nonisolated enum SentenceReading {
    static let length = 5
    /// The natives' table is from sentences of six syllables or more; the server writes examples within 24 characters.
    static let shortest = 6
    static let longest = 24
    /// At most this many sentences of one word in a session.
    static let perWord = 2
    /// Shares of the sentence's syllables heard in order: understood, and nearly (the drills' line).
    static let understoodLine = 0.9
    static let almostLine = DrillJudge.share

    struct Sentence: Sendable, Equatable, Identifiable {
        var id: String { text }
        var text: String
        var translation: String?
        /// The word it is an example of (drawn in the blue).
        var headword: String
    }

    static func syllables(_ text: String) -> Int { DrillJudge.syllables(text).count }

    /// The sentences to read: in the order given (the newest words first), six to 24 syllables, each once, at most two
    /// of one word.
    static func pick(_ candidates: [Sentence], count: Int = length) -> [Sentence] {
        var seen: Set<String> = [], perHeadword: [String: Int] = [:], out: [Sentence] = []
        for s in candidates {
            let n = syllables(s.text)
            guard (shortest...longest).contains(n), !seen.contains(s.text), perHeadword[s.headword, default: 0] < perWord
            else { continue }
            seen.insert(s.text)
            perHeadword[s.headword, default: 0] += 1
            out.append(s)
            if out.count == count { break }
        }
        return out
    }

    enum Understood: String, Sendable, Equatable, Codable {
        case yes, almost, hard
    }

    /// How much of the sentence the recognizer heard (nil: nothing heard).
    static func understood(heard: String?, sentence: String) -> (Understood, share: Double) {
        let want = DrillJudge.syllables(sentence)
        guard let heard, !want.isEmpty else { return (.hard, 0) }
        let share = Double(DrillJudge.commonRun(want, DrillJudge.syllables(heard))) / Double(want.count)
        if share >= understoodLine { return (.yes, share) }
        if share >= almostLine { return (.almost, share) }
        return (.hard, share)
    }

    /// The scored elements: speed and pauses (the melody's width is drawn, not scored).
    static func scores(_ p: SentenceProsody) -> [SentenceNorms.ElementScore] {
        SentenceNorms.results(p).filter { $0.element != .range }
    }

    /// The natives' usual speed (25th to 75th percentile), syllables per second.
    static var usualRate: ClosedRange<Double> { SentenceNorms.rate[2]...SentenceNorms.rate[4] }

    /// The most pauses natives usually make in a sentence this long (95 % of their sentences).
    static func usualPauses(syllables: Int) -> Int {
        Int((SentenceNorms.pausesPerSyllable95 * Double(syllables)).rounded(.down))
    }

    /// One reading, kept on the phone (numbers only: no text, no voice).
    struct Result: Sendable, Equatable, Codable {
        var date: Date
        var syllables: Int
        var rate: Double
        var pauses: Int
        var range: Double?
        /// nil: the phone could not recognize speech.
        var understood: Understood?
    }

    static func result(_ p: SentenceProsody, understood: Understood?, at date: Date = Date()) -> Result {
        Result(date: date, syllables: p.syllables, rate: p.rate, pauses: p.pauses, range: p.range, understood: understood)
    }

    /// Averages over a session's readings, for the summary and the card.
    struct Summary: Sendable, Equatable {
        var count: Int
        var rate: Double
        var pausesPerSentence: Double
        var understood: Int
        var heard: Int
    }

    static func summary(_ results: [Result]) -> Summary? {
        guard !results.isEmpty else { return nil }
        let n = Double(results.count)
        let heard = results.filter { $0.understood != nil }
        return Summary(count: results.count,
                       rate: results.map(\.rate).reduce(0, +) / n,
                       pausesPerSentence: Double(results.map(\.pauses).reduce(0, +)) / n,
                       understood: heard.filter { $0.understood == .yes }.count,
                       heard: heard.count)
    }

    /// A voice's melody for the picture: `points` levels (1–5 on `range`) across its speech from `start` to `end`,
    /// nil where there is no voice — the two readings stretched to the same length.
    static func line(pitch: [Double?], times: [Double], start: Double, end: Double, range: SpeakerRange,
                     points: Int = 120) -> [Double?] {
        guard points > 1, end > start, pitch.count == times.count else { return [] }
        var sums = [Double](repeating: 0, count: points), counts = [Int](repeating: 0, count: points)
        for (k, t) in times.enumerated() {
            guard t >= start, t <= end, let p = pitch[k] else { continue }
            let i = min(points - 1, Int((t - start) / (end - start) * Double(points)))
            sums[i] += p
            counts[i] += 1
        }
        return (0..<points).map { i in
            counts[i] > 0 ? min(5.5, max(0.5, range.level(sums[i] / Double(counts[i])))) : nil
        }
    }

    /// The pauses as parts of the speech (0…1), for the picture.
    static func pauseParts(_ p: SentenceProsody) -> [ClosedRange<Double>] {
        let length = p.end - p.start
        guard length > 0 else { return [] }
        return p.pauseSpans.map { span in
            max(0, (span.lowerBound - p.start) / length)...min(1, (span.upperBound - p.start) / length)
        }
    }

    /// A voice's own speaking range from its voiced frames (as the judge's scale does for read sentences).
    static func ownRange(_ pitch: [Double?]) -> SpeakerRange? {
        let voiced = pitch.compactMap { $0 }.sorted()
        guard voiced.count >= 20 else { return nil }
        return SpeakerRange.fromSpeech(p05: ProsodyAnalyzer.percentile(voiced, 0.05),
                                       p95: ProsodyAnalyzer.percentile(voiced, 0.95))
    }
}

/// The readings, on the phone only (numbers: date, speed, pauses, width, understood), the newest 60.
enum SentenceReadingRecords {
    static let kept = 60
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.sentenceReading.\(userId ?? "-")" }

    static var all: [SentenceReading.Result] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([SentenceReading.Result].self, from: data) else { return [] }
        return raw
    }

    static func add(_ result: SentenceReading.Result) {
        let kept = Array((all + [result]).suffix(Self.kept))
        guard let data = try? JSONEncoder().encode(kept) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
