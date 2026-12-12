import UIKit

/// The ink of a photographed page, so the marks on it sit on the characters themselves (owner 2026-12-05: 「単語帳の単語を
/// スキャンした時の青い線が太くて、正確じゃないから…正確にもっときっちりとした下線…」).
///
/// Vision's box for a character is not the character: on the owner's MTC page (12-05) the boxes of the bold headwords
/// reached about half a character below the ink, so the underline drawn under them sat on the first characters of the
/// example sentence on the next line. `tighten` finds where the ink of a run of characters really is, inside Vision's
/// box: the photo is read as grey once, the run's paper and ink are told apart (Otsu's threshold over the box), and the
/// band one character high holding the most ink is the run's line. A box that does not look like characters on paper
/// (no contrast, a band of the wrong height) is answered unchanged.
nonisolated struct PageInk: Sendable {
    let width: Int
    let height: Int
    /// Grey, row by row from the top, 0 = black.
    let pixels: [UInt8]

    static let empty = PageInk(width: 0, height: 0, pixels: [])

    var isEmpty: Bool { width == 0 || height == 0 }

    /// The page's photo as grey, at most `maxSide` pixels on its longer side (off the main thread).
    static func make(_ image: UIImage, maxSide: CGFloat = 2000) async -> PageInk {
        await Task.detached(priority: .userInitiated) { makeNow(image, maxSide: maxSide) }.value
    }

    static func makeNow(_ image: UIImage, maxSide: CGFloat = 2000) -> PageInk {
        guard let cg = PageReader.upright(image).cgImage, cg.width > 0, cg.height > 0 else { return .empty }
        let scale = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int((CGFloat(cg.width) * scale).rounded()))
        let h = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        var buffer = [UInt8](repeating: 255, count: w * h)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            // A bitmap context keeps its top row first in memory: the photo drawn into it is the right way up.
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? PageInk(width: w, height: h, pixels: buffer) : .empty
    }

    /// The run's characters as they are on the page: `rect` (the photo's unit square, origin top left) holds `count`
    /// characters of one line. Across the line Vision is right (its boxes start and end with the characters), so only
    /// the other side is measured: the top and bottom of a horizontal line, the left and right of a vertical one.
    func tighten(_ rect: CGRect, count: Int) -> CGRect {
        guard !isEmpty, count > 0, rect.width > 0, rect.height > 0 else { return rect }
        let fw = CGFloat(width), fh = CGFloat(height)
        let px = CGRect(x: rect.minX * fw, y: rect.minY * fh, width: rect.width * fw, height: rect.height * fh)
        let vertical = count > 1 && px.height > px.width * 1.5
        // One character's size along the line (Chinese characters are about square).
        let side = (vertical ? px.height : px.width) / CGFloat(count)
        guard side >= 4 else { return rect }
        let band = vertical
            ? measure(along: px.minY..<px.maxY, across: px.minX..<px.maxX, side: side, vertical: true)
            : measure(along: px.minX..<px.maxX, across: px.minY..<px.maxY, side: side, vertical: false)
        guard let band else { return rect }
        if vertical {
            return CGRect(x: band.lowerBound / fw, y: rect.minY, width: (band.upperBound - band.lowerBound) / fw, height: rect.height)
        }
        return CGRect(x: rect.minX, y: band.lowerBound / fh, width: rect.width, height: (band.upperBound - band.lowerBound) / fh)
    }

    /// The ink's extent across the line (pixels), or nil when the box does not look like characters on paper.
    /// `along`: the line's own direction (kept), `across`: Vision's extent the other way, searched a little beyond.
    private func measure(along: Range<CGFloat>, across: Range<CGFloat>, side: CGFloat, vertical: Bool) -> Range<CGFloat>? {
        let alongMax = vertical ? height : width
        let acrossMax = vertical ? width : height
        let a0 = max(0, Int(along.lowerBound.rounded(.down)))
        let a1 = min(alongMax, Int(along.upperBound.rounded(.up)))
        let reach = side * 0.25
        let c0 = max(0, Int((across.lowerBound - reach).rounded(.down)))
        let c1 = min(acrossMax, Int((across.upperBound + reach).rounded(.up)))
        guard a1 - a0 >= 3, c1 - c0 >= 3 else { return nil }

        @inline(__always) func pixel(_ a: Int, _ c: Int) -> UInt8 {
            vertical ? pixels[a * width + c] : pixels[c * width + a]
        }

        // Paper and ink told apart over the box (Otsu).
        var hist = [Int](repeating: 0, count: 256)
        for c in c0..<c1 { for a in a0..<a1 { hist[Int(pixel(a, c))] += 1 } }
        let total = (a1 - a0) * (c1 - c0)
        guard let threshold = Self.otsu(hist, total: total) else { return nil }
        var inkSum = 0, inkN = 0, paperSum = 0, paperN = 0
        for v in 0..<256 where hist[v] > 0 {
            if v < threshold { inkSum += v * hist[v]; inkN += hist[v] } else { paperSum += v * hist[v]; paperN += hist[v] }
        }
        guard inkN > 0, paperN > 0 else { return nil }
        // Too little contrast: not print on paper (a shadow, a blank).
        guard Double(paperSum) / Double(paperN) - Double(inkSum) / Double(inkN) >= 28 else { return nil }

        // Ink per row across the line.
        var rows = [Int](repeating: 0, count: c1 - c0)
        for c in c0..<c1 {
            var n = 0
            for a in a0..<a1 where Int(pixel(a, c)) < threshold { n += 1 }
            rows[c - c0] = n
        }
        // The band one character high with the most ink, a little in favour of the middle of Vision's box (its box
        // is about the line, the next line's ink only reaches into its edge).
        let window = max(3, min(rows.count, Int((side * 0.92).rounded())))
        var prefix = [0]
        prefix.reserveCapacity(rows.count + 1)
        for n in rows { prefix.append(prefix.last! + n) }
        let middle = (across.lowerBound + across.upperBound) / 2
        var best: (start: Int, score: Double)?
        for s in 0...(rows.count - window) {
            let ink = Double(prefix[s + window] - prefix[s])
            let centre = CGFloat(c0 + s) + CGFloat(window) / 2
            let off = Double(min(1, abs(centre - middle) / side))
            let score = ink * (1 - 0.35 * off)
            if best == nil || score > best!.score { best = (s, score) }
        }
        guard let best else { return nil }
        let inWindow = prefix[best.start + window] - prefix[best.start]
        let fill = Double(inWindow) / Double(window * (a1 - a0))
        guard fill > 0.02, fill < 0.8 else { return nil }
        // The ink's own top and bottom inside that band (a row counts with a little ink: thin strokes).
        let floor = max(1, (a1 - a0) / 60)
        var top: Int?, bottom: Int?
        for i in best.start..<(best.start + window) where rows[i] >= floor {
            if top == nil { top = i }
            bottom = i
        }
        guard let top, let bottom else { return nil }
        let extent = CGFloat(bottom - top + 1)
        // A line's characters are close to a character high: a much thinner or taller band is not them.
        guard extent >= side * 0.4, extent <= side * 1.3 else { return nil }
        return CGFloat(c0 + top)..<CGFloat(c0 + bottom + 1)
    }

    /// Otsu's threshold of a histogram: the grey that best splits it in two. nil for an empty or one-grey histogram.
    static func otsu(_ hist: [Int], total: Int) -> Int? {
        guard total > 0 else { return nil }
        var sumAll = 0.0
        for v in 0..<256 { sumAll += Double(v * hist[v]) }
        var weightBelow = 0.0, sumBelow = 0.0, best = -1.0, threshold: Int?
        for t in 0..<256 {
            weightBelow += Double(hist[t])
            if weightBelow == 0 { continue }
            let weightAbove = Double(total) - weightBelow
            if weightAbove <= 0 { break }
            sumBelow += Double(t * hist[t])
            let meanBelow = sumBelow / weightBelow
            let meanAbove = (sumAll - sumBelow) / weightAbove
            let between = weightBelow * weightAbove * (meanBelow - meanAbove) * (meanBelow - meanAbove)
            if between > best {
                best = between
                // Greys below `t + 1` are ink.
                threshold = t + 1
            }
        }
        return threshold
    }
}
