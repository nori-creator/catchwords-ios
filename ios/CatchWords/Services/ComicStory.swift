import CoreGraphics
import Foundation
import UIKit

/// 4コマ (owner 2026-12-07: 「はい　全てその通りですすめて」 — the C of https://claude.ai/artifact/8p6WCFmdmuvEc3EntuXSb6).
/// A word whose meaning lives in the flow of a story (終於・反而・因此・即使・不但…而且) has one picture of a 2×2
/// four-panel comic (server `word-pictures.ts`, kind `comic`), with no writing in it. The app cuts it into its four
/// panels (here) and shows them one at a time, large, each with its caption under it (`WordStoryView`).

/// Finds the four panels of a 2×2 comic: the white gutter between the rows, the one between the columns in each row (the
/// AI does not always line them up), then in each quarter the box of the drawing (its thin dark outline) — the
/// same way the sample page cut the five samples of 2026-12-07. A picture that does not look like that is cut in plain
/// quarters.
nonisolated enum ComicPanels {
    /// A pixel this bright or brighter is paper (the gutters, the margins).
    static let paper: UInt8 = 232

    /// The four panels in reading order (top left, top right, bottom left, bottom right), as fractions of the picture
    /// (0…1), from a grey copy of it `width` × `height` (`luma`, a row after another).
    static func rects(width w: Int, height h: Int, luma: [UInt8]) -> [CGRect] {
        guard w >= 16, h >= 16, luma.count >= w * h else { return quarters }
        func light(_ x: Int, _ y: Int) -> Bool { luma[y * w + x] >= paper }

        // The gutter between the rows: the run of almost all-paper rows nearest the middle.
        let rowGap = gutter(count: h) { y in
            var n = 0
            for x in 0..<w where light(x, y) { n += 1 }
            return Double(n) / Double(w)
        }
        let rows = [0..<rowGap.lowerBound, (rowGap.upperBound)..<h]
        var out: [CGRect] = []
        for band in rows {
            guard band.count >= h / 4 else { return quarters }
            // The gutter between the columns of this row of panels.
            let colGap = gutter(count: w) { x in
                var n = 0
                for y in band where light(x, y) { n += 1 }
                return Double(n) / Double(band.count)
            }
            for cols in [0..<colGap.lowerBound, (colGap.upperBound)..<w] {
                guard cols.count >= w / 4 else { return quarters }
                // The drawing: rows and columns of the quarter that are more drawing than paper.
                var top = Int.max, bottom = -1, left = Int.max, right = -1
                for y in band {
                    var dark = 0
                    for x in cols where !light(x, y) { dark += 1 }
                    if dark * 2 > cols.count { top = min(top, y); bottom = max(bottom, y) }
                }
                for x in cols {
                    var dark = 0
                    for y in band where !light(x, y) { dark += 1 }
                    if dark * 2 > band.count { left = min(left, x); right = max(right, x) }
                }
                if bottom < top || right < left { (top, bottom, left, right) = (band.lowerBound, band.upperBound - 1, cols.lowerBound, cols.upperBound - 1) }
                out.append(CGRect(x: Double(left) / Double(w), y: Double(top) / Double(h),
                                  width: Double(right - left + 1) / Double(w), height: Double(bottom - top + 1) / Double(h)))
            }
        }
        // Each panel is a good part of a quarter; anything else was not a 2×2 comic.
        guard out.count == 4, out.allSatisfy({ (0.3...0.56).contains($0.width) && (0.3...0.56).contains($0.height) }) else {
            return quarters
        }
        return out.map { $0.insetBy(dx: inset, dy: inset) }
    }

    /// Taken off each side of a panel found by its drawing: its thin outline (about 5 px of a 1024 px picture).
    static let inset: CGFloat = 0.007

    /// Plain quarters, a little in from the middle and the edges (a picture whose gutters were not found).
    static let quarters: [CGRect] = {
        let m: CGFloat = 0.012
        let s: CGFloat = 0.5 - 2 * m
        return [CGRect(x: m, y: m, width: s, height: s), CGRect(x: 0.5 + m, y: m, width: s, height: s),
                CGRect(x: m, y: 0.5 + m, width: s, height: s), CGRect(x: 0.5 + m, y: 0.5 + m, width: s, height: s)]
    }()

    /// The gutter across `count` lines: the run of lines at least 92% paper whose middle is nearest the picture's middle,
    /// looked for between 35% and 65% of the way. Not found: an empty run at the middle.
    static func gutter(count: Int, paperShare: (Int) -> Double) -> Range<Int> {
        let lo = count * 35 / 100, hi = count * 65 / 100
        var runs: [Range<Int>] = []
        var start: Int?
        for i in lo...hi {
            let isGap = i < hi && paperShare(i) >= 0.92
            if isGap, start == nil { start = i }
            if !isGap, let s = start {
                runs.append(s..<i)
                start = nil
            }
        }
        let mid = Double(count) / 2
        guard let best = runs.min(by: { abs(Double($0.lowerBound + $0.upperBound) / 2 - mid) < abs(Double($1.lowerBound + $1.upperBound) / 2 - mid) })
        else { return (count / 2)..<(count / 2) }
        return best
    }

    /// Cuts the comic into its four panels (off the main thread: it reads every pixel of a small grey copy).
    static func cut(_ image: CGImage) -> [CGImage] {
        let side = 320
        let scale = Double(side) / Double(max(image.width, image.height))
        let w = max(16, Int((Double(image.width) * scale).rounded()))
        let h = max(16, Int((Double(image.height) * scale).rounded()))
        var luma = [UInt8](repeating: 255, count: w * h)
        let drew = luma.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        let found = drew ? rects(width: w, height: h, luma: luma) : quarters
        return found.compactMap { r in
            let px = CGRect(x: r.minX * Double(image.width), y: r.minY * Double(image.height),
                            width: r.width * Double(image.width), height: r.height * Double(image.height)).integral
            return image.cropping(to: px)
        }
    }
}

/// The four panels of each comic picture, cut once and kept in memory (by the picture's storage path), and the
/// captions' translations the server writes for the reader's language when it has none yet.
@Observable
final class ComicStory {
    static let shared = ComicStory()

    private(set) var byPath: [String: [UIImage]] = [:]
    private var cutting: Set<String> = []

    private static func key(_ p: WordPictures.Picture) -> String {
        if let path = p.path, !path.isEmpty { return path }
        return p.url
    }

    func panels(_ p: WordPictures.Picture) -> [UIImage]? { byPath[Self.key(p)] }

    /// Reads the picture (the phone's copy, else the network) and cuts it.
    func load(_ p: WordPictures.Picture) async {
        let key = Self.key(p)
        guard p.isComic, byPath[key] == nil, !cutting.contains(key), let url = URL(string: p.url) else { return }
        cutting.insert(key)
        defer { cutting.remove(key) }
        guard let image = await ImageCache.shared.load(url: url, key: key), let cg = image.cgImage else { return }
        let cut = await Task.detached(priority: .userInitiated) {
            ComicPanels.cut(cg).map { piece -> UIImage in
                let image = UIImage(cgImage: piece)
                return image.preparingForDisplay() ?? image
            }
        }.value
        guard cut.count == 4 else { return }
        byPath[key] = cut
    }

    /// The panel the word turns the story in: the last whose caption carries the word (each part of 不但…而且), else
    /// the last panel. The 予習 cards and the meaning page show this one alone (the 2×2 is too busy at that size).
    nonisolated static func keyPanel(captions: [String], headword: String) -> Int {
        let parts = headwordParts(headword)
        let hits = captions.indices.filter { i in parts.contains { captions[i].contains($0) } }
        return min(3, hits.last ?? 3)
    }

    /// 不但…而且 → 不但・而且 (server `headwordParts`).
    nonisolated static func headwordParts(_ headword: String) -> [String] {
        headword.replacingOccurrences(of: "...", with: "…")
            .split(whereSeparator: { "…⋯～~".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The key panel of a 4コマ (cut first when needed).
    func keyImage(_ p: WordPictures.Picture, headword: String) async -> UIImage? {
        await load(p)
        guard let list = panels(p) else { return nil }
        return list[safe: Self.keyPanel(captions: p.captions, headword: headword)]
    }

    #if DEBUG
    /// `-uiPreview`: panels drawn on the phone.
    func preview(_ p: WordPictures.Picture, panels list: [UIImage]) {
        byPath[Self.key(p)] = list
    }
    #endif

    func reset() { byPath = [:] }
}
