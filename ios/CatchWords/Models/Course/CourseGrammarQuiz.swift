import Foundation

/// A lesson's grammar quiz (the 文法 step's 小テスト): ten questions made from the lesson's written grammar pages — no
/// AI is called, and every sentence in a page was already checked on the server to use only the words learned so far
/// (`known-check.ts`). Three kinds:
/// - `pick`: which sentence is right (a page's 間違えやすい所, its ✕ and ○);
/// - `order`: put an example back in order (its pattern words are tiles of their own, so the order asked is the
///   pattern's);
/// - `say`: say a sentence with the pattern from the drill's cue (passed on the pronunciation work's pass line and the
///   pattern's words heard in order — `DrillJudge`).
/// Where the phone cannot hear Chinese, `order` takes the place of `say`. 80% passes (`CourseProgress.passMark`).
nonisolated enum CourseGrammarQuiz {
    enum Kind: String, Sendable {
        case pick
        case order
        case say
    }

    struct Question: Identifiable, Equatable, Sendable {
        let id: Int
        let kind: Kind
        /// The page it comes from (its formula is shown above the question).
        let pointId: String
        /// The right sentence: the ○ (pick), the example without its last stop (order), the drill's model (say).
        let answer: String
        /// pick: the two sentences in the order shown. order: the tiles, shuffled.
        let choices: [String]
        /// order: the tiles in the right order.
        let tiles: [String]
        /// say: the cue (2–3 Chinese words). order: the meaning (the reader's language).
        let prompt: String
        /// pick: why the ✕ is wrong (the reader's language).
        let note: String
        /// say: the pattern's words that must be heard in order.
        let keys: [String]
    }

    static let size = 10

    /// The quiz on the lesson's written pages: the kinds spread over the pages in turn (each pattern asked), pick 3,
    /// order 3, say 4 — or pick 3, order 7 where the phone cannot hear Chinese. A kind a page has no material for is
    /// taken from another page, then from another kind.
    static func questions(_ points: [GrammarPoint], canSpeak: Bool, seed: UInt64, count: Int = size) -> [Question] {
        var rng = SeededRandom(seed: seed)
        var pools: [Kind: [Material]] = [.pick: [], .order: [], .say: []]
        for p in points {
            for m in p.mistakes where !m.wrong.isEmpty && !m.right.isEmpty && m.wrong != m.right {
                pools[.pick, default: []].append(Material(point: p, pick: m))
            }
            for e in p.examples {
                let t = tiles(e.zh, marks: e.marks)
                if t.count >= 3 { pools[.order, default: []].append(Material(point: p, order: e, tiles: t)) }
            }
            for it in p.drill.items where !it.zh.isEmpty && !it.cue.isEmpty {
                pools[.say, default: []].append(Material(point: p, say: it))
            }
        }
        // Each kind's material shuffled, then dealt one page at a time so every pattern comes up.
        for k in [Kind.pick, .order, .say] { pools[k] = spread(pools[k] ?? [], rng: &rng) }
        if !canSpeak { pools[.say] = [] }
        let plan: [Kind] = canSpeak
            ? Array(repeating: .pick, count: 3) + Array(repeating: .order, count: 3) + Array(repeating: .say, count: 4)
            : Array(repeating: .pick, count: 3) + Array(repeating: .order, count: 7)
        var used: [Kind: Int] = [:]
        var picked: [(Kind, Material)] = []
        for want in plan.prefix(count) {
            let order: [Kind] = [want] + [Kind.order, .pick, .say].filter { $0 != want }
            guard let k = order.first(where: { (used[$0] ?? 0) < (pools[$0]?.count ?? 0) }) else { break }
            picked.append((k, pools[k]![used[k] ?? 0]))
            used[k, default: 0] += 1
        }
        picked.shuffle(using: &rng)
        return picked.enumerated().map { i, entry in
            let (kind, m) = entry
            switch kind {
            case .pick:
                let both = [m.right, m.wrong].shuffled(using: &rng)
                return Question(id: i, kind: .pick, pointId: m.point.id, answer: m.right, choices: both, tiles: [],
                                prompt: "", note: m.note, keys: [])
            case .order:
                var shown = m.tiles.shuffled(using: &rng)
                // Never hand the tiles over already in order.
                if shown == m.tiles, shown.count > 1 { shown.swapAt(0, shown.count - 1) }
                return Question(id: i, kind: .order, pointId: m.point.id, answer: m.tiles.joined(), choices: shown,
                                tiles: m.tiles, prompt: m.note, note: "", keys: [])
            case .say:
                return Question(id: i, kind: .say, pointId: m.point.id, answer: m.right, choices: [], tiles: [],
                                prompt: m.cue, note: "", keys: m.keys)
            }
        }
    }

    /// Whether the tiles put in this order make the sentence (two tiles with the same characters are the same).
    static func isRight(_ order: [String], _ q: Question) -> Bool {
        order.joined() == q.answer
    }

    /// An example cut into tiles: the pattern's words (its marks) each a tile, and the stretches between them; a comma
    /// stays with the tile before it, the last stop is left out. Fewer than 3 tiles is no question.
    static func tiles(_ zh: String, marks: [String]) -> [String] {
        var text = zh.trimmingCharacters(in: .whitespaces)
        while let last = text.last, "。！？!?.".contains(last) { text.removeLast() }  // l10n-ignore
        var out: [String] = []
        var rest = Substring(text)
        for mark in marks where !mark.isEmpty {
            guard let r = rest.range(of: mark) else { continue }
            let before = rest[rest.startIndex..<r.lowerBound]
            if !before.isEmpty { out.append(String(before)) }
            out.append(String(rest[r]))
            rest = rest[r.upperBound...]
        }
        if !rest.isEmpty { out.append(String(rest)) }
        // A comma (or a pause mark) begins no tile: it goes with the one before.
        var joined: [String] = []
        for t in out {
            var piece = t
            while let first = piece.first, "，,、；;：:".contains(first) {  // l10n-ignore
                if joined.isEmpty { break }
                joined[joined.count - 1].append(first)
                piece.removeFirst()
            }
            if !piece.trimmingCharacters(in: .whitespaces).isEmpty { joined.append(piece) }
        }
        return joined
    }

    static func score(correct: Int, total: Int) -> Int {
        CourseQuiz.score(correct: correct, total: total)
    }

    // MARK: - Material

    private struct Material {
        let point: GrammarPoint
        let right: String
        let wrong: String
        let note: String
        let tiles: [String]
        let cue: String
        let keys: [String]

        init(point: GrammarPoint, pick m: GrammarMistake) {
            self.point = point
            right = m.right
            wrong = m.wrong
            note = m.why
            tiles = []
            cue = ""
            keys = []
        }

        init(point: GrammarPoint, order e: GrammarExample, tiles: [String]) {
            self.point = point
            right = e.zh
            wrong = ""
            note = e.meaning
            self.tiles = tiles
            cue = ""
            keys = []
        }

        init(point: GrammarPoint, say it: GrammarDrill.Item) {
            self.point = point
            right = it.zh
            wrong = ""
            note = ""
            tiles = []
            cue = it.cue
            keys = it.keys ?? point.keys
        }
    }

    /// The material shuffled, then dealt page by page (the first of each page, then the second of each…), so a short
    /// quiz still asks every pattern.
    private static func spread(_ items: [Material], rng: inout SeededRandom) -> [Material] {
        var byPage: [String: [Material]] = [:]
        var pages: [String] = []
        for m in items.shuffled(using: &rng) {
            if byPage[m.point.id] == nil { pages.append(m.point.id) }
            byPage[m.point.id, default: []].append(m)
        }
        var out: [Material] = []
        var round = 0
        while out.count < items.count {
            for p in pages where byPage[p]!.count > round { out.append(byPage[p]![round]) }
            round += 1
        }
        return out
    }
}
