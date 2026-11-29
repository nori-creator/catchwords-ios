import XCTest
@testable import CatchWords

/// 発音の成長グラフ（案 A の六角形）: the six elements from the learner's own tries.
final class PronunciationProfileTests: XCTestCase {
    typealias Attempt = PronunciationHistory.Attempt
    typealias Parts = PronunciationHistory.Parts

    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func attempt(daysAgo: Double, tones: [Int], parts: [Parts]) -> Attempt {
        Attempt(at: now.addingTimeInterval(-daysAgo * 86_400), score: 80, tones: tones, syllables: parts.map(\.pitch),
                understood: true, parts: parts)
    }

    func parts(_ pitch: Int, length: Int = 90, loudness: Int = 90, consonant: Int? = nil) -> Parts {
        Parts(pitch: pitch, length: length, loudness: loudness, consonant: consonant)
    }

    func testEachSyllableGoesToItsElement() {
        let history: [String: [Attempt]] = [
            "水果": [attempt(daysAgo: 1, tones: [3, 3], parts: [parts(40), parts(90)])],     // 水 said 2nd: 変調
            "桌子": [attempt(daysAgo: 1, tones: [1, 5], parts: [parts(88), parts(50)])],     // 子 light: 軽声
            "學校": [attempt(daysAgo: 1, tones: [2, 4], parts: [parts(70, consonant: 100), parts(80)])],
        ]
        let s = PronunciationProfile.samples(history, from: now.addingTimeInterval(-7 * 86_400), to: now)
        XCTAssertEqual(s.elements[.sandhi]?.sorted(), [40, 50])
        XCTAssertEqual(s.elements[.tone]?.sorted(), [70, 80, 88, 90])
        XCTAssertEqual(s.tones[3], [90])
        XCTAssertEqual(s.tones[2], [70])
        XCTAssertEqual(s.elements[.consonant], [100])
        XCTAssertEqual(s.elements[.loudness]?.count, 6)
        XCTAssertEqual(s.elements[.rhythm]?.count, 6)
        XCTAssertNil(s.elements[.vowel], "vowels are not measured yet")
    }

    func testTooFewSyllablesShowNothing() {
        let history: [String: [Attempt]] = [
            "學校": [attempt(daysAgo: 1, tones: [2, 4], parts: [parts(70), parts(80)])],
        ]
        let r = PronunciationProfile.report(history, now: now)
        XCTAssertNil(r.score(.tone).value)
        XCTAssertEqual(r.score(.tone).count, 2)
        XCTAssertEqual(r.score(.tone).missing, PronunciationProfile.minSyllables - 2)
        XCTAssertNil(r.score(.vowel).value)
        XCTAssertEqual(r.score(.vowel).missing, 0, "never measured: 準備中, not 「あと n」")
        XCTAssertNil(r.native)
    }

    func testOldTriesWithoutPartsAreLeftOut() throws {
        let old = #"{"at": 0, "score": 77, "tones": [2, 4], "syllables": [70, 84]}"#
        let decoded = try JSONDecoder().decode(Attempt.self, from: Data(old.utf8))
        XCTAssertNil(decoded.parts)
        let s = PronunciationProfile.samples(["學校": [decoded]], from: .distantPast, to: .distantFuture)
        XCTAssertTrue(s.elements.isEmpty)
    }

    func testReportComparesWithTheWeekBefore() {
        var history: [String: [Attempt]] = [:]
        // This week: 學校 ×5 (10 full tones at 84, loudness 92, length 80); last week: 5 tries at 70 / 88 / 74.
        history["學校"] = (0..<5).map { _ in attempt(daysAgo: 2, tones: [2, 4],
                                                       parts: [parts(84, length: 80, loudness: 92), parts(84, length: 80, loudness: 92)]) }
            + (0..<5).map { _ in attempt(daysAgo: 9, tones: [2, 4],
                                         parts: [parts(70, length: 74, loudness: 88), parts(70, length: 74, loudness: 88)]) }
        let r = PronunciationProfile.report(history, now: now)
        XCTAssertEqual(r.score(.tone).value, 84)
        XCTAssertEqual(r.score(.tone).previous, 70)
        XCTAssertEqual(r.score(.tone).delta, 14)
        XCTAssertEqual(r.score(.loudness).delta, 4)
        XCTAssertEqual(r.score(.rhythm).delta, 6)
        XCTAssertEqual(r.mostImproved, .tone)
        // Tone 84 (.25), loudness 92 (.10), rhythm 80 (.10): (21 + 9.2 + 8) / .45 = 84.9 → 85.
        XCTAssertEqual(r.native, 85)
        XCTAssertEqual(r.previousNative, 75)  // (17.5 + 8.8 + 7.4) / .45 = 74.9
        XCTAssertEqual(r.nativeDelta, 10)
        // Gains to the natives (97): tone .25 × 13 = 3.25, loudness .10 × 5, rhythm .10 × 17 = 1.7.
        XCTAssertEqual(r.next, .tone)
        XCTAssertEqual(r.tones[2]?.value, nil, "5 syllables of the 2nd tone are not enough")
    }

    func testNativeNeedsTheTonesAndThreeElements() {
        XCTAssertNil(PronunciationProfile.native([.loudness: 90, .rhythm: 90, .consonant: 90]), "no tones")
        XCTAssertNil(PronunciationProfile.native([.tone: 90, .rhythm: 90]), "two elements")
        XCTAssertEqual(PronunciationProfile.native([.tone: 80, .loudness: 90, .rhythm: 70]), 80)
    }

    func testTrendIsOldestFirst() {
        let history: [String: [Attempt]] = [
            "學校": (0..<5).map { _ in attempt(daysAgo: 1, tones: [2, 4], parts: [parts(90), parts(90)]) },
        ]
        let points = PronunciationProfile.trend(history, now: now, count: 4)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points.last?.native, 90)
        XCTAssertNil(points.first?.native)
        XCTAssertLessThan(points[0].end, points[3].end)
    }

    func testTheHexagonStartsAtTheTop() {
        let top = PronunciationProfile.corner(.tone, radius: 100, center: (x: 150, y: 150))
        XCTAssertEqual(top.x, 150, accuracy: 1e-9)
        XCTAssertEqual(top.y, 50, accuracy: 1e-9)
        let bottom = PronunciationProfile.corner(.vowel, radius: 100, center: (x: 150, y: 150))
        XCTAssertEqual(bottom.y, 250, accuracy: 1e-9)
    }
}
