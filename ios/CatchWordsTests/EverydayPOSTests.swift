import XCTest
@testable import CatchWords

/// The part of speech under the headword in everyday names (owner 2026-12-01: 「教科書の品詞の区別は使わないで、一般的な
/// 品詞の分け方して」). Every spelling the cards hold — the textbook's codes, Japanese and English words — reads as one kind.
/// Run on its own by ios-check.yml.
final class EverydayPOSTests: XCTestCase {
    func testTheTextbookCodesAreEverydayKinds() {
        XCTAssertEqual(EverydayPOS.parse("N"), [.noun])
        XCTAssertEqual(EverydayPOS.parse("V"), [.verb])
        XCTAssertEqual(EverydayPOS.parse("Vi"), [.verb])
        XCTAssertEqual(EverydayPOS.parse("V-sep"), [.verb])  // 睡覺: a separable verb is a verb
        XCTAssertEqual(EverydayPOS.parse("Vp"), [.verb])
        XCTAssertEqual(EverydayPOS.parse("Vst"), [.verb])  // 喜歡 takes an object
        XCTAssertEqual(EverydayPOS.parse("Vs"), [.adjective])  // 漂亮
        XCTAssertEqual(EverydayPOS.parse("Vs-attr"), [.adjective])
        XCTAssertEqual(EverydayPOS.parse("Vaux"), [.auxiliary])
        XCTAssertEqual(EverydayPOS.parse("Adv"), [.adverb])
        XCTAssertEqual(EverydayPOS.parse("Conj"), [.conjunction])
        XCTAssertEqual(EverydayPOS.parse("Prep"), [.preposition])
        XCTAssertEqual(EverydayPOS.parse("M"), [.measure])
        XCTAssertEqual(EverydayPOS.parse("Ptc"), [.particle])
        XCTAssertEqual(EverydayPOS.parse("Det"), [.determiner])
    }

    func testJapaneseAndEnglishWordsOnOlderCards() {
        XCTAssertEqual(EverydayPOS.parse("名詞"), [.noun])
        XCTAssertEqual(EverydayPOS.parse("自動詞"), [.verb])
        XCTAssertEqual(EverydayPOS.parse("名詞/動詞"), [.noun, .verb])  // 主張
        XCTAssertEqual(EverydayPOS.parse("状態動詞(形容詞)"), [.adjective])
        XCTAssertEqual(EverydayPOS.parse("代名詞"), [.pronoun])
        XCTAssertEqual(EverydayPOS.parse("助動詞"), [.auxiliary])
        XCTAssertEqual(EverydayPOS.parse("離合詞"), [.verb])
        XCTAssertEqual(EverydayPOS.parse("noun"), [.noun])
        XCTAssertEqual(EverydayPOS.parse("n."), [.noun])
        XCTAssertEqual(EverydayPOS.parse("V, N"), [.verb, .noun])
    }

    func testNothingKnownShowsNothing() {
        XCTAssertEqual(EverydayPOS.parse(nil), [])
        XCTAssertEqual(EverydayPOS.parse(""), [])
        XCTAssertEqual(EverydayPOS.parse("  "), [])
        XCTAssertEqual(EverydayPOS.parse("???"), [])
    }
}
