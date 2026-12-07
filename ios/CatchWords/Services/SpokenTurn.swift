import Foundation
import Observation
import Speech

/// One spoken turn of the learning mode (型のドリル・予習じっくり・復習じっくり・単語帳の復習の「言ってみる」), heard and
/// scored by the pronunciation coach's own parts (owner 2026-12-07: 「復習、予習問題　文法　型のドリルで別のコードセクション
/// で作ってる発音機能が使えるようにして」 — the coach is the other session's work, `Services/Pronunciation`, used here as
/// it is):
///
/// - the coach's microphone (`VoiceRecorder`: 16 kHz, no voice processing, it stops by itself once the voice has ended);
/// - the phone's own recognition of what was said (`WordRecognizer` through `SpeakJudge`: on the phone only, not leaning
///   toward the expected words). Whether the turn was said is the screen's call on that text (`DrillJudge`, matches);
/// - for a target of up to 8 Han syllables with a reading (`WordTones.make`, the coach's own limit), the coach's score:
///   the height, movement, length and loudness of each syllable against the native band (`NativeReferenceLoader` —
///   the natives' recordings, else the app's Taiwan voice measured on the phone), on the learner's own voice range
///   (`LearnerVoiceRange`, measured once with the coach's `VoiceRangeCard`).
///
/// Longer sentences are heard, not scored: cutting a sentence into its syllables (the coach's 段8, `SentenceTiming`) is
/// still being measured in its lab. A low score never fails a turn (the coach's lines were set on synthetic voices); it
/// shows the one thing to fix and, in a review, makes the answer Hard (`SpokenTurn.toneLow`). The voice never leaves the
/// phone and is not kept: the last try stays in memory only, for 「自分の声を聞く」.
@MainActor @Observable
final class SpokenTurn {
    enum State: Equatable {
        case idle
        case listening
        /// The try is being measured and recognised (well under a second for a word; the first time, the phone may
        /// fetch its own speech model).
        case judging
        /// What the phone heard ("" when nothing was).
        case heard(String)
        /// This phone cannot recognise Taiwan Mandarin by itself, and the target cannot be scored: said in the head.
        case failed
    }

    /// The coach's limit for one take (`WordTones.make`).
    static let longest = 8

    private(set) var state: State = .idle
    /// The coach's verdict on the last try (nil: not scored — a free answer, too long, no reading, no voice range yet,
    /// or no voice in the try).
    private(set) var verdict: SpeakVerdict?
    /// The target as the coach cuts it (nil: not scored).
    private(set) var tones: WordTones?
    private(set) var reference: NativeReference?
    /// The last try, in memory only (「自分の声を聞く」).
    private(set) var lastTake: [Float] = []
    let recorder = VoiceRecorder()

    @ObservationIgnored private var target = ""
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var judging: Task<Void, Never>?
    @ObservationIgnored private var take = 0

    /// The loudness of the voice now (0…1), for the line under the microphone.
    var level: Double { recorder.meter }

    /// The turn's target could be scored, but the learner's voice range has not been measured yet.
    var needsRange: Bool { LearnerVoiceRange.current == nil && tones != nil }

    /// Said, but the tones were below the coach's line (70): the answer counts as Hard in a review.
    var toneLow: Bool {
        guard let total = verdict?.score?.total else { return false }
        return total < PronunciationCatch.line
    }

    /// Whether this phone recognises Taiwan Mandarin by itself (and may: the permission was given).
    static var canRecognize: Bool {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return false }
        if #available(iOS 26.0, *), SpeechTranscriber.isAvailable { return true }
        guard let sf = SFSpeechRecognizer(locale: WordRecognizer.locale) else { return false }
        return sf.supportsOnDeviceRecognition && sf.isAvailable
    }

    var isAvailable: Bool { Self.canRecognize }

    /// Asks for the microphone and speech recognition (each once). False: the turns are said in the head.
    func authorize() async -> Bool {
        guard await VoiceRecorder.requestPermission() else { return false }
        return await WordRecognizer.authorize()
    }

    /// Readies the score while the model or the question is heard: the target's reading (a word's own, else the server's
    /// dictionary, `SentenceReadings`) and its native band. A free answer has no target (`expected` nil).
    func prepare(_ expected: String?, zhuyin: String? = nil, pinyin: String? = nil) {
        // A new question starts without the last one's score, even when its target is the same.
        verdict = nil
        let text = expected ?? ""
        guard text != target else { return }
        target = text
        tones = nil
        reference = nil
        preparing?.cancel()
        preparing = nil
        let han = Self.han(text)
        guard !han.isEmpty, han.count <= Self.longest else { return }
        let own = (zhuyin ?? "").isEmpty && (pinyin ?? "").isEmpty ? nil
            : WordTones.make(headword: han, zhuyin: zhuyin, pinyin: pinyin)
        preparing = Task { [weak self] in
            var made = own
            if made == nil {
                var units = SentenceReadings.shared.cached(text)
                if units == nil { units = await SentenceReadings.shared.load([text], known: [])[text] }
                made = Self.tones(han, units: units ?? [])
            }
            guard let made else { return }
            let ref = await NativeReferenceLoader.load(made)
            guard let self, !Task.isCancelled, self.target == text else { return }
            self.tones = made
            self.reference = ref
        }
    }

    /// Listens for up to `seconds` (it stops by itself once the voice has ended). `expected` nil: a free answer, heard
    /// only.
    func listen(expected: String?, seconds: Double, zhuyin: String? = nil, pinyin: String? = nil) {
        cancelTry()
        prepare(expected, zhuyin: zhuyin, pinyin: pinyin)
        verdict = nil
        recorder.maxSeconds = seconds
        let text = expected ?? ""
        do {
            try recorder.start { [weak self] samples in self?.judge(samples, expected: text) }
            state = .listening
        } catch {
            // No microphone input (another app holds it): said in the head.
            state = .failed
        }
    }

    /// The learner has finished speaking (the button pressed while listening): what was said so far is the try.
    func end() {
        guard state == .listening else { return }
        recorder.stop()
    }

    func stop() {
        cancelTry()
        state = .idle
    }

    private func cancelTry() {
        take += 1
        judging?.cancel()
        judging = nil
        recorder.cancel()
    }

    private func judge(_ samples: [Float], expected: String) {
        state = .judging
        lastTake = samples
        let at = take
        judging = Task { [weak self] in
            guard let self else { return }
            await self.preparing?.value
            var heard: PronunciationCatch.Heard
            var scored: SpeakVerdict?
            if let tones = self.tones, let band = self.reference?.band, let range = LearnerVoiceRange.current {
                let v = await SpeakJudge.judge(samples, word: tones, range: range, band: band)
                heard = v.heard
                if v.score != nil { scored = v }
            } else {
                heard = await SpeakJudge.recognize(samples, headword: Self.han(expected))
            }
            guard !Task.isCancelled, at == self.take, self.state == .judging else { return }
            self.verdict = scored
            switch heard {
            case .word:
                self.state = .heard(expected)
            case .other(let text):
                self.state = .heard(text)
            case .unavailable:
                if Self.canRecognize {
                    // The engine is there; it heard nothing.
                    self.state = .heard("")
                } else if let total = scored?.score?.total {
                    // No recognition on this phone: the coach's line decides alone.
                    self.state = .heard(total >= PronunciationCatch.line ? expected : "")
                } else {
                    self.state = .failed
                }
            }
        }
    }

    /// The Han characters of a text (what the coach measures and the recogniser is matched against).
    nonisolated static func han(_ text: String) -> String {
        text.filter { WordTones.isHan(String($0)) }
    }

    /// The coach's cut of `han` from the sentence's readings: one zhuyin (and pinyin) per character, or nil.
    nonisolated static func tones(_ han: String, units: [SentenceUnit]) -> WordTones? {
        let read = units.filter { WordTones.isHan($0.char) }
        guard read.count == han.count, read.map(\.char).joined() == han else { return nil }
        let zhuyin = read.map { $0.zhuyin ?? "" }
        let pinyin = read.map { $0.pinyin ?? "" }
        return WordTones.make(headword: han,
                              zhuyin: zhuyin.contains("") ? nil : zhuyin.joined(separator: " "),
                              pinyin: pinyin.contains("") ? nil : pinyin.joined(separator: " "))
    }
}
