import Foundation

/// Which wordbook a photographed page goes into (owner 2026-12-06: 「毎回保存先の単語帳が、バラバラになってるから、デフォルトは
/// 一つ前使った単語帳にして、で、取った画像から単語帳の分類が判断できる場合は、新しくまたは過去のものに自動的にアジャスト」).
///
/// - The page's title (its running head as the phone read it, or as the AI read it) names a book already on the shelf:
///   that book. The running head is small and read with mistakes — 「| 當代中文課程 5-1 |」 came as 「1雷代中文課程 5-11」
///   (the bars as 1, 當 as 雷) — so the characters need only mostly agree, but the numbers must: 5-1 and 5-2 are two books.
/// - It names the same series with another number (當代中文課程 5-2 when the shelf has 5-1): a new book with that name.
/// - Anything else (no title, or a lesson's own title on the right-hand page): the book used last time.
/// - No book used yet: a new book, named after the title if there is one.
nonisolated enum BookMatch {
    enum Choice: Equatable {
        /// The title names this book on the shelf.
        case matched(String)
        /// The same series with another number: a new book with this name.
        case series(String)
        /// Nothing told: the book used last time.
        case last(String)
        /// No book used yet: a new book with this name.
        case new(String)

        /// The stronger of two choices read from two titles (the AI's and the phone's).
        var rank: Int {
            switch self {
            case .matched: 0
            case .series: 1
            case .last: 2
            case .new: 3
            }
        }
    }

    struct Shelf {
        let id: String
        let title: String
    }

    static func choose(title: String?, books: [Shelf], last: String?) -> Choice? {
        let read = clean(title ?? "")
        let lastBook = last.flatMap { id in books.first { $0.id == id } }
        guard !read.isEmpty, hanCount(read) >= 2 else {
            return lastBook.map { .last($0.id) }
        }
        let r = Parts(read)
        // The book whose title agrees best (most characters in common, then the longest number matched).
        var best: (id: String, score: Double)?
        var sameSeries = false
        for b in books {
            let p = Parts(clean(b.title))
            guard p.han.count >= 2 else { continue }
            let common = Double(lcs(r.han, p.han)) / Double(p.han.count)
            guard common >= 0.6 else { continue }
            if p.numbers.isEmpty, r.numbers.isEmpty {
                // Titles without numbers: nearly all their characters, both ways.
                let back = Double(lcs(r.han, p.han)) / Double(max(1, r.han.count))
                if common >= 0.8, back >= 0.6, common > (best?.score ?? 0) { best = (b.id, common) }
                continue
            }
            // A number of the book's on the page (「當代中文課程 5-2 第七課」 for a page headed 當代中文課程 5-2).
            let agreeing = p.numbers.filter { n in r.numbers.contains { agrees($0, n) } }
            if !agreeing.isEmpty {
                let score = common + Double(agreeing.joined().count) / 100
                if score > (best?.score ?? 0) { best = (b.id, score) }
            } else if !r.numbers.isEmpty, !p.numbers.isEmpty {
                sameSeries = true
            }
        }
        if let best { return .matched(best.id) }
        if sameSeries { return .series(read) }
        if let lastBook { return .last(lastBook.id) }
        return .new(read)
    }

    /// The choice for a page with these titles (the AI's and the phone's): the strongest of each title's.
    static func choose(titles: [String], books: [Shelf], last: String?) -> Choice? {
        let all = titles.isEmpty ? [choose(title: nil, books: books, last: last)]
            : titles.map { choose(title: $0, books: books, last: last) }
        return all.compactMap { $0 }.min { $0.rank < $1.rank }
    }

    /// A read number agrees with the book's when it is the same, or has a bar read as 1 on either side (5-11 for 5-1).
    static func agrees(_ read: String, _ book: String) -> Bool {
        read == book || read == book + "1" || read == "1" + book
    }

    /// The title without the bars and brackets round a running head, its spaces made one, half-width digits.
    static func clean(_ s: String) -> String {
        var t = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        t = t.replacingOccurrences(of: "[|｜丨「」『』【】\\[\\]()（）]", with: " ", options: .regularExpression)  // l10n-ignore
        // A bar read as 1, l or I where it touches a character (「1雷代」): not part of the name.
        t = t.replacingOccurrences(of: "^[1lI](?=\\p{Han})", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?<=\\p{Han})[1lI]$", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+[lI]$|^[lI]\\s+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func hanCount(_ s: String) -> Int {
        s.unicodeScalars.filter { $0.properties.isIdeographic }.count
    }

    /// A title's characters and its numbers: digits (5-1, 2.3) and lessons in characters (第七課).
    struct Parts {
        let han: [Character]
        let numbers: [String]

        init(_ s: String) {
            var numbers: [String] = []
            var rest = s
            for pattern in ["第[一二三四五六七八九十百零〇0-9]+[課课冊册單单元回]", "[0-9]+(?:[-‐–—.・][0-9]+)*"] {  // l10n-ignore
                let re = try? NSRegularExpression(pattern: pattern)
                let ns = rest as NSString
                for m in re?.matches(in: rest, range: NSRange(location: 0, length: ns.length)) ?? [] {
                    numbers.append(ns.substring(with: m.range).replacingOccurrences(of: "[‐–—・]", with: "-", options: .regularExpression))
                }
                rest = re?.stringByReplacingMatches(in: rest, range: NSRange(location: 0, length: ns.length), withTemplate: " ") ?? rest
            }
            self.han = rest.filter { $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } }
            self.numbers = numbers
        }
    }

    /// The longest common run of characters in order (not necessarily side by side).
    static func lcs(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var cur = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() {
                cur[j + 1] = x == y ? prev[j] + 1 : max(prev[j + 1], cur[j])
            }
            prev = cur
        }
        return prev[b.count]
    }
}
