import Foundation

// 発音の成長グラフ（案 A の六角形、オーナーが 2026-11-29 に選んだ。模型 https://claude.ai/artifact/K71FBP8rEkXsvEoPPdyAJE）。
// 学習者がこの端末で言った語の点（`PronunciationHistory`、声は残さない）を 6 つの要素に分けて数える。

/// The learner's pronunciation split into the six elements of Taiwan Mandarin the hexagon shows, from their own judged
/// tries on this phone. The split follows the national Mandarin test's categories — 聲母 (consonants), 韻母 (vowels),
/// 聲調 (tones), 語流音變 (tone changes in connected speech) — and the acoustic parts research scores (sounds, tone,
/// intensity, rhythm). An element that is not measured yet (母音) or has too few syllables shows nothing, never a made-up
/// number.
nonisolated enum PronunciationProfile {
    typealias Attempt = PronunciationHistory.Attempt

    /// The hexagon's corners, clockwise from the top.
    nonisolated enum Element: String, CaseIterable, Sendable, Identifiable {
        /// 1–4声 said with their own tone: the pitch's height and movement.
        case tone
        /// The syllables whose tone changes or is light: 3声＋3声, 一, 不 (`ToneSandhi`) and 軽声.
        case sandhi
        /// The breath of a stop or an affricate (有気・無気, 段6 `ConsonantMeasure`).
        case consonant
        /// ü, e, -n / -ng: not measured yet.
        case vowel
        /// The loudness shape of each syllable.
        case loudness
        /// Each syllable's share of the word and the word's speed.
        case rhythm

        var id: String { rawValue }
    }

    /// How much each element counts in the total (ネイティブ度). Tones first: they carry the meaning and are what
    /// listeners hear most as a foreign accent in Mandarin; consonants and vowels next; loudness and rhythm least. Only
    /// the measured elements count, their weights scaled to add up to 1. Provisional until the lab's native listeners.
    static let weights: [Element: Double] = [
        .tone: 0.25, .sandhi: 0.15, .consonant: 0.20, .vowel: 0.20, .loudness: 0.10, .rhythm: 0.10,
    ]
    /// Syllables an element needs in a period before it shows a number.
    static let minSyllables = 8
    /// Elements (the tones among them) the total needs.
    static let minElements = 3
    /// Natives' own tries land about here (the lab's accuracy table: ~97 % of right readings in range).
    static let nativeLine = 97
    /// A change smaller than this is not called "伸びた".
    static let improvedBy = 3

    nonisolated struct ElementScore: Sendable, Equatable {
        /// 0–100; nil when not measured or too few syllables.
        var value: Int?
        /// Syllables it was worked out from.
        var count: Int
        /// The same, the period before.
        var previous: Int?

        var delta: Int? {
            guard let value, let previous else { return nil }
            return value - previous
        }

        /// Syllables still needed before it shows (0 when it shows or is not measured at all).
        var missing: Int { value == nil && count > 0 ? max(0, PronunciationProfile.minSyllables - count) : 0 }
    }

    nonisolated struct Report: Sendable, Equatable {
        var elements: [Element: ElementScore]
        /// ネイティブ度: the measured elements' weighted average; nil until enough are measured.
        var native: Int?
        var previousNative: Int?
        /// The element that rose most since the period before (by `improvedBy` or more).
        var mostImproved: Element?
        /// Where practice gains most: the measured element whose distance to the natives, times its weight, is largest.
        var next: Element?
        /// Each tone said with its own tone (1–4): the pitch, averaged.
        var tones: [Int: ElementScore]

        var nativeDelta: Int? {
            guard let native, let previousNative else { return nil }
            return native - previousNative
        }

        func score(_ e: Element) -> ElementScore { elements[e] ?? ElementScore(value: nil, count: 0, previous: nil) }
    }

    nonisolated struct Point: Sendable, Equatable, Identifiable {
        /// The period's last day.
        var end: Date
        var native: Int?
        var id: Date { end }
    }

    // MARK: - Samples

    /// Every syllable's numbers in `history` said in [from, to), by element (and the full tones by tone).
    static func samples(_ history: [String: [Attempt]], from: Date, to: Date)
        -> (elements: [Element: [Int]], tones: [Int: [Int]]) {
        var out: [Element: [Int]] = [:]
        var tones: [Int: [Int]] = [:]
        for (headword, list) in history {
            for a in list where a.at >= from && a.at < to {
                guard let parts = a.parts, let written = a.tones, parts.count == written.count else { continue }
                let surface = ToneSandhi.surface(Array(headword), tones: written)
                for (k, p) in parts.enumerated() {
                    let s = surface[k]
                    if s.written == 5 || s.change != nil {
                        out[.sandhi, default: []].append(p.pitch)
                    } else if (1...4).contains(s.said) {
                        out[.tone, default: []].append(p.pitch)
                        tones[s.said, default: []].append(p.pitch)
                    }
                    if let c = p.consonant { out[.consonant, default: []].append(c) }
                    out[.loudness, default: []].append(p.loudness)
                    out[.rhythm, default: []].append(p.length)
                }
            }
        }
        return (out, tones)
    }

    static func average(_ v: [Int]?) -> (value: Int?, count: Int) {
        guard let v, !v.isEmpty else { return (nil, 0) }
        let mean = Double(v.reduce(0, +)) / Double(v.count)
        return (v.count >= minSyllables ? Int(mean.rounded()) : nil, v.count)
    }

    /// The measured elements' weighted average (weights scaled over the ones that have a number).
    static func native(_ values: [Element: Int]) -> Int? {
        guard values[.tone] != nil, values.count >= minElements else { return nil }
        var sum = 0.0, weight = 0.0
        for (e, v) in values {
            let w = weights[e] ?? 0
            sum += w * Double(v)
            weight += w
        }
        return weight > 0 ? Int((sum / weight).rounded()) : nil
    }

    // MARK: - The report

    /// The `days` up to `now`, against the `days` before them.
    static func report(_ history: [String: [Attempt]], now: Date = Date(), days: Int = 7) -> Report {
        let span = TimeInterval(days * 86_400)
        let current = samples(history, from: now.addingTimeInterval(-span), to: now.addingTimeInterval(1))
        let before = samples(history, from: now.addingTimeInterval(-2 * span), to: now.addingTimeInterval(-span))
        var elements: [Element: ElementScore] = [:]
        var values: [Element: Int] = [:]
        var previousValues: [Element: Int] = [:]
        for e in Element.allCases {
            let a = average(current.elements[e])
            let b = average(before.elements[e])
            elements[e] = ElementScore(value: a.value, count: a.count, previous: b.value)
            if let v = a.value { values[e] = v }
            if let v = b.value { previousValues[e] = v }
        }
        var tones: [Int: ElementScore] = [:]
        for t in 1...4 {
            let a = average(current.tones[t])
            tones[t] = ElementScore(value: a.value, count: a.count, previous: average(before.tones[t]).value)
        }
        let improved = elements.compactMap { e, s in s.delta.map { (e, $0) } }
            .filter { $0.1 >= improvedBy }
            .max { $0.1 == $1.1 ? order($0.0) > order($1.0) : $0.1 < $1.1 }?.0
        let next = values.max { a, b in
            let ga = gain(a.key, a.value), gb = gain(b.key, b.value)
            return ga == gb ? order(a.key) > order(b.key) : ga < gb
        }.flatMap { gain($0.key, $0.value) > 0 ? $0.key : nil }
        return Report(elements: elements, native: native(values), previousNative: native(previousValues),
                      mostImproved: improved, next: next, tones: tones)
    }

    /// What reaching the natives would add to the total.
    static func gain(_ e: Element, _ value: Int) -> Double {
        (weights[e] ?? 0) * Double(max(0, nativeLine - value))
    }

    static func order(_ e: Element) -> Int { Element.allCases.firstIndex(of: e) ?? 0 }

    /// ネイティブ度 for each of the `count` periods of `days` up to `now`, oldest first (nil where too little was said).
    static func trend(_ history: [String: [Attempt]], now: Date = Date(), days: Int = 7, count: Int = 8) -> [Point] {
        let span = TimeInterval(days * 86_400)
        return (0..<count).reversed().map { k in
            let end = now.addingTimeInterval(-Double(k) * span)
            let s = samples(history, from: end.addingTimeInterval(-span), to: end.addingTimeInterval(1))
            var values: [Element: Int] = [:]
            for e in Element.allCases {
                if let v = average(s.elements[e]).value { values[e] = v }
            }
            return Point(end: end, native: native(values))
        }
    }

    // MARK: - The hexagon's geometry

    /// A corner's direction: the first straight up, then clockwise.
    static func corner(_ e: Element, radius: Double, center: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let n = Double(Element.allCases.count)
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(order(e)) / n
        return (center.x + radius * cos(angle), center.y + radius * sin(angle))
    }
}
