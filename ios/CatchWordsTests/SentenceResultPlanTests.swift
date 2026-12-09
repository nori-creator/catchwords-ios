import XCTest
@testable import CatchWords

/// `SentenceResultPlan`: what the sentence result screen shows from a reading (第6版, 2026-12-08).
final class SentenceResultPlanTests: XCTestCase {

    func testTotalIsTheMeanOfWhatWasMeasured() {
        XCTAssertEqual(SentenceResultPlan.total(.init(understood: 82, pauses: 50, speed: 67)), 66)
        XCTAssertEqual(SentenceResultPlan.total(.init(understood: nil, pauses: 50, speed: 100)), 75)
    }

    func testHeardMaskMarksTheCharactersOutsideTheHeardRun() {
        let sentence = "我每天早上都喝一杯咖啡。"  // l10n-ignore
        let mask = SentenceResultPlan.heardMask(sentence: sentence, heard: "我每天早上都喝一杯")  // l10n-ignore
        XCTAssertEqual(mask.count, sentence.count)
        XCTAssertEqual(Array(mask.prefix(9)), Array(repeating: true, count: 9))
        XCTAssertEqual(mask[9], false)
        XCTAssertEqual(mask[10], false)
        XCTAssertEqual(mask[11], true, "punctuation is not read")
    }

    func testHeardMaskIgnoresTonesAndCharacterChoice() {
        // The recognizer may write another character with the same syllable: heard all the same.
        let mask = SentenceResultPlan.heardMask(sentence: "喝咖啡", heard: "喝卡飛")  // l10n-ignore
        XCTAssertEqual(mask, [true, true, true])
    }

    func testWordsKeepTheUnheardWordTogether() {
        let words = SentenceResultPlan.words(sentence: "我每天早上都喝一杯咖啡。", heard: "我每天早上都喝一杯")  // l10n-ignore
        XCTAssertEqual(words.map(\.text).joined(), "我每天早上都喝一杯咖啡")  // l10n-ignore
        let missed = words.filter { !$0.heard }.map(\.text).joined()
        XCTAssertTrue(missed.contains("咖啡"))  // l10n-ignore
        XCTAssertFalse(words.filter(\.heard).contains { $0.text.contains("咖") })  // l10n-ignore
        XCTAssertTrue(SentenceResultPlan.words(sentence: "我喝咖啡。", heard: nil).isEmpty)  // l10n-ignore
    }

    func testCommaSharesCountTheSyllablesBeforeEachComma() {
        let shares = SentenceResultPlan.commaShares("週末我想去圖書館，看一下午的書。")  // l10n-ignore
        XCTAssertEqual(shares.count, 1)
        XCTAssertEqual(shares[0], 8.0 / 14.0, accuracy: 1e-9)
        XCTAssertTrue(SentenceResultPlan.commaShares("我喝咖啡，").isEmpty, "a comma at the end is left out")  // l10n-ignore
    }

    func testAPauseAtTheCommaIsToldApartFromOneInTheMiddleOfAPhrase() {
        // 14 syllables over 5 s with two pauses: 0.8–1.1 s (after about 3 syllables) and 2.75–3.15 s (where the
        // comma's 8 of 14 syllables fall at the learner's own pace).
        let p = SentenceProsody(rate: 3.3, pauses: 2, syllables: 14, range: 8, start: 0, end: 5,
                                pauseSpans: [0.8...1.1, 2.75...3.15])
        let pauses = SentenceResultPlan.pauses(p, sentence: "週末我想去圖書館，看一下午的書。")  // l10n-ignore
        XCTAssertEqual(pauses.count, 2)
        XCTAssertEqual(pauses[0].atComma, false)
        XCTAssertEqual(pauses[1].atComma, true)
        XCTAssertEqual(pauses[1].length, 0.4, accuracy: 1e-9)
        let commas = SentenceResultPlan.commaTimes(p, sentence: "週末我想去圖書館，看一下午的書。")  // l10n-ignore
        XCTAssertEqual(commas.count, 1)
        XCTAssertTrue(commas[0].paused)
        XCTAssertEqual(commas[0].time, 2.95, accuracy: 1e-9)
    }

    func testSoundingTimeSkipsThePauses() {
        let p = SentenceProsody(rate: 4, pauses: 1, syllables: 8, range: 8, start: 0.5, end: 2.5, pauseSpans: [1.4...1.6])
        let segs = SentenceResultPlan.segments(p)
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(SentenceResultPlan.sounding(segs), 1.8, accuracy: 1e-9)
        XCTAssertEqual(SentenceResultPlan.sounding(before: 1.5, segs), 0.9, accuracy: 1e-9)
        XCTAssertEqual(SentenceResultPlan.time(atSounding: 1.0, segs), 1.7, accuracy: 1e-9)
    }

    func testTheModelsMelodyLinesUpWithTheLearnersSpeechAndBreaksAtTheirPause() {
        let model = [Double?](repeating: 3.0, count: 40)
        let mp = SentenceProsody(rate: 8, pauses: 0, syllables: 8, range: 8, start: 0, end: 1)
        let lp = SentenceProsody(rate: 4, pauses: 1, syllables: 8, range: 8, start: 0.5, end: 2.5, pauseSpans: [1.4...1.6])
        let runs = SentenceResultPlan.modelOnLearner(model, model: mp, learner: lp)
        XCTAssertEqual(runs.count, 2)
        // The learner's pause is 0.9–1.1 s from the start of their speech: nothing of the model is drawn inside it.
        for run in runs {
            for point in run { XCTAssertFalse(point.t > 0.9 + 1e-9 && point.t < 1.1 - 1e-9) }
        }
        XCTAssertLessThan(runs[0].first?.t ?? 1, 0.1)
        XCTAssertGreaterThan(runs[1].last?.t ?? 0, 1.9)
    }

    /// The phone's tokenizer cuts 一杯 and 每天 into characters; the result lists them as one word, and the card's own
    /// word whole.
    func testNumbersMeasuresAndTheCardsWordStayWhole() {
        func cut(_ parts: [String]) -> [(text: String, start: Int)] {
            var at = 0
            return parts.map { p in defer { at += p.count }; return (p, at) }
        }
        func texts(_ parts: [String], known: [String] = []) -> [String] {
            SentenceResultPlan.joined(cut(parts), known: known).map(\.text)
        }
        XCTAssertEqual(texts(["我", "每", "天", "喝", "一", "杯", "咖啡"]), ["我", "每天", "喝", "一杯", "咖啡"]) // l10n-ignore
        XCTAssertEqual(texts(["三", "十", "五", "歲"]), ["三十五歲"]) // l10n-ignore
        XCTAssertEqual(texts(["這", "兩", "本", "書"]), ["這兩本", "書"]) // l10n-ignore
        XCTAssertEqual(texts(["一", "起", "去"]), ["一", "起", "去"], "起 is not a measure word") // l10n-ignore
        XCTAssertEqual(texts(["公司", "刪", "減", "了", "預算"], known: ["刪減"]), ["公司", "刪減", "了", "預算"]) // l10n-ignore
        XCTAssertEqual(texts(["公司", "刪", "減少"], known: ["刪減"]), ["公司", "刪", "減少"], "a word only when it is spelled exactly") // l10n-ignore
        // Tokens that do not touch (punctuation between them) stay apart.
        let apart = SentenceResultPlan.joined([("一", 0), ("杯", 2)], known: []).map(\.text) // l10n-ignore
        XCTAssertEqual(apart, ["一", "杯"]) // l10n-ignore
    }
}
