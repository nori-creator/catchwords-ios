import AVFoundation
import Speech

/// 「中国語で言ってみよう」 (the wordbook review's 段3): the learner says the word and the phone listens — **on the phone
/// only** (`requiresOnDeviceRecognition`): no voice leaves it. Where Taiwan Mandarin cannot be recognised on this phone,
/// the question becomes 「心の中で言ってから、めくる」 (`isAvailable` false). A word counts as said when the recognised
/// text has it, or the same syllables without tones (the recogniser may write a homophone: the sound was right).
@Observable
final class SpeechCheck {
    enum State: Equatable { case idle, listening, heard(String), failed }

    private(set) var state: State = .idle
    /// The loudness of the voice now (0…1), for the line under the microphone.
    private(set) var level: Double = 0

    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-TW"))
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var stopTimer: Task<Void, Never>?
    /// What was recognised so far (the answer when time runs out).
    @ObservationIgnored private var lastText = ""

    /// Whether this phone can listen to Taiwan Mandarin by itself.
    var isAvailable: Bool {
        guard let recognizer else { return false }
        return recognizer.supportsOnDeviceRecognition && recognizer.isAvailable
    }

    /// Asks for the microphone and speech recognition (each once). False: the question is done in the head.
    func authorize() async -> Bool {
        guard await SpeechCallbacks.authorizeSpeech() else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Listens until the word is heard or `seconds` pass (5 for a word; the learning mode's drill gives a sentence more);
    /// `expected` and its `pinyin` decide when to stop early.
    func listen(expected: String, pinyin: String, seconds: Double = 5) {
        stop()
        guard let recognizer, isAvailable else {
            state = .failed
            return
        }
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = [expected]
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format,
                             block: SpeechCallbacks.tap(request) { @Sendable [weak self] v in
                                 Task { @MainActor in self?.level = v }
                             })
            engine.prepare()
            try engine.start()
        } catch {
            state = .failed
            return
        }
        self.engine = engine
        self.request = request
        state = .listening
        lastText = ""
        task = recognizer.recognitionTask(with: request, resultHandler: SpeechCallbacks.results { @Sendable [weak self] text, final, failed in
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                if !text.isEmpty { self.lastText = text }
                if Self.matches(text, expected: expected, pinyin: pinyin) || final || failed {
                    self.finish(self.lastText)
                }
            }
        })
        stopTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.request?.endAudio()
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.state == .listening else { return }
            self.finish(self.lastText)
        }
    }

    private func finish(_ text: String) {
        stopAudio()
        state = .heard(text)
    }

    func stop() {
        stopAudio()
        state = .idle
    }

    /// The learner has finished speaking (the button pressed while listening): what was heard so far is the answer.
    func end() {
        guard state == .listening else { return }
        finish(lastText)
    }

    private func stopAudio() {
        stopTimer?.cancel()
        stopTimer = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// The word heard: its characters, or its syllables without tones.
    nonisolated static func matches(_ heard: String, expected: String, pinyin: String) -> Bool {
        let h = heard.filter { !$0.isWhitespace && !$0.isPunctuation }
        guard !h.isEmpty else { return false }
        if h.contains(expected) { return true }
        let want = toneless(pinyin.isEmpty ? latin(expected) : pinyin)
        return !want.isEmpty && toneless(latin(h)).contains(want)
    }

    /// Han → pinyin (the system's transliteration).
    nonisolated static func latin(_ s: String) -> String {
        s.applyingTransform(.mandarinToLatin, reverse: false) ?? s
    }

    nonisolated static func toneless(_ s: String) -> String {
        (s.applyingTransform(.stripDiacritics, reverse: false) ?? s).lowercased().filter { $0.isLetter }
    }

    nonisolated static func level(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(n))
        return min(1, Double(rms) * 12)
    }
}

/// The recogniser's and the microphone's callbacks, made outside the main actor: they are called on the audio and the
/// speech threads.
nonisolated enum SpeechCallbacks {
    static func authorizeSpeech() async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    static func tap(_ request: SFSpeechAudioBufferRecognitionRequest,
                    level: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            level(SpeechCheck.level(buffer))
        }
    }

    static func results(_ deliver: @escaping @Sendable (String, Bool, Bool) -> Void)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            deliver(result?.bestTranscription.formattedString ?? "", result?.isFinal ?? false, error != nil)
        }
    }
}
