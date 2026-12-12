import Foundation

/// One round of the wordbook review (③, owner 2026-11-29): up to 10 questions from one book or all of them — the words
/// due first, then today's new words — each in the form of its stage (`BookQuizPlan`). Graded like any review
/// (`gradeReview`), so the intervals and the memory curve are the app's own. A wrong answer comes back three questions
/// later one stage easier.
@Observable
final class BookQuizModel {
    enum Phase: Equatable {
        case loading
        /// Nothing to ask now (`reason`: what to tell the learner).
        case empty(String)
        case asking
        case answered
        case finished
    }

    /// The answer to the question on screen.
    struct Outcome: Equatable {
        let correct: Bool
        /// 「記憶 81% → 100%」 (nil for a new word).
        let memoryBefore: Int?
        /// Days to the next review (nil: unknown, or wrong).
        var nextDays: Int?
        /// The grade could not be saved (the word stays due and comes again).
        var unsaved = false
    }

    let bookId: String?
    private(set) var phase: Phase = .loading
    private(set) var items: [BookQuizItem] = []
    private(set) var index = 0
    private(set) var outcome: Outcome?
    /// Each question's answer, in the order answered.
    private(set) var results: [(item: BookQuizItem, correct: Bool)] = []
    /// The four choices of each question (drawn once: the buttons never move while it is on screen).
    private(set) var choices: [String: [String]] = [:]
    /// 今は話せない: until when the spoken questions are done in the head (an hour).
    private(set) var silentUntil: Date?
    /// 今は書けない: until when the written questions are heard and chosen instead (an hour).
    private(set) var noWriteUntil: Date?
    /// 聽寫の練習 (a book's page): every question is the word written from its sound, and nothing is graded.
    let dictation: Bool

    @ObservationIgnored private let books: BookStore
    @ObservationIgnored private let dex: DexStore
    @ObservationIgnored private let minutes: Int
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var seed = Int.random(in: 0..<10_000)
    @ObservationIgnored private var started = Date()
    /// 言ってみよう: heard through the pronunciation work's pass line (`SpokenTurn`, owner 2026-12-07).
    @ObservationIgnored let speech = SpokenTurn()

    init(bookId: String?, books: BookStore, dex: DexStore, minutes: Int, dailyLimit: Int, dictation: Bool = false) {
        self.bookId = bookId
        self.dictation = dictation
        self.books = books
        self.dex = dex
        self.minutes = minutes
        self.limit = dailyLimit
        let until = UserDefaults.standard.double(forKey: Self.silentKey)
        if until > Date().timeIntervalSince1970 { silentUntil = Date(timeIntervalSince1970: until) }
        let noWrite = UserDefaults.standard.double(forKey: Self.noWriteKey)
        if noWrite > Date().timeIntervalSince1970 { noWriteUntil = Date(timeIntervalSince1970: noWrite) }
    }

    var current: BookQuizItem? { items.indices.contains(index) ? items[index] : nil }
    var total: Int { items.count }
    var correctCount: Int { results.filter { $0.correct }.count }
    var isSilent: Bool { (silentUntil ?? .distantPast) > Date() }
    var canSpeak: Bool { !isSilent && speech.isAvailable }
    var canWrite: Bool { (noWriteUntil ?? .distantPast) <= Date() }

    /// The books the round draws from.
    var scope: [Book] {
        if let bookId { return books.book(bookId).map { [$0] } ?? [] }
        return books.books
    }

    // MARK: Start

    func start() async {
        guard !isPreview else { return }
        phase = .loading
        let scope = self.scope
        let ids = scope.flatMap(\.stickerIds)
        await dex.loadBookWords(ids)
        // Words added since the reviews were read (the server makes their review rows when they are saved): read them
        // again, or their answers could not be graded (no review id) and the same words would come back.
        if ids.contains(where: { dex.reviews[$0] == nil }) { await dex.reloadReviews() }
        let words = Self.words(scope, dex: dex)
        await WordPictures.shared.load(words.map(\.headword))
        // The picture each question shows (owner 2026-12-10: 「画像も撮った画像ではなく画像生成のものにして」): words still
        // without one get theirs now, the book's order first (Pro and the developer only — `makeAll` checks).
        WordPictures.shared.makeAll(words.sorted { $0.order < $1.order }.map { w in
            WordPictures.Job(headword: w.headword, pinyin: dex.current(w.stickerId)?.word?.pinyin ?? "",
                             meaning: w.meaning.isEmpty ? w.headword : w.meaning, sentence: nil)
        })
        if dictation {
            startDictation(words)
            return
        }
        let unseen = words.filter { !$0.reviewed }.count
        let exam = scope.compactMap(\.examDate).filter { $0 >= Calendar.current.startOfDay(for: Date()) }.min()
        let days = exam.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day ?? 0 }
        let today = await BookDay.counts(stickerIds: books.books.flatMap(\.stickerIds))
        await WritingLevels.sync()
        let newLeft = max(0, BookQuizPlan.newToday(minutes: minutes, unseen: unseen, daysToExam: days) - today.newStarted)
        let room = max(0, limit - today.done)
        let picked = BookQuizPlan.pick(words, newLeft: newLeft, limit: min(BookQuizPlan.roundSize, room))
        guard !picked.isEmpty else {
            if room == 0 {
                phase = .empty(L("今日の単語帳の復習は上限まで終わりました。"))
            } else if words.isEmpty {
                phase = .empty(L("この単語帳にはまだ言葉がありません。"))
            } else {
                phase = .empty(L("今は復習する言葉がありません。"))
            }
            return
        }
        seed = Int.random(in: 0..<10_000)
        items = BookQuizPlan.items(picked, canSpeak: canSpeak, canWrite: canWrite, seed: seed)
        index = 0
        results = []
        outcome = nil
        started = Date()
        prepareChoices()
        phase = .asking
    }

    /// 聽寫の練習: the book's words, the least written first, ten at a time, each written from its sound.
    private func startDictation(_ words: [BookQuizWord]) {
        guard !words.isEmpty else {
            phase = .empty(L("この単語帳にはまだ言葉がありません。"))
            return
        }
        let ranked = words.sorted {
            WritingLevels.level(word: $0.headword).rawValue < WritingLevels.level(word: $1.headword).rawValue
        }
        items = ranked.prefix(BookQuizPlan.roundSize).enumerated().map { i, w in
            BookQuizItem(id: "\(w.stickerId)-dictation-\(i)", word: w, stage: .write, kind: .write)
        }
        index = 0
        results = []
        outcome = nil
        started = Date()
        phase = .asking
    }

    /// The round's words as the planner sees them, in their books' order.
    static func words(_ books: [Book], dex: DexStore, now: Date = Date()) -> [BookQuizWord] {
        var seen: Set<String> = []
        var out: [BookQuizWord] = []
        for (b, book) in books.enumerated() {
            for e in book.entries where seen.insert(e.stickerId).inserted {
                guard let s = dex.current(e.stickerId), let w = s.word, !dex.bookWordsDeleted.contains(s.id) else { continue }
                let r = dex.reviews[s.id]
                let memory = r.map { MemoryMath.percent(intervalDays: $0.intervalDays, ease: $0.ease, last: $0.lastReviewedAt, now: now) }
                out.append(BookQuizWord(
                    stickerId: s.id, headword: w.headword, zhuyin: w.readingZhuyin ?? "",
                    meaning: ReaderLanguage.shown(w.meaningJa), sentence: w.exampleSentence,
                    intervalDays: r?.intervalDays ?? 0, reviewed: r?.lastReviewedAt != nil,
                    memory: r?.lastReviewedAt == nil ? nil : memory, dueAt: r?.dueAt,
                    order: b * 100_000 + e.position))
            }
        }
        return out
    }

    // MARK: Choices

    private func prepareChoices() {
        for item in items where choices[item.id] == nil { choices[item.id] = drawChoices(item) }
    }

    /// Wrong choices come from the same book first, then the other books, then the dex (owner 2026-11-28).
    private func drawChoices(_ item: BookQuizItem) -> [String] {
        let same = items.map(\.word) + Self.words(scope, dex: dex)
        let others = Self.words(books.books, dex: dex)
        let dexWords = dex.stickers.compactMap(\.word)
        let n = (abs(item.id.hashValue) &+ seed) % 9973
        switch item.kind {
        case .meaningToWord, .listenWord, .cloze:
            let pool = same.map(\.headword) + others.map(\.headword) + dexWords.map(\.headword)
            let wrong = BookQuizPlan.distractors(answer: item.word.headword, pool: pool, seed: n)
            return BookQuizPlan.rotate([item.word.headword] + wrong, by: n)
        case .listenMeaning:
            let pool = same.map(\.meaning) + others.map(\.meaning) + dexWords.map { ReaderLanguage.shown($0.meaningJa) }
            let wrong = BookQuizPlan.distractors(answer: item.word.meaning, pool: pool, seed: n)
            return BookQuizPlan.rotate([item.word.meaning] + wrong, by: n)
        case .order:
            return BookQuizPlan.rotate(OrderPieces.split(item.word.sentence ?? "", keeping: item.word.headword), by: n)
        case .tone, .say, .sayInHead, .write:
            return []
        }
    }

    // MARK: Answers

    func choose(_ choice: String) {
        guard phase == .asking, let item = current else { return }
        let right = item.kind == .listenMeaning ? item.word.meaning : item.word.headword
        Task { await grade(choice == right) }
    }

    func answerTones(_ tones: [Int]) {
        guard phase == .asking, let item = current else { return }
        Task { await grade(tones == Tones.of(zhuyin: item.word.zhuyin)) }
    }

    func answerOrder(_ pieces: [String]) {
        guard phase == .asking, let item = current else { return }
        let want = OrderPieces.bare(item.word.sentence ?? "")
        Task { await grade(OrderPieces.bare(pieces.joined()) == want) }
    }

    /// 言ってみよう: what the phone heard, on the pronunciation work's pass line (`SpokenTurn`, owner 2026-12-06:
    /// 「間違っているようだったらもう一回言わせる、また不合格にする」) — a pass is right (Hard after a miss), もう一度 stays
    /// on the question, three tries is wrong. A word longer than the pass line judges is matched on what was heard.
    func answerSpoken(_ heard: String) {
        guard phase == .asking, let item = current else { return }
        let pinyin = dex.current(item.word.stickerId)?.word?.pinyin ?? ""
        switch speech.step(said: SpeechCheck.matches(heard, expected: item.word.headword, pinyin: pinyin)) {
        case .next: Task { await grade(true, hard: speech.misses > 0) }
        case .again: Haptics.warning()
        case .wrong: Task { await grade(false) }
        }
    }

    /// The word written (④): right when its characters average two stars or more.
    func answerWritten(_ stars: [Int]) {
        guard phase == .asking, !stars.isEmpty else { return }
        let avg = Double(stars.reduce(0, +)) / Double(stars.count)
        Task { await grade(avg >= 2) }
    }

    /// 今は書けない: for an hour the written questions are heard and chosen instead (this round's too).
    func goNoWrite() {
        let until = Date().addingTimeInterval(3600)
        noWriteUntil = until
        UserDefaults.standard.set(until.timeIntervalSince1970, forKey: Self.noWriteKey)
        items = items.enumerated().map { i, item in
            guard i >= index, item.kind == .write, !dictation else { return item }
            return BookQuizItem(id: item.id, word: item.word, stage: item.stage, kind: .listenWord, again: item.again)
        }
        for item in items where choices[item.id] == nil { choices[item.id] = drawChoices(item) }
    }

    /// 心の中で言ってから、めくる: the learner's own mark after turning the card.
    func selfGrade(_ knew: Bool) {
        guard phase == .asking else { return }
        Task { await grade(knew) }
    }

    /// 今は話せない: for an hour the spoken questions are said in the head (this round's too).
    func goSilent() {
        let until = Date().addingTimeInterval(3600)
        silentUntil = until
        UserDefaults.standard.set(until.timeIntervalSince1970, forKey: Self.silentKey)
        speech.stop()
        items = items.enumerated().map { i, item in
            guard i >= index, item.kind == .say else { return item }
            return BookQuizItem(id: item.id, word: item.word, stage: item.stage, kind: .sayInHead, again: item.again)
        }
    }

    /// `hard`: right, after a try that was not (a spoken answer said on its second or third try).
    private func grade(_ correct: Bool, hard: Bool = false) async {
        guard phase == .asking, let item = current else { return }
        phase = .answered
        speech.stop()
        if correct { Haptics.success() } else { Haptics.warning() }
        let r = dex.reviews[item.word.stickerId]
        var result = Outcome(correct: correct, memoryBefore: item.word.memory, nextDays: nil)
        results.append((item, correct))
        if dictation {
            // 聽寫の練習 is practice: not graded, nothing asked again.
            outcome = result
            return
        }
        if !correct {
            // Three questions later, one stage easier.
            let again = BookQuizPlan.again(item, canSpeak: canSpeak, at: index)
            choices[again.id] = drawChoices(again)
            items.insert(again, at: min(items.count, index + 4))
        }
        outcome = result
        // A word asked again in the round is graded once (its first answer).
        guard !item.again else { return }
        guard let rid = r?.id else {
            // No review row yet (still being made): say it was not saved rather than drop it silently.
            result.unsaved = true
            if phase == .answered, current?.id == item.id { outcome = result }
            return
        }
        if !item.word.reviewed { BookDay.noteNew(item.word.stickerId) }
        BookDay.noteDone()
        struct Graded: Decodable {
            let intervalDays: Double?
            enum CodingKeys: String, CodingKey { case intervalDays = "interval_days" }
        }
        do {
            let g = try await NativeAPI.call("gradeReview", [
                "review_id": rid, "correct": correct, "blur_seen": false,
                "response_ms": Int(Date().timeIntervalSince(started) * 1000),
                "evidence": item.kind.isRecall ? "recall" : "choice",
                // Counted as a wordbook review (its daily count and the dex's are kept apart).
                "source": "book",
                "hard": correct && hard,
            ], as: Graded.self, timeout: 20)
            if correct { result.nextDays = g.intervalDays.map { max(1, Int($0.rounded())) } }
            await dex.reloadReviews()
        } catch {
            result.unsaved = true
        }
        if outcome?.correct == result.correct, phase == .answered, current?.id == item.id { outcome = result }
    }

    func next() {
        guard phase == .answered else { return }
        outcome = nil
        started = Date()
        if index + 1 < items.count {
            index += 1
            phase = .asking
        } else {
            phase = .finished
        }
    }

    /// 「もう10問」.
    func again() async {
        await start()
    }

    private static let silentKey = "bookQuiz.silentUntil"
    private static let noWriteKey = "bookQuiz.noWriteUntil"

    /// A fixed round for the UI previews: nothing is read or sent.
    @ObservationIgnored private var isPreview = false

    #if DEBUG
    static func preview(books: BookStore, dex: DexStore, items: [BookQuizItem], index: Int, answered: Bool? = nil,
                        finished: Bool = false, dictation: Bool = false) -> BookQuizModel {
        let m = BookQuizModel(bookId: "preview-book-0", books: books, dex: dex, minutes: 10, dailyLimit: 20,
                              dictation: dictation)
        m.isPreview = true
        m.items = items
        for it in items { m.choices[it.id] = m.drawChoices(it) }
        m.index = index
        m.results = items.prefix(index).map { (item: $0, correct: true) }
        if finished {
            m.results = items.enumerated().map { (item: $0.element, correct: $0.offset != 2) }
            m.phase = .finished
        } else if let ok = answered {
            m.results.append((item: items[index], correct: ok))
            m.outcome = Outcome(correct: ok, memoryBefore: 81, nextDays: 4)
            m.phase = .answered
        } else {
            m.phase = .asking
        }
        return m
    }
    #endif
}

/// Today's wordbook counts (Taiwan's day): the reviews done (the daily limit counts the 図鑑 and the 単語帳 apart, owner
/// 2026-11-28) and the new words started. Read from the server's review history, so every phone of the account agrees;
/// this phone's own count stands in when the history cannot be read.
enum BookDay {
    struct Counts: Equatable {
        var done: Int
        var newStarted: Int
    }

    private struct Row: Decodable { let sticker_id: String? }

    /// The start of today in Taiwan.
    static func todayStart(_ now: Date = Date()) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        return cal.startOfDay(for: now)
    }

    /// Today's counts for these words (the books' stickers): the answers given in a wordbook today, and how many of
    /// those words were met for the first time today.
    static func counts(stickerIds: [String]) async -> Counts {
        let ids = Array(Set(stickerIds))
        guard !ids.isEmpty else { return Counts(done: 0, newStarted: 0) }
        let since = DexStore.enc(SupabaseDate.string(todayStart()))
        do {
            var today: [String] = []
            for chunk in chunks(ids) {
                // Only the answers given in a wordbook (`source`): the dex's reviews of the same word count for the dex.
                today += try await rows("review_history?select=sticker_id&source=eq.book&reviewed_at=gte.\(since)&sticker_id=in.(\(chunk.joined(separator: ",")))")
            }
            let reviewedToday = Array(Set(today))
            var before: Set<String> = []
            for chunk in chunks(reviewedToday) {
                let path = "review_history?select=sticker_id&reviewed_at=lt.\(since)&sticker_id=in.(\(chunk.joined(separator: ",")))"
                before.formUnion(try await rows(path))
            }
            return Counts(done: today.count, newStarted: reviewedToday.filter { !before.contains($0) }.count)
        } catch {
            return Counts(done: done(), newStarted: newStarted())
        }
    }

    private static func chunks(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: 80).map { Array(ids[$0..<min($0 + 80, ids.count)]) }
    }

    private static func rows(_ path: String) async throws -> [String] {
        let data = try await SupabaseClient.shared.rest("GET", path)
        return try JSONDecoder().decode([Row].self, from: data).compactMap(\.sticker_id)
    }

    private static func key(_ what: String) -> String {
        "book.\(what).\(SupabaseClient.shared.userId ?? "-").\(SRS.taipeiDay(Date()))"
    }

    /// The deleted account's daily counts kept on this phone (the fallback when the server cannot be read).
    static func removeRecords(userId: String?) {
        guard let userId else { return }
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("book.done.\(userId).") || key.hasPrefix("book.new.\(userId).") {
            defaults.removeObject(forKey: key)
        }
    }

    static func done() -> Int { UserDefaults.standard.integer(forKey: key("done")) }
    static func noteDone() { UserDefaults.standard.set(done() + 1, forKey: key("done")) }

    static func newStarted() -> Int { (UserDefaults.standard.stringArray(forKey: key("new")) ?? []).count }
    static func noteNew(_ id: String) {
        var list = UserDefaults.standard.stringArray(forKey: key("new")) ?? []
        guard !list.contains(id) else { return }
        list.append(id)
        UserDefaults.standard.set(list, forKey: key("new"))
    }
}
