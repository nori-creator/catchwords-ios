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
        if #available(iOS 26.0, *), let text = try? await transcribe(url) {
            return Heard(text: text, engine: "SpeechTranscriber")
        }
        if let text = await legacy(url) { return Heard(text: text, engine: "SFSpeechRecognizer") }
        return nil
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

    @available(iOS 26.0, *)
    private static func transcribe(_ url: URL) async throws -> String? {
        guard SpeechTranscriber.isAvailable,
              let chosen = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              chosen.identifier.hasPrefix("zh"), chosen.region?.identifier == "TW" else { return nil }
        // Final results only (no volatile guesses while it listens).
        let transcriber = SpeechTranscriber(locale: chosen, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task<String, Error> {
            var out = ""
            for try await result in transcriber.results { out += String(result.text.characters) }
            return out
        }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let text = try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func legacy(_ url: URL) async -> String? {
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
                    once.run { cont.resume(returning: result.bestTranscription.formattedString) }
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
