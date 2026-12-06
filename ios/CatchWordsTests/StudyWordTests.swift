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
