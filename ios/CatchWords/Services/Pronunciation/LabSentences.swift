import Foundation
import Observation

// 発音ラボの「文」(2026-12-12, owner: 「文章のその滑らかさとか、ネイティブスピーカーのそのどこで区切るとか、息継ぎとか、
// その文章自体のその発音の流暢さをもっと精度を高めたい」「そのアウトプットでユーザーが単文を発音した時の分析に使いたい」).
// The word lab keeps words of up to eight characters and its ear marks syllables only; a sentence needs what a word does
// not: where a native breaks and breathes, readings made disfluent on purpose (so the fluency measures can be shown to
// catch them), and a native's judgment of a learner's whole sentence (understood, natural, speed, the odd breaks and the
// characters that sounded wrong). Everything stays on this phone and goes out only in the lab's export.

/// How a native was asked to read a sentence. The last three are disfluent on purpose: the readings a learner makes,
/// in a native's voice, so the lab knows the measures catch them.
nonisolated enum LabReadStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    /// As they would say it to a friend.
    case natural
    /// A little slower and clearer, as to a learner (still fluent).
    case careful
    /// Much slower than natural.
    case verySlow
    /// A break after every character.
    case oneByOne
    /// A break inside a word (便／利商店).
    case brokenWord

    var id: String { rawValue }
    var isOnPurpose: Bool { self == .verySlow || self == .oneByOne || self == .brokenWord }
    /// The reader marks their own breaks and breaths afterwards (a fluent reading only; the others are known already).
    var marksBreaks: Bool { self == .natural || self == .careful }
}

/// A native's own mark on the space between two characters of what they just read.
nonisolated enum LabGap: String, Codable, Sendable {
    case none
    /// A break (no breath).
    case phrase
    /// A breath taken.
    case breath

    /// The mark after one more tap: break → breath → none.
    var next: LabGap {
        switch self {
        case .none: return .phrase
        case .phrase: return .breath
        case .breath: return .none
        }
    }
}

/// What the phone measured in a sentence (`SentenceProsody`), kept with the recording.
nonisolated struct LabSentenceMeasure: Codable, Sendable, Equatable {
    var syllables: Int
    /// Syllables per second of sounding time.
    var rate: Double
    /// Each pause of 150 ms or more inside the sentence: [start, end] seconds from the start of the recording.
    var pauses: [[Double]]
    /// Pitch range, semitones (5th–95th percentile of the voiced frames).
    var range: Double?
    var start: Double
    var end: Double

    init(_ p: SentenceProsody) {
        syllables = p.syllables
        rate = p.rate
        pauses = p.pauseSpans.map { [$0.lowerBound, $0.upperBound] }
        range = p.range
        start = p.start
        end = p.end
    }
}

/// One sentence read in the lab: by a native (their natural reading, or a disfluent one on purpose) or by a learner
/// (for a native to rate).
nonisolated struct LabSentenceTake: Codable, Sendable, Identifiable, Equatable {
    enum Role: String, Codable, Sendable { case native, learner }

    let id: UUID
    let at: Date
    let role: Role
    /// A code, never a name.
    let speaker: String
    /// A native's gender as entered in the lab (nil for a learner).
    let gender: String?
    /// The sentence as shown (characters and Chinese punctuation).
    let text: String
    let style: LabReadStyle
    /// A native's own marks after reading, one per space between two read characters; nil: not asked (a disfluent
    /// reading, or a learner).
    var gaps: [LabGap]?
    let measure: LabSentenceMeasure?
    /// What the phone's own recognition heard (nil: not run yet), which engine, and its other candidates.
    var heard: String?
    var heardBy: String?
    var heardAlternatives: [String]?

    var characters: [String] { LabSentenceText.characters(text) }
}

/// A native's judgment of a learner's sentence, without seeing any score from the app.
nonisolated struct LabSentenceRating: Codable, Sendable, Identifiable, Equatable {
    enum Speed: String, Codable, Sendable { case slow, fine, fast }
    /// A character that sounded wrong: its tone, or its consonant or vowel.
    enum Spot: String, Codable, Sendable { case none, tone, sound }
    /// The space after a character: a break where a native would not break, or no break where one is wanted.
    enum Gap: String, Codable, Sendable { case none, odd, wanted }

    /// The marks after one more tap.
    static func next(_ s: Spot) -> Spot {
        switch s {
        case .none: return .tone
        case .tone: return .sound
        case .sound: return .none
        }
    }

    static func next(_ g: Gap) -> Gap {
        switch g {
        case .none: return .odd
        case .odd: return .wanted
        case .wanted: return .none
        }
    }

    let id: UUID
    let takeID: UUID
    /// A code for the native, never a name.
    let rater: String
    let at: Date
    /// 1 (not understood) … 5 (fully understood).
    var understood: Int
    /// 1 (unnatural) … 5 (like a native).
    var natural: Int
    var speed: Speed
    /// One per read character.
    var spots: [Spot]
    /// One per space between two read characters.
    var gaps: [Gap]
}

/// The sentences to read, and how a sentence splits into what is read and what is punctuation.
nonisolated enum LabSentenceText {
    /// The most characters a typed sentence keeps (a long sentence with a breath in it fits).
    static let longest = 30

    /// Long sentences with a natural break or a breath, everyday Taiwanese Mandarin, 14–21 characters. Written for the
    /// lab (2026-12-12); not checked by a Taiwanese speaker yet — the native reading them may change a word.
    static let long: [String] = [
        "我昨天晚上跟朋友去夜市吃東西", // l10n-ignore
        "如果明天不下雨的話，我們就去爬山吧", // l10n-ignore
        "這家店的牛肉麵很好吃，可是每次都要排很久", // l10n-ignore
        "我下班以後要先去超市買菜，然後再回家煮飯", // l10n-ignore
        "你可以幫我把這個包裹寄到台中嗎", // l10n-ignore
        "雖然中文很難，但是我每天都會練習半個小時", // l10n-ignore
        "週末天氣好的話，我想帶狗去公園散步", // l10n-ignore
        "不好意思，請問這附近有沒有便利商店", // l10n-ignore
        "我剛來台灣的時候，一句中文都聽不懂", // l10n-ignore
        "因為捷運站離我家很近，所以我每天坐捷運上班", // l10n-ignore
    ]

    private static let fullWidth: [Character: Character] = [",": "，", ".": "。", "?": "？", "!": "！", ";": "；", ":": "："]
    private static let punctuation: Set<Character> = ["，", "。", "？", "！", "、", "；", "："]

    /// The characters that are read, in order.
    static func characters(_ text: String) -> [String] {
        text.map(String.init).filter { WordTones.isHan($0) }
    }

    /// Each read character with the punctuation right after it (shown together, so a line never starts with 「，」).
    static func units(_ text: String) -> [(char: String, trail: String)] {
        var out: [(char: String, trail: String)] = []
        for c in text {
            if WordTones.isHan(String(c)) {
                out.append((String(c), ""))
            } else if punctuation.contains(c), !out.isEmpty {
                out[out.count - 1].trail += String(c)
            }
        }
        return out
    }

    /// A typed sentence as the lab keeps it: Han characters and Chinese punctuation only (ASCII punctuation made
    /// full-width, other characters dropped, no punctuation first or twice), at most `longest` characters read.
    static func cleaned(_ typed: String) -> String {
        var out = ""
        var read = 0
        for raw in typed {
            let c = fullWidth[raw] ?? raw
            if WordTones.isHan(String(c)) {
                guard read < longest else { break }
                out.append(c)
                read += 1
            } else if punctuation.contains(c), let last = out.last, !punctuation.contains(last) {
                out.append(c)
            }
        }
        return out
    }

    /// The spaces between read characters a mark can go in.
    static func gapCount(_ text: String) -> Int { max(0, characters(text).count - 1) }
}

/// The lab's sentence recordings and the natives' ratings of the learners' ones, on this phone only
/// (Application Support/PronunciationLab/Sentences).
@MainActor
@Observable
final class LabSentenceStore {
    static let shared = LabSentenceStore()

    private(set) var takes: [LabSentenceTake] = []
    private(set) var ratings: [LabSentenceRating] = []

    private init() { load() }

    nonisolated static var folder: URL { LabStore.folder.appendingPathComponent("Sentences", isDirectory: true) }
    nonisolated private static var takesIndex: URL { folder.appendingPathComponent("takes.json") }
    nonisolated private static var ratingsIndex: URL { folder.appendingPathComponent("ratings.json") }
    nonisolated static func audioURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).wav") }

    func add(_ take: LabSentenceTake, samples: [Float]) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? AudioSamples.wav(samples).write(to: Self.audioURL(take.id), options: .atomic)
        takes.append(take)
        save()
    }

    func update(_ take: LabSentenceTake) {
        guard let i = takes.firstIndex(where: { $0.id == take.id }) else { return }
        takes[i] = take
        save()
    }

    func remove(_ id: UUID) {
        takes.removeAll { $0.id == id }
        ratings.removeAll { $0.takeID == id }
        try? FileManager.default.removeItem(at: Self.audioURL(id))
        save()
    }

    /// Every recording of one person in one role, and every rating of those recordings.
    func removeSpeaker(_ code: String, role: LabSentenceTake.Role) {
        let gone = Set(takes.filter { $0.speaker == code && $0.role == role }.map(\.id))
        for id in gone { try? FileManager.default.removeItem(at: Self.audioURL(id)) }
        takes.removeAll { gone.contains($0.id) }
        ratings.removeAll { gone.contains($0.takeID) }
        save()
    }

    /// Every rating one native gave.
    func removeRater(_ code: String) {
        ratings.removeAll { $0.rater == code }
        save()
    }

    /// A native's rating of a learner's sentence (replacing their earlier one).
    func rate(_ rating: LabSentenceRating) {
        ratings.removeAll { $0.takeID == rating.takeID && $0.rater == rating.rater }
        ratings.append(rating)
        save()
    }

    /// The learners' sentences this native has not rated, in an order that stays the same between visits (skipped
    /// ones last).
    func unrated(by rater: String, skipped: Set<UUID> = []) -> [LabSentenceTake] {
        Self.unrated(takes: takes, ratings: ratings, by: rater, skipped: skipped)
    }

    nonisolated static func unrated(takes: [LabSentenceTake], ratings: [LabSentenceRating], by rater: String,
                                    skipped: Set<UUID> = []) -> [LabSentenceTake] {
        let done = Set(ratings.filter { $0.rater == rater }.map(\.takeID))
        let left = takes.filter { $0.role == .learner && !done.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        return left.filter { !skipped.contains($0.id) } + left.filter { skipped.contains($0.id) }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.takesIndex) {
            takes = (try? decoder.decode([LabSentenceTake].self, from: data)) ?? []
        }
        if let data = try? Data(contentsOf: Self.ratingsIndex) {
            ratings = (try? decoder.decode([LabSentenceRating].self, from: data)) ?? []
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(takes) { try? data.write(to: Self.takesIndex, options: .atomic) }
        if let data = try? encoder.encode(ratings) { try? data.write(to: Self.ratingsIndex, options: .atomic) }
    }
}

/// The phone's own recognition of a saved sentence (whether it was understood), as `LabRecognition` does for words.
@MainActor
enum LabSentenceRecognition {
    static func run(_ id: UUID, store: LabSentenceStore) async {
        guard await WordRecognizer.authorize() else { return }
        let url = LabSentenceStore.audioURL(id)
        let heard = await Task.detached(priority: .utility) { await WordRecognizer.recognize(url) }.value
        guard var take = store.takes.first(where: { $0.id == id }) else { return }
        take.heard = heard?.text ?? ""
        take.heardBy = heard?.engine ?? "—"
        take.heardAlternatives = heard?.alternatives ?? []
        store.update(take)
    }
}
