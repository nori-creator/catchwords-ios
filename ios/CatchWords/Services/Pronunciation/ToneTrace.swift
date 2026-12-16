import CoreGraphics
import Foundation

/// 「指でなぞって言う」 (the redesign's pillar 3, 2026-12-08): while saying a new word, the learner draws its tones
/// with a finger in one stroke across the word — high and level, rising, low, falling — so the tone is learned with
/// the word and a hand movement, not as a number to remember.
///
/// - Watching pitch gestures and making them both helped learners identify Mandarin tones and tell apart words that
///   differ only in tone, compared with speech alone; making them was no better than watching (Baills,
///   Suárez-González, González-Fuente & Prieto 2019, Studies in Second Language Acquisition 41(1)). Pitch gestures
///   also helped remember words with their tones (Morett & Chang 2015). For saying tones the evidence is mixed: a
///   short training with gestures was not better overall, but helped the 3rd tone (a Catalan–Spanish study from the
///   same group). So each word is first shown with a moving dot over its model (watching), then traced while said
///   (making), and the voice is judged as usual.
/// - The stroke follows the tones as natives say them (3 + 3, 一, 不 changed), the 3rd as Taiwan says it — low, falling
///   or dipping are all accepted for it; the rise of a 2nd and the fall of a 4th must be clear.
///
/// Read from search summaries and abstracts, not the full papers. The shape lines and six words a session are this
/// app's choice.
///
/// Pure: the words, a stroke split per syllable and its shape. Drawing, playing and recording are the screen's job
/// (`ToneTraceView`).
nonisolated enum ToneTrace {
    static let length = 6
    /// Points per syllable after resampling the stroke.
    static let points = 8
    /// On the 1–5 scale: a stroke moving less than this is level; a rise or a fall must move at least `move`.
    static let level = 0.9
    static let move = 0.9
    /// A level stroke at or over `high` is a 1st, at or under `low` a 3rd.
    static let high = 3.3
    static let low = 2.6
    /// A dip: its lowest point at least `dip` under both ends, between 0.2 and 0.8 of the way.
    static let dip = 0.6

    /// The words to trace: the learner's newest words of two or three syllables, every syllable with a full tone
    /// (no neutral tone: its stroke would be a dot), each once.
    static func pick(_ words: [WordTones], count: Int = length) -> [WordTones] {
        var seen: Set<String> = []
        return Array(words.filter { w in
            guard (2...3).contains(w.syllables.count), w.syllables.allSatisfy({ (1...4).contains($0.tone) }),
                  !seen.contains(w.headword) else { return false }
            seen.insert(w.headword)
            return true
        }.prefix(count))
    }

    /// The tones to draw: as natives say them.
    static func said(_ word: WordTones) -> [Int] { ToneSandhi.surface(word).map(\.said) }

    /// A stroke (points in the pad, y down as on screen) split into `count` equal columns, each column's part as
    /// `points` levels on the 1–5 scale (5 at the top), in the order drawn left to right; nil for a column the stroke
    /// barely touched (fewer than three points or under a third of its width). The levels run between `inset` from
    /// the top (5) and `inset` from the bottom (1) — where the pad draws its guide lines.
    static func columns(_ stroke: [CGPoint], size: CGSize, count: Int, inset: CGFloat = 0) -> [[Double]?] {
        guard count > 0, size.width > 0, size.height > 2 * inset else { return [] }
        let span = size.height - 2 * inset
        let w = size.width / CGFloat(count)
        return (0..<count).map { k in
            let lo = CGFloat(k) * w, hi = lo + w
            let part = stroke.filter { $0.x >= lo && $0.x < hi }.sorted { $0.x < $1.x }
            guard part.count >= 3, let first = part.first, let last = part.last, last.x - first.x >= w / 3 else { return nil }
            return resample(part, count: points).map { p in
                1 + 4 * Double(max(0, min(1, 1 - (p.y - inset) / span)))
            }
        }
    }

    /// Points evenly spaced in x along the part.
    static func resample(_ part: [CGPoint], count: Int) -> [CGPoint] {
        guard let first = part.first, let last = part.last, count > 1, last.x > first.x else { return part }
        return (0..<count).map { i in
            let x = first.x + (last.x - first.x) * CGFloat(i) / CGFloat(count - 1)
            guard let j = part.firstIndex(where: { $0.x >= x }) else { return last }
            if j == 0 { return part[0] }
            let a = part[j - 1], b = part[j]
            let t = b.x > a.x ? (x - a.x) / (b.x - a.x) : 0
            return CGPoint(x: x, y: a.y + (b.y - a.y) * t)
        }
    }

    /// The tone a stroke's shape draws (nil: none clearly).
    static func shape(_ levels: [Double]) -> Int? {
        guard levels.count >= 3, let lo = levels.min(), let hi = levels.max() else { return nil }
        let start = levels[0], end = levels[levels.count - 1]
        let mean = levels.reduce(0, +) / Double(levels.count)
        let at = Double(levels.firstIndex(of: lo) ?? 0) / Double(levels.count - 1)
        if hi - lo < level {
            if mean >= high { return 1 }
            if mean <= low { return 3 }
            return nil
        }
        if (0.2...0.8).contains(at), start - lo >= dip, end - lo >= dip { return 3 }
        if end - start >= move { return 2 }
        if start - end >= move { return start >= high ? 4 : 3 }
        return nil
    }

    /// Whether a column's stroke draws the tone natives say there.
    static func fits(_ levels: [Double]?, tone: Int) -> Bool {
        guard let levels else { return false }
        return shape(levels) == tone
    }

    /// One word's try: per syllable, whether the stroke drew its tone and whether the voice said it (the tone judge's
    /// chance of it at the review's line).
    nonisolated struct Outcome: Sendable, Equatable {
        var drawn: [Bool]
        var said: [Bool]?
        var allDrawn: Bool { !drawn.isEmpty && drawn.allSatisfy { $0 } }
        var allSaid: Bool { said.map { !$0.isEmpty && $0.allSatisfy { $0 } } ?? false }
    }

    static let sayLine = 0.05
}
