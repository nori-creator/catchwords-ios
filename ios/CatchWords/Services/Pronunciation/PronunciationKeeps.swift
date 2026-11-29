import CryptoKit
import Foundation

/// ビフォー・アフター: the learner's first try and best try of each word, kept on this phone only, so they can hear how
/// far they came (owner 2026-11-29「変えていい」— until then nothing of the voice was kept). Never uploaded; removed per
/// word from the coach and all of it on sign-out (`AccountCleanup`). Hearing one's own progress is what keeps learners
/// practising (self-comparison is the feedback ELSA and the CAPT studies lean on); the files are small 16 kHz WAVs.
nonisolated enum PronunciationKeeps {
    struct Keep: Codable, Sendable, Equatable {
        var score: Int
        var at: Date
    }

    struct Pair: Codable, Sendable, Equatable {
        var first: Keep?
        var best: Keep?

        /// Something to compare: a later try that beat the first.
        var improved: Bool { first != nil && best != nil }
    }

    enum Which: String { case first, best }

    /// Application Support/pron-keeps/<sha256 of the account>.
    static func root(_ userId: String?) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pron-keeps", isDirectory: true)
            .appendingPathComponent(hash(userId ?? "-"), isDirectory: true)
    }

    static func folder(_ headword: String, userId: String?) -> URL {
        root(userId).appendingPathComponent(hash(headword), isDirectory: true)
    }

    static func audioURL(_ headword: String, _ which: Which, userId: String? = SupabaseClient.shared.userId) -> URL {
        folder(headword, userId: userId).appendingPathComponent(which.rawValue + ".wav")
    }

    static func pair(_ headword: String, userId: String? = SupabaseClient.shared.userId) -> Pair? {
        let url = folder(headword, userId: userId).appendingPathComponent("pair.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Pair.self, from: data)
    }

    /// After a scored try: the very first try is kept once; afterwards a try is kept as the best when it beats both the
    /// first and the best so far.
    @discardableResult
    static func keep(_ samples: [Float], score: Int, headword: String, now: Date = .now,
                     userId: String? = SupabaseClient.shared.userId) -> Pair {
        var pair = pair(headword, userId: userId) ?? Pair()
        let dir = folder(headword, userId: userId)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var which: Which?
        if pair.first == nil {
            which = .first
            pair.first = Keep(score: score, at: now)
        } else if score > max(pair.first?.score ?? 0, pair.best?.score ?? 0) {
            which = .best
            pair.best = Keep(score: score, at: now)
        }
        guard let which, !samples.isEmpty else { return pair }
        var url = dir.appendingPathComponent(which.rawValue + ".wav")
        try? AudioSamples.wav(samples).write(to: url, options: [.atomic, .completeFileProtection])
        if let data = try? JSONEncoder().encode(pair) {
            try? data.write(to: dir.appendingPathComponent("pair.json"), options: [.atomic, .completeFileProtection])
        }
        // Practice recordings are not worth an iCloud backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return pair
    }

    static func remove(_ headword: String, userId: String? = SupabaseClient.shared.userId) {
        try? FileManager.default.removeItem(at: folder(headword, userId: userId))
    }

    /// Signing out or the account deleted.
    static func removeAll(userId: String?) {
        try? FileManager.default.removeItem(at: root(userId))
    }

    private static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
