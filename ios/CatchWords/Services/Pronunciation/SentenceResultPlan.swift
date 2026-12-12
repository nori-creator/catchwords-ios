import Foundation
import NaturalLanguage

/// What the result of reading a sentence shows (第6版, 2026-12-08), from what the phone can measure honestly:
///
/// - 通じる度: the share of the sentence's syllables the phone's recognizer heard, in order (`SentenceReading.understood`);
/// - 区切り and 速さ: the pauses and the speed next to Taiwanese natives' (`SentenceNorms`);
/// - each word heard or not (the sentence cut into words on the phone, `NLTokenizer`; a word is heard when all its
///   characters are in the longest run the recognizer heard in order);
/// - the pauses in seconds, and whether each falls where the sentence has a comma.
///
/// With the AI's model in the build (2026-12-09), each syllable has its place (`SentenceAligner`), and the result also
/// has 声調 and 子音・母音 inside the sentence (`SentenceAccuracy`) — the two things native listeners' ratings of learners'
/// Mandarin followed most (tone errors: Yang, Chen, Yang & Li 2022; the sounds: Yang, Chu, Chen & Xu 2021), next to the
/// speed and the pauses, which perceived fluency follows (Suzuki, Kormos & Uchihara 2021; abstracts and summaries read).
///
/// Not shown: which word a pause cut, and the rhythm (準備中: it did not follow teachers' ratings on real learners).
nonisolated enum SentenceResultPlan {
    /// 0–100 each; `understood` nil when the phone could not recognize speech.
    struct Elements: Sendable, Equatable {
        var understood: Int?
        var pauses: Int
        var speed: Int
        /// The tones, and the consonants and vowels, inside the sentence; nil without the AI's model.
        var tone: Int? = nil
        var sound: Int? = nil

        var hasAccuracy: Bool { tone != nil || sound != nil }
    }

    static func elements(_ p: SentenceProsody, share: Double?, accuracy: SentenceAccuracy? = nil) -> Elements {
        let scores = SentenceNorms.results(p)
        let pauses = scores.first { $0.element == .pauses }?.score ?? 100
        let speed = scores.first { $0.element == .speed }?.score ?? 100
        return Elements(understood: share.map { Int((min(max($0, 0), 1) * 100).rounded()) }, pauses: pauses, speed: speed,
                        tone: accuracy?.tone, sound: accuracy?.sound)
    }

    /// What each element weighs in ネイティブ度 when the tones and sounds are measured: how right the sentence sounds
    /// (understood, tones, sounds) seven tenths, how fluent (speed, pauses) three. Claude's choice (2026-12-09), from
    /// the order the research gives. On real learners (OMPAL, French speakers, three teachers) the total made this
    /// way, without 通じる度, follows the teachers' overall rating +0.60 (per learner +0.78), better than its accuracy
    /// or its fluency half alone, and equal weights do no better (`tools/pronunciation-lab/ompal_total.py`); still to
    /// be checked against a Taiwanese listener's ratings of Japanese speakers.
    static let weights = (understood: 0.20, tone: 0.25, sound: 0.25, speed: 0.15, pauses: 0.15)

    /// The sentence's one number. With the tones and sounds measured: ネイティブ度, the weighted mean of what was
    /// measured (`weights`). Without them (no AI model in the build): the mean of understood, pauses and speed.
    static func total(_ e: Elements) -> Int {
        guard e.hasAccuracy else {
            let parts = [e.understood, e.pauses, e.speed].compactMap { $0 }
            return Int((Double(parts.reduce(0, +)) / Double(max(parts.count, 1))).rounded())
        }
        var sum = 0.0, weight = 0.0
        for (value, w) in [(e.understood, weights.understood), (e.tone, weights.tone), (e.sound, weights.sound),
                           (Optional(e.speed), weights.speed), (Optional(e.pauses), weights.pauses)] {
            guard let value else { continue }
            sum += Double(value) * w
            weight += w
        }
        return Int((sum / max(weight, 1e-9)).rounded())
    }

    // MARK: - Words heard

    struct Word: Sendable, Equatable {
        var text: String
        var heard: Bool
    }

    /// For each character of the sentence: heard (in the longest run of syllables the recognizer heard in order) or not.
    /// Characters that are not read (punctuation) count as heard.
    static func heardMask(sentence: String, heard: String) -> [Bool] {
        let chars = Array(sentence)
        // The sentence's syllables and the character each comes from.
        var want: [String] = [], from: [Int] = []
        for (i, ch) in chars.enumerated() {
            if let s = DrillJudge.syllables(String(ch)).first {
                want.append(s)
                from.append(i)
            }
        }
        let got = DrillJudge.syllables(heard)
        var mask = [Bool](repeating: true, count: chars.count)
        for i in from { mask[i] = false }
        guard !want.isEmpty, !got.isEmpty else { return mask }
        // Longest common subsequence, then walk back to mark the matched syllables.
        let n = want.count, m = got.count
        var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for a in 0..<n {
            for b in 0..<m {
                table[a + 1][b + 1] = want[a] == got[b] ? table[a][b] + 1 : max(table[a][b + 1], table[a + 1][b])
            }
        }
        var a = n, b = m
        while a > 0, b > 0 {
            if want[a - 1] == got[b - 1] {
                mask[from[a - 1]] = true
                a -= 1
                b -= 1
            } else if table[a - 1][b] >= table[a][b - 1] {
                a -= 1
            } else {
                b -= 1
            }
        }
        return mask
    }

    /// The sentence's words (cut on the phone), each heard or not. Empty without what the recognizer heard.
    /// `known`: words to keep whole however the phone cuts them (the card's own word).
    static func words(sentence: String, heard: String?, known: [String] = []) -> [Word] {
        guard let heard else { return [] }
        let mask = heardMask(sentence: sentence, heard: heard)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.traditionalChinese)
        tokenizer.string = sentence
        var tokens: [(text: String, start: Int)] = []
        tokenizer.enumerateTokens(in: sentence.startIndex..<sentence.endIndex) { range, _ in
            let text = String(sentence[range])
            guard !DrillJudge.syllables(text).isEmpty else { return true }
            tokens.append((text, sentence.distance(from: sentence.startIndex, to: range.lowerBound)))
            return true
        }
        return joined(tokens, known: known).map { t in
            let heardAll = (t.start..<(t.start + t.text.count)).allSatisfy { mask.indices.contains($0) ? mask[$0] : true }
            return Word(text: t.text, heard: heardAll)
        }
    }

    /// Numbers (一百二十、兩).
    static let numerals: Set<Character> = Set("零〇一二三四五六七八九十百千萬億兩幾半") // l10n-ignore
    /// What counts something or picks one out before a measure word (每天、這本、上次).
    static let pointers: Set<Character> = Set("這那哪每各某上下") // l10n-ignore
    /// Measure words and the time words counted like them (一杯、三天、兩次), one character each.
    static let measures: Set<Character> = Set("個杯天年次本張條隻位件塊點分秒歲碗瓶雙間家台臺輛首部份場種些樣號月週周遍口頓趟片支枝把套根顆粒句篇封層樓站斤里度元盒包袋罐串") // l10n-ignore

    /// The phone's words, with what a learner hears as one word put back together (the tokenizer cuts 一杯 and 每天
    /// into characters): a known word (the card's own), a number, and a number or 這・那・每… with the measure word after
    /// it. Only tokens that touch are joined.
    static func joined(_ tokens: [(text: String, start: Int)], known: [String]) -> [(text: String, start: Int)] {
        func touches(_ a: (text: String, start: Int), _ b: (text: String, start: Int)) -> Bool {
            a.start + a.text.count == b.start
        }
        func isNumber(_ t: String) -> Bool { !t.isEmpty && t.allSatisfy { numerals.contains($0) } }
        let longestFirst = known.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var out: [(text: String, start: Int)] = []
        var i = 0
        tokenLoop: while i < tokens.count {
            // The run of touching tokens that spells a known word.
            for word in longestFirst where word.count > tokens[i].text.count && word.hasPrefix(tokens[i].text) {
                var text = tokens[i].text
                var j = i
                while text.count < word.count, j + 1 < tokens.count, touches(tokens[j], tokens[j + 1]) {
                    j += 1
                    text += tokens[j].text
                }
                if text == word {
                    out.append((text, tokens[i].start))
                    i = j + 1
                    continue tokenLoop
                }
            }
            var cur = tokens[i]
            i += 1
            let pointer = cur.text.count == 1 && cur.text.first.map { pointers.contains($0) } == true
            if isNumber(cur.text) || pointer {
                while i < tokens.count, touches(cur, tokens[i]), isNumber(tokens[i].text) {
                    cur.text += tokens[i].text
                    i += 1
                }
                if i < tokens.count, touches(cur, tokens[i]), tokens[i].text.count == 1,
                   let m = tokens[i].text.first, measures.contains(m) {
                    cur.text += tokens[i].text
                    i += 1
                }
            }
            out.append(cur)
        }
        return out
    }

    // MARK: - Time

    /// Where the voice sounds: from the start to the end of the speech without the pauses (seconds of the recording).
    static func segments(_ p: SentenceProsody) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        var a = p.start
        for span in p.pauseSpans.sorted(by: { $0.lowerBound < $1.lowerBound })
        where span.lowerBound >= a && span.upperBound <= p.end {
            if span.lowerBound > a { out.append(a...span.lowerBound) }
            a = span.upperBound
        }
        if p.end > a { out.append(a...p.end) }
        return out
    }

    static func sounding(_ segments: [ClosedRange<Double>]) -> Double {
        segments.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
    }

    /// How long the voice has sounded by time `t`.
    static func sounding(before t: Double, _ segments: [ClosedRange<Double>]) -> Double {
        segments.reduce(0) { $0 + max(0, min(t, $1.upperBound) - $1.lowerBound) }
    }

    /// The time at which the voice has sounded for `s` seconds.
    static func time(atSounding s: Double, _ segments: [ClosedRange<Double>]) -> Double {
        var left = max(0, s)
        for seg in segments {
            let length = seg.upperBound - seg.lowerBound
            if left <= length { return seg.lowerBound + left }
            left -= length
        }
        return segments.last?.upperBound ?? 0
    }

    // MARK: - Commas and pauses

    /// Where each comma falls, as the share of the sentence's syllables read before it (0…1). A comma at the end is
    /// left out.
    static func commaShares(_ sentence: String) -> [Double] {
        let total = DrillJudge.syllables(sentence).count
        guard total > 0 else { return [] }
        var before = 0, out: [Double] = []
        for ch in sentence {
            if "，,、；;：:".contains(ch) {  // l10n-ignore
                if before > 0 && before < total { out.append(Double(before) / Double(total)) }
            } else {
                before += DrillJudge.syllables(String(ch)).count
            }
        }
        return out
    }

    /// A pause of the reading: seconds from the start of the speech, and whether it falls at a comma (within about one
    /// and a half syllables of where the comma is, read at the learner's own pace).
    struct Pause: Sendable, Equatable {
        var start: Double
        var end: Double
        var atComma: Bool
        var length: Double { end - start }
    }

    static func pauses(_ p: SentenceProsody, sentence: String) -> [Pause] {
        let segs = segments(p), total = sounding(segs)
        let commas = commaShares(sentence)
        let slack = 1.5 / Double(max(p.syllables, 1))
        return p.pauseSpans.sorted { $0.lowerBound < $1.lowerBound }.map { span in
            let at = total > 0 ? sounding(before: span.lowerBound, segs) / total : 0
            let near = commas.contains { abs($0 - at) <= slack }
            return Pause(start: span.lowerBound - p.start, end: span.upperBound - p.start, atComma: near)
        }
    }

    /// Where a comma is likely read (seconds from the start of the speech): in the middle of the pause at it, else at
    /// its share of the learner's sounding time.
    static func commaTimes(_ p: SentenceProsody, sentence: String) -> [(time: Double, paused: Bool)] {
        let segs = segments(p), total = sounding(segs)
        guard total > 0 else { return [] }
        let found = pauses(p, sentence: sentence)
        let slack = 1.5 / Double(max(p.syllables, 1))
        return commaShares(sentence).map { share in
            if let pause = found.first(where: { pause in
                let at = sounding(before: pause.start + p.start, segs) / total
                return abs(share - at) <= slack
            }) {
                return (time: (pause.start + pause.end) / 2, paused: true)
            }
            return (time: time(atSounding: share * total, segs) - p.start, paused: false)
        }
    }

    // MARK: - The model's melody on the learner's time

    /// The model's melody (`points` levels over its speech, `SentenceReading.line`) put on the learner's time: the
    /// share of sounding time the model has reached becomes the same share of the learner's sounding time, so the two
    /// voices line up where they speak and the learner's pauses stay empty. Without the model's own timing, the whole
    /// line is stretched over the learner's speech. Returned as runs of (seconds from the learner's start, level).
    static func modelOnLearner(_ model: [Double?], model mp: SentenceProsody?, learner lp: SentenceProsody)
        -> [[(t: Double, level: Double)]] {
        let n = model.count
        guard n > 1 else { return [] }
        let lSegs = segments(lp), lTotal = sounding(lSegs)
        let mSegs = mp.map(segments) ?? [], mTotal = sounding(mSegs)
        // A jump longer than this between two neighbours is a learner's pause: the line breaks there.
        let gapLimit = max(0.12, 2.5 * (lp.end - lp.start) / Double(n))
        var runs: [[(t: Double, level: Double)]] = [], run: [(t: Double, level: Double)] = []
        for (i, v) in model.enumerated() {
            let share = (Double(i) + 0.5) / Double(n)
            var t: Double?
            if let mp, mTotal > 0, lTotal > 0 {
                let tm = mp.start + share * (mp.end - mp.start)
                if mSegs.contains(where: { $0.contains(tm) }) {
                    t = time(atSounding: sounding(before: tm, mSegs) / mTotal * lTotal, lSegs) - lp.start
                }
            } else {
                t = share * (lp.end - lp.start)
            }
            guard let v, let t else {
                if run.count > 1 { runs.append(run) }
                run = []
                continue
            }
            if let last = run.last, t - last.t > gapLimit {
                if run.count > 1 { runs.append(run) }
                run = []
            }
            run.append((t: t, level: v))
        }
        if run.count > 1 { runs.append(run) }
        return runs
    }
}
