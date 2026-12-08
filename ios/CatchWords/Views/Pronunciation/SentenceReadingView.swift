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
    @State private var recorder = VoiceRecorder()
    @State private var judging = false
    @State private var micProblem: String?

    var body: some View {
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
            .onDisappear {
                recorder.cancel()
                player.stop()
            }
        }
        .task {
            guard sentences.isEmpty else { return }
            if let preview {
                sentences = preview.sentences
                units = preview.units
                reading = preview.reading
                tries = preview.reading == nil ? 0 : 1
                if let first = preview.sentences.first { modelLines[first.text] = preview.modelLine }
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
            if let reading {
                resultView(s, reading)
            }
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

    // MARK: - The result

    private func resultView(_ s: SentenceReading.Sentence, _ r: Reading) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            understoodCard(r)
            ForEach(SentenceReading.scores(r.prosody), id: \.element) { score in
                scoreRow(score, r.prosody)
            }
            melodyCard(s, r)
            listenRow(s, r)
            HStack(spacing: 12) {
                Button { again() } label: {
                    Text(L("もう一度読む"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(judging || recorder.phase == .recording)
                Button(action: next) {
                    Text(index + 1 < sentences.count ? L("次へ") : L("結果を見る"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(judging || recorder.phase == .recording)
                .accessibilityIdentifier("sentenceReading.next")
            }
        }
        .accessibilityIdentifier("sentenceReading.result")
    }

    private func understoodCard(_ r: Reading) -> some View {
        let style: (title: String, icon: String, tint: Color)
        switch r.understood {
        case .yes: style = (L("通じました"), "checkmark.circle.fill", Theme.ok)
        case .almost: style = (L("だいたい通じました"), "checkmark.circle", Color(hex: 0x8A5300))
        case .hard: style = (L("通じにくい所がありました"), "exclamationmark.circle.fill", Theme.destructive)
        case nil: style = (L("聞き取りの結果がありませんでした（この端末で使えないか、言葉として聞き取れませんでした）。速さと間だけを見ます"),
                           "info.circle", Theme.muted)
        }
        return VStack(alignment: .leading, spacing: 8) {
            Label(style.title, systemImage: style.icon)
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(style.tint)
                .fixedSize(horizontal: false, vertical: true)
            if r.understood != nil {
                Text(L("聞き取った文"))
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(Theme.muted)
                Text(verbatim: (r.heardText?.isEmpty == false ? r.heardText : nil) ?? "—")
                    .scaledFont(size: 18, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L("端末の音声認識が聞き取った文です。前後から推測して聞くので、声調の小さな違いはここでは分かりません。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coachCard()
        .accessibilityIdentifier("sentenceReading.understood")
    }

    private func scoreRow(_ score: SentenceNorms.ElementScore, _ p: SentenceProsody) -> some View {
        let tint: Color = score.score >= 100 ? Theme.ok : (score.score >= 70 ? Color(hex: 0xC98A00) : Theme.destructive)
        let name: String, value: String, usual: String, advice: String?
        switch score.element {
        case .speed:
            name = L("速さ")
            value = L("\(Self.decimal(p.rate)) 音節/秒")
            usual = L("台湾の人はふつう \(Self.decimal(SentenceReading.usualRate.lowerBound))〜\(Self.decimal(SentenceReading.usualRate.upperBound)) 音節/秒")
            advice = score.score < 100
                ? L("1字ずつ区切らず、意味のまとまり（2〜4字）ごとに続けて読みましょう。手本の後について、同じ速さで。") : nil
        case .pauses:
            name = L("文の途中の間")
            value = L("\(p.pauses) 回")
            usual = L("台湾の人はこの長さの文で \(SentenceReading.usualPauses(syllables: p.syllables)) 回まで")
            advice = score.score < 100
                ? L("文の途中で止まらないように。読む前に一度、頭の中で文全体を言ってから読み始めましょう。") : nil
        case .range:
            name = ""
            value = ""
            usual = ""
            advice = nil
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Text(value)
                    .scaledFont(size: 17, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(tint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.secondary)
                    Capsule().fill(tint)
                        .frame(width: max(8, geo.size.width * CGFloat(score.score) / 100))
                }
            }
            .frame(height: 8)
            Text(usual)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let advice {
                Text(advice)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .coachCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sentenceReading.score.\(score.element.rawValue)")
    }

    /// The melody: the learner's next to the model's, stretched to the same length, the pauses shaded.
    private func melodyCard(_ s: SentenceReading.Sentence, _ r: Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("抑揚"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            MelodyChart(mine: r.mine, model: modelLines[s.text] ?? [], pauses: r.pauses)
                .frame(height: 140)
            HStack(spacing: 12) {
                legend(Theme.primary.opacity(0.5), L("手本"))
                legend(Theme.primaryInk, L("あなた"))
                legend(Theme.destructive.opacity(0.25), L("間"))
            }
            Text(L("長さをそろえて重ねています。上が高い声、下が低い声です。抑揚の幅は点数に入れていません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
        .accessibilityIdentifier("sentenceReading.melody")
    }

    private func legend(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(colour).frame(width: 14, height: 4)
            Text(text).scaledFont(size: 11).foregroundStyle(Theme.muted)
        }
    }

    private func listenRow(_ s: SentenceReading.Sentence, _ r: Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("聞き比べ"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            FlowRow(spacing: 10, alignment: .center) {
                listenButton(L("あなた"), icon: "person.wave.2.fill", id: "sentenceReading.mine") {
                    if !r.samples.isEmpty { player.play(samples: r.samples) }
                }
                if let fixed = r.fixed {
                    listenButton(L("直したあなた"), icon: "wand.and.stars", id: "sentenceReading.fixed") {
                        player.play(samples: fixed)
                    }
                }
                listenButton(L("手本 → あなた"), icon: "arrow.left.arrow.right", id: "sentenceReading.compare") {
                    var clips: [Data] = []
                    if let data = audio[s.text] { clips.append(data) }
                    if !r.samples.isEmpty { clips.append(AudioSamples.wav(r.samples)) }
                    if let fixed = r.fixed { clips.append(AudioSamples.wav(fixed)) }
                    if !clips.isEmpty { player.play(clips, gap: 0.5) }
                }
            }
            Text(r.fixed == nil && preview == nil
                 ? L("速さと間は、台湾の人と同じくらいでした。")
                 : L("「直したあなた」は、あなたの録音の速さ・間・抑揚の幅だけを台湾の人に近づけた声です。声調と音は変えていません。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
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
        tries = 0
        micProblem = nil
        judging = false
    }

    private func again() {
        player.stop()
        reading = nil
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
        let line = await Task.detached(priority: .utility) { () -> [Double?] in
            guard let samples = AudioSamples.decode(data) else { return [] }
            let frames = PitchTracker.frames(samples)
            let pitch = ProsodyAnalyzer.track(frames)
            guard let p = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n),
                  let range = SentenceReading.ownRange(pitch) else { return [] }
            return SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: p.start, end: p.end, range: range)
        }.value
        modelLines[s.text] = line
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
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                () -> (prosody: SentenceProsody, mine: [Double?], fixed: [Float]?)? in
                let frames = PitchTracker.frames(samples)
                let pitch = ProsodyAnalyzer.track(frames)
                guard let p = SentenceProsody.measure(frames: frames, pitch: pitch, syllables: n),
                      let range = wordsRange ?? SentenceReading.ownRange(pitch) else { return nil }
                let mine = SentenceReading.line(pitch: pitch, times: frames.map(\.time), start: p.start, end: p.end,
                                                range: range)
                return (p, mine, SentenceGoldenVoice.make(samples, syllables: n))
            }.value
            let heard = await Self.recognize(samples)
            judging = false
            guard sentences[safe: index]?.text == s.text else { return }
            guard let measured else {
                micProblem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                Haptics.warning()
                return
            }
            let understood = heard.map { SentenceReading.understood(heard: $0, sentence: s.text).0 }
            if tries == 0 {
                let result = SentenceReading.result(measured.prosody, understood: understood)
                results.append(result)
                SentenceReadingRecords.add(result)
            }
            tries += 1
            withAnimation(.easeOut(duration: 0.25)) {
                reading = Reading(prosody: measured.prosody, understood: understood, heardText: heard,
                                  mine: measured.mine, pauses: SentenceReading.pauseParts(measured.prosody),
                                  samples: samples, fixed: measured.fixed)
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

/// The melody picture: the model's line (dashed, light) and the learner's (solid), levels 1–5 bottom to top, both across
/// the full width; the learner's pauses shaded.
struct MelodyChart: View {
    let mine: [Double?]
    let model: [Double?]
    let pauses: [ClosedRange<Double>]

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.secondary.opacity(0.5))
                ForEach(Array(pauses.enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(Theme.destructive.opacity(0.14))
                        .frame(width: max(2, size.width * CGFloat(part.upperBound - part.lowerBound)), height: size.height)
                        .position(x: size.width * CGFloat((part.lowerBound + part.upperBound) / 2), y: size.height / 2)
                }
                Path { p in
                    for level in [1.0, 3.0, 5.0] {
                        let y = Self.y(level, size.height)
                        p.move(to: CGPoint(x: 6, y: y))
                        p.addLine(to: CGPoint(x: size.width - 6, y: y))
                    }
                }
                .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                Self.path(model, size: size)
                    .stroke(Theme.primary.opacity(0.5), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round,
                                                                          dash: [6, 5]))
                Self.path(mine, size: size)
                    .stroke(Theme.primaryInk, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityHidden(true)
    }

    static func y(_ level: Double, _ height: CGFloat) -> CGFloat {
        let inset: CGFloat = 12
        return inset + (height - 2 * inset) * CGFloat((5.5 - level) / 5)
    }

    /// A line broken where there is no voice.
    static func path(_ line: [Double?], size: CGSize) -> Path {
        Path { p in
            guard line.count > 1 else { return }
            var drawing = false
            for (i, v) in line.enumerated() {
                guard let v else { drawing = false; continue }
                let pt = CGPoint(x: size.width * CGFloat(i) / CGFloat(line.count - 1), y: y(v, size.height))
                if drawing { p.addLine(to: pt) } else { p.move(to: pt); drawing = true }
            }
        }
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
