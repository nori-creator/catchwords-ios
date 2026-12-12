import Foundation

/// One round of the learning mode's review (復習ファスト / 復習じっくり, owner 2026-12-05〜06): the book's words due first,
/// then today's new words (`BookQuizPlan.pick`, the same day counts as the wordbook review), each asked with one of its
/// chunks in the form of its memory stage (`ReviewPlan`). Graded into the word's own review (`gradeReview`, source
/// `book`), so the memory and the next day are the word's, whichever screen asked it.
///
/// The study pack (`StudyPacks`) is read in the background: a question is built only when it comes on screen, so a pack
/// that arrives during the round is used by the words after. Until then a word is asked with its card's own chunks.
@Observable
final class StudyReviewModel {
    enum Phase: Equatable {
        case loading
        /// Nothing to ask now (`reason`: what to tell the learner).
        case empty(String)
        case asking
        case answered
        case finished
    }

    struct Answer: Equatable {
        let correct: Bool
        let hard: Bool
        /// The option chosen (choices), nil for a spoken answer.
        let chosen: String?
        /// Days to the next review (a right answer, once the server says).
        var nextDays: Int?
        /// The grade could not be saved (the word stays due).
        var unsaved = false
    }

    private struct Slot {
        let word: StudyWord
        let stage: BookStage
        let roll: Int
        /// A question already made (asked again after a wrong answer).
        var made: ReviewQuestion?
        /// The lesson's 小テスト: the form planned for this question (`CourseQuiz.plan`).
        var form: ReviewForm? = nil
    }

    let fast: Bool
    /// A lesson's 単語の小テスト (`CourseQuiz`): the book's words, ten questions in the test's forms, right or wrong only —
    /// no question asked again, nothing sent to the words' own review, no day's limit.
    let isTest: Bool
    /// CI's pictures: a fixed round on screen — nothing read, heard or sent.
    private(set) var isPreview = false
    let title: String
    private(set) var phase: Phase = .loading
    private(set) var index = 0
    private(set) var answer: Answer?
    /// The answers in this round (the end screen).
    private(set) var results: [(question: ReviewQuestion, correct: Bool)] = []
    /// 選んで言う: the right chunk was chosen; now it is said.
    private(set) var chosenRight = false
    private(set) var count = 0

    @ObservationIgnored private var slots: [Slot] = []
    @ObservationIgnored private var built: [Int: ReviewQuestion] = [:]
    @ObservationIgnored private let scope: [Book]
    @ObservationIgnored private let store: BookStore
    @ObservationIgnored private let dex: DexStore
    @ObservationIgnored private let minutes: Int
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var pool: [String] = []
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var graded: Set<String> = []

    init(title: String, books: [Book], store: BookStore, dex: DexStore, minutes: Int, dailyLimit: Int, fast: Bool,
         test: Bool = false) {
        self.isTest = test
        self.title = title
        self.scope = books
        self.store = store
        self.dex = dex
        self.minutes = minutes
        self.limit = dailyLimit
        self.fast = fast
    }

    var current: ReviewQuestion? { built[index] }
    /// The question after this one, once made (the fast review's card behind).
    var upcoming: ReviewQuestion? { built[index + 1] }
    var total: Int { count }
    var correctCount: Int { results.filter(\.correct).count }
    /// The 小テスト's score out of 100.
    var score: Int { CourseQuiz.score(correct: correctCount, total: max(count, results.count)) }

    // MARK: Start

    func start() async {
        guard !isPreview else { return }
        phase = .loading
        index = 0
        results = []
        answer = nil
        built = [:]
        graded = []
        if isTest {
            await startTest()
            return
        }
        let ids = scope.flatMap(\.stickerIds)
        await dex.loadBookWords(ids)
        if ids.contains(where: { dex.reviews[$0] == nil }) { await dex.reloadReviews() }
        let study = StudyWord.words(scope, dex: dex)
        let byId = Dictionary(study.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let quiz = BookQuizModel.words(scope, dex: dex).filter { w in byId[w.stickerId].map { !ReviewPlan.chunks($0).isEmpty } ?? false }
        let notReady = study.count - quiz.count
        // Wrong chunks of the far kind: the other words' chunks in these books.
        pool = study.flatMap { ReviewPlan.chunks($0).map(\.text) }

        let unseen = quiz.filter { !$0.reviewed }.count
        let exam = scope.compactMap(\.examDate).filter { $0 >= Calendar.current.startOfDay(for: Date()) }.min()
        let days = exam.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day ?? 0 }
        let today = await BookDay.counts(stickerIds: store.books.flatMap(\.stickerIds))
        let newLeft = max(0, BookQuizPlan.newToday(minutes: minutes, unseen: unseen, daysToExam: days) - today.newStarted)
        let room = max(0, limit - today.done)
        let size = fast ? ReviewPlan.fastRoundSize : ReviewPlan.roundSize
        let picked = BookQuizPlan.pick(quiz, newLeft: newLeft, limit: min(size, room))
        guard !picked.isEmpty else {
            if room == 0 {
                phase = .empty(L("今日の単語帳の復習は上限まで終わりました。"))
            } else if study.isEmpty {
                phase = .empty(L("この単語帳にはまだ言葉がありません。"))
            } else if quiz.isEmpty, notReady > 0 {
                phase = .empty(L("解説ができた語から復習に出ます。単語帳の頁を開くと、解説が作られます。"))
            } else {
                phase = .empty(L("今は復習する言葉がありません。"))
            }
            return
        }
        let seed = Int.random(in: 0..<10_000)
        slots = picked.enumerated().compactMap { i, w in
            guard let s = byId[w.stickerId] else { return nil }
            let stage = BookStage.of(intervalDays: w.intervalDays, reviewed: w.reviewed, memory: w.memory)
            return Slot(word: s, stage: stage, roll: (seed &+ i * 7) % 10, made: nil)
        }
        count = slots.count
        if fast { await WordPictures.shared.load(slots.map(\.word.headword)) }
        // The packs, nearest first, in the background; the first question waits a little for its own.
        let packIds = slots.map(\.word.id)
        Task { await StudyPacks.shared.load(packIds) }
        if let first = packIds.first {
            for _ in 0..<(fast ? 10 : 20) where StudyPacks.shared.pack(first) == nil {
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        build(0)
        build(1)
        guard current != nil else {
            phase = .empty(L("今は復習する言葉がありません。"))
            return
        }
        started = Date()
        phase = .asking
    }

    /// The lesson's 小テスト: the lesson's words with their chunks written, each asked once while there are enough, in the
    /// test's ten forms. The explanations still missing are written now (the lesson's words, two at a time).
    private func startTest() async {
        let ids = scope.flatMap(\.stickerIds)
        await dex.loadBookWords(ids)
        dex.fillBookWords(ids)
        let study = StudyWord.words(scope, dex: dex)
        let ready = study.filter { !ReviewPlan.chunks($0).isEmpty }
        pool = study.flatMap { ReviewPlan.chunks($0).map(\.text) }
        guard !study.isEmpty else {
            phase = .empty(L("この単語帳にはまだ言葉がありません。"))
            return
        }
        guard ready.count >= CourseQuiz.minimumReady(of: study.count) else {
            phase = .empty(L("この課の言葉の使い方を書いています。少しあとで、もう一度開いてください。"))
            return
        }
        let seed = UInt64.random(in: 0..<UInt64.max)
        let byId = Dictionary(ready.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let picked = CourseQuiz.words(ready.map(\.id), seed: seed)
        let forms = CourseQuiz.plan(count: picked.count, seed: seed)
        slots = picked.enumerated().compactMap { i, id in
            byId[id].map { Slot(word: $0, stage: CourseQuiz.stage, roll: Int((seed &+ UInt64(i) &* 7) % 10), made: nil,
                                form: forms[i]) }
        }
        count = slots.count
        await WordPictures.shared.load(slots.map(\.word.headword))
        let packIds = slots.map(\.word.id)
        Task { await StudyPacks.shared.load(packIds) }
        if let first = packIds.first {
            for _ in 0..<20 where StudyPacks.shared.pack(first) == nil {
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        build(0)
        build(1)
        guard current != nil else {
            phase = .empty(L("この課の言葉の使い方を書いています。少しあとで、もう一度開いてください。"))
            return
        }
        started = Date()
        phase = .asking
    }

    /// Makes the question of a slot when it is about to be shown (never again once made: it does not change on screen).
    private func build(_ i: Int) {
        guard built[i] == nil, slots.indices.contains(i) else { return }
        let s = slots[i]
        if let made = s.made {
            built[i] = made
            return
        }
        let pack = StudyPacks.shared.pack(s.word.id)
        let others = pool.filter { !$0.contains(s.word.headword) }
        let lastAsked = ReviewChunkLog.lastAsked(s.word.id)
        let q: ReviewQuestion?
        if let form = s.form, let chunk = ReviewPlan.nextChunk(ReviewPlan.chunks(s.word), lastAsked: lastAsked) {
            // The test's planned form, else the next one the word has the material for.
            q = CourseQuiz.fallbacks(form).lazy.compactMap {
                ReviewPlan.make($0, s.word, chunk: chunk, stage: s.stage, pack: pack, pool: others, roll: s.roll, index: i)
            }.first
        } else {
            q = ReviewPlan.question(s.word, stage: s.stage, fast: fast, pack: pack, pool: others, lastAsked: lastAsked,
                                    roll: s.roll, index: i)
        }
        if let q {
            built[i] = q
        } else {
            // Nothing this word can be asked with now: the round goes on without it.
            slots.remove(at: i)
            count = slots.count
            build(i)
        }
    }

    /// The question is on screen and its prompt heard: the time starts now.
    func startTiming() { started = Date() }

    private var elapsedMs: Int { Int(Date().timeIntervalSince(started) * 1000) }

    // MARK: Answers

    /// A choice (チャンクを選ぶ・使い分け・選んで言う's choice).
    func choose(_ option: ReviewQuestion.Option) {
        guard phase == .asking, let q = current, !chosenRight else { return }
        if q.form == .chooseSay, option.right {
            // Right: now say it (the grade waits for the voice).
            chosenRight = true
            Haptics.selection()
            return
        }
        grade(q, correct: option.right, helped: false, inHead: false, chosen: option.text)
    }

    /// A spoken answer: right or not, and whether it needed help (a hint, the model, a second try).
    func said(_ ok: Bool, helped: Bool) {
        guard phase == .asking, let q = current else { return }
        grade(q, correct: ok, helped: helped, inHead: false, chosen: nil)
    }

    /// Said in the head (no microphone, or the voice off): the learner's own mark after seeing the answer.
    func markInHead(_ knew: Bool) {
        guard phase == .asking, let q = current else { return }
        grade(q, correct: knew, helped: false, inHead: true, chosen: nil)
    }

    private func grade(_ q: ReviewQuestion, correct: Bool, helped: Bool, inHead: Bool, chosen: String?) {
        let ms = elapsedMs
        let g = ReviewGrade.of(q, correct: correct, ms: ms, usualMs: ReviewTimes.usual(q.form), helped: helped, inHead: inHead)
        phase = .answered
        chosenRight = false
        answer = Answer(correct: correct, hard: g.hard, chosen: chosen)
        results.append((q, correct))
        if correct { Haptics.success() } else { Haptics.warning() }
        if correct, !helped, !inHead { ReviewTimes.note(q.form, ms: ms) }
        ReviewChunkLog.note(q.stickerId, chunk: q.chunk)
        // A test asks each question once and keeps the words' own review as it is.
        guard !isTest else { return }
        if !correct, let slot = slots.first(where: { $0.word.id == q.stickerId }),
           let again = ReviewPlan.again(q, word: slot.word, pack: StudyPacks.shared.pack(q.stickerId),
                                        pool: pool.filter { !$0.contains(q.headword) }, index: index) {
            // Three questions later, one stage easier.
            let at = min(slots.count, index + 4)
            slots.insert(Slot(word: slot.word, stage: again.stage, roll: 0, made: again), at: at)
            count = slots.count
            // Questions already made after that place move one down.
            built = Dictionary(uniqueKeysWithValues: built.map { k, v in (k >= at ? k + 1 : k, v) })
        }
        // A word is graded once a round (its first answer).
        guard !q.again, graded.insert(q.stickerId).inserted else { return }
        Task { await send(q, grade: g, ms: ms) }
    }

    private func send(_ q: ReviewQuestion, grade g: ReviewGrade, ms: Int) async {
        guard let rid = dex.reviews[q.stickerId]?.id else {
            update(q) { $0.unsaved = true }
            return
        }
        if dex.reviews[q.stickerId]?.lastReviewedAt == nil { BookDay.noteNew(q.stickerId) }
        BookDay.noteDone()
        struct Graded: Decodable {
            let intervalDays: Double?
            enum CodingKeys: String, CodingKey { case intervalDays = "interval_days" }
        }
        do {
            let r = try await NativeAPI.call("gradeReview", [
                "review_id": rid, "correct": g.correct, "blur_seen": false, "response_ms": ms,
                "evidence": g.evidence, "gain": g.gain, "hard": g.hard, "source": "book",
            ], as: Graded.self, timeout: 20)
            if g.correct, let d = r.intervalDays { update(q) { $0.nextDays = max(1, Int(d.rounded())) } }
        } catch {
            update(q) { $0.unsaved = true }
        }
    }

    /// Changes the answer on screen if it is still this question's.
    private func update(_ q: ReviewQuestion, _ change: (inout Answer) -> Void) {
        guard phase == .answered, current?.id == q.id, var a = answer else { return }
        change(&a)
        answer = a
    }

    func next() {
        guard phase == .answered else { return }
        answer = nil
        chosenRight = false
        if index + 1 < slots.count {
            index += 1
            build(index)
            build(index + 1)
            started = Date()
            phase = current == nil ? .finished : .asking
        } else {
            phase = .finished
            Task { await dex.reloadReviews() }
        }
    }

    #if DEBUG
    /// A fixed round for the previews: nothing is read or sent.
    static func preview(_ questions: [ReviewQuestion], fast: Bool, index: Int = 0, test: Bool = false,
                        wrong: Set<Int>? = nil, store: BookStore, dex: DexStore) -> StudyReviewModel {
        let m = StudyReviewModel(title: "", books: [], store: store, dex: dex, minutes: 10, dailyLimit: 20, fast: fast,
                                 test: test)
        m.isPreview = true
        for (i, q) in questions.enumerated() { m.built[i] = q }
        m.count = questions.count
        m.index = index
        m.phase = .asking
        if let wrong {
            // The round's end: every question answered, these ones wrong.
            m.results = questions.enumerated().map { (question: $0.element, correct: !wrong.contains($0.offset)) }
            m.phase = .finished
        }
        return m
    }
    #endif
}
