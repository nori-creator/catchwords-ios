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
        let lines = readingOrder(found.map(\.boundingBox), aspect: aspect).map { found[$0] }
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
        return PageText(text: text, boxes: boxes, heading: tidyHeading(heading))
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
    static func readingOrder(_ boxes: [CGRect], aspect: CGFloat) -> [Int] {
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
        let byY = boxes.indices.sorted { boxes[$0].midY > boxes[$1].midY }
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
