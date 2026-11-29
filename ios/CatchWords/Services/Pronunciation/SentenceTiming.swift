import Foundation

/// 段8 (文): cutting a sentence into its characters so each syllable can be measured the way a word's are. A word is cut
/// by its pauses and loudness dips into a known number of syllables; in a sentence syllables run together, so the
/// phone's own recognizer says roughly when each character was said, and the boundary is then moved onto the nearest
/// loudness dip (a syllable boundary is usually the quietest moment between two vowels). Pure; measured first in the
/// lab against natives' sentences before anything is scored with it.
nonisolated enum SentenceTiming {
    nonisolated struct Char: Sendable, Equatable {
        var char: Character
        /// Seconds from the start of the recording.
        var start: Double
        var end: Double
        /// The recognizer heard this character (else its time was shared out between the neighbours that were heard).
        var heard: Bool
    }

    /// How far a boundary may move onto a loudness dip, and the shortest a character may become.
    static let snapWindow = 0.06
    static let shortest = 0.04

    /// One timed entry per Han character: a piece of several characters (a word) is shared out equally.
    static func characters(_ pieces: [WordRecognizer.TimedPiece]) -> [(char: Character, start: Double, end: Double)] {
        var out: [(char: Character, start: Double, end: Double)] = []
        for piece in pieces {
            let han = piece.text.filter { WordTones.isHan(String($0)) }
            guard !han.isEmpty, piece.end > piece.start else { continue }
            let step = (piece.end - piece.start) / Double(han.count)
            for (i, c) in han.enumerated() {
                out.append((c, piece.start + Double(i) * step, piece.start + Double(i + 1) * step))
            }
        }
        return out
    }

    /// The expected sentence's characters with times: those the recognizer heard (matched in order, longest common
    /// subsequence) keep theirs; the rest share the gap between their heard neighbours. Empty when nothing matched.
    static func align(expected: [Character], heard: [(char: Character, start: Double, end: Double)]) -> [Char] {
        let n = expected.count, m = heard.count
        guard n > 0, m > 0 else { return [] }
        var lcs = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = expected[i] == heard[j].char ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        guard lcs[0][0] > 0 else { return [] }
        var match = [Int?](repeating: nil, count: n)
        var i = 0, j = 0
        while i < n, j < m {
            if expected[i] == heard[j].char {
                match[i] = j
                i += 1
                j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        var out = expected.map { Char(char: $0, start: 0, end: 0, heard: false) }
        for (k, h) in match.enumerated() {
            guard let h else { continue }
            out[k].start = heard[h].start
            out[k].end = heard[h].end
            out[k].heard = true
        }
        // Unheard runs: share the gap between the heard neighbours (or the recording's first/last heard time).
        var k = 0
        while k < n {
            guard !out[k].heard else { k += 1; continue }
            var e = k
            while e + 1 < n, !out[e + 1].heard { e += 1 }
            let from = k > 0 ? out[k - 1].end : max(0, (heard.first?.start ?? 0) - 0.2 * Double(e - k + 1))
            let to = e + 1 < n ? out[e + 1].start : (heard.last?.end ?? from) + 0.2 * Double(e - k + 1)
            let step = max(to - from, 0) / Double(e - k + 1)
            for x in k...e {
                out[x].start = from + Double(x - k) * step
                out[x].end = from + Double(x - k + 1) * step
            }
            k = e + 1
        }
        return out
    }

    /// Each boundary between two characters moved onto the quietest moment within `snapWindow` of it (smoothed
    /// loudness), keeping every character at least `shortest` long.
    static func snap(_ chars: [Char], frames: [ProsodyFrame]) -> [Char] {
        guard chars.count > 1, !frames.isEmpty else { return chars }
        let db = ProsodyAnalyzer.smoothed(frames.map(\.db))
        var out = chars
        for b in 0..<(out.count - 1) {
            let mid = (out[b].end + out[b + 1].start) / 2
            let lo = max(mid - snapWindow, out[b].start + shortest)
            let hi = min(mid + snapWindow, out[b + 1].end - shortest)
            var best = mid
            if lo < hi {
                var quietest = Double.infinity
                for (i, f) in frames.enumerated() where f.time >= lo && f.time <= hi && db[i] < quietest {
                    quietest = db[i]
                    best = f.time
                }
            }
            out[b].end = best
            out[b + 1].start = best
        }
        return out
    }

    /// Each character measured like a word's syllable (pitch and loudness at the same 10 moments of its voiced part);
    /// nil for a character with too little voice (a whispered or swallowed one).
    static func syllables(_ chars: [Char], frames: [ProsodyFrame]) -> [SyllableProsody?] {
        guard !frames.isEmpty else { return chars.map { _ in nil } }
        let pitch = ProsodyAnalyzer.track(frames)
        let smooth = ProsodyAnalyzer.smoothed(frames.map(\.db))
        let peak = smooth.max() ?? 0
        let relative: [Double?] = smooth.map { $0 - peak }
        return chars.map { c in
            guard let a = frames.firstIndex(where: { $0.time >= c.start }),
                  let b = frames.lastIndex(where: { $0.time <= c.end }), b > a,
                  let first = (a...b).first(where: { pitch[$0] != nil }),
                  let last = (a...b).last(where: { pitch[$0] != nil }), last - first >= 3 else { return nil }
            let seg = first...last
            guard let p = ProsodyAnalyzer.resample(pitch, seg), let l = ProsodyAnalyzer.resample(relative, seg) else {
                return nil
            }
            let mean = seg.map { smooth[$0] - peak }.reduce(0, +) / Double(seg.count)
            return SyllableProsody(pitch: p, loudness: l, duration: Double(seg.count) * ProsodyAnalyzer.frameSeconds,
                                   meanLoudness: mean, start: frames[first].time, end: frames[last].time)
        }
    }

    /// The sentence as a take (for the same score as a word), when every character had voice.
    static func take(_ chars: [Char], frames: [ProsodyFrame]) -> ProsodyTake? {
        let parts = syllables(chars, frames: frames)
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let voiced = ProsodyAnalyzer.track(frames).compactMap { $0 }.sorted()
        guard !voiced.isEmpty else { return nil }
        return ProsodyTake(syllables: parts.compactMap { $0 }, pitchPercentiles: [
            ProsodyAnalyzer.percentile(voiced, 0.05), ProsodyAnalyzer.percentile(voiced, 0.5),
            ProsodyAnalyzer.percentile(voiced, 0.95),
        ])
    }
}
