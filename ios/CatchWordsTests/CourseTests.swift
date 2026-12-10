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

    // MARK: - The word quiz

    private let words: [CourseQuiz.Word] = [
        ("貓咪", "māomī", "ねこ"), ("咖啡", "kāfēi", "コーヒー"), ("咖哩", "gālí", "カレー"), ("學校", "xuéxiào", "学校"), // l10n-ignore
        ("學生", "xuéshēng", "学生"), ("老師", "lǎoshī", "先生"), ("茶", "chá", "お茶"), ("水", "shuǐ", "水"),           // l10n-ignore
        ("書", "shū", "本"), ("電腦", "diànnǎo", "パソコン"), ("手機", "shǒujī", "携帯"), ("早上", "zǎoshang", "朝"),     // l10n-ignore
    ].enumerated().map { i, w in CourseQuiz.Word(id: "s\(i)", word: w.0, pinyin: w.1, zhuyin: "", gloss: w.2) }

    func testTheQuizAsksTenDifferentWordsInThreeKinds() {
        let q = CourseQuiz.questions(words, canSpeak: true, seed: 7)
        XCTAssertEqual(q.count, 10)
        XCTAssertEqual(Set(q.map(\.word.word)).count, 10, "each word once while there are enough")
        XCTAssertEqual(q.filter { $0.kind == .listen }.count, 4)
        XCTAssertEqual(q.filter { $0.kind == .meaning }.count, 3)
        XCTAssertEqual(q.filter { $0.kind == .say }.count, 3)
        for question in q where question.kind != .say {
            XCTAssertEqual(question.choices.count, 4)
            XCTAssertEqual(Set(question.choices).count, 4)
            XCTAssertTrue(question.choices.contains(question.word.word))
        }
        XCTAssertEqual(CourseQuiz.questions(words, canSpeak: true, seed: 7), q, "the same seed, the same quiz")
    }

    func testWithoutSpeechEveryQuestionIsChosen() {
        let q = CourseQuiz.questions(words, canSpeak: false, seed: 3)
        XCTAssertFalse(q.contains { $0.kind == .say })
        XCTAssertEqual(q.filter { $0.kind == .listen }.count, 6)
    }

    func testAShortListRepeatsWordsAndAWordWithoutMeaningIsHeard() {
        let few = [CourseQuiz.Word(id: "a", word: "茶", pinyin: "chá", zhuyin: "", gloss: ""),                  // l10n-ignore
                   CourseQuiz.Word(id: "b", word: "水", pinyin: "shuǐ", zhuyin: "", gloss: "")]                 // l10n-ignore
        let q = CourseQuiz.questions(few, canSpeak: false, seed: 1)
        XCTAssertEqual(q.count, 10)
        XCTAssertFalse(q.contains { $0.kind == .meaning })
        XCTAssertTrue(q.allSatisfy { $0.choices.count == 2 }, "only the lesson's own words are choices")
    }

    func testTheWrongChoicesLookLikeTheWord() {
        var rng = SeededRandom(seed: 5)
        let target = words[1]  // 咖啡
        let wrong = CourseQuiz.distractors(for: target, among: words, count: 3, rng: &rng)
        XCTAssertEqual(wrong.first, "咖哩", "the word sharing a character comes first")                          // l10n-ignore
        XCTAssertFalse(wrong.contains(target.word))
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
