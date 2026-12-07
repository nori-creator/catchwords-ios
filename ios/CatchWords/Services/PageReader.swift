import UIKit
import Vision

/// The text of a photographed page, read on this phone (文字で撮る単語帳, owner 2026-11-28〜29). Only this text goes to
/// the server (`readPageWords`); the page's photo never leaves the phone.
nonisolated struct PageText: Sendable {
    /// The page's characters in reading order: its lines joined without separators. The server finds each word in it
    /// and answers its position (`at`), counted in UTF-16 units as JavaScript counts.
    let text: String
    /// One box per UTF-16 unit of `text`, in the photo's unit square with the origin at the top left.
    let boxes: [CGRect]
    /// The page's heading, the likely name of its wordbook (the tallest of the first lines, tidied).
    let heading: String

    static let empty = PageText(text: "", boxes: [], heading: "")

    /// The unit of `text` whose box holds `point` (the photo's unit square), nil when the point is on no character. The
    /// boxes are widened a little so a finger finds a small character.
    func index(at point: CGPoint) -> Int? {
        let units = Array(text.utf16)
        var best: (i: Int, d: CGFloat)?
        for (i, r) in boxes.enumerated() where i < units.count && units[i] != 10 && units[i] != 32 {
            let grown = r.insetBy(dx: -r.height * 0.15, dy: -r.height * 0.25)
            guard grown.contains(point) else { continue }
            let d = hypot(point.x - r.midX, point.y - r.midY)
            if best == nil || d < best!.d { best = (i, d) }
        }
        return best?.i
    }

    /// The line `index` is on: from after the line break before it to the next line break (UTF-16 units).
    func lineRange(around index: Int) -> Range<Int> {
        let units = Array(text.utf16)
        guard index >= 0, index < units.count else { return 0..<0 }
        var start = index
        while start > 0, units[start - 1] != 10 { start -= 1 }
        var end = index
        while end < units.count, units[end] != 10 { end += 1 }
        return start..<end
    }

    /// The unit at `index` is a Chinese character.
    func isHan(at index: Int) -> Bool {
        let units = Array(text.utf16)
        guard index >= 0, index < units.count, let scalar = Unicode.Scalar(units[index]) else { return false }
        return scalar.properties.isIdeographic
    }

    /// Whether the page has any Chinese character to read (a page without one: 「文字が見つかりませんでした」).
    var hasHan: Bool { text.unicodeScalars.contains { $0.properties.isIdeographic } }

    /// The boxes of `length` units from `at`, one per line they cross (a word broken over two lines gets two marks).
    func lineBoxes(at: Int, length: Int) -> [CGRect] {
        guard at >= 0, length > 0, at + length <= boxes.count else { return [] }
        var out: [CGRect] = []
        for r in boxes[at..<(at + length)] {
            if let last = out.last, abs(last.midY - r.midY) < max(last.height, r.height) * 0.5 {
                out[out.count - 1] = last.union(r)
            } else {
                out.append(r)
            }
        }
        return out
    }

    // MARK: Fitting the boxes to the ink

    /// The page with its Chinese characters' boxes fitted to their ink (`PageInk.tighten`): on the owner's MTC page
    /// (2026-12-05) Vision's box for a character reached half a character below it, so the underline drawn under it sat
    /// on the next line. Characters are fitted in short runs on one row (or column) — at most four, over which a
    /// photographed page's slant and curve are small. Other characters (digits, pinyin, marks) keep Vision's boxes, and
    /// so does a run whose ink does not look like characters.
    func fitted(to ink: PageInk) -> PageText {
        guard !ink.isEmpty, !boxes.isEmpty else { return self }
        let units = Array(text.utf16)
        let n = min(units.count, boxes.count)
        var out = boxes
        var i = 0
        while i < n {
            guard Self.isHanUnit(units[i]) else { i += 1; continue }
            var j = i + 1
            while j < n, j - i < 4, Self.isHanUnit(units[j]), Self.adjacent(boxes[j - 1], boxes[j]) { j += 1 }
            let run = boxes[i..<j].dropFirst().reduce(boxes[i]) { $0.union($1) }
            let fit = ink.tighten(run, count: j - i)
            if fit != run {
                // `tighten` changes one side only: top and bottom of a row, left and right of a column.
                let row = fit.minX == run.minX && fit.width == run.width
                for k in i..<j {
                    let b = boxes[k]
                    out[k] = row
                        ? CGRect(x: b.minX, y: fit.minY, width: b.width, height: fit.height)
                        : CGRect(x: fit.minX, y: b.minY, width: fit.width, height: b.height)
                }
            }
            i = j
        }
        return PageText(text: text, boxes: out, heading: heading)
    }

    private static func isHanUnit(_ u: UInt16) -> Bool {
        guard let s = Unicode.Scalar(u) else { return false }
        return s.properties.isIdeographic
    }

    /// Two characters next to each other on one row, or one under the other in a column.
    private static func adjacent(_ a: CGRect, _ b: CGRect) -> Bool {
        let h = max(a.height, b.height), w = max(a.width, b.width)
        if abs(a.midY - b.midY) < h * 0.5 { return b.minX >= a.minX && b.minX - a.maxX < h }
        if abs(a.midX - b.midX) < w * 0.5 { return b.minY >= a.minY && b.minY - a.maxY < w * 1.5 }
        return false
    }

    // MARK: Picking characters on the photo

    /// The character nearest to `point` (the photo's unit square) within `radius` (in the photo's height), skipping
    /// spaces and line breaks; nil when none is that close. `aspect` is the photo's width over its height, so distances
    /// across and down count alike. A finger is wider than a small printed character: the nearest one wins.
    func index(near point: CGPoint, radius: CGFloat, aspect: CGFloat) -> Int? {
        let units = Array(text.utf16)
        var best: (i: Int, d: CGFloat)?
        for (i, r) in boxes.enumerated() where i < units.count && units[i] != 10 && units[i] != 32 {
            let dx = max(r.minX - point.x, 0, point.x - r.maxX) * aspect
            let dy = max(r.minY - point.y, 0, point.y - r.maxY)
            let d = hypot(dx, dy)
            guard d <= radius else { continue }
            // Inside two boxes (a separator's copy of the last box): the one whose middle is nearer.
            let tie = d == 0 ? hypot((point.x - r.midX) * aspect, point.y - r.midY) * 0.001 : 0
            if best == nil || d + tie < best!.d { best = (i, d + tie) }
        }
        return best?.i
    }

    /// The characters a finger drew round or along (`stroke`, points in the photo's unit square), as one run of the page's
    /// text on one line: what 「囲んで調べる」 reads as a word. A closed stroke (its ends near each other) takes the
    /// characters whose middles are inside it; an open one takes those it passes over or just under (a word is often
    /// underlined, not crossed). When it touches several lines, the line it touches most wins. nil: no character.
    func selection(along stroke: [CGPoint], aspect: CGFloat) -> Range<Int>? {
        guard stroke.count >= 2 else {
            guard let p = stroke.first, let i = index(near: p, radius: 0.012, aspect: aspect) else { return nil }
            return i..<(i + 1)
        }
        let units = Array(text.utf16)
        let n = min(units.count, boxes.count)
        var hit: [Int] = []
        if PageText.isClosed(stroke, aspect: aspect, size: medianHeight) {
            for i in 0..<n where units[i] != 10 && units[i] != 32 {
                let r = boxes[i]
                if PageText.contains(stroke, CGPoint(x: r.midX, y: r.midY)) { hit.append(i) }
            }
        }
        // An open line — or a ring drawn so tight it holds no character's middle — takes the characters it passes over
        // or just under: each box a little wider and reaching half a character below (a word is often underlined).
        if hit.isEmpty {
            for i in 0..<n where units[i] != 10 && units[i] != 32 {
                let r = boxes[i]
                let grown = CGRect(x: r.minX - r.height * 0.1 / max(aspect, 0.01), y: r.minY - r.height * 0.15,
                                   width: r.width + r.height * 0.2 / max(aspect, 0.01), height: r.height * 1.6)
                if PageText.crosses(stroke, grown) { hit.append(i) }
            }
        }
        guard !hit.isEmpty else { return nil }
        // The line touched most (ties: the first in reading order). A line starts after a line break.
        var byLine: [Int: [Int]] = [:]
        var lineStart = 0, scanned = 0
        for i in hit {
            while scanned < i { if units[scanned] == 10 { lineStart = scanned + 1 }; scanned += 1 }
            byLine[lineStart, default: []].append(i)
        }
        guard let line = byLine.max(by: { a, b in a.value.count != b.value.count ? a.value.count < b.value.count : a.key > b.key })?.value,
              let lo = line.min(), let hi = line.max() else { return nil }
        // Marks and spaces at the run's ends are not part of a word.
        var start = lo, end = hi + 1
        while start < end, !Self.isHanUnit(units[start]) { start += 1 }
        while end > start, !Self.isHanUnit(units[end - 1]) { end -= 1 }
        return start < end ? start..<end : nil
    }

    /// The usual height of a character on the page (the photo's unit square), for what counts as a closed stroke.
    var medianHeight: CGFloat {
        let units = Array(text.utf16)
        let hs = boxes.indices.filter { $0 < units.count && Self.isHanUnit(units[$0]) }.map { boxes[$0].height }.sorted()
        return hs.isEmpty ? 0.02 : hs[hs.count / 2]
    }

    /// A stroke that comes back near where it started, after going round something at least a character wide.
    static func isClosed(_ stroke: [CGPoint], aspect: CGFloat, size: CGFloat) -> Bool {
        guard let a = stroke.first, let b = stroke.last, stroke.count >= 6 else { return false }
        let xs = stroke.map(\.x), ys = stroke.map(\.y)
        let w = ((xs.max() ?? 0) - (xs.min() ?? 0)) * aspect, h = (ys.max() ?? 0) - (ys.min() ?? 0)
        // A flat stroke (along a line of text) is never a loop, however its ends lie.
        guard min(w, h) > size * 0.8 else { return false }
        let gap = hypot((a.x - b.x) * aspect, a.y - b.y)
        return gap < max(w, h) * 0.45
    }

    /// The point is inside the polygon (even-odd).
    static func contains(_ polygon: [CGPoint], _ p: CGPoint) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// The polyline passes through the rectangle.
    static func crosses(_ line: [CGPoint], _ r: CGRect) -> Bool {
        if line.contains(where: { r.contains($0) }) { return true }
        for k in 1..<line.count where segment(line[k - 1], line[k], crosses: r) { return true }
        return false
    }

    private static func segment(_ a: CGPoint, _ b: CGPoint, crosses r: CGRect) -> Bool {
        // Liang–Barsky clipping: the segment keeps a piece inside the rectangle.
        var t0: CGFloat = 0, t1: CGFloat = 1
        let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)] {
            if p == 0 {
                if q < 0 { return false }
            } else {
                let t = q / p
                if p < 0 { if t > t1 { return false }; t0 = max(t0, t) } else { if t < t0 { return false }; t1 = min(t1, t) }
            }
        }
        return t0 <= t1
    }

    // MARK: Numbered headwords

    /// Where a numbered headword of a textbook's vocabulary list is printed: right after its number at the start of a
    /// line or a column (「07 轉播 zhuǎnbò V」). The server places a word where it is first written after the word before,
    /// which can be in that word's example sentence (a mark on the wrong line); nil when the page shows no such place.
    /// The headwords are printed bold and the phone often misreads them (渴望 as 渦望, 惡夢 as 悪夢, owner 2026-12-06): the
    /// run of characters after the number need only be as long as the word — the one with most characters in common wins.
    func numberedPlace(of headword: String, number: Int) -> Int? {
        let units = Array(text.utf16), word = Array(headword.utf16)
        guard !word.isEmpty, units.count >= word.count else { return nil }
        func digit(_ u: UInt16) -> Int? {
            switch u {
            case 0x30...0x39: Int(u - 0x30)
            case 0xFF10...0xFF19: Int(u - 0xFF10)
            default: nil
            }
        }
        var best: (at: Int, score: Int)?
        var i = 0
        while i < units.count {
            // A number starting a line, or after a space (a spread's two pages on one row: 「13 渴望 … 23 夫妻」).
            guard digit(units[i]) != nil, i == 0 || units[i - 1] == 10 || units[i - 1] == 32 else { i += 1; continue }
            var j = i, value = 0, count = 0
            while j < units.count, count < 4, let d = digit(units[j]) {
                value = value * 10 + d
                j += 1
                count += 1
            }
            guard count <= 3, value == number else { i = max(j, i + 1); continue }
            if j < units.count, [0x2E, 0x3001, 0xFF0E].contains(units[j]) { j += 1 }
            var spaces = 0
            while j < units.count, units[j] == 32, spaces < 2 { j += 1; spaces += 1 }
            var end = j
            while end < units.count, Self.isHanUnit(units[end]) { end += 1 }
            let run = Array(units[j..<end])
            // The word's length, or longer when the run begins with the word itself (read on into the next characters).
            if run.count == word.count || (run.count > word.count && Array(run.prefix(word.count)) == word) {
                // At least one character in common (a word of two or more): another headword under the same number
                // (the next lesson's 01) is not this one.
                let score = zip(run, word).filter { $0 == $1 }.count
                if score >= 1 || word.count == 1, best == nil || score > best!.score { best = (j, score) }
            }
            i = max(j, i + 1)
        }
        return best?.at
    }
}

/// Reads a page with Vision's text recognition (Traditional Chinese first), in the page's reading order (owner
/// 2026-11-28): top to bottom and left to right within a row, or — a page written vertically (縦書き) — the columns from
/// the right, each from the top.
nonisolated enum PageReader {
    static func read(_ image: UIImage) async -> PageText {
        await Task.detached(priority: .userInitiated) { readNow(image) }.value
    }

    static func readNow(_ image: UIImage) -> PageText {
        guard let cg = upright(image).cgImage else { return .empty }
        let aspect = CGFloat(cg.width) / CGFloat(max(1, cg.height))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do { try handler.perform([request]) } catch { return .empty }
        let found = request.results ?? []
        let han = found.map { o in o.topCandidates(1).first?.string.unicodeScalars.contains { $0.properties.isIdeographic } ?? false }
        let lines = readingOrder(found.map(\.boundingBox), aspect: aspect, han: han).map { found[$0] }
        let vertical = isVertical(found.map(\.boundingBox), aspect: aspect)
        var text = ""
        var boxes: [CGRect] = []
        var heading = ""
        var headingHeight: CGFloat = 0
        var previous: CGRect?
        for (i, o) in lines.enumerated() {
            guard let candidate = o.topCandidates(1).first else { continue }
            let s = candidate.string
            // Between two pieces of text: a space on the same row (a column), a line break on the next row — so the page's
            // rows reach the AI as rows (a textbook's numbered vocabulary list: 「01 刪減 shānjiǎn V…」, then its example,
            // owner 2026-11-30). A separator's box is the last character's, so a mark at the end of a line stays there.
            if let previous, let last = boxes.last {
                let sameRow = vertical ? false : Self.sameRow(previous, o.boundingBox)
                text += sameRow ? " " : "\n"
                boxes.append(last)
            }
            previous = o.boundingBox
            var idx = s.startIndex
            while idx < s.endIndex {
                let next = s.index(after: idx)
                let found = (try? candidate.boundingBox(for: idx..<next)) ?? nil
                let b = found?.boundingBox ?? o.boundingBox
                // Vision's square has its origin at the bottom left.
                let r = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
                for _ in 0..<s[idx..<next].utf16.count { boxes.append(r) }
                idx = next
            }
            text += s
            // The heading: the largest characters among the first lines (a vertical line's characters are as wide as it).
            let size = vertical ? o.boundingBox.width * aspect : o.boundingBox.height
            if i < 4, size > headingHeight, s.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                heading = s
                headingHeight = size
            }
        }
        // The boxes fitted to the characters' ink: Vision's reach well below them on a printed page (owner 2026-12-05).
        return PageText(text: text, boxes: boxes, heading: tidyHeading(heading)).fitted(to: PageInk.makeNow(image))
    }

    /// How many Chinese characters a photo shows, read fast and small (a photo taken in 写真 mode that is really a page:
    /// owner 2026-11-28 「切り替えを忘れた人を想定する」). About a tenth of a second on a phone.
    static func hanCount(_ image: UIImage) async -> Int {
        await Task.detached(priority: .userInitiated) {
            let small = ImageTools.resized(upright(image), maxSide: 1100, opaque: true)
            guard let cg = small.cgImage else { return 0 }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.recognitionLanguages = ["zh-Hant", "zh-Hans"]
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
            return (request.results ?? []).reduce(0) { n, o in
                n + (o.topCandidates(1).first?.string.unicodeScalars.filter { $0.properties.isIdeographic }.count ?? 0)
            }
        }.value
    }

    /// Two of Vision's boxes on one row (they overlap by half the smaller's height).
    static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap > min(a.height, b.height) * 0.5
    }

    /// A page rather than a thing: at least this many characters.
    static let pageHanCount = 24

    /// The lines' reading order (indices into `boxes`, Vision's boxes: y grows upward). Rows from the top, each row's
    /// lines from the left; on a vertical page, columns from the right, each column's lines from the top.
    static func readingOrder(_ boxes: [CGRect], aspect: CGFloat, han: [Bool]? = nil) -> [Int] {
        if isVertical(boxes, aspect: aspect) {
            let byX = boxes.indices.sorted { boxes[$0].midX > boxes[$1].midX }
            var columns: [[Int]] = []
            for i in byX {
                if let first = columns.last?.first {
                    let a = boxes[first], b = boxes[i]
                    let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                    if overlap > min(a.width, b.width) * 0.5 {
                        columns[columns.count - 1].append(i)
                        continue
                    }
                }
                columns.append([i])
            }
            return columns.flatMap { col in col.sorted { boxes[$0].maxY > boxes[$1].maxY } }
        }
        // A spread (two pages photographed together, owner 2026-12-06): the left page top to bottom, then the right —
        // read row by row across both, each row mixed one page's entry with the other's and the AI skipped some.
        if let gutter = spreadGutter(boxes, han: han) {
            let left = boxes.indices.filter { boxes[$0].midX < gutter }
            let right = boxes.indices.filter { boxes[$0].midX >= gutter }
            return rowsInOrder(left, boxes) + rowsInOrder(right, boxes)
        }
        return rowsInOrder(Array(boxes.indices), boxes)
    }

    /// Where two pages photographed side by side meet: an upright line that few lines cross, with lines holding Chinese
    /// on both sides (a single page's vocabulary list has its pinyin and English in columns too, but its example lines
    /// cross them all, and its English column has no Chinese). nil for a single page.
    static func spreadGutter(_ boxes: [CGRect], han: [Bool]?) -> CGFloat? {
        guard boxes.count >= 8 else { return nil }
        let isHan = han ?? Array(repeating: true, count: boxes.count)
        let hanTotal = isHan.filter { $0 }.count
        guard hanTotal >= 6 else { return nil }
        var best: (x: CGFloat, crossing: Int)?
        for step in 30...70 {
            let x = CGFloat(step) / 100
            var crossing = 0, leftHan = 0, rightHan = 0
            for (i, b) in boxes.enumerated() {
                if b.minX < x - 0.004, b.maxX > x + 0.004 {
                    crossing += 1
                } else if isHan[i] {
                    if b.midX < x { leftHan += 1 } else { rightHan += 1 }
                }
            }
            guard crossing * 12 <= boxes.count, leftHan * 4 >= hanTotal, rightHan * 4 >= hanTotal else { continue }
            if best == nil || crossing < best!.crossing { best = (x, crossing) }
        }
        return best?.x
    }

    /// Lines in rows from the top, each row's lines from the left (Vision's boxes: y grows upward).
    private static func rowsInOrder(_ indices: [Int], _ boxes: [CGRect]) -> [Int] {
        let byY = indices.sorted { boxes[$0].midY > boxes[$1].midY }
        var rows: [[Int]] = []
        for i in byY {
            if let first = rows.last?.first {
                let a = boxes[first], b = boxes[i]
                let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                if overlap > min(a.height, b.height) * 0.5 {
                    rows[rows.count - 1].append(i)
                    continue
                }
            }
            rows.append([i])
        }
        return rows.flatMap { row in row.sorted { boxes[$0].minX < boxes[$1].minX } }
    }

    /// A page written vertically: most of its lines are tall and narrow (measured on the photo, `aspect` = width /
    /// height). Single characters, square either way, are not counted.
    static func isVertical(_ boxes: [CGRect], aspect: CGFloat) -> Bool {
        var tall = 0
        var wide = 0
        for b in boxes {
            let w = b.width * aspect
            let h = b.height
            if h > w * 1.8 { tall += 1 } else if w > h * 1.8 { wide += 1 }
        }
        return tall >= 2 && tall > wide
    }

    /// A heading usable as a wordbook's name: trimmed, without a trailing mark, at most 24 characters.
    static func tidyHeading(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, "，。、；：！？,.;:!?".contains(last) { s.removeLast() }
        return String(s.prefix(24))
    }

    /// The photo drawn upright, so Vision's boxes match it as shown.
    static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
