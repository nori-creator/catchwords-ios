import Foundation
import Observation

/// One recording in 発音ラボ (段0「精度の土台」, owner 2026-11-29: 「最も正確で最高品質の発音アプリ」). A native speaker read
/// a word on the developer's phone — either the right way, or on purpose with one tone changed — so the engine can be
/// measured: right readings must land in the natives' range, changed tones must be caught at the changed syllable.
///
/// Kept on this phone only (Application Support/PronunciationLab): the numbers here and the audio beside them as
/// `<id>.wav`. The speaker is a code, never a name; nothing is saved without their consent. 「書き出す」 makes one file of
/// everything for the developer to share.
nonisolated struct LabTake: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let at: Date
    let speaker: String
    let gender: String
    let headword: String
    /// The word's reading in the dictionary (zhuyin), and its tones.
    let zhuyin: String?
    let correctTones: [Int]
    /// The tones the speaker was asked to say (the same as `correctTones` for a right reading).
    let saidTones: [Int]
    let range: SpeakerRange
    let take: ProsodyTake
    /// What the phone's own speech recognition heard (nil: not run yet), and which engine.
    var heard: String?
    var heardBy: String?
    /// The recognition's other candidates, most likely first (nil: recognized before the candidates were kept).
    var heardAlternatives: [String]? = nil
    /// A consonant or vowel said on purpose as another (nil: the sounds are the word's own). Such a reading is never a
    /// right reading, and never counted in the tone table (its tones are right).
    var sound: SoundChange? = nil

    var isCorrect: Bool { sound == nil && WrongTonePlan.surface(saidTones) == WrongTonePlan.surface(correctTones) }
    var isSoundChange: Bool { sound != nil }
    /// Not run through this phone's recognition yet, or run before its other candidates were kept.
    var needsRecognition: Bool { heardBy == nil || (heardBy != "—" && heardAlternatives == nil) }
    /// The syllables said with another tone than the word's (empty for a right reading).
    var changed: [Int] {
        let said = WrongTonePlan.surface(saidTones), right = WrongTonePlan.surface(correctTones)
        return said.indices.filter { said[$0] != right[$0] }
    }

    /// The pattern the band of other words may come from (「2-4」); nil with 一 or 不 (their tone moves).
    var pattern: String? {
        guard !headword.contains("一"), !headword.contains("不") else { return nil } // l10n-ignore
        return correctTones.map(String.init).joined(separator: "-")
    }
}

/// The lab's recordings on this phone.
@MainActor
@Observable
final class LabStore {
    static let shared = LabStore()

    private(set) var takes: [LabTake] = []

    private init() { load() }

    nonisolated static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PronunciationLab", isDirectory: true)
    }

    nonisolated private static var index: URL { folder.appendingPathComponent("takes.json") }

    nonisolated static func audioURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).wav") }

    func add(_ take: LabTake, samples: [Float]) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? AudioSamples.wav(samples).write(to: Self.audioURL(take.id), options: .atomic)
        takes.append(take)
        save()
    }

    func update(_ take: LabTake) {
        guard let i = takes.firstIndex(where: { $0.id == take.id }) else { return }
        takes[i] = take
        save()
    }

    func remove(_ id: UUID) {
        takes.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.audioURL(id))
        Self.removeFaceFile(id)
        save()
    }

    /// Every recording of one speaker (they asked to be taken out).
    func removeSpeaker(_ code: String) {
        for t in takes where t.speaker == code {
            try? FileManager.default.removeItem(at: Self.audioURL(t.id))
            Self.removeFaceFile(t.id)
        }
        takes.removeAll { $0.speaker == code }
        save()
    }

    /// The mouth numbers test builds before 2026-12-06 kept beside a recording (the face recording is gone).
    nonisolated private static func removeFaceFile(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id.uuidString).face.json"))
    }

    /// The natives' right readings, for the bands (a speaker's own takes may be left out).
    func correctTakes(excludingSpeaker: String? = nil) -> [LabTake] {
        takes.filter { $0.isCorrect && $0.speaker != excludingSpeaker }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.index) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        takes = (try? decoder.decode([LabTake].self, from: data)) ?? []
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(takes) else { return }
        try? data.write(to: Self.index, options: .atomic)
    }

    // MARK: - Export

    nonisolated struct ExportFile: Codable, Sendable {
        nonisolated struct Entry: Codable, Sendable {
            var take: LabTake
            /// 16 kHz mono 16-bit WAV, base64 (absent when exported without audio).
            var wavBase64: String?
        }
        /// A learner's recording for the native ear (`EarStore`) — never a native's reading.
        nonisolated struct LearnerEntry: Codable, Sendable {
            var take: LearnerTake
            var wavBase64: String?
        }
        var format: String
        var exportedAt: Date
        var appVersion: String
        var takes: [Entry]
        /// The learners' recordings and the natives' marks on them (absent in files from before 2026-12-06).
        var learnerTakes: [LearnerEntry]?
        var ratings: [EarRating]?
        /// The 「文」 tab's sentences (natives' and learners') and the natives' ratings of the learners' ones (absent in
        /// files from before 2026-12-12).
        nonisolated struct SentenceEntry: Codable, Sendable {
            var take: LabSentenceTake
            var wavBase64: String?
        }
        var sentenceTakes: [SentenceEntry]?
        var sentenceRatings: [LabSentenceRating]?
    }

    /// One JSON file of every recording (with or without the audio), in the temporary folder, for the share sheet.
    func exportFile(includeAudio: Bool) -> URL? {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let entries = takes.map { t in
            ExportFile.Entry(take: t, wavBase64: includeAudio
                ? (try? Data(contentsOf: Self.audioURL(t.id)))?.base64EncodedString() : nil)
        }
        let ear = EarStore.shared
        let learners = ear.takes.map { t in
            ExportFile.LearnerEntry(take: t, wavBase64: includeAudio
                ? (try? Data(contentsOf: EarStore.audioURL(t.id)))?.base64EncodedString() : nil)
        }
        let sentences = LabSentenceStore.shared
        let said = sentences.takes.map { t in
            ExportFile.SentenceEntry(take: t, wavBase64: includeAudio
                ? (try? Data(contentsOf: LabSentenceStore.audioURL(t.id)))?.base64EncodedString() : nil)
        }
        let file = ExportFile(format: "catchwords-pronunciation-lab-1", exportedAt: Date(),
                              appVersion: "\(version) (\(build))", takes: entries,
                              learnerTakes: learners, ratings: ear.ratings,
                              sentenceTakes: said, sentenceRatings: sentences.ratings)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(file) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pronunciation-lab-\(stamp)\(includeAudio ? "" : "-numbers").json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// Which wrong tones to ask a native to say on purpose, one syllable at a time, the confusions learners make most first
/// (1↔4 and 2↔3 above all — Shen & Lin 1991, Hao 2012). A change the ear would not hear is never asked: one that comes
/// out the same after the third-tone change (雨傘 said 「2-3」 is how natives say it anyway), or one that makes a new
/// 3-3 pair (the speaker would change it back without noticing).
nonisolated enum WrongTonePlan {
    static let confusions: [Int: [Int]] = [1: [4, 2, 3], 2: [3, 1, 4], 3: [2, 4, 1], 4: [1, 2, 3], 5: [3, 1]]

    /// Tones as they are said: a third tone before another third tone becomes a second (every one but the last of a run).
    static func surface(_ tones: [Int]) -> [Int] {
        var out = tones
        var i = tones.count - 2
        while i >= 0 {
            if tones[i] == 3, tones[i + 1] == 3 { out[i] = 2 }
            i -= 1
        }
        return out
    }

    /// Every changed reading worth recording, in the order to ask them.
    static func variants(of tones: [Int]) -> [[Int]] {
        let right = surface(tones)
        var out: [[Int]] = []
        for i in tones.indices {
            for t in confusions[tones[i]] ?? [] {
                var v = tones
                v[i] = t
                let hasNewPair = v.indices.dropLast().contains { v[$0] == 3 && v[$0 + 1] == 3 && !(tones[$0] == 3 && tones[$0 + 1] == 3) }
                guard !hasNewPair, surface(v) != right, !out.contains(v) else { continue }
                out.append(v)
            }
        }
        return out
    }

    /// The next changed reading this speaker has not recorded for the word yet (round-robin once all are done).
    static func next(for tones: [Int], recorded: [[Int]]) -> [Int]? {
        let all = variants(of: tones)
        guard !all.isEmpty else { return nil }
        if let fresh = all.first(where: { !recorded.contains($0) }) { return fresh }
        let counts = all.map { v in recorded.filter { $0 == v }.count }
        return all[counts.indices.min(by: { counts[$0] < counts[$1] }) ?? 0]
    }

    /// The word's zhuyin with other tones: 「ㄈㄟ ㄐㄧ」 + [2, 1] → 「ㄈㄟˊ ㄐㄧ」. nil when the reading does not split into one
    /// syllable per tone.
    static func zhuyin(_ reading: String?, tones: [Int]) -> String? {
        guard let reading else { return nil }
        let parts = reading.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count == tones.count else { return nil }
        let marks: Set<Character> = ["ˊ", "ˇ", "ˋ", "˙", "ˉ"]
        return zip(parts, tones).map { part, tone -> String in
            let bare = String(part.filter { !marks.contains($0) })
            switch tone {
            case 2: return bare + "ˊ"
            case 3: return bare + "ˇ"
            case 4: return bare + "ˋ"
            case 5: return "˙" + bare
            default: return bare
            }
        }.joined(separator: " ")
    }
}
