import Foundation

// The course (owner 2026-12-09〜10, `docs/evolution/mtc-course.md`): MTC's class rebuilt in 学習 — Level 1–6, each in
// volumes (1-1, 1-2, 1-3; Levels 5 and 6 in two), each volume in lessons, each lesson in steps: 単語 → 文法 → 本文 → 作文
// → 課のテスト. A step's quiz passed opens the next step, a lesson's test passed opens the next lesson, a level's test
// (the whole level) passed opens the next level (「単語→文法みたいに次に進むには毎回テストがあって、課ごとのテストをクリア
// したら次の課のロックが解除されて、レベル5が終わったらそのレベル五の範囲の中からテストがあって、合格したらレベル6に進める」).
//
// The textbook's material is the owner's alone (「権利の問題があるから私だけにしてほしい」): it is read from rows only its
// owner can read (`course_items`), never from the app's bundle.

/// A place in the course: Level › its volume (part) › lesson.
nonisolated struct CoursePlace: Hashable, Comparable, Sendable, Codable {
    let level: Int
    let part: Int
    let lesson: Int

    static func < (a: CoursePlace, b: CoursePlace) -> Bool {
        (a.level, a.part, a.lesson) < (b.level, b.part, b.lesson)
    }

    /// 「1-1」: the volume's name in 當代中文課程.
    var volume: String { "\(level)-\(part)" }

    /// How many volumes a Level has: three up to Level 4, two for Levels 5 and 6 (owner 2026-12-10).
    static func parts(of level: Int) -> Int { level >= 5 ? 2 : 3 }
}

/// A lesson's steps, in the class's order.
nonisolated enum CourseStep: String, CaseIterable, Codable, Sendable {
    case words
    case grammar
    case passage
    case writing
    case lessonTest = "lesson_test"

    var title: String {
        switch self {
        case .words: L("課の段：単語")
        case .grammar: L("文法")
        case .passage: L("本文")
        case .writing: L("作文")
        case .lessonTest: L("課のテスト")
        }
    }

    var icon: String {
        switch self {
        case .words: "character.book.closed.fill"
        case .grammar: "square.stack.3d.up.fill"
        case .passage: "text.bubble.fill"
        case .writing: "pencil.line"
        case .lessonTest: "checkmark.seal.fill"
        }
    }
}

/// One word of a lesson's list as it came from the page: its printed number in its list (生詞一 01…), the characters,
/// the reading, the meaning in the owner's language, and the list.
nonisolated struct CourseWord: Codable, Equatable, Sendable {
    let no: Int
    let word: String
    let pinyin: String
    let gloss: String
    /// 生詞一, 生詞二 (the list it is printed in).
    let group: String
    /// A name (陳月美) or a dialogue's person: known for the ledger, kept out of the wordbook's study.
    var name: Bool? = nil
}

/// What the page brought, before the app made it into the lesson.
nonisolated struct CourseSource: Decodable, Equatable, Sendable {
    /// A lesson's title and topic (`lesson`).
    var title: String?
    var topic: String?
    /// The lesson's word lists (`words`).
    var words: [CourseWord]?
    /// A grammar point's pattern and, in a few words, what it does (`grammar`).
    var pattern: String?
    var about: String?
    /// A dialogue's lines (`passage`).
    var lines: [String]?
}

/// Where a lesson's words went: the volume's wordbook and the lesson's words in it.
nonisolated struct CourseBookRef: Codable, Equatable, Sendable {
    let bookId: String
    let stickerIds: [String]
}

/// One row of the course (`course_items`).
nonisolated struct CourseItem: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let level: Int
    let part: Int
    let lesson: Int
    let kind: String
    let key: String
    let position: Int
    let status: String
    let source: CourseSource?
    /// `words`, once made: the wordbook and its words.
    let book: CourseBookRef?
    /// `grammar`, once written: the point (the same shape as the app's own grammar pages).
    let point: GrammarPoint?

    var place: CoursePlace { CoursePlace(level: level, part: part, lesson: lesson) }
    var isReady: Bool { status == "ready" }

    enum CodingKeys: String, CodingKey { case id, level, part, lesson, kind, key, position, status, source, body }

    init(id: String, place: CoursePlace, kind: String, key: String, position: Int = 0, status: String = "ready",
         source: CourseSource? = nil, book: CourseBookRef? = nil, point: GrammarPoint? = nil) {
        self.id = id
        level = place.level
        part = place.part
        lesson = place.lesson
        self.kind = kind
        self.key = key
        self.position = position
        self.status = status
        self.source = source
        self.book = book
        self.point = point
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        level = try c.decode(Int.self, forKey: .level)
        part = try c.decode(Int.self, forKey: .part)
        lesson = try c.decode(Int.self, forKey: .lesson)
        kind = try c.decode(String.self, forKey: .kind)
        key = try c.decode(String.self, forKey: .key)
        position = (try? c.decodeIfPresent(Int.self, forKey: .position)) ?? 0
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
        source = try? c.decodeIfPresent(CourseSource.self, forKey: .source)
        book = kind == "words" ? (try? c.decodeIfPresent(CourseBookRef.self, forKey: .body)) : nil
        point = kind == "grammar" ? (try? c.decodeIfPresent(GrammarPoint.self, forKey: .body)) : nil
    }

    static func == (a: CourseItem, b: CourseItem) -> Bool {
        a.id == b.id && a.status == b.status && a.book == b.book && a.point?.id == b.point?.id && a.source == b.source
    }
}

/// One try at a step (`course_attempts`): its score and whether it passed. `unlock` is a lesson opened early.
nonisolated struct CourseAttempt: Decodable, Equatable, Sendable {
    let level: Int
    let part: Int
    let lesson: Int
    let step: String
    let score: Int?
    let passed: Bool
    let createdAt: Date?

    enum CodingKeys: String, CodingKey { case level, part, lesson, step, score, passed, createdAt = "created_at" }

    var place: CoursePlace { CoursePlace(level: level, part: part, lesson: lesson) }
}

/// A lesson as the app shows it: its title and the material each step has.
nonisolated struct CourseLesson: Identifiable, Equatable, Sendable {
    let place: CoursePlace
    var title: String
    var topic: String
    var words: CourseItem?
    var grammar: [CourseItem]
    var passages: [CourseItem]

    var id: CoursePlace { place }

    /// A lesson of the learner's own photographed textbook (撮った 5-1 の単語帳, owner 2026-12-10): the class decides
    /// its order, so it is always open — the class is where the learner is.
    var fromBook: Bool { words?.id.hasPrefix(Self.bookPrefix) ?? false }

    static let bookPrefix = "book:"

    /// The words of each lesson in the learner's MTC volume books (「當代中文課程 5-1」), as the course's rows: the book's
    /// entries by the lesson their part names (「第五課 引言」 → 5), each lesson's words a `words` row on that book.
    /// A lesson the course already has words for (the pages sent, `course_items`) keeps its own. Entries with no lesson
    /// stay in the book (its page, from the volume's heading). Pure: tested in `CourseTests`.
    static func bookItems(_ books: [Book], besides items: [CourseItem]) -> [CourseItem] {
        let taken = Set(items.filter { $0.kind == "words" }.map(\.place))
        var out: [CourseItem] = []
        var seen: Set<CoursePlace> = []
        for book in books {
            guard let volume = book.courseVolume else { continue }
            var byLesson: [Int: [String]] = [:]
            for e in book.ordered {
                guard let n = BookOrder.lessonNumber(BookOrder.split(e.section).lesson), n > 0 else { continue }
                if !(byLesson[n]?.contains(e.stickerId) ?? false) { byLesson[n, default: []].append(e.stickerId) }
            }
            for (n, ids) in byLesson.sorted(by: { $0.key < $1.key }) {
                let place = CoursePlace(level: volume.level, part: volume.part, lesson: n)
                guard !taken.contains(place), !seen.contains(place) else { continue }
                seen.insert(place)
                out.append(CourseItem(id: "\(bookPrefix)\(book.id):\(n)", place: place, kind: "words", key: "L\(n)",
                                      book: CourseBookRef(bookId: book.id, stickerIds: ids)))
            }
        }
        return out
    }

    /// The steps this lesson shows: the ones with material, then 作文 and 課のテスト (every lesson has them).
    var steps: [CourseStep] {
        CourseStep.allCases.filter { step in
            switch step {
            case .words: words != nil
            case .grammar: !grammar.isEmpty
            case .passage: !passages.isEmpty
            case .writing, .lessonTest: true
            }
        }
    }

    /// The lessons in the course's rows, in order.
    static func lessons(_ items: [CourseItem]) -> [CourseLesson] {
        var byPlace: [CoursePlace: CourseLesson] = [:]
        for item in items where item.lesson > 0 {
            var l = byPlace[item.place] ?? CourseLesson(place: item.place, title: "", topic: "", words: nil, grammar: [], passages: [])
            switch item.kind {
            case "lesson":
                l.title = item.source?.title ?? l.title
                l.topic = item.source?.topic ?? l.topic
            case "words": l.words = item
            case "grammar": l.grammar.append(item)
            case "passage": l.passages.append(item)
            default: break
            }
            byPlace[item.place] = l
        }
        return byPlace.values.map { l in
            var l = l
            l.grammar.sort { ($0.position, $0.key) < ($1.position, $1.key) }
            l.passages.sort { ($0.position, $0.key) < ($1.position, $1.key) }
            return l
        }.sorted { $0.place < $1.place }
    }
}

/// One volume of the course (當代中文課程 1-1) with the lessons the material came for.
nonisolated struct CourseVolume: Identifiable, Equatable, Sendable {
    let level: Int
    let part: Int
    var lessons: [CourseLesson]

    var id: String { "\(level)-\(part)" }

    static func volumes(_ lessons: [CourseLesson]) -> [CourseVolume] {
        var out: [CourseVolume] = []
        for l in lessons {
            if let last = out.last, last.level == l.place.level, last.part == l.place.part {
                out[out.count - 1].lessons.append(l)
            } else {
                out.append(CourseVolume(level: l.place.level, part: l.place.part, lessons: [l]))
            }
        }
        return out
    }
}

/// Which steps, lessons and levels are open, from the tries kept (pure: tested in `CourseProgressTests`).
nonisolated struct CourseProgress: Sendable {
    /// A step's quiz passes at 80% (Claude's proposal, 2026-12-10).
    static let passMark = 80

    struct Key: Hashable, Sendable {
        let place: CoursePlace
        let step: String
    }

    let lessons: [CourseLesson]
    /// The steps with a quiz in the app now: they hold the way. The others are shown and, when their screen is built,
    /// studied, but do not hold the way.
    let available: Set<CourseStep>
    /// Whether the app has a level test yet (until then a level is cleared when its lessons are).
    let hasLevelTest: Bool
    private let passed: Set<Key>
    private let unlocked: Set<CoursePlace>
    private let levelsPassed: Set<Int>
    private let best: [Key: Int]

    init(lessons: [CourseLesson], attempts: [CourseAttempt], available: Set<CourseStep>, hasLevelTest: Bool = false) {
        self.lessons = lessons
        self.available = available
        self.hasLevelTest = hasLevelTest
        var passed: Set<Key> = []
        var unlocked: Set<CoursePlace> = []
        var levels: Set<Int> = []
        var best: [Key: Int] = [:]
        for a in attempts {
            let key = Key(place: a.place, step: a.step)
            if let s = a.score { best[key] = max(best[key] ?? 0, s) }
            guard a.passed else { continue }
            switch a.step {
            case "unlock": unlocked.insert(a.place)
            case "level_test": levels.insert(a.level)
            default: passed.insert(key)
            }
        }
        self.passed = passed
        self.unlocked = unlocked
        self.levelsPassed = levels
        self.best = best
    }

    /// The steps that hold the way in a lesson: shown, with their quiz.
    func activeSteps(_ lesson: CourseLesson) -> [CourseStep] {
        lesson.steps.filter { holdsWay($0, in: lesson) }
    }

    /// Whether a step holds the way in this lesson: its quiz is in the app and the lesson has what the quiz is made
    /// from. The grammar quiz is made from the written grammar pages, so until one is written (the server writes them)
    /// grammar can be studied but holds nothing — a quiz that cannot be made never locks the way.
    func holdsWay(_ step: CourseStep, in lesson: CourseLesson) -> Bool {
        guard available.contains(step) else { return false }
        if step == .grammar { return lesson.grammar.contains { $0.point != nil } }
        return true
    }

    func hasPassed(_ step: CourseStep, at place: CoursePlace) -> Bool {
        passed.contains(Key(place: place, step: step.rawValue))
    }

    func bestScore(_ step: CourseStep, at place: CoursePlace) -> Int? {
        best[Key(place: place, step: step.rawValue)]
    }

    func isUnlockedEarly(_ place: CoursePlace) -> Bool { unlocked.contains(place) }

    /// A lesson is cleared by its test, or — until the app has lesson tests — by passing every step it can run.
    func isCleared(_ lesson: CourseLesson) -> Bool {
        if available.contains(.lessonTest) { return hasPassed(.lessonTest, at: lesson.place) }
        let steps = activeSteps(lesson)
        return !steps.isEmpty && steps.allSatisfy { hasPassed($0, at: lesson.place) }
    }

    /// A level is cleared by its test, or — until the app has level tests — when every lesson in it is.
    func isLevelCleared(_ level: Int) -> Bool {
        if levelsPassed.contains(level) { return true }
        if hasLevelTest { return false }
        let inLevel = lessons.filter { $0.place.level == level }
        return !inLevel.isEmpty && inLevel.allSatisfy(isCleared)
    }

    /// The first lesson the material came for is open; each next one opens when the one before is cleared (and, at a
    /// new Level, when the Level before is), or when opened early.
    func isOpen(_ lesson: CourseLesson) -> Bool {
        guard let i = lessons.firstIndex(where: { $0.place == lesson.place }) else { return false }
        if i == 0 || lesson.fromBook || unlocked.contains(lesson.place) { return true }
        let before = lessons[i - 1]
        guard isCleared(before) else { return false }
        if before.place.level < lesson.place.level { return isLevelCleared(before.place.level) }
        return true
    }

    /// A step is open in an open lesson once every step before it that has a quiz has passed (a step without its quiz
    /// yet can be studied but does not hold the way).
    func isOpen(_ step: CourseStep, in lesson: CourseLesson) -> Bool {
        guard isOpen(lesson) else { return false }
        for s in lesson.steps {
            if s == step { return true }
            if holdsWay(s, in: lesson) && !hasPassed(s, at: lesson.place) { return false }
        }
        return false
    }

    /// つづきから: the lesson the class is at — the latest lesson of the learner's own photographed textbook not
    /// cleared — else the first open lesson not cleared; and its first step not passed.
    var next: (lesson: CourseLesson, step: CourseStep)? {
        for l in lessons.reversed() where l.fromBook && !isCleared(l) {
            if let s = activeSteps(l).first(where: { !hasPassed($0, at: l.place) }) { return (l, s) }
        }
        for l in lessons where isOpen(l) && !isCleared(l) {
            if let s = activeSteps(l).first(where: { !hasPassed($0, at: l.place) }) { return (l, s) }
        }
        return nil
    }

    /// How far the lesson has come: its runnable steps passed, out of them.
    func done(_ lesson: CourseLesson) -> (passed: Int, of: Int) {
        let steps = activeSteps(lesson)
        return (steps.filter { hasPassed($0, at: lesson.place) }.count, steps.count)
    }
}
