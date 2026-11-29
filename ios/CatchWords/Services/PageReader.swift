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

/// Reads a page with Vision's text recognition (Traditional Chinese first), in the page's reading order: top to bottom,
/// left to right within a row (縦書き is not read in this first version).
nonisolated enum PageReader {
    static func read(_ image: UIImage) async -> PageText {
        await Task.detached(priority: .userInitiated) { readNow(image) }.value
    }

    static func readNow(_ image: UIImage) -> PageText {
        guard let cg = upright(image).cgImage else { return .empty }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do { try handler.perform([request]) } catch { return .empty }
        let lines = readingOrder(request.results ?? [])
        var text = ""
        var boxes: [CGRect] = []
        var heading = ""
        var headingHeight: CGFloat = 0
        for (i, o) in lines.enumerated() {
            guard let candidate = o.topCandidates(1).first else { continue }
            let s = candidate.string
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
            if i < 4, o.boundingBox.height > headingHeight, s.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                heading = s
                headingHeight = o.boundingBox.height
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

    /// A page rather than a thing: at least this many characters.
    static let pageHanCount = 24

    /// Rows from the top (Vision's y grows upward), each row's lines from the left.
    static func readingOrder(_ obs: [VNRecognizedTextObservation]) -> [VNRecognizedTextObservation] {
        let sorted = obs.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows: [[VNRecognizedTextObservation]] = []
        for o in sorted {
            if let first = rows.last?.first {
                let a = first.boundingBox, b = o.boundingBox
                let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                if overlap > min(a.height, b.height) * 0.5 {
                    rows[rows.count - 1].append(o)
                    continue
                }
            }
            rows.append([o])
        }
        return rows.flatMap { $0.sorted { $0.boundingBox.minX < $1.boundingBox.minX } }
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
