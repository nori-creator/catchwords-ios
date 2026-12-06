import SwiftUI

/// One character's strokes for the writing questions (④), in Taiwan's standard order: each stroke's outline and its
/// centre line (the path the finger follows), in a 1024 box with y growing downward.
nonisolated struct CharStrokes: Sendable {
    let outlines: [Path]
    let medians: [[CGPoint]]

    var count: Int { medians.count }
}

/// The bundled stroke data (`Resources/Strokes/strokes.deflate`, made by `scripts/strokes/build.py`): the open data's
/// shapes (Make Me a Hanzi, Arphic Public License — `ARPHICPL.TXT`) in 全字庫's order (數位發展部 CNS11643, 政府資料開放授權
/// 條款 第1版), checked stroke by stroke against the Ministry of Education's standard. A character not in it (its
/// shape differs between the two standards, or its order could not be confirmed) is written without stroke guidance.
nonisolated enum StrokeData {
    private struct Raw: Decodable {
        let s: [String]
        let m: [[[Double]]]
    }

    private struct File: Decodable {
        let chars: [String: Raw]
    }

    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var raw: [String: Raw]?
        var parsed: [String: CharStrokes] = [:]
    }

    private static let store = Store()

    /// The character's strokes, or nil when it is written without guidance. The file is read once, off the main thread.
    static func strokes(for ch: Character) async -> CharStrokes? {
        await Task.detached(priority: .userInitiated) { strokesNow(for: ch) }.value
    }

    /// Whether every character of `word` has strokes (the question can guide each stroke).
    static func covers(_ word: String) async -> Bool {
        await Task.detached(priority: .utility) {
            word.allSatisfy { strokesNow(for: $0) != nil }
        }.value
    }

    static func strokesNow(for ch: Character) -> CharStrokes? {
        let key = String(ch)
        store.lock.lock()
        defer { store.lock.unlock() }
        if let hit = store.parsed[key] { return hit }
        if store.raw == nil { store.raw = load() }
        guard let raw = store.raw?[key] else { return nil }
        let outlines = raw.s.map(SVGPath.parse)
        let medians = raw.m.map { stroke in stroke.map { CGPoint(x: $0[0], y: 900 - $0[1]) } }
        let c = CharStrokes(outlines: outlines, medians: medians)
        store.parsed[key] = c
        return c
    }

    private static func load() -> [String: Raw] {
        guard let url = Bundle.main.url(forResource: "strokes", withExtension: "deflate"),
              let packed = try? Data(contentsOf: url),
              let data = try? (packed as NSData).decompressed(using: .zlib) as Data,
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.chars
    }
}

/// The few SVG path commands the stroke outlines use (M L Q C Z), turned upright (the data's y grows upward from a
/// baseline at 900).
nonisolated enum SVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var nums: [Double] = []
        var command: Character = " "
        func flush() {
            switch command {
            case "M" where nums.count >= 2: path.move(to: pt(nums[0], nums[1]))
            case "L" where nums.count >= 2: path.addLine(to: pt(nums[0], nums[1]))
            case "Q" where nums.count >= 4: path.addQuadCurve(to: pt(nums[2], nums[3]), control: pt(nums[0], nums[1]))
            case "C" where nums.count >= 6:
                path.addCurve(to: pt(nums[4], nums[5]), control1: pt(nums[0], nums[1]), control2: pt(nums[2], nums[3]))
            case "Z": path.closeSubpath()
            default: break
            }
            nums = []
        }
        var token = ""
        for ch in d {
            if "MLQCZ".contains(ch) {
                if !token.isEmpty, let v = Double(token) { nums.append(v) }
                token = ""
                flush()
                command = ch
                if ch == "Z" { flush() }
            } else if ch == " " || ch == "," {
                if !token.isEmpty, let v = Double(token) { nums.append(v) }
                token = ""
            } else {
                token.append(ch)
            }
        }
        if !token.isEmpty, let v = Double(token) { nums.append(v) }
        flush()
        return path
    }

    private static func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: 900 - y) }
}
