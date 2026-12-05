import CoreGraphics
import Foundation

/// A wordbook's words in the textbook's order (owner 2026-12-01: 「スキャンした単語は、単語帳の数字順に並べて」「単語の中に
/// 1から例えば5まであって、その次にまた変わって1から20まである時があるのね。その場合1が2つあるんだけど、画像からどっちの1が
/// 最初かっていうのを調べて正しく並べて」).
///
/// A textbook's vocabulary list counts from 01 again in each part of the lesson (引言 01–04, then 課文一 01–44), so a
/// word keeps its printed number and the part it is under (`book_entries.number` / `section`). The parts go in the
/// lesson's order (引言 before 課文一 before 課文二), then the numbers; words read without a number (from running text)
/// come after, in the order they were added. A page with no part's heading on it (the list goes on from the page
/// before) takes the part the book's numbered words had reached.
nonisolated enum BookOrder {
    /// The part's place in a lesson: 引言 (and its kin) first, then 課文一, 課文二…, then anything else. A numbered word
    /// whose part is not known goes with 課文一 (most of a lesson's words are there).
    static func rank(_ section: String?) -> Int {
        guard let s = section?.replacingOccurrences(of: " ", with: ""), !s.isEmpty else { return 1 }
        if ["引言", "前言", "導言", "导言", "暖身"].contains(where: { s.contains($0) }) { return 0 }  // l10n-ignore
        if let r = s.range(of: "課文") ?? s.range(of: "课文") {  // l10n-ignore
            if let n = numeral(String(s[r.upperBound...])) { return n }
            return 1
        }
        return 500
    }

    /// The book's entries in the textbook's order (numbered words by part and number, then the rest as added).
    static func ordered(_ entries: [Book.Entry]) -> [Book.Entry] {
        let numbered = entries.filter { $0.number != nil }.sorted {
            let a = (rank($0.section), $0.number ?? 0, $0.position)
            let b = (rank($1.section), $1.number ?? 0, $1.position)
            return a < b
        }
        let rest = entries.filter { $0.number == nil }.sorted { $0.position < $1.position }
        return numbered + rest
    }

    /// Words moved into `target` from another book (owner 2026-12-05: 「単語帳を作った後に他の単語帳に…追加し直す」):
    /// after its words, in their own textbook order, each keeping its printed number. One lesson's pages read as two books
    /// may each have guessed the part on their own, so a word whose part is not known — or whose part in `target`
    /// already has its number — takes the part of `target` that does not hold that number yet and runs closest to it
    /// (`likelyPart`); when none fits it keeps what it had. Words `target` already has are left out.
    static func moved(_ moving: [Book.Entry], into target: Book) -> [Book.Entry] {
        var parts: [String: Set<Int>] = [:]
        for e in target.entries {
            if let n = e.number, let s = e.section { parts[s, default: []].insert(n) }
        }
        var taken = Set(target.entries.map(\.stickerId))
        var position = (target.entries.map(\.position).max() ?? -1) + 1
        var out: [Book.Entry] = []
        for e in ordered(moving) where !taken.contains(e.stickerId) {
            var section = e.section
            if let n = e.number {
                if section == nil || parts[section!]?.contains(n) == true {
                    section = likelyPart(for: n, among: parts) ?? section
                }
                if let s = section { parts[s, default: []].insert(n) }
            }
            out.append(Book.Entry(stickerId: e.stickerId, cropPath: e.cropPath, position: position, number: e.number, section: section))
            position += 1
            taken.insert(e.stickerId)
        }
        return out
    }

    /// The part a book's next unlabelled page goes on with: the part of the numbered word added last.
    static func lastSection(_ entries: [Book.Entry]) -> String? {
        entries.filter { $0.number != nil }.max { $0.position < $1.position }?.section
    }

    /// A printed number (「01」, 「６」, 「12.」) as a number; nil when it has no digits or is too long to be one.
    static func number(_ s: String?) -> Int? {
        guard let s else { return nil }
        let digits = s.unicodeScalars.compactMap { Self.digit($0) }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        return digits.reduce(0) { $0 * 10 + $1 }
    }

    /// The headings of a lesson's parts as a page prints them (OCR may put a space inside, or read 一 as ㄧ).
    nonisolated(unsafe) private static let headingPattern = try? NSRegularExpression(
        // The part's numeral is 一…十 (or one digit): the page's text runs the heading into the first headword's number
        // (「課文一01清晨」), so digits right after it are not the part's.
        pattern: "(引言|前言|導言|导言|暖身|[課课]文\\s*(?:[一二三四五六七八九十ㄧ]{1,3}|[0-9０-９](?![0-9０-９])))"  // l10n-ignore
    )

    /// The heading tidied (課文 ㄧ → 課文一).
    static func tidy(_ heading: String) -> String {
        heading.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "ㄧ", with: "一")  // l10n-ignore
    }

    /// The part printed just before `heading` (引言 before 課文一, 課文一 before 課文二): the part of numbered words that
    /// come before the page's first heading (the heading of 引言 is a small tab the camera may not read).
    static func partBefore(_ heading: String) -> String? {
        let r = rank(heading)
        guard heading.contains("課文") || heading.contains("课文") else { return nil }  // l10n-ignore
        if r == 1 { return "引言" }  // l10n-ignore
        guard r >= 2, r <= 20 else { return nil }
        return "課文" + chineseNumeral(r - 1)  // l10n-ignore
    }

    /// 1–20 as 一…二十.
    static func chineseNumeral(_ n: Int) -> String {
        let d = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"]  // l10n-ignore
        if n < 10 { return d[n] }
        if n == 10 { return "十" }  // l10n-ignore
        if n < 20 { return "十" + d[n - 10] }  // l10n-ignore
        return d[n / 10] + "十" + d[n % 10]  // l10n-ignore
    }

    /// The part a numbered word under no heading most likely belongs to: a part the book already has whose numbers do
    /// not hold `number` yet (a part counts each number once) and run closest to it — 引言 09–12 takes 01–08 when
    /// 課文一 already has its 01–08. nil when no part fits.
    static func likelyPart(for number: Int, among parts: [String: Set<Int>]) -> String? {
        let open = parts.filter { !$0.value.contains(number) && !$0.value.isEmpty }
        return open.min { a, b in
            let da = distance(number, a.value), db = distance(number, b.value)
            return da != db ? da < db : rank(a.key) < rank(b.key)
        }?.key
    }

    private static func distance(_ n: Int, _ set: Set<Int>) -> Int {
        guard let lo = set.min(), let hi = set.max() else { return .max }
        return n < lo ? lo - n : (n > hi ? n - hi : 0)
    }

    /// The headings in `text` with where each starts (UTF-16 units, as the server counts a word's `at`).
    static func headings(in text: String) -> [(at: Int, label: String)] {
        guard let re = headingPattern else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m -> (at: Int, label: String) in
            (at: m.range.location, label: tidy(ns.substring(with: m.range)))
        }
    }

    /// The part a word read at `at` in the page's text is under: the last heading before it, nil when the page has
    /// none before it.
    static func section(in text: String, before at: Int) -> String? {
        guard at >= 0 else { return nil }
        return headings(in: text).last { $0.at < at }?.label
    }

    // MARK: Numbers of words added before the numbers were kept (read again from the page photo on this phone)

    /// Each stored word's printed number on a page read again by `PageReader`: the digits just left of the word on its
    /// line (a vocabulary list prints 「01 傷腦筋」), and the part's heading above it in the same column. nil when fewer
    /// than three words of the page have a number (a page of running text: its digits are not the words' numbers).
    static func numbers(on page: PageText, words: [StoredPage.Word]) -> [String: (number: Int, section: String?)]? {
        let units = Array(page.text.utf16)
        // Runs of digits, each with its box.
        var runs: [(value: Int, box: CGRect)] = []
        var i = 0
        while i < units.count, i < page.boxes.count {
            guard let d = Unicode.Scalar(units[i]).flatMap({ Self.digit($0) }) else { i += 1; continue }
            var value = d, box = page.boxes[i], j = i + 1
            while j < units.count, j < page.boxes.count, let e = Unicode.Scalar(units[j]).flatMap({ Self.digit($0) }),
                  abs(page.boxes[j].midY - box.midY) < box.height * 0.6, page.boxes[j].minX - box.maxX < box.height {
                value = value * 10 + e
                box = box.union(page.boxes[j])
                j += 1
            }
            if j - i <= 3 { runs.append((value: value, box: box)) }
            i = j
        }
        // The parts' headings, each with its box.
        let heads: [(label: String, box: CGRect)] = headings(in: page.text).compactMap { h -> (label: String, box: CGRect)? in
            guard h.at < page.boxes.count else { return nil }
            return (label: h.label, box: page.boxes[h.at])
        }
        var out: [String: (number: Int, section: String?)] = [:]
        for w in words {
            guard let wb = w.boxes.first, wb.height > 0 else { continue }
            let h = wb.height
            let left = runs.filter { r in
                r.box.midY > wb.minY - h * 0.3 && r.box.midY < wb.maxY + h * 0.3
                    && r.box.maxX <= wb.minX + h * 0.2 && wb.minX - r.box.maxX <= h * 5
            }
            guard let near = left.min(by: { (wb.minX - $0.box.maxX) < (wb.minX - $1.box.maxX) }) else { continue }
            let columnX = near.box.minX
            let above = heads.filter { $0.box.midY < wb.minY && abs($0.box.minX - columnX) < 0.2 }
            var part = above.max { $0.box.midY < $1.box.midY }?.label
            if part == nil {
                // No heading above it: the first heading after it (below in its column, or in a column to the right)
                // starts the next part, so the word is in the part before that one.
                let after = heads.filter {
                    ($0.box.midY > wb.maxY && abs($0.box.minX - columnX) < 0.2) || $0.box.minX > columnX + 0.2
                }.min { ($0.box.minX > columnX + 0.2 ? 1 : 0, $0.box.midY) < ($1.box.minX > columnX + 0.2 ? 1 : 0, $1.box.midY) }
                part = after.flatMap { partBefore($0.label) }
            }
            out[w.stickerId] = (number: near.value, section: part)
        }
        return out.count >= 3 ? out : nil
    }

    // MARK: Pieces

    private static func digit(_ u: Unicode.Scalar) -> Int? {
        switch u.value {
        case 0x30...0x39: Int(u.value - 0x30)
        case 0xFF10...0xFF19: Int(u.value - 0xFF10)  // full-width
        default: nil
        }
    }

    /// 一…十, 十一…十九, 1–99 as a number.
    private static func numeral(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let n = number(t) { return n }
        let map: [Character: Int] = ["一": 1, "ㄧ": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]  // l10n-ignore
        let chars = Array(t)
        if chars.count == 1 { return chars[0] == "十" ? 10 : map[chars[0]] }  // l10n-ignore
        if chars.count == 2, chars[0] == "十" { return 10 + (map[chars[1]] ?? 0) }  // l10n-ignore
        if chars.count == 2, chars[1] == "十" { return (map[chars[0]] ?? 0) * 10 }  // l10n-ignore
        if chars.count == 3, chars[1] == "十" { return (map[chars[0]] ?? 0) * 10 + (map[chars[2]] ?? 0) }  // l10n-ignore
        return nil
    }
}
