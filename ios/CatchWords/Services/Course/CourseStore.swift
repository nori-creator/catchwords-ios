import Foundation

/// The course's rows for this account (`course_items`, `course_attempts`; owner-only) and what the app makes of them.
///
/// Pages the owner sends are read and put in as rows to be made (`pending`); opening 学習 makes them: a lesson's words go
/// into the volume's wordbook through the camera's own way of adding words (`addBookWords`), each with its printed number
/// and its list (「第一課 生詞一」), so the wordbook's 予習・復習 work on them as they are.
@MainActor @Observable
final class CourseStore {
    static let shared = CourseStore()

    private(set) var items: [CourseItem] = []
    private(set) var attempts: [CourseAttempt] = []
    private(set) var hasLoaded = false
    /// A lesson's words are being put into the wordbook now.
    private(set) var making: Set<String> = []
    @ObservationIgnored private var loadedFor: String?
    @ObservationIgnored private var loading = false

    /// The steps whose screens are built (the others are shown as 準備中).
    static let built: Set<CourseStep> = [.words, .grammar]
    /// The steps with their quiz so far: they hold the way (the others are studied but do not, until theirs come).
    static let available: Set<CourseStep> = [.words, .grammar]

    /// The lessons of the learner's own MTC volume books (撮った「當代中文課程 5-1」): their words as the course's rows,
    /// made on the device from the books (`CourseLesson.bookItems`), never written to `course_items`.
    private(set) var bookItems: [CourseItem] = []

    var lessons: [CourseLesson] { CourseLesson.lessons(items + bookItems) }

    /// Takes the MTC volumes among the learner's books into the course (owner 2026-12-10: 「スキャンした5-1の単語帳は
    /// コースに統合して」), and marks a volume found by its name on the book, so the course's own pages of that volume
    /// go into the same book (`volumeBook`).
    func adopt(_ books: [Book]) {
        let made = CourseLesson.bookItems(books, besides: items)
        if made != bookItems { bookItems = made }
        #if DEBUG
        if isPreview { return }
        #endif
        for book in books where book.courseLevel == nil {
            guard let v = book.courseVolume, !marked.contains(book.id) else { continue }
            marked.insert(book.id)
            Task {
                _ = try? await SupabaseClient.shared.rest("PATCH", "books?id=eq.\(book.id)",
                                                          body: ["course_level": v.level, "course_part": v.part],
                                                          prefer: "return=minimal")
            }
        }
    }
    @ObservationIgnored private var marked: Set<String> = []

    var progress: CourseProgress {
        CourseProgress(lessons: lessons, attempts: attempts, available: Self.available)
    }

    /// The volumes the course has material for, in order (1-1, 1-2…), each with its lessons.
    var volumes: [CourseVolume] { CourseVolume.volumes(lessons) }

    func lesson(_ place: CoursePlace) -> CourseLesson? { lessons.first { $0.place == place } }

    // MARK: Read

    func load(force: Bool = false) async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard StudyFeature.enabled else { return }
        let uid = SupabaseClient.shared.userId
        if loadedFor != uid {
            items = []
            attempts = []
            hasLoaded = false
        }
        guard let uid, force || !hasLoaded, !loading else { return }
        loading = true
        defer { loading = false }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            return Self.date(s) ?? Date.distantPast
        }
        if let rows = try? await SupabaseClient.shared.restAll(
            "course_items?select=id,level,part,lesson,kind,key,position,status,source,body&order=level,part,lesson,position,id",
            as: CourseItem.self, decoder: decoder) {
            items = rows
        }
        if let data = try? await SupabaseClient.shared.rest(
            "GET", "course_attempts?select=level,part,lesson,step,score,passed,created_at&order=created_at.desc&limit=5000"),
           let rows = try? decoder.decode([CourseAttempt].self, from: data) {
            attempts = rows
        }
        loadedFor = uid
        hasLoaded = true
    }

    nonisolated private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    // MARK: Make the pages' material

    /// Every lesson's words still to be put in the wordbook, one lesson after another (oldest first).
    func makePending(books: BookStore, dex: DexStore) async {
        #if DEBUG
        if isPreview { return }
        #endif
        let pending = items.filter { $0.kind == "words" && !$0.isReady && !(($0.source?.words ?? []).isEmpty) }
        guard !pending.isEmpty else { return }
        for item in pending where !making.contains(item.id) {
            making.insert(item.id)
            defer { making.remove(item.id) }
            guard let made = await makeWords(item) else { continue }
            if let i = items.firstIndex(where: { $0.id == item.id }) {
                items[i] = CourseItem(id: item.id, place: item.place, kind: item.kind, key: item.key, position: item.position,
                                      status: "ready", source: item.source, book: made)
            }
            dex.fillBookWords(made.stickerIds)
        }
        await books.load(force: true)
    }

    /// A lesson's words into the volume's wordbook (made the first time, 「當代中文課程 1-1」), numbered in their lists.
    /// Names and the dialogues' people stay out of the wordbook (they are in the ledger of known words).
    private func makeWords(_ item: CourseItem) async -> CourseBookRef? {
        let words = (item.source?.words ?? []).filter { $0.name != true }
        guard !words.isEmpty, let uid = SupabaseClient.shared.userId else { return nil }
        let bookId = await volumeBook(level: item.level, part: item.part)
        let title = Self.volumeTitle(level: item.level, part: item.part)
        let rows: [[String: Any]] = words.map {
            ["headword": $0.word, "pinyin": $0.pinyin, "reading_zhuyin": "", "meaning": $0.gloss.isEmpty ? $0.word : $0.gloss]
        }
        // A word printed again in a later list (好, 要…) keeps the number and list it was first given.
        let numberedBefore = Set(await BookStore.numberedEntries(bookId).map(\.stickerId))
        var stickers: [String] = []
        var numbers: [String: (number: Int, section: String?)] = [:]
        for start in stride(from: 0, to: rows.count, by: PageWordsAPI.addBatch) {
            let end = min(start + PageWordsAPI.addBatch, rows.count)
            let part = Array(rows[start..<end])
            guard let got = try? await NativeAPI.call("addBookWords", [
                "book": ["id": bookId, "title": title], "targetLanguage": NativeAPI.targetLanguage, "words": part,
            ], as: PageWordsAPI.Added.self, timeout: 90, asUser: uid) else { return nil }
            // Matched by headword, not by place: the answer need not list the words in the order they were sent.
            let byHead = Dictionary(got.entries.map { ($0.headword, $0.stickerId) }, uniquingKeysWith: { a, _ in a })
            for w in words[start..<end] {
                guard let sticker = byHead[w.word] else { continue }
                if !stickers.contains(sticker) { stickers.append(sticker) }
                guard numbers[sticker] == nil, !numberedBefore.contains(sticker) else { continue }
                numbers[sticker] = (w.no, Self.section(lesson: item.lesson, group: w.group))
            }
        }
        await BookStore.saveNumbers(bookId, numbers)
        _ = try? await SupabaseClient.shared.rest("PATCH", "books?id=eq.\(bookId)",
                                                  body: ["course_level": item.level, "course_part": item.part],
                                                  prefer: "return=minimal")
        let made = CourseBookRef(bookId: bookId, stickerIds: stickers)
        let body: [String: Any] = ["status": "ready", "body": ["bookId": bookId, "stickerIds": stickers],
                                   "updated_at": ISO8601DateFormatter().string(from: Date())]
        _ = try? await SupabaseClient.shared.rest("PATCH", "course_items?id=eq.\(item.id)", body: body, prefer: "return=minimal")
        return made
    }

    /// The volume's wordbook: the one already marked for it, or a new id (the server makes the book with it).
    private func volumeBook(level: Int, part: Int) async -> String {
        struct Row: Decodable { let id: String }
        if let data = try? await SupabaseClient.shared.rest(
            "GET", "books?course_level=eq.\(level)&course_part=eq.\(part)&select=id&order=created_at&limit=1"),
           let id = (try? JSONDecoder().decode([Row].self, from: data))?.first?.id {
            return id
        }
        // A lesson of the same volume made earlier in this pass (its book not marked yet): its book.
        if let id = items.first(where: { $0.kind == "words" && $0.level == level && $0.part == part && $0.book != nil })?.book?.bookId {
            return id
        }
        return UUID().uuidString.lowercased()
    }

    /// 「當代中文課程 1-1」, the volume's wordbook.
    static func volumeTitle(level: Int, part: Int) -> String {
        "當代中文課程 \(level)-\(part)"  // l10n-ignore: the textbook's own name
    }

    /// The wordbook's part for a word: 「第一課 生詞一」 (its lesson, then its list).
    static func section(lesson: Int, group: String) -> String {
        "\(BookOrder.lessonName(lesson)) \(group)"
    }

    // MARK: Tries

    /// Keeps a step's try (its score and whether it passed) and opens what it opens.
    func record(_ step: CourseStep, at place: CoursePlace, score: Int, detail: [String: Any] = [:]) async {
        let passed = score >= CourseProgress.passMark
        attempts.insert(CourseAttempt(level: place.level, part: place.part, lesson: place.lesson, step: step.rawValue,
                                      score: score, passed: passed, createdAt: Date()), at: 0)
        var row: [String: Any] = ["level": place.level, "part": place.part, "lesson": place.lesson, "step": step.rawValue,
                                  "score": score, "passed": passed]
        if !detail.isEmpty { row["body"] = detail }
        _ = try? await SupabaseClient.shared.rest("POST", "course_attempts", body: row, prefer: "return=minimal")
    }

    /// A lesson opened before the one before it was cleared (the class went on ahead).
    func unlock(_ place: CoursePlace) async {
        attempts.insert(CourseAttempt(level: place.level, part: place.part, lesson: place.lesson, step: "unlock",
                                      score: nil, passed: true, createdAt: Date()), at: 0)
        let row: [String: Any] = ["level": place.level, "part": place.part, "lesson": place.lesson, "step": "unlock", "passed": true]
        _ = try? await SupabaseClient.shared.rest("POST", "course_attempts", body: row, prefer: "return=minimal")
    }

    // MARK: A lesson's words

    /// The lesson's words as a wordbook of their own: the volume's book with only this lesson's entries, so the
    /// wordbook's 予習・復習 run on them as they are.
    func lessonBook(_ lesson: CourseLesson, books: BookStore) -> Book? {
        guard let ref = lesson.words?.book, let book = books.book(ref.bookId) else { return nil }
        let ids = Set(ref.stickerIds)
        var copy = book
        copy.entries = book.entries.filter { ids.contains($0.stickerId) }
        copy.title = "\(Self.volumeTitle(level: lesson.place.level, part: lesson.place.part)) \(BookOrder.lessonName(lesson.place.lesson))"
        return copy.entries.isEmpty ? nil : copy
    }

    #if DEBUG
    /// Fixed rows for CI's pictures (`CoursePreview`): never read over, nothing made.
    @ObservationIgnored private var isPreview = false

    func preview(items: [CourseItem], attempts: [CourseAttempt]) {
        isPreview = true
        self.items = items
        self.attempts = attempts
        hasLoaded = true
    }
    #endif
}
