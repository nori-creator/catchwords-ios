import Foundation
import Observation

/// 発音ラボの「耳」(2026-12-06, owner: 「最高の発音矯正・発音判定」). The lab's natives' readings test the engine on
/// natives; what decides whether it serves a learner is the learner's own voice judged by a native ear — the
/// ground truth the top pronunciation apps are built on. Here a learner (the owner, a Japanese speaker) reads the words,
/// a Taiwanese native listens without seeing the engine and marks each syllable right or wrong, and the table says how
/// often the engine agrees with that ear (and, with two raters, how often two ears agree — the ceiling).
///
/// The learner's recordings live apart from the natives' (`EarStore.folder`), so they can never become a natives' band.
/// On this phone only; the export of the lab carries them for the developer.
nonisolated struct LearnerTake: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let at: Date
    /// A code for the learner, never a name.
    let learner: String
    let headword: String
    let zhuyin: String?
    /// The word's tones in the dictionary (what the learner meant to say).
    let tones: [Int]
    let range: SpeakerRange
    let take: ProsodyTake
}

/// One native's mark on one syllable.
nonisolated struct EarMark: Codable, Sendable, Equatable {
    enum Verdict: String, Codable, Sendable { case right, wrong, unsure }
    var verdict: Verdict
    /// With `wrong`: the tone the native heard instead (1–4, 5 = neutral), when they could tell.
    var heard: Int?

    static let right = EarMark(verdict: .right)
    static let unsure = EarMark(verdict: .unsure)
    static func wrong(_ heard: Int? = nil) -> EarMark { EarMark(verdict: .wrong, heard: heard) }
}

/// One native's marks on one learner recording, a mark per syllable.
nonisolated struct EarRating: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let takeID: UUID
    /// A code for the native, never a name.
    let rater: String
    let at: Date
    var marks: [EarMark]
}

@MainActor
@Observable
final class EarStore {
    static let shared = EarStore()

    private(set) var takes: [LearnerTake] = []
    private(set) var ratings: [EarRating] = []

    private init() { load() }

    nonisolated static var folder: URL { LabStore.folder.appendingPathComponent("Learner", isDirectory: true) }
    nonisolated private static var takesIndex: URL { folder.appendingPathComponent("takes.json") }
    nonisolated private static var ratingsIndex: URL { folder.appendingPathComponent("ratings.json") }
    nonisolated static func audioURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).wav") }

    func add(_ take: LearnerTake, samples: [Float]) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? AudioSamples.wav(samples).write(to: Self.audioURL(take.id), options: .atomic)
        takes.append(take)
        save()
    }

    func remove(_ id: UUID) {
        takes.removeAll { $0.id == id }
        ratings.removeAll { $0.takeID == id }
        try? FileManager.default.removeItem(at: Self.audioURL(id))
        save()
    }

    /// Every recording of one learner, and every mark on them.
    func removeLearner(_ code: String) {
        for t in takes where t.learner == code { try? FileManager.default.removeItem(at: Self.audioURL(t.id)) }
        let gone = Set(takes.filter { $0.learner == code }.map(\.id))
        takes.removeAll { gone.contains($0.id) }
        ratings.removeAll { gone.contains($0.takeID) }
        save()
    }

    /// Every mark one native gave.
    func removeRater(_ code: String) {
        ratings.removeAll { $0.rater == code }
        save()
    }

    /// A native's marks on a recording (replacing their earlier marks on it).
    func rate(_ takeID: UUID, rater: String, marks: [EarMark]) {
        ratings.removeAll { $0.takeID == takeID && $0.rater == rater }
        ratings.append(EarRating(id: UUID(), takeID: takeID, rater: rater, at: Date(), marks: marks))
        save()
    }

    /// The recordings this native has not marked yet, in an order that mixes words and learners but stays the same
    /// between visits (so 「とばす」 moves on and comes back last).
    func unrated(by rater: String, skipped: Set<UUID> = []) -> [LearnerTake] {
        let done = Set(ratings.filter { $0.rater == rater }.map(\.takeID))
        let left = takes.filter { !done.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        return left.filter { !skipped.contains($0.id) } + left.filter { skipped.contains($0.id) }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.takesIndex) { takes = (try? decoder.decode([LearnerTake].self, from: data)) ?? [] }
        if let data = try? Data(contentsOf: Self.ratingsIndex) { ratings = (try? decoder.decode([EarRating].self, from: data)) ?? [] }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(takes) { try? data.write(to: Self.takesIndex, options: .atomic) }
        if let data = try? encoder.encode(ratings) { try? data.write(to: Self.ratingsIndex, options: .atomic) }
    }
}

/// How often the engine agrees with the native ear, syllable by syllable.
nonisolated struct EarReport: Sendable, Equatable {
    /// Syllables the ear(s) marked right, and how many of them the engine left in the natives' range (≥ 85).
    var earRight = 0
    var earRightPassed = 0
    /// Syllables the ear(s) marked wrong, and how many the engine flagged (< 85), and flagged as 「違う」 (< 65).
    var earWrong = 0
    var earWrongCaught = 0
    var earWrongStrong = 0
    /// Recordings with exactly one syllable marked wrong, and how many of them the engine's weakest syllable was that one
    /// (the advice would be about the right syllable).
    var oneWrong = 0
    var oneWrongLocated = 0
    /// Syllables two raters marked differently, or only marked 「分からない」 — left out above.
    var disputed = 0
    /// Rated recordings with no band to compare with yet.
    var unjudged = 0
    /// Two raters on the same syllable (neither unsure): how many, how many agreed, and Cohen's kappa.
    var pairs = 0
    var pairsAgreed = 0
    var kappa: Double?
    /// What the ear heard instead, 「2→3」 (wanted 2, heard 3): how many times.
    var heard: [String: Int] = [:]

    var rightRate: Double? { earRight > 0 ? Double(earRightPassed) / Double(earRight) : nil }
    var caughtRate: Double? { earWrong > 0 ? Double(earWrongCaught) / Double(earWrong) : nil }
    var agreement: Double? { pairs > 0 ? Double(pairsAgreed) / Double(pairs) : nil }
}

nonisolated enum EarAgreement {
    /// Each syllable's agreed mark: the raters' marks when they all say the same (unsure left out); nil when they differ
    /// or nobody could tell.
    static func agreed(_ ratings: [EarRating], syllables: Int) -> [EarMark.Verdict?] {
        (0..<syllables).map { i in
            let said = Set(ratings.compactMap { $0.marks.indices.contains(i) ? $0.marks[i].verdict : nil }.filter { $0 != .unsure })
            return said.count == 1 ? said.first : nil
        }
    }

    /// `natives`: the lab's natives' readings (their right ones make the band, as for a learner); `aiBands`: the AI
    /// voice's band for words no native has read yet.
    static func evaluate(takes: [LearnerTake], ratings: [EarRating], natives: [LabTake],
                         aiBands: [String: ProsodyBand]) -> EarReport {
        var r = EarReport()
        let rights = natives.filter(\.isCorrect)
        let byTake = Dictionary(grouping: ratings, by: \.takeID)
        var both = [[Bool]]()   // [rater A says wrong, rater B says wrong]
        for take in takes {
            guard let marks = byTake[take.id], !marks.isEmpty else { continue }
            let n = take.tones.count
            // Two ears on the same syllable.
            let byRater = Dictionary(grouping: marks, by: \.rater).compactMapValues { $0.max(by: { $0.at < $1.at }) }
            let raters = byRater.keys.sorted()
            for a in raters.indices {
                for b in raters.indices where b > a {
                    let ma = byRater[raters[a]]!.marks, mb = byRater[raters[b]]!.marks
                    for i in 0..<min(n, ma.count, mb.count) where ma[i].verdict != .unsure && mb[i].verdict != .unsure {
                        both.append([ma[i].verdict == .wrong, mb[i].verdict == .wrong])
                    }
                }
            }
            for rating in byRater.values {
                for (i, m) in rating.marks.enumerated() where m.verdict == .wrong && i < n {
                    if let h = m.heard { r.heard["\(take.tones[i])→\(h)", default: 0] += 1 }
                }
            }
            let ear = agreed(Array(byRater.values), syllables: n)
            r.disputed += ear.filter { $0 == nil }.count
            guard let band = band(for: take, rights: rights) ?? aiBands[take.headword],
                  let score = ProsodyScore.score(NormalizedSyllable.make(take.take, range: take.range), against: band),
                  score.syllables.count == n
            else {
                r.unjudged += 1
                continue
            }
            let totals = score.syllables.map(\.total)
            for i in 0..<n {
                switch ear[i] {
                case .right?:
                    r.earRight += 1
                    if totals[i] >= ProsodyScore.good { r.earRightPassed += 1 }
                case .wrong?:
                    r.earWrong += 1
                    if totals[i] < ProsodyScore.good { r.earWrongCaught += 1 }
                    if totals[i] < ProsodyScore.close { r.earWrongStrong += 1 }
                default:
                    break
                }
            }
            let wrongs = ear.indices.filter { ear[$0] == .wrong }
            if wrongs.count == 1, ear.allSatisfy({ $0 != nil }) {
                r.oneWrong += 1
                if let weakest = totals.indices.min(by: { totals[$0] < totals[$1] }), weakest == wrongs[0],
                   totals[weakest] < ProsodyScore.good {
                    r.oneWrongLocated += 1
                }
            }
        }
        r.pairs = both.count
        r.pairsAgreed = both.filter { $0[0] == $0[1] }.count
        r.kappa = kappa(both)
        return r
    }

    /// Cohen's kappa of two raters' wrong/right marks (nil with fewer than 10 pairs or when chance agreement is total).
    static func kappa(_ pairs: [[Bool]]) -> Double? {
        guard pairs.count >= 10 else { return nil }
        let n = Double(pairs.count)
        let observed = Double(pairs.filter { $0[0] == $0[1] }.count) / n
        let a = Double(pairs.filter { $0[0] }.count) / n, b = Double(pairs.filter { $0[1] }.count) / n
        let chance = a * b + (1 - a) * (1 - b)
        guard chance < 1 else { return nil }
        return (observed - chance) / (1 - chance)
    }

    /// The natives' band for the learner's word, by the learner's own rule.
    private static func band(for take: LearnerTake, rights: [LabTake]) -> ProsodyBand? {
        let rec = { (t: LabTake) in NativeProsodyRecording(speaker: t.speaker, range: t.range, take: t.take, headword: t.headword) }
        let pattern = take.headword.contains("一") || take.headword.contains("不") // l10n-ignore
            ? nil : take.tones.map(String.init).joined(separator: "-")
        return NativeBandRule.build(headword: take.headword, syllables: take.tones.count,
                                    own: rights.filter { $0.headword == take.headword }.map(rec),
                                    pattern: rights.filter { $0.headword != take.headword && $0.pattern != nil
                                        && $0.pattern == pattern }.map(rec))?.band
    }
}
