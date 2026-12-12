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
        guard let s = split(section).part?.replacingOccurrences(of: " ", with: ""), !s.isEmpty else { return 1 }
        if ["引言", "前言", "導言", "导言", "暖身"].contains(where: { s.contains($0) }) { return 0 }  // l10n-ignore
        if let r = s.range(of: "課文") ?? s.range(of: "课文") {  // l10n-ignore
            if let n = numeral(String(s[r.upperBound...])) { return n }
            return 1
        }
        // 當代中文課程 1–3 name the lists after the dialogues: 生詞一 (對話一's words), 生詞二.
        if let r = s.range(of: "生詞") ?? s.range(of: "生词") ?? s.range(of: "對話") ?? s.range(of: "对话") {  // l10n-ignore
            if let n = numeral(String(s[r.upperBound...])) { return n }
            return 1
        }
        return 500
    }

    /// The book's entries in the textbook's order (numbered words by part and number, then the rest as added).
    static func ordered(_ entries: [Book.Entry]) -> [Book.Entry] {
        // Lesson, then part, then number (a book of a volume holds its lessons one after another: owner 2026-12-06).
        let numbered = entries.filter { $0.number != nil }.sorted {
            let a = (lessonRank($0.section), rank($0.section), $0.number ?? 0, $0.position)
            let b = (lessonRank($1.section), rank($1.section), $1.number ?? 0, $1.position)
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
                if split(section).part == nil || parts[section!]?.contains(n) == true {
                    // Only a part of the word's own lesson.
                    let lesson = split(section).lesson
                    section = likelyPart(for: n, among: parts.filter { split($0.key).lesson == lesson }) ?? section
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

    // MARK: Lessons

    // A volume of the textbook holds several lessons (當代中文課程 5-1: 第四課 and 第五課), and each lesson's parts count
    // from 01 again (owner 2026-12-06: 「4課と5課を分けたい…5課は5課として下に作って」). A word's lesson is kept in front
    // of its part in `book_entries.section` — 「第五課 引言」 — so a book without lessons reads as before.

    nonisolated(unsafe) private static let lessonPattern = try? NSRegularExpression(
        pattern: "第\\s*([一二三四五六七八九十ㄧ0-9０-９]{1,3})\\s*[課课]"  // l10n-ignore
    )

    /// A section's lesson and part: 「第五課 課文一」 → (第五課, 課文一), 「引言」 → (nil, 引言), 「第五課」 → (第五課, nil).
    static func split(_ section: String?) -> (lesson: String?, part: String?) {
        guard let raw = section?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return (nil, nil) }
        let ns = raw as NSString
        guard let m = lessonPattern?.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.range.location == 0,
              let n = numeral(ns.substring(with: m.range(at: 1))) else { return (nil, raw) }
        let rest = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
        return (lessonName(n), rest.isEmpty ? nil : rest)
    }

    /// A lesson and a part as one section (nil when neither).
    static func joined(lesson: String?, part: String?) -> String? {
        switch (lesson, part) {
        case let (l?, p?): "\(l) \(p)"
        case let (l?, nil): l
        case let (nil, p?): p
        case (nil, nil): nil
        }
    }

    /// The first lesson named in `text` (a running head, the AI's title of the page), tidied: 第5課 → 第五課.
    static func lesson(in text: String?) -> String? {
        guard let text, !text.isEmpty, let re = lessonPattern else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let n = numeral(ns.substring(with: m.range(at: 1))), n > 0, n <= 40 else { return nil }
        return lessonName(n)
    }

    /// The lesson printed at the top or the foot of a photographed page (its running head: 「代理孕母，帶來幸福？｜第五課｜」).
    /// A lesson named in the middle of the page (an example sentence) is not the page's.
    static func runningHeadLesson(_ page: PageText) -> String? {
        guard let re = lessonPattern else { return nil }
        let units = Array(page.text.utf16)
        let marks = page.boxes.indices.filter { $0 < units.count && units[$0] != 10 && units[$0] != 32 }.map { page.boxes[$0] }
        guard let top = marks.map(\.minY).min(), let bottom = marks.map(\.maxY).max(), bottom > top else { return nil }
        let ns = page.text as NSString
        for m in re.matches(in: page.text, range: NSRange(location: 0, length: ns.length)) {
            guard m.range.location < page.boxes.count, let n = numeral(ns.substring(with: m.range(at: 1))), n > 0, n <= 40
            else { continue }
            let y = page.boxes[m.range.location].midY
            if y < top + (bottom - top) * 0.15 || y > bottom - (bottom - top) * 0.06 { return lessonName(n) }
        }
        return nil
    }

    /// 第五課 → 5.
    static func lessonNumber(_ lesson: String?) -> Int? {
        guard let lesson else { return nil }
        return split(lesson).lesson.flatMap { l in
            numeral(String(l.dropFirst().dropLast()))
        }
    }

    static func lessonName(_ n: Int) -> String { "第" + chineseNumeral(n) + "課" }  // l10n-ignore

    /// The lesson after this one (第四課 → 第五課).
    static func nextLesson(_ lesson: String?) -> String? {
        lessonNumber(lesson).map { lessonName($0 + 1) }
    }

    /// Where a section's lesson goes in the book: words under no lesson first (a book read before lessons were kept).
    static func lessonRank(_ section: String?) -> Int { lessonNumber(split(section).lesson) ?? 0 }

    /// The lessons of a book's numbered words read without them (owner 2026-12-06: 5-1's 第四課 and 第五課 were mixed —
    /// 引言 01 刪減, 01 代理孕母, 02 鬥牛, 02 案例…). In the order the words were added, a part's number seen again starts
    /// another lesson; each run of words is named by the lessons known in it (a page's running head, `known`), else by
    /// the run before or after it (第四課 before 第五課). Answers the new section of each word it can name; a run no
    /// lesson can be told for keeps what it had.
    static func lessons(of entries: [Book.Entry], known: [String: String]) -> [String: String] {
        let numbered = entries.filter { $0.number != nil }.sorted { $0.position < $1.position }
        guard !numbered.isEmpty else { return [:] }
        // Runs: a new one where a part's number comes again, or where a known lesson changes.
        var runs: [[Book.Entry]] = []
        var keys: Set<String> = []
        var runLesson: String?
        for e in numbered {
            let (had, part) = split(e.section)
            let lesson = had ?? known[e.stickerId]
            let key = "\(part ?? "")#\(e.number ?? 0)"
            let other = lesson != nil && runLesson != nil && lesson != runLesson
            // A part starting again (its 01–03 seen already) — not a later number read twice in two spellings.
            let again = keys.contains(key) && (e.number ?? 0) <= 3
            if runs.isEmpty || again || other {
                runs.append([])
                keys = []
                runLesson = nil
            }
            runs[runs.count - 1].append(e)
            keys.insert(key)
            if let lesson, runLesson == nil { runLesson = lesson }
        }
        guard runs.count > 1 || numbered.contains(where: { split($0.section).lesson != nil || known[$0.stickerId] != nil }) else {
            return [:]
        }
        // Each run's lesson: the most common one known in it.
        var names: [Int?] = runs.map { run in
            let named = run.compactMap { split($0.section).lesson ?? known[$0.stickerId] }
            return Dictionary(grouping: named, by: { $0 }).max { $0.value.count < $1.value.count }.flatMap { lessonNumber($0.key) }
        }
        // Runs with none: from their neighbours (the one before + 1, or the one after - 1).
        for _ in 0..<runs.count {
            for i in names.indices where names[i] == nil {
                if i > 0, let p = names[i - 1] { names[i] = p + 1 } else if i + 1 < names.count, let n = names[i + 1], n > 1 { names[i] = n - 1 }
            }
        }
        var out: [String: String] = [:]
        for (i, run) in runs.enumerated() {
            guard let n = names[i] else { continue }
            let lesson = lessonName(n)
            for e in run {
                let (had, part) = split(e.section)
                guard had != lesson, let section = joined(lesson: lesson, part: part) else { continue }
                out[e.stickerId] = section
            }
        }
        return out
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
