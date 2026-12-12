import XCTest
@testable import CatchWords

/// The course (owner 2026-12-10): which lessons and steps are open from the tries kept, the lesson's word quiz, and the
/// wordbook's order for 當代中文課程 1's lists (生詞一, 生詞二). Made-up words, never the textbook's.
@MainActor
final class CourseTests: XCTestCase {
    private func place(_ lesson: Int, level: Int = 1, part: Int = 1) -> CoursePlace {
        CoursePlace(level: level, part: part, lesson: lesson)
    }

    private func lesson(_ n: Int, level: Int = 1, part: Int = 1, grammar: Bool = true) -> [CourseItem] {
        let p = place(n, level: level, part: part)
        var items = [
            CourseItem(id: "l\(level)\(part)\(n)", place: p, kind: "lesson", key: "L\(n)", source: CourseSource(title: "T\(n)", topic: "")),
            CourseItem(id: "w\(level)\(part)\(n)", place: p, kind: "words", key: "L\(n)",
                       book: CourseBookRef(bookId: "b", stickerIds: ["s\(n)"])),
        ]
        if grammar {
            items.append(CourseItem(id: "g\(level)\(part)\(n)", place: p, kind: "grammar", key: "L\(n)-1", status: "pending",
                                    source: CourseSource(pattern: "A")))
        }
        return items
    }

    private func attempt(_ p: CoursePlace, _ step: String, score: Int? = 90, passed: Bool = true) -> CourseAttempt {
        CourseAttempt(level: p.level, part: p.part, lesson: p.lesson, step: step, score: score, passed: passed, createdAt: nil)
    }

    // MARK: - Lessons from the rows

    func testTheRowsMakeLessonsInOrderWithTheirSteps() {
        let lessons = CourseLesson.lessons(lesson(2) + lesson(1, grammar: false))
        XCTAssertEqual(lessons.map(\.place.lesson), [1, 2])
        XCTAssertEqual(lessons[0].steps, [.words, .writing, .lessonTest], "no grammar rows: no grammar step")
        XCTAssertEqual(lessons[1].steps, [.words, .grammar, .writing, .lessonTest])
        XCTAssertEqual(lessons[1].title, "T2")
    }

    func testVolumesGroupTheLessons() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(2) + lesson(1, part: 2))
        let volumes = CourseVolume.volumes(lessons)
        XCTAssertEqual(volumes.map(\.id), ["1-1", "1-2"])
        XCTAssertEqual(volumes[0].lessons.count, 2)
        XCTAssertEqual(CoursePlace.parts(of: 4), 3)
        XCTAssertEqual(CoursePlace.parts(of: 5), 2)
    }

    // MARK: - The learner's own textbook books (owner 2026-12-10: 「スキャンした5-1の単語帳はコースに統合して」)

    private func entry(_ id: String, _ section: String?, _ position: Int, number: Int? = nil) -> Book.Entry {
        Book.Entry(stickerId: id, cropPath: nil, position: position, number: number, section: section)
    }

    func testABookNamedAfterAVolumeIsThatVolume() {
        XCTAssertEqual(Book.volume(in: "當代中文課程 5-1").map { [$0.level, $0.part] }, [5, 1])
        XCTAssertEqual(Book.volume(in: "當代中文課程5-2").map { [$0.level, $0.part] }, [5, 2])
        XCTAssertEqual(Book.volume(in: "当代中文课程 1－3").map { [$0.level, $0.part] }, [1, 3])
        XCTAssertNil(Book.volume(in: "當代中文課程 5-3"), "Level 5 has two volumes")
        XCTAssertNil(Book.volume(in: "第3課 減少垃圾"))
        var marked = Book(id: "m", title: "授業のメモ")
        marked.courseLevel = 4
        marked.coursePart = 2
        XCTAssertEqual(marked.courseVolume.map { [$0.level, $0.part] }, [4, 2], "a marked book is its volume whatever its name")
    }

    func testAVolumeBooksLessonsBecomeTheCoursesOpenLessons() {
        let book = Book(id: "five", title: "當代中文課程 5-1", entries: [
            entry("a", "第四課 引言", 0, number: 1), entry("b", "第四課 課文一", 1, number: 1),
            entry("c", "第五課 引言", 2, number: 1), entry("d", nil, 3), entry("b", "第四課 課文一", 4, number: 1),
        ])
        let other = Book(id: "notes", title: "授業のメモ", entries: [entry("x", "第一課 引言", 0)])
        let made = CourseLesson.bookItems([book, other], besides: lesson(1))
        XCTAssertEqual(made.map(\.place), [place(4, level: 5), place(5, level: 5)], "a word with no lesson stays in the book")
        XCTAssertEqual(made[0].book?.stickerIds, ["a", "b"], "a word twice is in its lesson once")
        XCTAssertEqual(made[1].book?.bookId, "five")

        let lessons = CourseLesson.lessons(lesson(1) + lesson(2) + made)
        XCTAssertEqual(lessons.map(\.place.lesson), [1, 2, 4, 5])
        XCTAssertTrue(lessons[2].fromBook)
        XCTAssertEqual(lessons[2].steps, [.words, .writing, .lessonTest])
        let fresh = CourseProgress(lessons: lessons, attempts: [], available: [.words])
        XCTAssertFalse(fresh.isOpen(lessons[1]), "the course's own lessons keep their locks")
        XCTAssertTrue(fresh.isOpen(lessons[2]) && fresh.isOpen(lessons[3]), "the class decides: the learner's own book is open")
        XCTAssertEqual(fresh.next?.lesson.place, place(5, level: 5), "つづきから is where the class is: its latest lesson")
        let passed = CourseProgress(lessons: lessons, attempts: [attempt(place(5, level: 5), "words")], available: [.words])
        XCTAssertEqual(passed.next?.lesson.place, place(4, level: 5))
    }

    func testALessonTheCourseHasAlreadyKeepsItsOwnWords() {
        let book = Book(id: "one", title: "當代中文課程 1-1", entries: [entry("a", "第一課 生詞一", 0, number: 1)])
        XCTAssertTrue(CourseLesson.bookItems([book], besides: lesson(1)).isEmpty, "the pages sent already made lesson 1")
    }

    // MARK: - Locks

    func testTheFirstLessonIsOpenAndTheNextWaitsForItsQuiz() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(2))
        let fresh = CourseProgress(lessons: lessons, attempts: [], available: [.words])
        XCTAssertTrue(fresh.isOpen(lessons[0]))
        XCTAssertFalse(fresh.isOpen(lessons[1]))
        XCTAssertTrue(fresh.isOpen(.words, in: lessons[0]))
        XCTAssertFalse(fresh.isOpen(.grammar, in: lessons[0]), "grammar waits for the words' quiz")
        XCTAssertEqual(fresh.next?.lesson.place, place(1))
        XCTAssertEqual(fresh.next?.step, .words)

        let passed = CourseProgress(lessons: lessons, attempts: [attempt(place(1), "words")], available: [.words])
        XCTAssertTrue(passed.isOpen(.grammar, in: lessons[0]), "a step without its quiz opens and is studied")
        XCTAssertTrue(passed.isCleared(lessons[0]), "until lesson tests come, the lesson's quizzes clear it")
        XCTAssertTrue(passed.isOpen(lessons[1]))
        XCTAssertEqual(passed.next?.lesson.place, place(2))
    }

    func testAFailedTryDoesNotOpenAndTheBestScoreIsKept() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(2))
        let p = CourseProgress(lessons: lessons, attempts: [attempt(place(1), "words", score: 70, passed: false),
                                                            attempt(place(1), "words", score: 60, passed: false)],
                               available: [.words])
        XCTAssertFalse(p.hasPassed(.words, at: place(1)))
        XCTAssertEqual(p.bestScore(.words, at: place(1)), 70)
        XCTAssertFalse(p.isOpen(lessons[1]))
    }

    func testALessonOpenedEarlyIsOpenButDoesNotOpenTheOneAfter() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(2) + lesson(3))
        let p = CourseProgress(lessons: lessons, attempts: [attempt(place(2), "unlock", score: nil)], available: [.words])
        XCTAssertTrue(p.isOpen(lessons[1]))
        XCTAssertTrue(p.isUnlockedEarly(place(2)))
        XCTAssertFalse(p.isOpen(lessons[2]), "lesson 2 is not cleared")
        XCTAssertEqual(p.next?.lesson.place, place(1), "the way goes on from the first lesson not cleared")
    }

    func testWithLessonTestsALessonIsClearedOnlyByItsTest() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(2))
        let p = CourseProgress(lessons: lessons, attempts: [attempt(place(1), "words")], available: [.words, .lessonTest])
        XCTAssertFalse(p.isCleared(lessons[0]))
        XCTAssertTrue(p.isOpen(.lessonTest, in: lessons[0]))
        let done = CourseProgress(lessons: lessons, attempts: [attempt(place(1), "words"), attempt(place(1), "lesson_test")],
                                  available: [.words, .lessonTest])
        XCTAssertTrue(done.isOpen(lessons[1]))
    }

    func testANewLevelWaitsForTheLevelBefore() {
        let lessons = CourseLesson.lessons(lesson(1) + lesson(1, level: 2))
        let words = [attempt(place(1), "words")]
        XCTAssertTrue(CourseProgress(lessons: lessons, attempts: words, available: [.words]).isOpen(lessons[1]),
                      "without level tests, a level is cleared by its lessons")
        let withTest = CourseProgress(lessons: lessons, attempts: words, available: [.words], hasLevelTest: true)
        XCTAssertFalse(withTest.isOpen(lessons[1]), "the level's test holds the next level")
        let passed = CourseProgress(lessons: lessons, attempts: words + [attempt(CoursePlace(level: 1, part: 0, lesson: 0), "level_test")],
                                    available: [.words], hasLevelTest: true)
        XCTAssertTrue(passed.isOpen(lessons[1]))
    }

    func testEveryLessonClearedLeavesNothingNext() {
        let lessons = CourseLesson.lessons(lesson(1))
        let p = CourseProgress(lessons: lessons, attempts: [attempt(place(1), "words")], available: [.words])
        XCTAssertNil(p.next)
        XCTAssertEqual(p.done(lessons[0]).passed, 1)
        XCTAssertEqual(p.done(lessons[0]).of, 1)
    }

    // MARK: - The word quiz (every question a chunk: owner 2026-12-10 「型で覚えたい」)

    func testTheQuizHasTenQuestionsInThreeChunkForms() {
        let plan = CourseQuiz.plan(seed: 7)
        XCTAssertEqual(plan.count, 10)
        XCTAssertEqual(plan.filter { $0 == .chooseSay }.count, 4)
        XCTAssertEqual(plan.filter { $0 == .sayChunk }.count, 3)
        XCTAssertEqual(plan.filter { $0 == .contrast }.count, 3)
        XCTAssertFalse(plan.contains { $0 == .pick || $0 == .saySentence || $0 == .ownAnswer })
        for i in 1..<plan.count {
            XCTAssertNotEqual(plan[i], plan[i - 1], "no form twice in a row (seed 7)")
        }
        XCTAssertEqual(CourseQuiz.plan(seed: 7), plan, "the same seed, the same quiz")
        XCTAssertEqual(CourseQuiz.plan(count: 0, seed: 1), [])
    }

    func testEachWordOnceWhileThereAreEnough() {
        let ids = (0..<12).map { "s\($0)" }
        let picked = CourseQuiz.words(ids, seed: 3)
        XCTAssertEqual(picked.count, 10)
        XCTAssertEqual(Set(picked).count, 10)
        XCTAssertTrue(Set(picked).isSubset(of: Set(ids)))
        XCTAssertEqual(CourseQuiz.words(ids, seed: 3), picked)
    }

    func testAShortListComesRoundAgainNeverTwiceInARow() {
        let picked = CourseQuiz.words(["a", "b", "a", "c"], seed: 1)
        XCTAssertEqual(picked.count, 10)
        XCTAssertEqual(Set(picked), ["a", "b", "c"], "each id counted once")
        for i in 1..<picked.count {
            XCTAssertNotEqual(picked[i], picked[i - 1])
        }
        XCTAssertEqual(CourseQuiz.words([], seed: 1), [])
    }

    func testAQuestionFallsBackToAFormItsWordCanBeAskedIn() {
        XCTAssertEqual(CourseQuiz.fallbacks(.contrast), [.contrast, .chooseSay, .sayChunk])
        XCTAssertEqual(CourseQuiz.fallbacks(.chooseSay).first, .chooseSay)
        XCTAssertEqual(CourseQuiz.fallbacks(.sayChunk).first, .sayChunk)
        XCTAssertEqual(CourseQuiz.minimumReady(of: 40), 4)
        XCTAssertEqual(CourseQuiz.minimumReady(of: 2), 2, "a lesson of two words needs both")
        XCTAssertEqual(CourseQuiz.score(correct: 8, total: 10), 80)
        XCTAssertEqual(CourseQuiz.score(correct: 0, total: 0), 0)
    }

    // MARK: - The wordbook's order

    func testTheDialoguesListsGoInOrder() {
        XCTAssertLessThan(BookOrder.rank("第一課 生詞一"), BookOrder.rank("第一課 生詞二"))                           // l10n-ignore
        XCTAssertEqual(CourseStore.section(lesson: 3, group: "生詞二"), "第三課 生詞二")                              // l10n-ignore
        let entries = [
            Book.Entry(stickerId: "b1", cropPath: nil, position: 0, number: 1, section: "第一課 生詞二"),            // l10n-ignore
            Book.Entry(stickerId: "a2", cropPath: nil, position: 1, number: 2, section: "第一課 生詞一"),            // l10n-ignore
            Book.Entry(stickerId: "a1", cropPath: nil, position: 2, number: 1, section: "第一課 生詞一"),            // l10n-ignore
            Book.Entry(stickerId: "c1", cropPath: nil, position: 3, number: 1, section: "第二課 生詞一"),            // l10n-ignore
        ]
        XCTAssertEqual(BookOrder.ordered(entries).map(\.stickerId), ["a1", "a2", "b1", "c1"])
    }

    // MARK: - Reading the rows

    func testARowIsReadWithItsMaterial() throws {
        let json = """
        [{"id":"1","level":1,"part":1,"lesson":2,"kind":"words","key":"L2","position":0,"status":"ready",
          "source":{"words":[{"no":1,"word":"貓","pinyin":"māo","gloss":"ねこ","group":"生詞一"}]},
          "body":{"bookId":"b","stickerIds":["s1"]}},
         {"id":"2","level":1,"part":1,"lesson":2,"kind":"grammar","key":"L2-1","position":0,"status":"pending",
          "source":{"pattern":"的","about":"x"},"body":null}]
        """
        let rows = try JSONDecoder().decode([CourseItem].self, from: Data(json.utf8))
        XCTAssertEqual(rows[0].book?.stickerIds, ["s1"])
        XCTAssertEqual(rows[0].source?.words?.first?.word, "貓")                                                // l10n-ignore
        XCTAssertNil(rows[1].point)
        XCTAssertEqual(rows[1].source?.pattern, "的")                                                          // l10n-ignore
        XCTAssertFalse(rows[1].isReady)
    }

    // MARK: - Grammar: the step holds the way once a page is written, and its quiz

    private var samplePages: [GrammarPoint] { GrammarBook.points(lang: "ja") }

    func testGrammarHoldsTheWayOnlyOnceAPageIsWritten() throws {
        let page = try XCTUnwrap(samplePages.first)
        let waiting = CourseLesson.lessons(lesson(1) + lesson(2))
        let wordsPassed = [attempt(place(1), "words")]
        let unwritten = CourseProgress(lessons: waiting, attempts: wordsPassed, available: [.words, .grammar])
        XCTAssertFalse(unwritten.holdsWay(.grammar, in: waiting[0]), "no page written: no quiz can be made")
        XCTAssertTrue(unwritten.isOpen(waiting[1]), "a quiz that cannot be made never locks the way")

        var rows = lesson(1).filter { $0.kind != "grammar" }
        rows.append(CourseItem(id: "g1", place: place(1), kind: "grammar", key: "L1-1", point: page))
        let lessons = CourseLesson.lessons(rows + lesson(2))
        let written = CourseProgress(lessons: lessons, attempts: wordsPassed, available: [.words, .grammar])
        XCTAssertTrue(written.holdsWay(.grammar, in: lessons[0]))
        XCTAssertTrue(written.isOpen(.grammar, in: lessons[0]))
        XCTAssertFalse(written.isOpen(lessons[1]), "a page written: its quiz holds the way")
        XCTAssertEqual(written.next?.step, .grammar)
        let both = CourseProgress(lessons: lessons, attempts: wordsPassed + [attempt(place(1), "grammar")],
                                  available: [.words, .grammar])
        XCTAssertTrue(both.isOpen(lessons[1]))
    }

    func testTheGrammarQuizAsksEveryPageInThreeKinds() throws {
        let pages = Array(samplePages.prefix(3))
        XCTAssertEqual(pages.count, 3)
        let qs = CourseGrammarQuiz.questions(pages, canSpeak: true, seed: 11)
        XCTAssertEqual(qs.count, 10)
        let kinds = Dictionary(grouping: qs, by: \.kind).mapValues(\.count)
        XCTAssertEqual(kinds[.pick], 3)
        XCTAssertEqual(kinds[.order], 3)
        XCTAssertEqual(kinds[.say], 4)
        XCTAssertEqual(Set(qs.map(\.pointId)), Set(pages.map(\.id)), "every pattern is asked")
        XCTAssertEqual(qs, CourseGrammarQuiz.questions(pages, canSpeak: true, seed: 11), "the same seed, the same quiz")
        for q in qs {
            switch q.kind {
            case .pick:
                XCTAssertEqual(q.choices.count, 2)
                XCTAssertTrue(q.choices.contains(q.answer))
            case .order:
                XCTAssertNotEqual(q.choices, q.tiles, "the tiles are never handed over in order")
                XCTAssertEqual(q.choices.sorted(), q.tiles.sorted())
                XCTAssertTrue(CourseGrammarQuiz.isRight(q.tiles, q))
                XCTAssertFalse(CourseGrammarQuiz.isRight(q.choices, q))
            case .say:
                XCTAssertFalse(q.prompt.isEmpty)
                XCTAssertFalse(q.keys.isEmpty)
            }
        }
    }

    func testWithoutSpeechTheGrammarQuizHasNoSayingQuestion() {
        // Three pages give nine examples: the plan holds, 3 to pick and 7 to put in order.
        let qs = CourseGrammarQuiz.questions(Array(samplePages.prefix(3)), canSpeak: false, seed: 3)
        XCTAssertEqual(qs.count, 10)
        XCTAssertFalse(qs.contains { $0.kind == .say })
        XCTAssertEqual(qs.filter { $0.kind == .pick }.count, 3)
        XCTAssertEqual(qs.filter { $0.kind == .order }.count, 7)

        // Two pages give only six examples: the quiz stays ten long, a fourth to pick fills the gap.
        let short = CourseGrammarQuiz.questions(Array(samplePages.prefix(2)), canSpeak: false, seed: 3)
        XCTAssertEqual(short.count, 10)
        XCTAssertFalse(short.contains { $0.kind == .say })
        XCTAssertEqual(short.filter { $0.kind == .order }.count, 6)
        XCTAssertEqual(short.filter { $0.kind == .pick }.count, 4)
    }

    func testAnExampleIsCutAtThePatternsWords() {
        let tiles = CourseGrammarQuiz.tiles("他自去年至今，一直住在這裡。", marks: ["自", "至今"])                  // l10n-ignore
        XCTAssertEqual(tiles, ["他", "自", "去年", "至今，", "一直住在這裡"])                                        // l10n-ignore
        XCTAssertEqual(CourseGrammarQuiz.tiles("我很好。", marks: ["很"]), ["我", "很", "好"])                      // l10n-ignore
        XCTAssertEqual(CourseGrammarQuiz.tiles("很好。", marks: ["很"]).count, 2, "too short to ask")              // l10n-ignore
    }
}
