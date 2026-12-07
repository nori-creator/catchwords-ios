import Foundation

// 文の発音（2026-12-07 夜、オーナー「最低目標は通じることで…最終目標は文を読んだとき、会話でネイティブと同じようなリズム、発音で
// 完璧な発音をすること…まず通じるか、そしてどれくらいネイティブに近いか細かくスコア化し」）。
// ラボ（tools/pronunciation-lab/sentence_score.py の from_voice、README「文の採点は学習者らしい読み方を見抜けるか」）で、音節の時刻が
// 要らずに台湾の人と学習者らしい読み方を分けられた 3 つだけ: 話す速さ・文の途中の間・声の高さの幅。
// 音節の長さの並び（リズム）は音節の時刻が ±30 ms より正確でないと測れないので、ここには入れない（端末の強制アラインメントが要る）。

/// Speed, pauses and pitch range of one read sentence, from the recording alone (no syllable times).
///
/// The speech runs from the first to the last stretch of voice (at least 50 ms long and within 20 dB of the loudest
/// frame — a breath or a click before or after is not speech), with 0.10 s before it for the first consonant and 0.06 s
/// after it. Inside it, a pause is 150 ms or more that is both quiet (30 dB under the loudest) and voiceless; the
/// sounding time is the speech less the quiet frames. Same rules as `sentence_score.from_voice`, whose numbers these are.
nonisolated struct SentenceProsody: Sendable, Equatable {
    /// Syllables per second of sounding time (the pauses left out).
    var rate: Double
    /// Pauses of 150 ms or more inside the sentence.
    var pauses: Int
    var syllables: Int
    /// The voice's pitch range, 5th to 95th percentile of the voiced frames, semitones. nil with under 20 voiced frames.
    var range: Double?
    /// Where the speech starts and ends, seconds from the start of the recording.
    var start: Double
    var end: Double
    /// Each pause, seconds from the start of the recording (for 「直したあなた」, which shortens them).
    var pauseSpans: [ClosedRange<Double>] = []

    var pausesPerSyllable: Double { Double(pauses) / Double(max(syllables, 1)) }

    static let loudWithin = 20.0
    static let shortestVoice = 0.05
    static let before = 0.10
    static let after = 0.06
    static let quietUnder = 30.0
    static let shortestPause = 0.15

    /// `pitch` is `ProsodyAnalyzer.track(frames)` (semitones, nil where there is no voice).
    static func measure(frames: [ProsodyFrame], pitch: [Double?], syllables: Int) -> SentenceProsody? {
        guard syllables > 0, frames.count == pitch.count, frames.count >= 10 else { return nil }
        let step = frames.count > 1 ? (frames[frames.count - 1].time - frames[0].time) / Double(frames.count - 1) : 0.01
        guard step > 0, let loud = frames.map(\.db).max() else { return nil }
        // stretches of voice near the loudest
        var runs: [ClosedRange<Int>] = []
        var first: Int?
        for k in 0...frames.count {
            let on = k < frames.count && pitch[k] != nil && frames[k].db > loud - loudWithin
            if on, first == nil { first = k }
            if !on, let a = first {
                if Double(k - a) * step >= shortestVoice { runs.append(a...(k - 1)) }
                first = nil
            }
        }
        guard let head = runs.first, let tail = runs.last else { return nil }
        let a = max(0, head.lowerBound - Int((before / step).rounded()))
        let b = min(frames.count - 1, tail.upperBound + Int((after / step).rounded()))
        var spans: [ClosedRange<Double>] = []
        var quietFrames = 0, run = 0
        for k in a...(b + 1) {
            let quiet = k <= b && pitch[k] == nil && frames[k].db < loud - quietUnder
            if quiet {
                run += 1
                quietFrames += 1
            } else {
                if Double(run) * step >= shortestPause {
                    spans.append(frames[k - run].time - step / 2...frames[k - 1].time + step / 2)
                }
                run = 0
            }
        }
        let sounding = Double(b - a + 1) * step - Double(quietFrames) * step
        guard sounding > 0 else { return nil }
        let voiced = pitch.compactMap { $0 }.sorted()
        let range = voiced.count >= 20
            ? ProsodyAnalyzer.percentile(voiced, 0.95) - ProsodyAnalyzer.percentile(voiced, 0.05) : nil
        return SentenceProsody(rate: Double(syllables) / sounding, pauses: spans.count, syllables: syllables, range: range,
                               start: frames[a].time, end: frames[b].time, pauseSpans: spans)
    }
}

/// How Taiwanese natives read short sentences (Common Voice 台灣華語, 200 speakers born in Taiwan, 1,200 sentences of
/// 6+ syllables, measured as `SentenceProsody` does — `sentence_score.json`, `from_voice.norms`), and how close one
/// reading is to them.
nonisolated enum SentenceNorms {
    /// Percentiles 5, 10, 25, 50, 75, 90, 95.
    static let rate: [Double] = [3.353, 3.604, 4.0, 4.636, 5.304, 6.131, 7.005]
    static let range: [Double] = [4.624, 5.255, 6.521, 8.27, 10.432, 12.486, 14.237]
    /// 95 % of the natives' sentences have at most one pause per 12 syllables.
    static let pausesPerSyllable95 = 0.083

    enum Element: String, Sendable, CaseIterable { case speed, pauses, range }

    /// One element's result: 0–100 (100 = inside the natives' usual range), and whether it is off.
    struct ElementScore: Sendable, Equatable {
        var element: Element
        var score: Int
        /// Under the natives' 5th percentile (speed, range) or over their 95th (pauses): what the lab flags.
        var off: Bool
    }

    /// From the natives' 25th percentile up: 100. At their 5th: 70 (the line). Down to 0 at `zero`. Claude's choice
    /// (2026-12-07): the lab only shows where the line is; how fast the score falls past it is to be checked with
    /// learners' readings rated by a Taiwanese listener.
    static func lowSideScore(_ value: Double, table: [Double], zero: Double) -> Int {
        let p5 = table[0], p25 = table[2]
        if value >= p25 { return 100 }
        if value >= p5 { return Int((70 + 30 * (value - p5) / (p25 - p5)).rounded()) }
        return max(0, Int((70 * (value - zero) / (p5 - zero)).rounded()))
    }

    static func results(_ p: SentenceProsody) -> [ElementScore] {
        var out = [ElementScore(element: .speed, score: lowSideScore(p.rate, table: rate, zero: 2.0), off: p.rate < rate[0])]
        let pauseOff = p.pausesPerSyllable > pausesPerSyllable95
        let extra = max(0, p.pauses - Int((pausesPerSyllable95 * Double(p.syllables)).rounded(.down)))
        out.append(ElementScore(element: .pauses, score: max(0, 100 - 25 * extra), off: pauseOff))
        if let r = p.range {
            out.append(ElementScore(element: .range, score: lowSideScore(r, table: range, zero: 2.0), off: r < range[0]))
        }
        return out
    }
}
