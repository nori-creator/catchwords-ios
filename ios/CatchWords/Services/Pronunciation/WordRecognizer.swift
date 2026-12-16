import AVFoundation
import Foundation
import Speech

/// Which word the phone itself hears in a recording — the second pillar of accuracy (the first is the natives' band):
/// the band judges the tones, recognition judges the word (consonants and vowels). Only recognition that runs on the
/// phone is used, so no voice leaves it: `SpeechTranscriber` (iOS 26) when it has Taiwan Mandarin, else
/// `SFSpeechRecognizer` with `requiresOnDeviceRecognition`. Nothing is biased toward the expected word (no contextual
/// strings) — a word that only sounds close must not pass.
///
/// 段0 measures whether this is good enough to be part of 「発音でキャッチ」 (the word has to be recognized as well as
/// in the range). Whether zh-TW is offered differs by device and iOS version, so the lab shows what this phone has.
nonisolated enum WordRecognizer {
    nonisolated struct Heard: Sendable, Equatable {
        var text: String
        var engine: String
        /// The recognizer's other candidates for the whole text, most likely first (without `text`; at most
        /// `alternativesKept`). A word said alone is often written as a near word first and the right one second
        /// (`SpeakGate.rescued`).
        var alternatives: [String] = []
    }

    /// How many other candidates are kept: the review looks at the five most likely texts (2026-12-07, Whisper on 65
    /// Taiwanese speakers: the word was among the top 5 for 19 % of right readings first written as another word).
    static let alternativesKept = 4

    /// A stretch of what was heard and when (seconds from the start of the file): a word or a character, as the engine
    /// cuts it.
    nonisolated struct TimedPiece: Sendable, Equatable {
        var text: String
        var start: Double
        var end: Double
    }

    nonisolated struct TimedHeard: Sendable, Equatable {
        var text: String
        var pieces: [TimedPiece]
        var engine: String
    }

    static let locale = Locale(identifier: "zh-TW")

    /// The speech recognition permission (`SFSpeechRecognizer`'s; asked once).
    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in cont.resume(returning: status == .authorized) }
        }
    }

    /// The text heard in a WAV file, by the best on-device engine this phone has. nil: no on-device engine for zh-TW, or
    /// nothing heard.
    static func recognize(_ url: URL) async -> Heard? {
        if #available(iOS 26.0, *), let heard = try? await transcribe(url) { return heard }
        return await legacy(url)
    }

    /// The text heard and when each piece of it was said (段8: cutting a sentence into its characters). nil: no
    /// on-device engine for zh-TW, or nothing heard.
    static func recognizeTimed(_ url: URL) async -> TimedHeard? {
        if #available(iOS 26.0, *), let heard = try? await transcribeTimed(url) { return heard }
        return await legacyTimed(url)
    }

    /// Whether the heard text is the word: the same characters once punctuation and spaces are dropped (a recognizer may
    /// add 「。」, or hear a one-character word inside a longer one).
    static func matches(_ heard: String, headword: String) -> Bool {
        let bare = heard.filter { WordTones.isHan(String($0)) }
        return !bare.isEmpty && (bare == headword || (headword.count >= 2 && bare.contains(headword)))
    }

    /// One line per engine, for the lab: is it there, does it have Chinese, is the model on the phone.
    static func support() async -> [String] {
        var lines: [String] = []
        if #available(iOS 26.0, *) {
            let supported = await SpeechTranscriber.supportedLocales.map(\.identifier).filter(isChinese).sorted()
            let installed = await SpeechTranscriber.installedLocales.map(\.identifier).filter(isChinese).sorted()
            let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale)?.identifier ?? "—"
            lines.append("SpeechTranscriber · \(SpeechTranscriber.isAvailable ? "✓" : "✗") · zh-TW → \(match)")
            lines.append("  supported: \(supported.isEmpty ? "—" : supported.joined(separator: ", "))")
            lines.append("  installed: \(installed.isEmpty ? "—" : installed.joined(separator: ", "))")
        } else {
            lines.append("SpeechTranscriber · iOS 26+")
        }
        if let sf = SFSpeechRecognizer(locale: locale) {
            lines.append("SFSpeechRecognizer zh-TW · \(sf.isAvailable ? "✓" : "✗") · on-device \(sf.supportsOnDeviceRecognition ? "✓" : "✗")")
        } else {
            lines.append("SFSpeechRecognizer zh-TW · ✗")
        }
        return lines
    }

    private static func isChinese(_ id: String) -> Bool { id.hasPrefix("zh") || id.hasPrefix("yue") || id.hasPrefix("cmn") }

    /// The other candidates for the whole text when it came in pieces: each piece's alternatives with the other pieces
    /// as heard, in order, without the text itself and without repeats (compared by their characters).
    static func candidates(pieces: [String], alternatives: [[String]], limit: Int = alternativesKept) -> [String] {
        let text = pieces.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [String] = []
        var seen: Set<String> = [bare(text)]
        for (i, alts) in alternatives.enumerated() where i < pieces.count {
            for alt in alts {
                let whole = (pieces[..<i].joined() + alt + pieces[(i + 1)...].joined())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let key = bare(whole)
                guard !whole.isEmpty, !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(whole)
                if out.count >= limit { return out }
            }
        }
        return out
    }

    /// A text without punctuation and spaces (「學校。」 and 「學校」 are one candidate).
    private static func bare(_ text: String) -> String {
        String(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    @available(iOS 26.0, *)
    private static func transcribe(_ url: URL) async throws -> Heard? {
        guard SpeechTranscriber.isAvailable,
              let chosen = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              chosen.identifier.hasPrefix("zh"), chosen.region?.identifier == "TW" else { return nil }
        // Final results only (no volatile guesses while it listens), each with its other candidates.
        let transcriber = SpeechTranscriber(locale: chosen, transcriptionOptions: [],
                                            reportingOptions: [.alternativeTranscriptions], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task<([String], [[String]]), Error> {
            var pieces: [String] = []
            var alternatives: [[String]] = []
            for try await result in transcriber.results {
                pieces.append(String(result.text.characters))
                alternatives.append(result.alternatives.map { String($0.characters) })
            }
            return (pieces, alternatives)
        }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let (pieces, alternatives) = try await collect.value
        let text = pieces.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Heard(text: text, engine: "SpeechTranscriber",
                     alternatives: candidates(pieces: pieces, alternatives: alternatives))
    }

    @available(iOS 26.0, *)
    private static func transcribeTimed(_ url: URL) async throws -> TimedHeard? {
        guard SpeechTranscriber.isAvailable,
              let chosen = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              chosen.identifier.hasPrefix("zh"), chosen.region?.identifier == "TW" else { return nil }
        let transcriber = SpeechTranscriber(locale: chosen, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task<(String, [TimedPiece]), Error> {
            var out = ""
            var pieces: [TimedPiece] = []
            for try await result in transcriber.results {
                let text = result.text
                for run in text.runs {
                    let part = String(text[run.range].characters)
                    out += part
                    if let range = run.audioTimeRange {
                        pieces.append(TimedPiece(text: part, start: range.start.seconds, end: range.end.seconds))
                    }
                }
            }
            return (out, pieces)
        }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let (text, pieces) = try await collect.value
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : TimedHeard(text: trimmed, pieces: pieces, engine: "SpeechTranscriber")
    }

    private static func legacyTimed(_ url: URL) async -> TimedHeard? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        let once = Once()
        return await withCheckedContinuation { cont in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let best = result.bestTranscription
                    let pieces = best.segments.map {
                        TimedPiece(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                    }
                    once.run { cont.resume(returning: TimedHeard(text: best.formattedString, pieces: pieces,
                                                                 engine: "SFSpeechRecognizer")) }
                } else if error != nil {
                    once.run { cont.resume(returning: nil) }
                }
            }
            once.keep(task)
        }
    }

    private static func legacy(_ url: URL) async -> Heard? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .search
        let once = Once()
        return await withCheckedContinuation { cont in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    // `transcriptions` is sorted by confidence, the best first.
                    let best = result.bestTranscription.formattedString
                    let others = result.transcriptions.map(\.formattedString)
                    let heard = Heard(text: best, engine: "SFSpeechRecognizer",
                                      alternatives: candidates(pieces: [best], alternatives: [others]))
                    once.run { cont.resume(returning: heard) }
                } else if error != nil {
                    once.run { cont.resume(returning: nil) }
                }
            }
            once.keep(task)
        }
    }

    /// Resumes a continuation exactly once (the recognizer may call back more than once), and keeps its task alive.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var task: SFSpeechRecognitionTask?

        func run(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            task = nil
            body()
        }

        func keep(_ task: SFSpeechRecognitionTask) {
            lock.lock()
            defer { lock.unlock() }
            if !done { self.task = task }
        }
    }
}
