import CoreGraphics

/// Whether a stroke written by finger is the stroke asked (④): close to its centre line along its whole length, starting
/// near its start, going the same way, about as long. Measured in the strokes' 1024 box.
nonisolated enum StrokeMatch {
    enum Verdict: Equatable {
        case right
        /// The finger wrote a later stroke of the character (書き順が違う).
        case wrongOrder
        case wrong
    }

    /// `leniency` above 1 is kinder (なぞる), below 1 stricter. `shift`: how far the learner's strokes so far sat from
    /// the model's, on average (a character written a little to one side is not wrong stroke by stroke).
    static func judge(_ drawn: [CGPoint], expected: Int, medians: [[CGPoint]], leniency: Double = 1,
                      shift: CGPoint = .zero) -> Verdict {
        guard medians.indices.contains(expected), drawn.count >= 1 else { return .wrong }
        let moved = drawn.map { CGPoint(x: $0.x - shift.x, y: $0.y - shift.y) }
        if fits(moved, medians[expected], leniency: leniency) { return .right }
        let later = medians.indices.filter { $0 > expected }
        if later.contains(where: { fits(moved, medians[$0], leniency: leniency) }) { return .wrongOrder }
        return .wrong
    }

    /// The stroke asked, written roughly (owner 2026-12-06: 「大体合ってるのに場所が違ったり長さが足りないことに×されることが
    /// 多いから…大体合ってれば正解にしてほしい」): the closely written stroke of before (`closely`), or one whose shape
    /// is the stroke's — the same way, the same bends, scaled to its length — written about where it is and at least
    /// a good part as long. A finger on glass draws shorter and a little off; a different stroke still differs in
    /// direction or shape, or lies a stroke's distance away.
    static func fits(_ drawn: [CGPoint], _ median: [CGPoint], leniency: Double = 1) -> Bool {
        if closely(drawn, median, leniency: leniency) { return true }
        guard drawn.count >= 2, median.count >= 2 else { return false }
        let wantLength = length(median), gotLength = length(drawn)
        let n = 16
        let a = resample(drawn, n), b = resample(median, n)
        let ca = centroid(a), cb = centroid(b)
        // Where: the middles near each other (a stroke of 三 is 300 from the next), the start not far off.
        guard distance(ca, cb) < 260 * leniency, distance(a[0], b[0]) < 340 * leniency else { return false }
        if wantLength < 160 {
            // A dot: where it is, not too long.
            return gotLength < max(420, wantLength * 3.2) * leniency
        }
        let ratio = gotLength / max(1, wantLength)
        guard ratio > 0.3 / leniency, ratio < 3 * leniency else { return false }
        // The same way along.
        let ax = Double(a[n - 1].x - a[0].x), ay = Double(a[n - 1].y - a[0].y)
        let bx = Double(b[n - 1].x - b[0].x), by = Double(b[n - 1].y - b[0].y)
        let norm = max(1, (ax * ax + ay * ay).squareRoot() * (bx * bx + by * by).squareRoot())
        guard (ax * bx + ay * by) / norm > 0.45 else { return false }
        // The same shape: both about their middles, the drawn one scaled to the stroke's length.
        let k = wantLength / max(1, gotLength)
        var sum: Double = 0
        for i in 0..<n {
            let p = CGPoint(x: (a[i].x - ca.x) * k, y: (a[i].y - ca.y) * k)
            let q = CGPoint(x: b[i].x - cb.x, y: b[i].y - cb.y)
            sum += distance(p, q)
        }
        return sum / Double(n) < max(70, wantLength * 0.2) * leniency
    }

    static func centroid(_ p: [CGPoint]) -> CGPoint {
        guard !p.isEmpty else { return .zero }
        let x = p.reduce(0) { $0 + $1.x } / CGFloat(p.count), y = p.reduce(0) { $0 + $1.y } / CGFloat(p.count)
        return CGPoint(x: x, y: y)
    }

    /// The first, close comparison: point by point along both strokes.
    private static func closely(_ drawn: [CGPoint], _ median: [CGPoint], leniency: Double) -> Bool {
        guard drawn.count >= 1, median.count >= 2 else { return false }
        let wantLength: Double = length(median)
        let gotLength: Double = length(drawn)
        let isDot = wantLength < 160
        let n = 16
        let a = resample(drawn.count == 1 ? [drawn[0], drawn[0]] : drawn, n)
        let b = resample(median, n)
        var sum: Double = 0
        for k in 0..<n { sum += distance(a[k], b[k]) }
        let avg: Double = sum / Double(n)
        let start: Double = distance(a[0], b[0])
        let end: Double = distance(a[n - 1], b[n - 1])
        let limit: Double = (isDot ? 230.0 : 190.0) * leniency
        guard avg < limit, start < limit * 1.35, end < limit * 1.5 else { return false }
        if !isDot {
            // The same way along (a stroke written backwards is not the stroke).
            let ax = Double(a[n - 1].x - a[0].x), ay = Double(a[n - 1].y - a[0].y)
            let bx = Double(b[n - 1].x - b[0].x), by = Double(b[n - 1].y - b[0].y)
            let dot: Double = ax * bx + ay * by
            let norm: Double = max(1, (ax * ax + ay * ay).squareRoot() * (bx * bx + by * by).squareRoot())
            if dot / norm < 0.2 { return false }
            let ratio: Double = gotLength / max(1, wantLength)
            if ratio < 0.35 / leniency || ratio > 2.6 * leniency { return false }
        }
        return true
    }

    static func distance(_ p: CGPoint, _ q: CGPoint) -> Double {
        let dx = Double(p.x - q.x), dy = Double(p.y - q.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    static func length(_ p: [CGPoint]) -> Double {
        var total: Double = 0
        for i in 1..<max(1, p.count) { total += distance(p[i - 1], p[i]) }
        return total
    }

    /// `n` points evenly spaced along the polyline.
    static func resample(_ p: [CGPoint], _ n: Int) -> [CGPoint] {
        guard p.count >= 2 else { return Array(repeating: p.first ?? .zero, count: n) }
        let total = length(p)
        guard total > 0 else { return Array(repeating: p[0], count: n) }
        var out: [CGPoint] = [p[0]]
        let step: Double = total / Double(n - 1)
        var need: Double = step
        var i = 0
        var from = p[0]
        while out.count < n - 1 && i < p.count - 1 {
            let to = p[i + 1]
            let seg: Double = distance(from, to)
            if seg >= need, seg > 0 {
                let t = CGFloat(need / seg)
                let q = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                out.append(q)
                from = q
                need = step
            } else {
                need -= seg
                from = to
                i += 1
            }
        }
        while out.count < n { out.append(p[p.count - 1]) }
        return out
    }

    /// Stars for a character: none wrong 3, up to two 2, more 1 (owner 2026-11-29: 星3つで褒める).
    static func stars(mistakes: Int) -> Int { mistakes == 0 ? 3 : mistakes <= 2 ? 2 : 1 }
}

/// How each character is written next (④, owner 2026-11-29: なぞる → 始点だけ → 何も無し → 聽寫, 覚え具合は字ごと).
nonisolated enum WritingLevel: Int, Codable, Sendable, CaseIterable {
    case trace = 1, startDots, blank, dictation

    /// Hints after this many misses on one stroke.
    var hintAfter: Int {
        switch self {
        case .trace: 1
        case .startDots: 2
        case .blank, .dictation: 3
        }
    }

    var leniency: Double {
        switch self {
        case .trace: 1.15
        case .startDots: 1.05
        case .blank, .dictation: 1
        }
    }

    /// After a character: three stars move it up, one star down, two keep it.
    func after(stars: Int) -> WritingLevel {
        if stars >= 3 { return WritingLevel(rawValue: min(4, rawValue + 1)) ?? self }
        if stars <= 1 { return WritingLevel(rawValue: max(1, rawValue - 1)) ?? self }
        return self
    }
}
