import XCTest
@testable import CatchWords

/// 文を読む: which sentences are read, how much of one the recognizer heard, the scored elements, and the melody line.
final class SentenceReadingTests: XCTestCase {
    private func sentence(_ text: String, _ headword: String) -> SentenceReading.Sentence {
        SentenceReading.Sentence(text: text, translation: nil, headword: headword)
    }

    func testPickKeepsSentencesOfTheRightLengthOnceAndAtMostTwoPerWord() {
        let candidates = [
            sentence("我每天早上都喝咖啡。", "咖啡"),  // l10n-ignore
            sentence("我每天早上都喝咖啡。", "咖啡"),  // l10n-ignore
            sentence("咖啡很香。", "咖啡"),  // l10n-ignore — four syllables: too short
            sentence("這杯咖啡有一點苦。", "咖啡"),  // l10n-ignore
            sentence("我們去咖啡廳聊天吧。", "咖啡"),  // l10n-ignore — a third sentence of the same word
            sentence("他在圖書館看書看了三個小時。", "圖書館"),  // l10n-ignore
        ]
        let picked = SentenceReading.pick(candidates).map(\.text)
        XCTAssertEqual(picked, ["我每天早上都喝咖啡。", "這杯咖啡有一點苦。", "他在圖書館看書看了三個小時。"])  // l10n-ignore
        XCTAssertEqual(SentenceReading.pick(candidates, count: 1).count, 1)
    }

    func testSyllablesCountHanAndDigitsOnly() {
        XCTAssertEqual(SentenceReading.syllables("我買了3杯咖啡！"), 7)  // l10n-ignore
    }

    func testUnderstood() {
        let text = "我每天早上都喝咖啡。"  // l10n-ignore
        XCTAssertEqual(SentenceReading.understood(heard: "我每天早上都喝咖啡", sentence: text).0, .yes)
        // one syllable of nine missing: 8/9 is under 0.9
        XCTAssertEqual(SentenceReading.understood(heard: "我每天早上喝咖啡", sentence: text).0, .almost)  // l10n-ignore
        XCTAssertEqual(SentenceReading.understood(heard: "我想喝茶", sentence: text).0, .hard)  // l10n-ignore
        XCTAssertEqual(SentenceReading.understood(heard: nil, sentence: text).0, .hard)
        // the recognizer's other characters of the same sound count (toneless syllables)
        XCTAssertEqual(SentenceReading.understood(heard: "我每天早上都和咖啡", sentence: text).0, .yes)  // l10n-ignore
    }

    func testOnlySpeedAndPausesAreScored() {
        let slow = SentenceProsody(rate: 2.8, pauses: 3, syllables: 12, range: 3.0, start: 0, end: 5)
        let scores = SentenceReading.scores(slow)
        XCTAssertEqual(scores.map(\.element), [.speed, .pauses])
        XCTAssertTrue(scores.allSatisfy { $0.score < 100 })
        let native = SentenceProsody(rate: 4.6, pauses: 0, syllables: 12, range: 8, start: 0, end: 3)
        XCTAssertTrue(SentenceReading.scores(native).allSatisfy { $0.score == 100 })
        XCTAssertEqual(SentenceReading.usualPauses(syllables: 12), 0)
        XCTAssertEqual(SentenceReading.usualPauses(syllables: 24), 1)
    }

    func testLineStretchesTheSpeechAcrossTheWidth() throws {
        let range = SpeakerRange(low: 0, high: 12)
        let times = (0..<100).map { Double($0) * 0.01 }
        // voice from 0.2 s to 0.8 s rising from 0 to 12 semitones; none outside
        let pitch: [Double?] = times.map { t in (0.2...0.8).contains(t) ? (t - 0.2) / 0.6 * 12 : nil }
        let line = SentenceReading.line(pitch: pitch, times: times, start: 0.2, end: 0.8, range: range, points: 10)
        XCTAssertEqual(line.count, 10)
        let first = try XCTUnwrap(line.first ?? nil), last = try XCTUnwrap(line.last ?? nil)
        XCTAssertLessThan(first, 1.6)
        XCTAssertGreaterThan(last, 4.4)
        XCTAssertEqual(SentenceReading.line(pitch: pitch, times: times, start: 0.8, end: 0.2, range: range), [])
    }

    func testPausePartsAreShareOfTheSpeech() {
        let p = SentenceProsody(rate: 4, pauses: 1, syllables: 10, range: 8, start: 1, end: 3, pauseSpans: [1.5...1.9])
        let parts = SentenceReading.pauseParts(p)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0].lowerBound, 0.25, accuracy: 1e-9)
        XCTAssertEqual(parts[0].upperBound, 0.45, accuracy: 1e-9)
    }

    func testSummary() throws {
        let now = Date()
        let results = [
            SentenceReading.Result(date: now, syllables: 10, rate: 3, pauses: 2, range: 6, understood: .yes),
            SentenceReading.Result(date: now, syllables: 10, rate: 5, pauses: 0, range: 8, understood: .hard),
            SentenceReading.Result(date: now, syllables: 10, rate: 4, pauses: 1, range: nil, understood: nil),
        ]
        let sum = try XCTUnwrap(SentenceReading.summary(results))
        XCTAssertEqual(sum.rate, 4, accuracy: 1e-9)
        XCTAssertEqual(sum.pausesPerSentence, 1, accuracy: 1e-9)
        XCTAssertEqual(sum.understood, 1)
        XCTAssertEqual(sum.heard, 2)
        XCTAssertNil(SentenceReading.summary([]))
    }
}
