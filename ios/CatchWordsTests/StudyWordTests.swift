import XCTest
@testable import CatchWords

/// 単語帳の予習・復習 (2026-12-06): what the study screens read of a word, and the ground a word stands on.
@MainActor
final class StudyWordTests: XCTestCase {
    private func word(_ json: String) throws -> Word {
        try JSONDecoder().decode(Word.self, from: Data(json.utf8))
    }

    func test_formulaChunksAndTheirExamplesAreReadMostUsedFirst() throws {
        let w = try word("""
        {"id":"w1","headword":"補助","reading_zhuyin":"ㄅㄨˇ ㄓㄨˋ","pinyin":"bǔzhù","meaning_ja":"補助する","part_of_speech":"V",
         "extras":{"register":"written","core_nuance":{"core":"足りない所を**支える**。"},
          "usage_patterns":[
            {"scene":"","chunk":{"parts":[{"text":"申請","pos":"V"},{"text":"補助","pos":"V"}],"ja":"補助を申請する",
              "formula":[{"text":"申請"},{"text":"補助"},{"text":"名詞","slot":true}]},
             "example":{"zh":"我想申請租屋補助。","ja":"家賃の補助を申請したい。"}},
            {"scene":"","chunk":{"parts":[{"text":"補助","pos":"V"},{"text":"費用","pos":"N"}],"ja":"費用を補助する"},
             "example":{"zh":"公司補助交通費用。","ja":""}}],
          "usage_chunks":[{"parts":[{"text":"申請","pos":"V"},{"text":"補助","pos":"V"}],"ja":"補助を申請する",
              "formula":[{"text":"申請"},{"text":"補助"},{"text":"名詞","slot":true}]}],
          "word_contrasts":[{"word":"補貼","note":"差額"},{"word":"補助","note":"広い","self":true}]}}
        """)
        let s = StudyWord.make(id: "s1", word: w, order: 0)
        XCTAssertEqual(s.chunk?.text, "申請補助")
        // The chunk without a formula is not a drill's; the same chunk twice is kept once.
        XCTAssertEqual(s.formulaChunks.map(\.text), ["申請補助"])
        XCTAssertEqual(s.examples["申請補助"]?.zh, "我想申請租屋補助。")
        XCTAssertEqual(s.nuance, "足りない所を**支える**。")
        XCTAssertEqual(s.register, "written")
        XCTAssertEqual(s.kinds, [.verb])
        XCTAssertEqual(s.contrasts.map(\.word), ["補貼", "補助"])
    }

    func test_aWordWithNothingWrittenYetStillStudies() throws {
        let s = StudyWord.make(id: "s2", word: try word(#"{"id":"w2","headword":"傳統","meaning_ja":"伝統"}"#), order: 3)
        XCTAssertNil(s.chunk)
        XCTAssertTrue(s.formulaChunks.isEmpty)
        XCTAssertNil(s.nuance)
        XCTAssertNil(s.register)
    }

    // MARK: The ground

    func test_everyGroundCarriesWhiteAtSevenToOne() {
        for kind in EverydayPOS.allCases {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(StudyGround.ground(for: kind).getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertGreaterThanOrEqual(StudyGround.contrastWithWhite((Double(r), Double(g), Double(b))), 7, "\(kind)")
        }
        // A pale picture colour (a white cup) is deepened until white reads on it.
        let pale = StudyGround.deepened((0.95, 0.93, 0.9))
        XCTAssertGreaterThanOrEqual(StudyGround.contrastWithWhite(pale), 7)
        // A colour already dark enough is left as it is.
        let deep = (r: 0.05, g: 0.1, b: 0.3)
        XCTAssertEqual(StudyGround.deepened(deep).b, deep.b)
    }

    func test_thePicturesColourLeansToItsColourfulPart() throws {
        // Half grey, half red: the red wins over the grey.
        let img = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.gray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 12))
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 12, width: 24, height: 12))
        }
        let c = try XCTUnwrap(StudyGround.colour(of: img))
        XCTAssertGreaterThan(c.r, c.g + 0.2)
    }
}

/// The pattern drill built from a word's chunk (one drill for words and grammar, owner 2026-12-06), and the study pack.
@MainActor
final class WordDrillTests: XCTestCase {
    private func word(_ json: String) throws -> StudyWord {
        StudyWord.make(id: "s", word: try JSONDecoder().decode(Word.self, from: Data(json.utf8)), order: 0)
    }

    private let card = """
    {"id":"w","headword":"補助","meaning_ja":"補助する","extras":{
      "usage_patterns":[{"scene":"","chunk":{"parts":[{"text":"申請","pos":"V"},{"text":"租屋","pos":"N","slot":true,
        "alts":[{"text":"學費","ja":"学費"},{"text":"交通","ja":"交通"}]},{"text":"補助","pos":"N"}],"ja":"家賃補助を申請する",
        "formula":[{"text":"申請"},{"text":"名詞","slot":true},{"text":"補助"}]},
        "example":{"zh":"我想申請租屋補助。","ja":"家賃補助を申請したい。"}}],
      "examples_extra":[{"zh":"他申請了學費補助。","ja":"彼は学費補助を申請した。","scene":""},{"zh":"補助很多。","ja":"","scene":""}]}}
    """

    func test_theShortDrillFromTheCardsOwnSentences() throws {
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let d = try XCTUnwrap(WordDrill.make(w, chunk: c, pack: nil))
        XCTAssertEqual(d.turns.map(\.stage), [.understand, .understand, .imitate, .imitate, .imitate, .imitate, .pattern, .pattern])
        // Only the sentences that say 申請 … 補助 in order (補助很多 does not).
        XCTAssertEqual(d.turns.filter { $0.stage == .understand }.map(\.sentence), ["我想申請租屋補助。", "他申請了學費補助。"])
        XCTAssertEqual(d.turns.filter { $0.stage == .imitate }.map(\.hidesKeys), [false, false, true, true])
        // 型で言う: the words natives put in the slot.
        XCTAssertEqual(d.turns.filter { $0.stage == .pattern }.map(\.cue), ["學費", "交通"])
        XCTAssertEqual(d.turns.filter { $0.stage == .pattern }.map(\.expected), ["申請學費補助", "申請交通補助"])
        // The word's own part is the blue key, the other fixed word plain, the slot a box.
        XCTAssertEqual(d.formula.map(\.kind), [.word, .slot, .key])
        XCTAssertEqual(d.turns.first?.keys, ["申請", "補助"])
        XCTAssertEqual(d.turns.first?.marks, ["補助"])
    }

    func test_thePacksSentencesComeFirst() throws {
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let pack = try JSONDecoder().decode(StudyPack.self, from: Data("""
        {"v":1,"drill":[{"chunk":"\(c.text)","examples":[{"zh":"你可以申請房租補助。","ja":"家賃の補助を申請できる。"}],
          "swaps":[{"cue":"育兒","cue_ja":"育児","zh":"申請育兒補助"},{"cue":"","cue_ja":"","zh":"x"}]}],
         "choices":[{"chunk":"\(c.text)","ja":"家賃補助を申請する","far":[{"text":"參加租屋","why":"…"}],"near":[],"one":[{"text":"申請租屋補貼","why":"…"}]}],
         "contrast":{"conclusion":[{"when":"広く支える","word":"補助"},{"when":"","word":"x"}],
          "quiz":[{"zh":"政府＿＿低收入家庭。","answer":"補貼","options":["補貼","補助"],"ja":"","why":""},
                  {"zh":"壞的","answer":"津貼","options":["補助"],"ja":"","why":""}]},
         "questions":[{"chunk":"\(c.text)","q":"你申請過補助嗎？","q_ja":"","model":"我申請過。","model_ja":""}]}
        """.utf8))
        let d = try XCTUnwrap(WordDrill.make(w, chunk: c, pack: pack))
        XCTAssertEqual(d.turns.first?.sentence, "你可以申請房租補助。")
        XCTAssertEqual(d.turns.filter { $0.stage == .pattern }.map(\.cue), ["育兒"])
        // Broken rows are dropped as they are read.
        XCTAssertEqual(pack.contrast?.conclusion.count, 1)
        XCTAssertEqual(pack.contrast?.quiz.count, 1)
        XCTAssertEqual(pack.contrast?.quiz.first?.filled, "政府補貼低收入家庭。")
        XCTAssertEqual(pack.choice(for: c.text)?.wrong(.one).map(\.text), ["申請租屋補貼"])
        XCTAssertEqual(pack.questions.count, 1)
    }

    func test_aChunkWithoutAFormulaHasNoDrill() throws {
        let w = try word(#"{"id":"w","headword":"傳統","meaning_ja":"伝統","extras":{"usage_chunks":[{"parts":[{"text":"傳統","pos":"N"},{"text":"文化","pos":"N"}],"ja":"伝統文化"}]}}"#)
        XCTAssertNil(WordDrill.make(w, chunk: try XCTUnwrap(w.chunk), pack: nil))
    }
}

/// The learning mode's review (2026-12-06): the form by stage, the wrong chunks by difficulty, the chunk rotation, and
/// the grade from the form, the answer and its time.
@MainActor
final class ReviewPlanTests: XCTestCase {
    private func word(_ json: String) throws -> StudyWord {
        StudyWord.make(id: "s1", word: try JSONDecoder().decode(Word.self, from: Data(json.utf8)), order: 0)
    }

    private let card = """
    {"id":"w","headword":"補助","meaning_ja":"補助する","extras":{
      "usage_patterns":[{"scene":"","chunk":{"parts":[{"text":"申請","pos":"V"},{"text":"租屋","pos":"N","slot":true,
        "alts":[{"text":"學費","ja":"学費"}]},{"text":"補助","pos":"N"}],"ja":"家賃補助を申請する",
        "formula":[{"text":"申請"},{"text":"名詞","slot":true},{"text":"補助"}]},
        "example":{"zh":"我想申請租屋補助。","ja":"家賃補助を申請したい。"}},
        {"scene":"","chunk":{"parts":[{"text":"政府","pos":"N"},{"text":"補助","pos":"V"}],"ja":"政府が補助する",
        "formula":[{"text":"政府"},{"text":"補助"},{"text":"名詞","slot":true}]},
        "example":{"zh":"政府補助學生。","ja":"政府が学生を補助する。"}}]}}
    """

    private func pack(_ chunk: String) throws -> StudyPack {
        try JSONDecoder().decode(StudyPack.self, from: Data("""
        {"v":1,"drill":[{"chunk":"\(chunk)","examples":[{"zh":"你可以申請房租補助。","ja":"家賃の補助を申請できる。"}],"swaps":[]}],
         "choices":[{"chunk":"\(chunk)","ja":"家賃補助を申請する",
           "far":[{"text":"參加活動","why":""},{"text":"打掃房間","why":""},{"text":"準備考試","why":""}],
           "near":[{"text":"申請租屋證明","why":""},{"text":"提供租屋補助","why":""},{"text":"取消租屋補助","why":""}],
           "one":[{"text":"申請租屋補貼","why":"差額"},{"text":"申請租屋輔助","why":""},{"text":"租屋申請補助","why":""}]}],
         "contrast":{"conclusion":[],"quiz":[{"zh":"政府＿＿低收入家庭。","answer":"補貼","options":["補貼","補助","津貼"],"ja":"政府が低所得世帯に補填する。","why":"差額を埋めるので補貼。"}]},
         "questions":[{"chunk":"\(chunk)","q":"你申請過什麼補助？","q_ja":"何の補助を申請したことがある？","model":"我申請過租屋補助。","model_ja":"家賃補助を申請したことがある。"}]}
        """.utf8))
    }

    func test_theFormsFollowTheStage() {
        XCTAssertEqual(ReviewPlan.forms(.see, roll: 7), [.chooseSay])
        XCTAssertEqual(ReviewPlan.forms(.hear, roll: 2).first, .chooseSay)
        XCTAssertEqual(ReviewPlan.forms(.hear, roll: 8).first, .sayChunk)
        XCTAssertEqual(ReviewPlan.forms(.say, roll: 5).first, .contrast)
        XCTAssertEqual(ReviewPlan.forms(.write, roll: 0).first, .saySentence)
        XCTAssertEqual(ReviewPlan.forms(.use, roll: 0).first, .ownAnswer)
        // Every stage can fall back to choosing a chunk: no word goes unasked for want of the pack.
        for stage in BookStage.allCases {
            for roll in 0..<10 { XCTAssertTrue(ReviewPlan.forms(stage, roll: roll).contains(.chooseSay), "\(stage) \(roll)") }
        }
    }

    func test_noWordIsAskedAlone() throws {
        // The meanings here are Japanese: read as a Japanese screen.
        let savedLang = L10n.lang
        defer { L10n.lang = savedLang }
        L10n.lang = "ja"
        let w = try word(card)
        let chunk = try XCTUnwrap(w.formulaChunks.first).text
        let p = try pack(chunk)
        for stage in BookStage.allCases {
            for roll in 0..<10 {
                let q = try XCTUnwrap(ReviewPlan.question(w, stage: stage, fast: false, pack: p, pool: ["打開電腦", "喝咖啡"],
                                                          lastAsked: [:], roll: roll, index: 0))
                XCTAssertNotEqual(q.expected, w.headword)
                XCTAssertFalse(q.options.contains { $0.text == w.headword && $0.right }, "\(q.form)")
            }
        }
    }

    func test_theWrongChunksGetCloserAsTheStageGoesUp() throws {
        // The meanings here are Japanese: read as a Japanese screen.
        let savedLang = L10n.lang
        defer { L10n.lang = savedLang }
        L10n.lang = "ja"
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let p = try pack(c.text)
        let see = try XCTUnwrap(ReviewPlan.make(.chooseSay, w, chunk: c, stage: .see, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(Set(see.options.filter { !$0.right }.map(\.text)), ["參加活動", "打掃房間", "準備考試"])
        let hear = try XCTUnwrap(ReviewPlan.make(.chooseSay, w, chunk: c, stage: .hear, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(Set(hear.options.filter { !$0.right }.map(\.text)), ["申請租屋證明", "提供租屋補助", "取消租屋補助"])
        let say = try XCTUnwrap(ReviewPlan.make(.chooseSay, w, chunk: c, stage: .say, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(Set(say.options.filter { !$0.right }.map(\.text)), ["申請租屋補貼", "申請租屋輔助", "租屋申請補助"])
        XCTAssertEqual(say.options.filter(\.right).map(\.text), [c.text])
        // Without the pack, other words' chunks stand in (never the answer twice).
        let bare = try XCTUnwrap(ReviewPlan.make(.chooseSay, w, chunk: c, stage: .say, pack: nil,
                                                 pool: ["打開電腦", c.text, "喝咖啡", "打開電腦"], roll: 0, index: 0))
        XCTAssertEqual(Set(bare.options.map(\.text)), [c.text, "打開電腦", "喝咖啡"])
        // One wrong chunk is too few to ask.
        XCTAssertNil(ReviewPlan.make(.chooseSay, w, chunk: c, stage: .say, pack: nil, pool: ["喝咖啡"], roll: 0, index: 0))
    }

    func test_theOtherFormsReadThePack() throws {
        // The meanings here are Japanese: read as a Japanese screen.
        let savedLang = L10n.lang
        defer { L10n.lang = savedLang }
        L10n.lang = "ja"
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let p = try pack(c.text)
        let contrast = try XCTUnwrap(ReviewPlan.make(.contrast, w, chunk: c, stage: .say, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(contrast.options.count, 2)
        XCTAssertEqual(contrast.right, "補貼")
        XCTAssertEqual(contrast.before, "政府")
        XCTAssertEqual(contrast.after, "低收入家庭。")
        XCTAssertEqual(contrast.note, "差額を埋めるので補貼。")
        let three = try XCTUnwrap(ReviewPlan.make(.contrast, w, chunk: c, stage: .write, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(three.options.count, 3)
        XCTAssertGreaterThan(three.strength, contrast.strength)
        let sentence = try XCTUnwrap(ReviewPlan.make(.saySentence, w, chunk: c, stage: .write, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(sentence.expected, "你可以申請房租補助。")
        XCTAssertEqual(sentence.ask, "家賃の補助を申請できる。")
        XCTAssertTrue(sentence.showsFormula)
        let own = try XCTUnwrap(ReviewPlan.make(.ownAnswer, w, chunk: c, stage: .use, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertEqual(own.question, "你申請過什麼補助？")
        XCTAssertEqual(own.keys, ["申請", "補助"])
        // Without the pack: no similar-word quiz and no question.
        XCTAssertNil(ReviewPlan.make(.contrast, w, chunk: c, stage: .say, pack: nil, pool: [], roll: 0, index: 0))
        XCTAssertNil(ReviewPlan.make(.ownAnswer, w, chunk: c, stage: .use, pack: nil, pool: [], roll: 0, index: 0))
        // 段2 shows the formula as a hint; 段3 does not.
        XCTAssertTrue(try XCTUnwrap(ReviewPlan.make(.sayChunk, w, chunk: c, stage: .hear, pack: nil, pool: [], roll: 0, index: 0)).showsFormula)
        XCTAssertFalse(try XCTUnwrap(ReviewPlan.make(.sayChunk, w, chunk: c, stage: .say, pack: nil, pool: [], roll: 0, index: 0)).showsFormula)
    }

    func test_eachTimeAnotherChunk() throws {
        let w = try word(card)
        let chunks = ReviewPlan.chunks(w).map(\.text)
        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(ReviewPlan.nextChunk(ReviewPlan.chunks(w), lastAsked: [:])?.text, chunks[0])
        XCTAssertEqual(ReviewPlan.nextChunk(ReviewPlan.chunks(w), lastAsked: [chunks[0]: Date()])?.text, chunks[1])
        let old = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(ReviewPlan.nextChunk(ReviewPlan.chunks(w), lastAsked: [chunks[0]: Date(), chunks[1]: old])?.text, chunks[1])
        // A word with no chunk is not asked.
        let bare = try word(#"{"id":"w2","headword":"傳統","meaning_ja":"伝統"}"#)
        XCTAssertNil(ReviewPlan.question(bare, stage: .see, fast: true, pack: nil, pool: ["喝咖啡", "打開電腦"], lastAsked: [:],
                                         roll: 0, index: 0))
    }

    func test_theGradeFromTheFormTheAnswerAndItsTime() throws {
        // The meanings here are Japanese: read as a Japanese screen.
        let savedLang = L10n.lang
        defer { L10n.lang = savedLang }
        L10n.lang = "ja"
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let q = try XCTUnwrap(ReviewPlan.make(.sayChunk, w, chunk: c, stage: .say, pack: nil, pool: [], roll: 0, index: 0))
        // Within 1.5 times the usual time: Good, a full recall.
        let good = ReviewGrade.of(q, correct: true, ms: 7000, usualMs: 6000, helped: false, inHead: false)
        XCTAssertFalse(good.hard)
        XCTAssertEqual(good.gain, 1)
        XCTAssertEqual(good.evidence, "recall")
        // Slower, or helped: Hard.
        XCTAssertTrue(ReviewGrade.of(q, correct: true, ms: 9500, usualMs: 6000, helped: false, inHead: false).hard)
        XCTAssertTrue(ReviewGrade.of(q, correct: true, ms: 2000, usualMs: 6000, helped: true, inHead: false).hard)
        // Wrong is never Hard (it is Again on the server).
        XCTAssertFalse(ReviewGrade.of(q, correct: false, ms: 20000, usualMs: 6000, helped: true, inHead: false).hard)
        // Said in the head: the learner's own mark counts less.
        XCTAssertEqual(ReviewGrade.of(q, correct: true, ms: 3000, usualMs: nil, helped: false, inHead: true).gain, ReviewPlan.inHeadMax)
        // A choice made too fast to have been read is Hard; a choice is weak evidence.
        let pick = try XCTUnwrap(ReviewPlan.make(.pick, w, chunk: c, stage: .see, pack: nil, pool: ["喝咖啡", "打開電腦"], roll: 0, index: 0))
        let fast = ReviewGrade.of(pick, correct: true, ms: 400, usualMs: nil, helped: false, inHead: false)
        XCTAssertTrue(fast.hard)
        XCTAssertEqual(fast.gain, 0.5)
        XCTAssertEqual(fast.evidence, "choice")
    }

    func test_theUsualTimeIsTheMedianOfTheLastAnswers() throws {
        XCTAssertNil(ReviewTimes.median([1, 2, 3, 4]))
        XCTAssertEqual(ReviewTimes.median([5, 1, 3, 2, 4]), 3)
        XCTAssertEqual(ReviewTimes.median([1, 2, 3, 4, 5, 6]), 3)
        let d = try XCTUnwrap(UserDefaults(suiteName: "ReviewPlanTests"))
        d.removePersistentDomain(forName: "ReviewPlanTests")
        for ms in 1...40 { ReviewTimes.note(.pick, ms: ms * 100, defaults: d) }
        // Only the last 30 are kept (1100 … 4000): their median.
        XCTAssertEqual(ReviewTimes.usual(.pick, defaults: d), 2550)
        XCTAssertNil(ReviewTimes.usual(.sayChunk, defaults: d))
    }

    func test_aSentenceSaidAnotherWayStillCounts() throws {
        // The meanings here are Japanese: read as a Japanese screen.
        let savedLang = L10n.lang
        defer { L10n.lang = savedLang }
        L10n.lang = "ja"
        let w = try word(card)
        let c = try XCTUnwrap(w.formulaChunks.first)
        let p = try pack(c.text)
        let q = try XCTUnwrap(ReviewPlan.make(.saySentence, w, chunk: c, stage: .write, pack: p, pool: [], roll: 0, index: 0))
        XCTAssertTrue(ReviewJudge.judge("你可以申請房租補助", q))
        // The chunk's words in order, about as long, other words for the rest.
        XCTAssertTrue(ReviewJudge.judge("我們能申請房屋補助", q))
        // Without the chunk's words: not the form asked.
        XCTAssertFalse(ReviewJudge.judge("你可以拿到房租的錢", q))
    }
}
