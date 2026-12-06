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
