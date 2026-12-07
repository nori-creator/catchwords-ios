import XCTest
@testable import CatchWords

/// The learning mode's spoken turns through the pronunciation work's pass line (2026-12-07): how a sentence's readings
/// become its syllables, and the three tries of a turn heard only.
@MainActor
final class SpokenTurnTests: XCTestCase {
    private func unit(_ c: String, _ z: String?, _ p: String?) -> SentenceUnit {
        SentenceUnit(char: c, pinyin: p, zhuyin: z)
    }

    func test_aSentenceWithPunctuationIsCutIntoItsHanSyllables() {
        let units = [unit("我", "ㄨㄛˇ", "wǒ"), unit("喜", "ㄒㄧˇ", "xǐ"), unit("歡", "ㄏㄨㄢ", "huān"),
                     unit("咖", "ㄎㄚ", "kā"), unit("啡", "ㄈㄟ", "fēi"), unit("。", nil, nil)]
        let han = SpokenTurn.han("我喜歡咖啡。")
        XCTAssertEqual(han, "我喜歡咖啡")
        let tones = SpokenTurn.tones(han, units: units)
        XCTAssertEqual(tones?.syllables.map(\.char), ["我", "喜", "歡", "咖", "啡"])
        XCTAssertEqual(tones?.syllables.map(\.tone), [3, 3, 1, 1, 1])
    }

    func test_theReadingsMustBeThisSentences() {
        let units = [unit("我", "ㄨㄛˇ", "wǒ"), unit("們", "˙ㄇㄣ", "men")]
        XCTAssertNil(SpokenTurn.tones("我好", units: units), "another sentence's readings")
        XCTAssertNil(SpokenTurn.tones("我們好", units: units), "a character without its reading")
    }

    func test_aMissingZhuyinFallsBackToThePinyin() {
        let units = [unit("學", nil, "xué"), unit("校", nil, "xiào")]
        XCTAssertEqual(SpokenTurn.tones("學校", units: units)?.syllables.map(\.tone), [2, 4])
    }

    func test_noReadingAtAllIsNotScored() {
        XCTAssertNil(SpokenTurn.tones("學校", units: [unit("學", nil, nil), unit("校", nil, nil)]))
    }

    func test_onlyHanCharactersAreMeasured() {
        XCTAssertEqual(SpokenTurn.han("我買了 3 杯！OK"), "我買了杯")
        XCTAssertEqual(SpokenTurn.han(""), "")
    }

    func test_theWordStillMatchesItsHomophone() {
        XCTAssertTrue(SpeechCheck.matches("我要買雨傘。", expected: "雨傘", pinyin: "yǔsǎn"))
        XCTAssertTrue(SpeechCheck.matches("語散", expected: "雨傘", pinyin: "yǔsǎn"), "same syllables, other characters")
        XCTAssertFalse(SpeechCheck.matches("", expected: "雨傘", pinyin: "yǔsǎn"))
        XCTAssertFalse(SpeechCheck.matches("下雨", expected: "雨傘", pinyin: "yǔsǎn"))
    }

    func test_aTurnHeardOnlyHasThreeTries() {
        let turn = SpokenTurn()
        turn.prepare("我們一起去台北車站吃午餐吧")  // longer than the pass line judges: heard only
        XCTAssertEqual(turn.step(said: false), .again(left: 2))
        XCTAssertEqual(turn.step(said: false), .again(left: 1))
        XCTAssertEqual(turn.step(said: false), .wrong)
        XCTAssertEqual(turn.misses, 3)
    }

    func test_aPassAfterAMissIsCounted() {
        let turn = SpokenTurn()
        turn.prepare("我們一起去台北車站吃午餐吧")
        XCTAssertEqual(turn.step(said: false), .again(left: 2))
        XCTAssertEqual(turn.step(said: true), .next)
        XCTAssertEqual(turn.misses, 1, "said on the second try: Hard in a review")
    }

    func test_aNewQuestionStartsItsTriesAgain() {
        let turn = SpokenTurn()
        turn.prepare("我們一起去台北車站吃午餐吧")
        _ = turn.step(said: false)
        _ = turn.step(said: false)
        turn.prepare("我們一起去台北車站吃午餐吧")  // the same sentence asked again later
        XCTAssertEqual(turn.used, 0)
        XCTAssertEqual(turn.misses, 0)
        XCTAssertEqual(turn.step(said: false), .again(left: 2))
    }

    func test_onlyShortTargetsAreJudgedByThePassLine() {
        XCTAssertEqual(SpokenTurn.gateLongest, 6)
        let turn = SpokenTurn()
        turn.prepare("我們一起去台北車站吃午餐吧")
        XCTAssertNil(turn.tones, "a sentence of twelve syllables is heard only")
        XCTAssertNil(turn.check)
    }
}
