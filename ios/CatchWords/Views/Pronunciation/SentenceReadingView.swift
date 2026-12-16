import SwiftUI

/// 「文を読む」 (`SentenceReading`, 2026-12-08): five example sentences of the learner's newest words, read aloud one by
/// one. After each reading: whether the phone understood it (what it heard), its speed and the pauses inside it next to
/// Taiwanese natives', the melody next to the model's (the two stretched to the same length), and 「直したあなた」 — the
/// reading with only its speed, pauses and melody width moved toward the natives'. The recording stays on the phone
/// (numbers kept: `SentenceReadingRecords`).
///
/// On the daily practice page (`SentenceReadingCard`).
struct SentenceReadingView: View {
    /// For the app's previews, without sound or microphone: the sentences, their readings, and a reading's result.
    var preview: Fixed? = nil

    struct Fixed {
        var sentences: [SentenceReading.Sentence]
        var units: [String: [SentenceUnit]] = [:]
        var reading: Reading? = nil
        var modelLine: [Double?] = []
        var modelProsody: SentenceProsody? = nil
    }

    /// One reading's results.
    struct Reading {
        var prosody: SentenceProsody
        /// nil: the phone could not recognize speech.
        var understood: SentenceReading.Understood?
        var heardText: String?
        /// The learner's melody, and the pauses as parts of the speech (0…1).
        var mine: [Double?]
        var pauses: [ClosedRange<Double>]
        var samples: [Float] = []
        /// 「直したあなた」 (nil: nothing to change, or it could not be made).
        var fixed: [Float]? = nil
        /// The share of the sentence's syllables the recognizer heard in order (nil: nothing heard).
        var share: Double? = nil
        /// Each word of the sentence, heard or not (`SentenceResultPlan.words`).
        var words: [SentenceResultPlan.Word] = []
        /// Each syllable's tone, consonant and vowel inside the sentence (`SentenceEar`); nil without the AI's model.
        var accuracy: SentenceAccuracy? = nil
        /// A free answer of the learning mode: the sentence is what the phone heard, so 通じる度 and the words heard
        /// are not shown.
        var free = false
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex: DexStore?
    @State private var sentences: [SentenceReading.Sentence] = []
    @State private var units: [String: [SentenceUnit]] = [:]
    @State private var index = 0
    @State private var reading: Reading?
    @State private var tries = 0
    @State private var results: [SentenceReading.Result] = []
    @State private var finished = false
    @State private var empty = false
    @State private var player = LabPlayer()
    @State private var audio: [String: Data] = [:]
    @State private var modelLines: [String: [Double?]] = [:]
    @State private var modelProsodies: [String: SentenceProsody] = [:]
    /// The total of this sentence's reading before 「もう一度読む」 (「前回 → 今回」).
    @State private var previousTotal: Int?
    @State private var recorder = VoiceRecorder()
    @State private var judging = false
    @State private var micProblem: String?

    var body: some View {
        ZStack {
            if !finished, let reading, let s = sentences[safe: index] {
                SentenceResultPage(sentence: s, reading: reading, modelLine: modelLines[s.text] ?? [],
                                   modelProsody: modelProsodies[s.text], count: "\(index + 1) / \(sentences.count)",
                                   previous: previousTotal, isLast: index + 1 >= sentences.count, modelAudio: audio[s.text],
                                   player: player, onClose: { dismiss() }, onNext: next,
                                   onAgain: {
                                       again()
                                       if preview == nil { toggleMic(s) }
                                   })
                    .transition(.opacity)
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if finished {
                                summary
                            } else if empty {
                                Text(L("読む文がまだありません。例文のある単語を図鑑か単語帳に入れると、ここで練習できます。"))
                                    .scaledFont(size: 14)
                                    .foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .coachCard()
                            } else if sentences.indices.contains(index) {
                                sentenceView(sentences[index])
                            } else {
                                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                            }
                        }
                        .padding(16)
                    }
                    .background(Theme.background.ignoresSafeArea())
                    .navigationTitle(L("文を読む"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(L("閉じる")) { dismiss() }
                        }
                    }
                }
            }
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
        .task {
            // The AI ear (test builds) loads in the background while the first sentence is read.
            HubertEar.warmUp()
            guard sentences.isEmpty else { return }
            if let preview {
                sentences = preview.sentences
                units = preview.units
                reading = preview.reading
                tries = preview.reading == nil ? 0 : 1
                if let first = preview.sentences.first {
                    modelLines[first.text] = preview.modelLine
                    if let mp = preview.modelProsody { modelProsodies[first.text] = mp }
                }
            } else {
                await begin()
            }
        }
    }

    // MARK: - One sentence

    private func sentenceView(_ s: SentenceReading.Sentence) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: "\(index + 1) / \(sentences.count)")
                    .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.muted)
                Spacer()
            }
            ProgressView(value: Double(index), total: Double(max(1, sentences.count)))
                .tint(Theme.primary)
            VStack(alignment: .leading, spacing: 10) {
                PatternSentence(text: s.text, units: units[s.text], size: 28, marks: [s.headword])
                if let t = s.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    Text(t)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .coachCard()
            .accessibilityIdentifier("sentenceReading.sentence")
            HStack(spacing: 12) {
                listenButton(L("手本"), icon: "speaker.wave.2.fill", id: "sentenceReading.model") {
                    if let data = audio[s.text] { player.play(data: data) }
                }
                .disabled(preview == nil && audio[s.text] == nil)
                listenButton(L("ゆっくり"), icon: "tortoise.fill", id: "sentenceReading.slow") {
                    if let data = audio[s.text] { player.play(data: data, rate: 0.75) }
                }
                .disabled(preview == nil && audio[s.text] == nil)
                Spacer(minLength: 0)
                micButton(s)
            }
            statusLine
        }
        .task(id: s.text) { await loadModel(s) }
    }

    private func listenButton(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .scaledFont(size: 14, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(id)
    }

    private func micButton(_ s: SentenceReading.Sentence) -> some View {
        Button {
            toggleMic(s)
        } label: {
            ZStack {
                Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                if judging {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 60, height: 60)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(judging || preview != nil)
        .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("読む"))
        .accessibilityIdentifier("sentenceReading.mic")
    }

    private var statusLine: some View {
        let text: String
        if let micProblem {
            text = micProblem
        } else if judging {
            text = L("聞き取っています…")
        } else if recorder.phase == .recording {
            text = L("最後まで続けて読みましょう。読み終わって少しすると止まります")
        } else if reading == nil {
            text = L("手本を聞いてから、マイクを押して文を読みましょう。")
        } else {
            text = L("手本を聞いて、もう一度読んでも大丈夫です。")
        }
        return Text(text)
            .scaledFont(size: 14, weight: micProblem == nil ? .regular : .semibold)
            .foregroundStyle(micProblem == nil ? Theme.muted : Theme.destructive)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func decimal(_ x: Double) -> String { String(format: "%.1f", x) }

    // MARK: - Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("\(results.count) 文を読みました"))
                .scaledFont(size: 24, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
            if let sum = SentenceReading.summary(results) {
                VStack(alignment: .leading, spacing: 8) {
                    summaryLine(L("平均の速さ"), L("\(Self.decimal(sum.rate)) 音節/秒"))
                    summaryLine(L("1文の間"), L("平均 \(Self.decimal(sum.pausesPerSentence)) 回"))
                    if sum.heard > 0 {
                        summaryLine(L("通じた文"), "\(sum.understood) / \(sum.heard)")
                    }
                }
            }
            Text(L("文は、意味のまとまりごとに続けて読むと通じやすくなります。毎日少しずつ読みましょう。"))
                .scaledFont(size: 14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await begin() }
            } label: {
                Text(L("もう一度"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("sentenceReading.again")
        }
        .coachCard()
        .accessibilityIdentifier("sentenceReading.summary")
    }

    private func summaryLine(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).scaledFont(size: 15).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).scaledFont(size: 17, weight: .bold, monospacedDigit: true).foregroundStyle(Theme.foreground)
        }
    }

    // MARK: - Actions

    private func begin() async {
        var candidates: [SentenceReading.Sentence] = []
        if let dex {
            let words = (dex.stickers + Array(dex.bookStickers.values))
                .filter { ($0.word?.language ?? "zh-TW") == "zh-TW" && !$0.id.hasPrefix("sample-") }
                .sorted { $0.takenAt > $1.takenAt }
            for sticker in words {
                guard let w = sticker.word else { continue }
                for ex in ExampleItem.all(sentence: w.exampleSentence, translation: w.exampleTranslation, extras: w.extras,
                                          target: "zh-TW") {
                    candidates.append(SentenceReading.Sentence(text: ex.sentence, translation: ex.translation,
                                                               headword: w.headword))
                }
            }
        }
        sentences = SentenceReading.pick(candidates)
        empty = sentences.isEmpty
        index = 0
        results = []
        finished = false
        startSentence()
        guard !sentences.isEmpty else { return }
        units = await SentenceReadings.shared.load(sentences.map(\.text), known: [])
    }

    private func startSentence() {
        recorder.cancel()
        player.stop()
        reading = nil
        previousTotal = nil
        tries = 0
        micProblem = nil
        judging = false
    }

    private func again() {
        player.stop()
        if let reading {
            previousTotal = SentenceResultPlan.total(SentenceResultPlan.elements(reading.prosody, share: reading.share,
                                                                                 accuracy: reading.accuracy))
        }
        withAnimation(.easeOut(duration: 0.2)) { reading = nil }
        micProblem = nil
    }

    private func next() {
        player.stop()
        if index + 1 < sentences.count {
            index += 1
            startSentence()
        } else {
            finished = true
        }
    }

    /// The model's voice, and its melody for the picture.
    private func loadModel(_ s: SentenceReading.Sentence) async {
        guard preview == nil, audio[s.text] == nil else { return }
        guard let data = await SoundService.shared.pronunciationAudio(for: s.text) else { return }
        audio[s.text] = data
        let n = SentenceReading.syllables(s.text)
        let made = await Task.detached(priority: .utility) { () -> (line: [Double?], prosody: SentenceProsody?) in
            guard let samples = AudioSamples.decode(data) else { return ([], nil) }
            let frames = PitchTracker.frames(samples)
            let pitch = ProsodyAnalyzer.track(frames)
            guard let p = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n),
                  let range = SentenceReading.ownRange(pitch) else { return ([], nil) }
            return (SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: p.start, end: p.end, range: range), p)
        }.value
        modelLines[s.text] = made.line
        if let p = made.prosody { modelProsodies[s.text] = p }
    }

    private func toggleMic(_ s: SentenceReading.Sentence) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        micProblem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                micProblem = L("マイクの使用が許可されていません。設定アプリで許可してください。")
                return
            }
            // A sentence is longer than a word, and a learner may stop for a moment inside it.
            recorder.maxSeconds = 15
            recorder.silenceToStop = 1.2
            do {
                try recorder.start { samples in hear(samples, s) }
            } catch {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
            }
        }
    }

    /// The reading: measured on the phone, heard by the phone's recognizer; nothing leaves the phone.
    private func hear(_ samples: [Float], _ s: SentenceReading.Sentence) {
        judging = true
        let n = SentenceReading.syllables(s.text)
        let wordsRange = LearnerVoiceRange.current
        // The sentence as the pronunciation work cuts it, for the tones and sounds inside it (the AI's model).
        let han = SpokenTurn.han(s.text)
        let word = SentenceEar.isAvailable
            ? SpokenTurn.tones(han, units: units[s.text] ?? [], longest: SpokenTurn.sentenceLongest) : nil
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                () -> (prosody: SentenceProsody, mine: [Double?], fixed: [Float]?, accuracy: SentenceAccuracy?)? in
                let frames = PitchTracker.frames(samples)
                let pitch = ProsodyAnalyzer.track(frames)
                guard let p = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n),
                      let range = wordsRange ?? SentenceReading.ownRange(pitch) else { return nil }
                let mine = SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: p.start, end: p.end,
                                                range: range)
                return (p, mine, SentenceGoldenVoice.make(samples, syllables: n),
                        word.flatMap { SentenceEar.judge(samples: samples, word: $0, range: range) })
            }.value
            let heard = await Self.recognize(samples)
            judging = false
            guard sentences[safe: index]?.text == s.text else { return }
            guard let measured else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            let check = heard.map { SentenceReading.understood(heard: $0, sentence: s.text) }
            let understood = check?.0
            if tries == 0 {
                let result = SentenceReading.result(measured.prosody, understood: understood)
                results.append(result)
                SentenceReadingRecords.add(result)
            }
            tries += 1
            withAnimation(.easeOut(duration: 0.25)) {
                reading = Reading(prosody: measured.prosody, understood: understood, heardText: heard,
                                  mine: measured.mine, pauses: SentenceReading.pauseParts(measured.prosody),
                                  samples: samples, fixed: measured.fixed, share: check?.share,
                                  words: SentenceResultPlan.words(sentence: s.text, heard: heard, known: [s.headword]),
                                  accuracy: measured.accuracy)
            }
            if understood == .yes || understood == nil { Haptics.success() } else { Haptics.warning() }
        }
    }

    /// What the phone's recognizer heard, on the phone (nil: not allowed, no recognizer for zh-TW on this phone, or
    /// nothing it could write — the result then says it has none, rather than 「通じにくい」).
    private static func recognize(_ samples: [Float]) async -> String? {
        guard await WordRecognizer.authorize() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sentence-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? AudioSamples.wav(samples).write(to: url)) != nil else { return nil }
        return await WordRecognizer.recognize(url)?.text
    }
}

/// On the daily practice page: 文を読む.
struct SentenceReadingCard: View {
    @State private var open = false
    @State private var last = SentenceReadingRecords.all.last

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("文を読む"), systemImage: "text.quote")
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("自分の単語の例文を声に出して読み、通じたか・速さ・文の途中の間を台湾の人と比べます。速さと間を直した自分の声も聞けます（5文・約4分）。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let last {
                Text(L("前回の速さ \(SentenceReadingView.decimal(last.rate)) 音節/秒"))
                    .scaledFont(size: 13, weight: .semibold, monospacedDigit: true)
                    .foregroundStyle(Theme.primaryInk)
            }
            Button {
                open = true
            } label: {
                Text(L("始める"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("sentenceReading.open")
        }
        .coachCard()
        .sheet(isPresented: $open, onDismiss: { last = SentenceReadingRecords.all.last }) {
            SentenceReadingView()
        }
    }
}
