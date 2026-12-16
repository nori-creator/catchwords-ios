import Foundation
import Observation
import Speech

/// One spoken turn of the learning mode (型のドリル・予習じっくり・復習じっくり・単語帳の復習の「言ってみる」), heard through
/// the pronunciation work's own parts (owner 2026-12-07: 「復習、予習問題　文法　型のドリルで別のコードセクションで作ってる
/// 発音機能が使えるようにして」 — `Services/Pronunciation`, the other session's, used as it is), on its pass line for a
/// spoken answer (owner 2026-12-06: 「台湾人がそれを認識できるか、最低限のその合格だったら次に問題に進んで…間違っている
/// ようだったらもう一回言わせる、また不合格にする」「発音にこだわりすぎると次に進まない」; `docs/pronunciation-review-gate.md`):
///
/// - the microphone is the pronunciation work's (`VoiceRecorder`: 16 kHz, no voice processing, it stops by itself once
///   the voice has ended);
/// - **a gated target** — up to `gateLongest` Han syllables with a reading (a word, a chunk, a short sentence: what its
///   tone judge was measured on), once the learner's voice range is known — is judged by `SpeakJudge` and passed by
///   `SpeakGate.check`: the phone's recognition stands in for a Taiwanese listener, the tone judge (learned from
///   Taiwanese voices) catches a tone clearly said as another. 合格 → on; だめ → もう一度 with what was off and how to say
///   it; three tries → 不正解 (`SpeakGate.step`). A try where no voice was heard does not count. Each try is kept, without
///   the voice, in the pronunciation history (`PronunciationHistory.add`, the source `review` or `preview`), where the
///   daily practice gathers the learner's weak points;
/// - **a longer sentence or a free answer** is passed by what the phone heard: the screen decides from the text
///   (`DrillJudge`, `ReviewJudge`, `SpeechCheck.matches`), on the same three tries. It is scored all the same (owner
///   2026-12-09: 「毎回のアウトプットで、ユーザーの発音をスコアを出したい。通じるか通じないか…スコアはネイティブの度合い」):
///   a moment after the answer, `sentence` has what the phone heard, how much of the model sentence that was, the speed
///   and pauses next to natives' and — in builds with the AI's model — each syllable's tone, consonant and vowel
///   (`SpokenSentence`). The first try's numbers are kept for the daily practice's hexagon (`SentenceHistory`);
/// - **what was said is corrected** (owner 2026-12-09: 「ユーザーがアウトプットしたものを、添削してほしい…どこが間違っていて、
///   文法的な解説、語彙解説、どういうふうに言うと自然かとか…必ずその指定のその学習している型を使って」): on a turn where
///   the learner makes the sentence (the screen gives the pattern, the question or the word in `context`), the text the
///   phone heard is checked for its grammar and its words (`SpokenCheck`) — right as it is when it is the model
///   sentence, else by the server's text AI — and `correction` has the three things next to the pronunciation.
///
/// The voice never leaves the phone and is not kept: the last try stays in memory only, for the details' 「自分の声」.
/// The correction sends the recognised text, never the voice.
@MainActor @Observable
final class SpokenTurn {
    enum State: Equatable {
        case idle
        case listening
        /// The try is being measured and recognised (well under a second for a word; the first time, the phone may
        /// fetch its own speech model).
        case judging
        /// What the phone heard ("" when nothing was). For a gated target, `check` has the pass line's verdict.
        case heard(String)
        /// This phone cannot recognise Taiwan Mandarin by itself, and the target is not gated: said in the head.
        case failed
    }

    /// The longest target the pass line judges (the pronunciation work's own limit for a formula said in its review,
    /// `ReviewSpeak.speakable`; its tone judge was measured on single words).
    static let gateLongest = 6
    /// The longest sentence judged syllable by syllable (the server writes examples within 24 characters; a drill's
    /// answer may run a little longer).
    static let sentenceLongest = 40

    private(set) var state: State = .idle
    /// The pronunciation work's verdict on the last try (gated targets only; nil when no voice was heard).
    private(set) var verdict: SpeakVerdict?
    /// The pass line's check of the last try (gated targets only).
    private(set) var check: SpeakGate.Check?
    /// The tries counted on this target (a try with no voice heard is not).
    private(set) var used = 0
    /// The tries on this target that were not a pass (a pass after one is Hard in a review).
    private(set) var misses = 0
    /// The score of the try before the last one (「前回 n 点」 in the details).
    private(set) var previous: Int?
    /// That try's elements (▲ / ▼ on the result's hexagon).
    private(set) var previousElements: [PronunciationSkill: Int]?
    /// The target as the pronunciation work cuts it (nil: not gated).
    private(set) var tones: WordTones?
    private(set) var reference: NativeReference?
    /// The last try, in memory only (the details' 「自分の声」).
    private(set) var lastTake: [Float] = []
    /// The last try remade with the right tones and lengths in the learner's own voice (ゴールデンボイス), after a miss.
    private(set) var golden: [Float]?
    /// The last try's longer sentence or free answer, scored (`SpokenSentence`): nil for a gated target, while it is
    /// being measured (`isScoring`), and when no speech was found in the recording.
    private(set) var sentence: SpokenSentence?
    /// The last try's sentence is being scored (its badge is coming).
    private(set) var isScoring = false
    /// The last try corrected (`SpokenCheck`): what was said, what is off in its grammar and its words, and how to say
    /// it with the pattern. nil while it is being made (`isChecking`), on a turn the screen gave no `context` for, and
    /// when the server had nothing usable.
    private(set) var correction: SpokenCheck.Result?
    /// The last try's correction is being made (its card is coming).
    private(set) var isChecking = false
    /// What the screen knows about this turn, for the correction: the pattern being learned, the question, the word.
    /// Left empty on a turn where the learner repeats a model: there is nothing of the learner's own to correct.
    var context = SpokenCheck.Context()
    /// Where the tries are kept in the history: 予習 or 復習.
    var source: PronunciationHistory.Source = .review
    /// Words of the sentence to keep whole in its result's words (the card's word, the pattern's words).
    var known: [String] = []
    let recorder = VoiceRecorder()

    @ObservationIgnored private var target = ""
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var judging: Task<Void, Never>?
    @ObservationIgnored private var take = 0
    /// The model sentence as the pronunciation work cuts it, for a target longer than the pass line judges.
    @ObservationIgnored private var sentenceTones: WordTones?
    @ObservationIgnored private var scoring: Task<Void, Never>?
    @ObservationIgnored private var scoreSerial = 0
    @ObservationIgnored private var scoredTries = 0
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var checkSerial = 0

    init(source: PronunciationHistory.Source = .review) {
        self.source = source
    }

    /// The loudness of the voice now (0…1), for the line under the microphone.
    var level: Double { recorder.meter }

    /// The target could be judged by the pass line, but the learner's voice range has not been measured yet.
    var needsRange: Bool { LearnerVoiceRange.current == nil && tones != nil }

    /// What comes after the last try. A gated target: the pass line's step. One heard only: `said` (the screen's reading
    /// of what the phone heard) on the same three tries — call it once per try, as it counts a miss.
    func step(said: Bool) -> SpeakGate.Step {
        if let check { return SpeakGate.step(check, used: used) }
        if said { return .next }
        used += 1
        misses += 1
        let left = SpeakGate.tries - used
        return left > 0 ? .again(left: left) : .wrong
    }

    /// The pronunciation's number on the last try, for the correction's three marks (発音・文法・語彙): the pass line's
    /// score, or the sentence's.
    var pronunciationMark: Int? { check?.score ?? sentence?.total }

    /// The pass line's step of the last try, without counting anything (for the badge).
    var gateStep: SpeakGate.Step? { check.map { SpeakGate.step($0, used: used) } }

    /// Whether this phone recognises Taiwan Mandarin by itself (and may: the permission was given).
    static var canRecognize: Bool {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return false }
        if #available(iOS 26.0, *), SpeechTranscriber.isAvailable { return true }
        guard let sf = SFSpeechRecognizer(locale: WordRecognizer.locale) else { return false }
        return sf.supportsOnDeviceRecognition && sf.isAvailable
    }

    /// The turn can be answered by voice here (the phone recognises Taiwan Mandarin by itself).
    var isAvailable: Bool { Self.canRecognize }

    /// Asks for the microphone and speech recognition (each once). False: the turns are said in the head.
    func authorize() async -> Bool {
        guard await VoiceRecorder.requestPermission() else { return false }
        return await WordRecognizer.authorize()
    }

    /// A new question: its target's reading (a word's own, else the server's dictionary, `SentenceReadings`) and its
    /// native band are readied while the model or the question is heard, and the tries start again. A free answer has no
    /// target (`expected` nil).
    func prepare(_ expected: String?, zhuyin: String? = nil, pinyin: String? = nil) {
        check = nil
        verdict = nil
        previous = nil
        previousElements = nil
        golden = nil
        used = 0
        misses = 0
        scoredTries = 0
        clearSentence()
        // The AI ear (test builds) loads in the background while the question is read, never on this thread.
        HubertEar.warmUp()
        load(expected ?? "", zhuyin: zhuyin, pinyin: pinyin)
    }

    private func load(_ text: String, zhuyin: String?, pinyin: String?) {
        guard text != target else { return }
        target = text
        tones = nil
        reference = nil
        sentenceTones = nil
        preparing?.cancel()
        preparing = nil
        let han = Self.han(text)
        guard !han.isEmpty else { return }
        guard han.count <= Self.gateLongest else {
            // A longer sentence: its reading, for the tones and sounds inside it (only with the AI's model).
            guard han.count <= Self.sentenceLongest, SentenceEar.isAvailable else { return }
            preparing = Task { [weak self] in
                let made = await Self.readTones(text)
                guard let self, !Task.isCancelled, self.target == text else { return }
                self.sentenceTones = made
            }
            return
        }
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
    /// only. Another target than the one prepared starts its tries again.
    func listen(expected: String?, seconds: Double, zhuyin: String? = nil, pinyin: String? = nil) {
        cancelTry()
        clearSentence()
        if (expected ?? "") != target { prepare(expected, zhuyin: zhuyin, pinyin: pinyin) }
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
        golden = nil
        let at = take
        judging = Task { [weak self] in
            guard let self else { return }
            await self.preparing?.value
            if let tones = self.tones, let band = self.reference?.band, let range = LearnerVoiceRange.current {
                let v = await SpeakJudge.judge(samples, word: tones, range: range, band: band)
                guard !Task.isCancelled, at == self.take, self.state == .judging else { return }
                let c = SpeakGate.check(v, word: tones)
                if c.countsAsTry {
                    self.used += 1
                    if !c.passed { self.misses += 1 }
                }
                if v.score != nil {
                    self.previous = self.verdict?.score?.total
                    self.previousElements = self.verdict?.diagnosis?.elements
                    self.verdict = v
                    PronunciationHistory.add(tones, verdict: v, source: self.source, gate: c)
                }
                self.check = c
                let said = Self.text(v.heard, expected: expected)
                self.state = .heard(said)
                self.correct(said, alternatives: v.alternatives, expected: expected)
                if !c.passed, let raw = v.raw {
                    let made = await Task.detached(priority: .userInitiated) {
                        GoldenVoice.make(samples, take: raw, band: band, range: range)
                    }.value
                    if self.lastTake == samples { self.golden = made }
                }
                return
            }
            let (heard, alternatives) = await SpeakJudge.listen(samples, headword: Self.han(expected))
            guard !Task.isCancelled, at == self.take, self.state == .judging else { return }
            if case .unavailable = heard, !Self.canRecognize {
                // No recognition on this phone, and nothing to judge the tones on: said in the head.
                self.state = .failed
            } else {
                let text = Self.text(heard, expected: expected)
                self.state = .heard(text)
                if case .unavailable = heard {
                    self.score(samples, expected: expected, heard: nil)
                } else {
                    self.score(samples, expected: expected, heard: text)
                    self.correct(text, alternatives: alternatives, expected: expected)
                }
            }
        }
    }

    /// The last try's results are put away (a new try, a new question).
    private func clearSentence() {
        scoreSerial += 1
        scoring?.cancel()
        scoring = nil
        sentence = nil
        isScoring = false
        checkSerial += 1
        checking?.cancel()
        checking = nil
        correction = nil
        isChecking = false
    }

    /// Corrects what was said (`SpokenCheck`), on a turn the screen gave a `context` for. The model sentence itself
    /// (the same syllables, whatever characters the recognition wrote them with) is right as it is, with no AI; anything
    /// else goes, as text, to the server's text AI with the pattern being learned.
    private func correct(_ heard: String, alternatives: [String], expected: String) {
        guard SpokenCheck.enabled, !context.isEmpty, SpokenCheck.worthChecking(heard) else { return }
        let free = Self.han(expected).isEmpty
        if !free, SpokenCheck.saidAsModel(heard: heard, expected: expected) {
            correction = SpokenCheck.Result.asModel(expected)
            return
        }
        let serial = checkSerial
        let context = self.context
        isChecking = true
        checking = Task { [weak self] in
            let made = await SpokenCheck.check(heard: heard, alternatives: alternatives,
                                               expected: free ? nil : expected, context: context)
            guard let self, serial == self.checkSerial else { return }
            self.correction = made
            self.isChecking = false
        }
    }

    /// Returns once the last try's correction is in, or after `limit` (at once when none is being made).
    func corrected(within limit: Duration = .seconds(7)) async {
        let until = ContinuousClock.now + limit
        while isChecking, ContinuousClock.now < until, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    /// Scores the sentence of this try (`SpokenSentence`) once the screen has its answer; the badge fills in when it
    /// is in. A free answer is scored against what the phone heard. The first try on a sentence is kept (numbers only)
    /// for the daily practice's hexagon: it is what the learner can do, the later ones are practice on it.
    private func score(_ samples: [Float], expected: String, heard: String?) {
        clearSentence()
        let free = Self.han(expected).isEmpty
        let text = free ? (heard ?? "") : expected
        guard !Self.han(text).isEmpty else { return }
        let serial = scoreSerial
        let prepared = free ? nil : sentenceTones
        let known = self.known
        let source = self.source
        let first = scoredTries == 0
        scoredTries += 1
        isScoring = true
        scoring = Task { [weak self] in
            var word = prepared
            if word == nil, free, SentenceEar.isAvailable { word = await Self.readTones(text) }
            let made = await SpokenSentence.measure(samples, text: text, free: free, heard: heard, word: word,
                                                    range: LearnerVoiceRange.current, known: known)
            guard let self, serial == self.scoreSerial else { return }
            self.sentence = made
            self.isScoring = false
            if first, let entry = made?.entry(source: source) { SentenceHistory.add(entry) }
        }
    }

    /// Returns once the last try's sentence score is in, or after `limit` (at once when none is being made). The
    /// screens wait here before going on by themselves, so the score is seen.
    func scored(within limit: Duration = .seconds(3)) async {
        let until = ContinuousClock.now + limit
        while isScoring, ContinuousClock.now < until, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    /// A sentence as the pronunciation work cuts it, from its dictionary reading (the server's, kept on the phone once
    /// read); nil when it has none, or is longer than `sentenceLongest`.
    private static func readTones(_ text: String) async -> WordTones? {
        let han = Self.han(text)
        guard !han.isEmpty, han.count <= sentenceLongest else { return nil }
        var units = SentenceReadings.shared.cached(text)
        if units == nil { units = await SentenceReadings.shared.load([text], known: [])[text] }
        return tones(han, units: units ?? [], longest: sentenceLongest)
    }

    private static func text(_ heard: PronunciationCatch.Heard, expected: String) -> String {
        switch heard {
        case .word: expected
        case .other(let t): t
        case .unavailable: ""
        }
    }

    /// The Han characters of a text (what the pronunciation work measures and the recogniser is matched against).
    nonisolated static func han(_ text: String) -> String {
        text.filter { WordTones.isHan(String($0)) }
    }

    /// The pronunciation work's cut of `han` from the sentence's readings: one zhuyin (and pinyin) per character, or nil.
    nonisolated static func tones(_ han: String, units: [SentenceUnit], longest: Int = 8) -> WordTones? {
        let read = units.filter { WordTones.isHan($0.char) }
        guard read.count == han.count, read.map(\.char).joined() == han else { return nil }
        let zhuyin = read.map { $0.zhuyin ?? "" }
        let pinyin = read.map { $0.pinyin ?? "" }
        return WordTones.make(headword: han,
                              zhuyin: zhuyin.contains("") ? nil : zhuyin.joined(separator: " "),
                              pinyin: pinyin.contains("") ? nil : pinyin.joined(separator: " "),
                              longest: longest)
    }
}
